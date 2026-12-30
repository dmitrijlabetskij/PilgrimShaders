#ifndef LIB_MODULES_SURFACE_DEPTH_GLSL
#define LIB_MODULES_SURFACE_DEPTH_GLSL

#if defined(SURFACE_PARALLAX) || defined(AUTO_NORMALS)
bool buildTangentBasis(vec3 n, vec3 feetPos, vec2 uv, out vec3 T, out vec3 B) {
    vec3 dpdx = dFdx(feetPos) * 1024.0;
    vec3 dpdy = dFdy(feetPos) * 1024.0;
    vec2 duvdx = dFdx(uv) * 1024.0;
    vec2 duvdy = dFdy(uv) * 1024.0;
    float det = duvdx.x * duvdy.y - duvdx.y * duvdy.x;
    if (abs(det) < 1e-12) {
        return false;
    }
    float s = sign(det);
    T = (dpdx * duvdy.y - dpdy * duvdx.y) * s;
    B = (dpdy * duvdx.x - dpdx * duvdy.x) * s;
    T -= n * dot(n, T);
    B -= n * dot(n, B);
    float tLenSq = dot(T, T);
    float bLenSq = dot(B, B);
    if (tLenSq < 1e-24 || bLenSq < 1e-24) {
        return false;
    }
    T *= inversesqrt(tLenSq);
    B *= inversesqrt(bLenSq);
    return true;
}
#endif

#if defined(GBUFFER_DAMAGED) && defined(SURFACE_PARALLAX)
// 3D recessed crack walls and chipped edge bevels for block-breaking destroy_stage overlay.
bool evalDamagedCrackParallax(vec3 feetPos, vec3 n, vec2 uv, vec4 baseTex, out vec3 outMul) {
    float distSq = dot(feetPos, feetPos);
    if (distSq >= 16.0 * 16.0 || distSq < 1e-8) {
        if (baseTex.a < 0.1) return false;
        outMul = baseTex.rgb;
        return true;
    }
    vec3 T, B;
    if (!buildTangentBasis(n, feetPos, uv, T, B)) {
        if (baseTex.a < 0.1) return false;
        outMul = baseTex.rgb;
        return true;
    }
    ivec2 texSize = textureSize(gtexture, 0);
    vec2 texCoord = fract(uv) * vec2(texSize);
    ivec2 tMax = texSize - ivec2(1);
    ivec2 t = clamp(ivec2(floor(texCoord)), ivec2(0), tMax);

    float hL = texelFetch(gtexture, ivec2(max(t.x - 1, 0), t.y), 0).a;
    float hR = texelFetch(gtexture, ivec2(min(t.x + 1, tMax.x), t.y), 0).a;
    float hU = texelFetch(gtexture, ivec2(t.x, max(t.y - 1, 0)), 0).a;
    float hD = texelFetch(gtexture, ivec2(t.x, min(t.y + 1, tMax.y)), 0).a;
    vec2 grad = vec2((hR - hL) * 0.5, (hD - hU) * 0.5);
    float maxNb = max(max(hL, hR), max(hU, hD));

    vec3 viewDir = feetPos / sqrt(distSq);
    vec2 viewTB = vec2(dot(viewDir, T), dot(viewDir, B));
    vec2 texelStep = viewTB / max(-dot(viewDir, n), 0.35);

    if (baseTex.a >= 0.1) {
        const float steps[3] = float[3](0.18, 0.42, 0.75);
        float shade = 0.02;
        for (int k = 0; k < 3; ++k) {
            ivec2 st = clamp(ivec2(floor(texCoord + texelStep * steps[k])), ivec2(0), tMax);
            if (texelFetch(gtexture, st, 0).a < 0.1) {
                shade = (k == 0) ? 0.22 : ((k == 1) ? 0.11 : 0.05);
                break;
            }
        }
        outMul = vec3(mix(0.45, shade, clamp01(baseTex.a * 1.4)));
        return true;
    }

    if (maxNb >= 0.1) {
        float bevel = dot(grad, viewTB);
        if (abs(bevel) < 0.06) return false;
        outMul = vec3(clamp(0.50 + bevel * 0.55, 0.22, 0.85));
        return true;
    }
    return false;
}
#endif

#ifdef GBUFFER_TERRAIN
#ifdef SURFACE_PARALLAX
// Refracted 3D interior parallax and glacial fractures for opaque packed/blue ice.
vec3 applySolidIceDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, bool isBlueIce) {
    float viewDist = length(feetPos);
    if (viewDist >= 52.0 || viewDist < 1e-4) {
        return surfaceAlbedo;
    }
    vec3 viewDir = feetPos / viewDist;
    vec3 refracted = refract(viewDir, n, 0.7634);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    ivec3 camCell = ivec3(floor(cameraPosition));
    vec3 localBase = feetPos + fract(cameraPosition);
    float depthScale = isBlueIce ? 0.72 : 1.00;
    vec3 absorb = isBlueIce ? vec3(2.35, 1.20, 0.48) : vec3(1.45, 0.90, 0.58);
    vec3 deepBase = isBlueIce ? vec3(0.06, 0.22, 0.56) : vec3(0.18, 0.42, 0.62);
    vec3 crackTint = isBlueIce ? vec3(0.42, 0.74, 1.00) : vec3(0.68, 0.88, 1.00);

    const float depths[4] = float[4](0.15, 0.36, 0.64, 0.98);
    vec3 accum = vec3(0.0);
    float transmittance = 1.0;
    for (int k = 0; k < 4; ++k) {
        float d = depths[k] * depthScale;
        vec3 sp = localBase + refracted * d;
        float n1 = valueNoise3DWorld(camCell * 2 + ivec3(0, k * 4, k * 2), sp * 2.0);
        float ridge = 1.0 - abs(n1 * 2.0 - 1.0);
        float crack = ridge * ridge * ridge * ridge;
        float pocket = valueNoise3DWorld(camCell + ivec3(k * 5, 1, 3), sp);
        float layerOpacity = clamp(0.14 + 0.52 * crack + 0.14 * pocket, 0.0, 0.85);
        vec3 layerColor = mix(deepBase, crackTint, clamp01(crack * 1.15 + pocket * 0.25)) * exp(-absorb * d);
        accum += transmittance * layerOpacity * layerColor;
        transmittance *= 1.0 - layerOpacity;
    }
    vec3 interior = accum + transmittance * deepBase * exp(-absorb * (1.25 * depthScale));
    float nearFade = 1.0 - smoothstep(32.0, 52.0, viewDist);
    float grazing = pow(1.0 - clamp01(dot(n, -viewDir)), 3.0);
    float clarity = (isBlueIce ? 0.38 : 0.50) * (1.0 - 0.55 * grazing) * nearFade;
    return mix(surfaceAlbedo, interior, clarity);
}

// Refracted texture-based interior depth for amethyst and gem blocks (no procedural lines).
vec3 applyGemTextureDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, vec2 uv,
                          vec3 vertexColor, float ao, float maxDepth, float maxClarity) {
    float distSq = dot(feetPos, feetPos);
    if (distSq >= 32.0 * 32.0 || distSq < 1e-8) {
        return surfaceAlbedo;
    }
    vec3 T, B;
    if (!buildTangentBasis(n, feetPos, uv, T, B)) {
        return surfaceAlbedo;
    }
    float viewDist = sqrt(distSq);
    vec3 viewDir = feetPos / viewDist;
    vec3 refracted = refract(viewDir, n, 0.65);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    vec2 shiftPerBlock = vec2(dot(refracted, T), dot(refracted, B)) / max(-dot(refracted, n), 0.35) * 16.0;
    ivec2 atlasSize = textureSize(gtexture, 0);
    vec2 texCoord = uv * vec2(atlasSize);
    ivec2 t = clamp(ivec2(floor(texCoord)), ivec2(0), atlasSize - ivec2(1));
    ivec2 cellBase = (t >> 4) << 4;

    const float depths[4] = float[4](0.08, 0.18, 0.32, 0.50);
    vec3 accum = vec3(0.0);
    float transmittance = 1.0;
    for (int k = 0; k < 4; ++k) {
        float d = depths[k] * maxDepth;
        ivec2 st = min(cellBase + ((ivec2(floor(texCoord + shiftPerBlock * d)) - cellBase) & 15), atlasSize - ivec2(1));
        vec3 sampleLin = srgbToLinear(texelFetch(gtexture, st, 0).rgb * vertexColor) * ao;
        vec3 layerColor = sampleLin * exp(-d * 2.8);
        const float layerOpacity = 0.38;
        accum += transmittance * layerOpacity * layerColor;
        transmittance *= 1.0 - layerOpacity;
    }
    vec3 interior = accum + transmittance * (surfaceAlbedo * 0.20 * exp(-maxDepth * 2.8));
    float nearFade = 1.0 - smoothstep(18.0, 32.0, viewDist);
    float grazing = pow(1.0 - clamp01(dot(n, -viewDir)), 3.0);
    float clarity = maxClarity * (1.0 - 0.45 * grazing) * nearFade;
    return mix(surfaceAlbedo, interior, clarity);
}

// Recessed 3-step 3D parallax + bevel shading for ore veins inside rock/netherrack.
vec3 applyOreVeinDepth(vec3 surfaceAlbedo, vec3 feetPos, inout vec3 n, vec2 uv,
                       vec3 vertexColor, float ao, int veinId, vec3 texRgb, out bool isOreVein) {
    isOreVein = isVein(veinId, texRgb);
    float distSq = dot(feetPos, feetPos);
    if (distSq >= 32.0 * 32.0 || distSq < 1e-8) {
        return surfaceAlbedo;
    }
    vec3 T, B;
    if (!buildTangentBasis(n, feetPos, uv, T, B)) {
        return surfaceAlbedo;
    }
    ivec2 atlasSize = textureSize(gtexture, 0);
    vec2 texCoord = uv * vec2(atlasSize);
    ivec2 t = clamp(ivec2(floor(texCoord)), ivec2(0), atlasSize - ivec2(1));
    ivec2 cellBase = (t >> 4) << 4;
    ivec2 cellMax = min(cellBase + ivec2(15), atlasSize - ivec2(1));

    float hL = isVein(veinId, texelFetch(gtexture, ivec2(max(t.x - 1, cellBase.x), t.y), 0).rgb) ? 0.0 : 1.0;
    float hR = isVein(veinId, texelFetch(gtexture, ivec2(min(t.x + 1, cellMax.x), t.y), 0).rgb) ? 0.0 : 1.0;
    float hU = isVein(veinId, texelFetch(gtexture, ivec2(t.x, max(t.y - 1, cellBase.y)), 0).rgb) ? 0.0 : 1.0;
    float hD = isVein(veinId, texelFetch(gtexture, ivec2(t.x, min(t.y + 1, cellMax.y)), 0).rgb) ? 0.0 : 1.0;
    vec2 grad = vec2((hR - hL) * 0.5, (hD - hU) * 0.5);
    if (!isOreVein && grad == vec2(0.0)) {
        return surfaceAlbedo;
    }
    float viewDist = sqrt(distSq);
    float nearFade = 1.0 - smoothstep(16.0, 32.0, viewDist);
    n = safeNormalize(n - (T * grad.x + B * grad.y) * (1.20 * nearFade), n);

    vec3 viewDir = feetPos / viewDist;
    float bevel = dot(grad, vec2(dot(viewDir, T), dot(viewDir, B)));
    if (!isOreVein) {
        return surfaceAlbedo * (1.0 + clamp(bevel, -0.40, 0.35) * nearFade);
    }

    vec3 refracted = refract(viewDir, n, 0.72);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    vec2 texelStep = vec2(dot(refracted, T), dot(refracted, B)) / max(-dot(refracted, n), 0.40);

    const float steps[3] = float[3](0.30, 0.65, 1.10);
    vec3 interior = vec3(0.0);
    for (int k = 0; k < 3; ++k) {
        ivec2 st = clamp(ivec2(floor(texCoord + texelStep * steps[k])), cellBase, cellMax);
        vec3 sRgb = texelFetch(gtexture, st, 0).rgb;
        if (isVein(veinId, sRgb)) {
            interior += srgbToLinear(sRgb * vertexColor) * ao * (0.98 - 0.12 * float(k)) * (1.0 / 3.0);
        } else {
            interior += surfaceAlbedo * (0.35 - 0.08 * float(k)) * (1.0 / 3.0);
        }
    }
#ifdef GLOWING_ORES
    return mix(surfaceAlbedo, interior, 0.30 * nearFade);
#elif defined(ACTIVE_REDSTONE)
    return mix(surfaceAlbedo, interior, ((veinId == 10109) ? 0.30 : 0.85) * nearFade);
#else
    return mix(surfaceAlbedo, interior, 0.85 * nearFade);
#endif
}

// 3D volumetric crust bevels + flowing world-space molten lava parallax inside magma block cracks.
vec3 applyMagmaDepth(vec3 surfaceAlbedo, vec3 feetPos, inout vec3 n, vec2 uv,
                     vec3 vertexColor, float ao, vec3 texRgb, float timeSec, out bool isMoltenCrack) {
    vec3 origN = n;
    isMoltenCrack = isVein(10123, texRgb);
    float distSq = dot(feetPos, feetPos);
    if (distSq >= 32.0 * 32.0 || distSq < 1e-8) {
        return surfaceAlbedo;
    }
    vec3 T, B;
    if (!buildTangentBasis(n, feetPos, uv, T, B)) {
        return surfaceAlbedo;
    }
    float viewDist = sqrt(distSq);
    float nearFade = 1.0 - smoothstep(16.0, 32.0, viewDist);
    ivec2 atlasSize = textureSize(gtexture, 0);
    vec2 texCoord = uv * vec2(atlasSize);
    ivec2 t = clamp(ivec2(floor(texCoord)), ivec2(0), atlasSize - ivec2(1));
    ivec2 cellBase = (t >> 4) << 4;
    ivec2 cellMax = min(cellBase + ivec2(15), atlasSize - ivec2(1));

    float hL = isVein(10123, texelFetch(gtexture, ivec2(max(t.x - 1, cellBase.x), t.y), 0).rgb) ? 0.0 : 1.0;
    float hR = isVein(10123, texelFetch(gtexture, ivec2(min(t.x + 1, cellMax.x), t.y), 0).rgb) ? 0.0 : 1.0;
    float hU = isVein(10123, texelFetch(gtexture, ivec2(t.x, max(t.y - 1, cellBase.y)), 0).rgb) ? 0.0 : 1.0;
    float hD = isVein(10123, texelFetch(gtexture, ivec2(t.x, min(t.y + 1, cellMax.y)), 0).rgb) ? 0.0 : 1.0;
    vec2 grad = vec2((hR - hL) * 0.5, (hD - hU) * 0.5);
    n = safeNormalize(n - (T * grad.x + B * grad.y) * (1.40 * nearFade), n);

    vec3 viewDir = feetPos / viewDist;
    float bevel = dot(grad, vec2(dot(viewDir, T), dot(viewDir, B)));
    if (!isMoltenCrack) {
        float edgeGlow = (4.0 - (hL + hR + hU + hD)) * 0.25;
        vec3 crust = surfaceAlbedo * (0.76 + clamp(bevel, -0.55, 0.65) * 0.85 * nearFade);
        return crust + vec3(0.22, 0.035, 0.004) * (edgeGlow * nearFade);
    }

    vec3 refracted = refract(viewDir, n, 0.72);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    vec2 texelStep = vec2(dot(refracted, T), dot(refracted, B)) / max(-dot(refracted, n), 0.40);

    const float wallSteps[3] = float[3](0.22, 0.48, 0.78);
    for (int k = 0; k < 3; ++k) {
        ivec2 st = clamp(ivec2(floor(texCoord + texelStep * wallSteps[k])), cellBase, cellMax);
        vec3 sRgb = texelFetch(gtexture, st, 0).rgb;
        if (!isVein(10123, sRgb)) {
            isMoltenCrack = false;
            vec3 sideWall = srgbToLinear(sRgb * vertexColor) * ao * mix(0.58, 0.28, float(k) * 0.5)
                          + vec3(0.08, 0.014, 0.002) * float(k);
            return mix(surfaceAlbedo, sideWall, 0.88 * nearFade);
        }
    }

    vec3 bedWorld = feetPos + mod(cameraPosition, 64.0) + refracted * 0.22;
    vec3 an = abs(origN);
    vec2 blockPlane = (an.y > 0.5) ? bedWorld.xz : ((an.x > 0.5) ? bedWorld.zy : bedWorld.xy);
    vec2 pix = floor(blockPlane * 16.0);
    // Large-scale smoothly shimmering lava waves sampled per Minecraft texel.
    float w1 = valueNoise2D(pix * 0.14 + vec2(timeSec * 0.50, -timeSec * 0.32));
    float w2 = valueNoise2D(pix * 0.24 - vec2(timeSec * 0.35, timeSec * 0.44) + vec2(7.3, 3.1));
    float pulse = 0.5 + 0.5 * sin(timeSec * 1.5 + (w1 + w2) * 3.14159);
    float flow = clamp01(w1 * 0.55 + w2 * 0.35 + pulse * 0.10);
    vec3 lavaFlow = mix(vec3(0.30, 0.018, 0.002), vec3(1.00, 0.25, 0.012), smoothstep(0.15, 0.72, flow));
    lavaFlow = mix(lavaFlow, vec3(1.00, 0.78, 0.18), smoothstep(0.68, 0.96, flow));
    vec3 bed = mix(srgbToLinear(texRgb * vertexColor) * ao, lavaFlow, 0.85);
    return mix(surfaceAlbedo, bed, 0.92 * nearFade);
}
#else
vec3 applySolidIceDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, bool isBlueIce) { return surfaceAlbedo; }
vec3 applyGemTextureDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, vec2 uv, vec3 vertexColor, float ao, float maxDepth, float maxClarity) { return surfaceAlbedo; }
vec3 applyOreVeinDepth(vec3 surfaceAlbedo, vec3 feetPos, inout vec3 n, vec2 uv, vec3 vertexColor, float ao, int veinId, vec3 texRgb, out bool isOreVein) {
    isOreVein = isVein(veinId, texRgb);
    return surfaceAlbedo;
}
vec3 applyMagmaDepth(vec3 surfaceAlbedo, vec3 feetPos, inout vec3 n, vec2 uv, vec3 vertexColor, float ao, vec3 texRgb, float timeSec, out bool isMoltenCrack) {
    isMoltenCrack = isVein(10123, texRgb);
    return surfaceAlbedo;
}
#endif

#ifdef AUTO_NORMALS
vec3 applyAutoNormals(vec3 n, vec3 feetPos, vec2 uv) {
    float distSq = dot(feetPos, feetPos);
    if (distSq >= 24.0 * 24.0 || max(abs(n.x), max(abs(n.y), abs(n.z))) < 0.999) {
        return n;
    }
    vec3 T, B;
    if (!buildTangentBasis(n, feetPos, uv, T, B)) {
        return n;
    }
    float viewDist = sqrt(distSq);

    ivec2 atlasSize = textureSize(gtexture, 0);
    ivec2 t = clamp(ivec2(floor(uv * vec2(atlasSize))), ivec2(0), atlasSize - ivec2(1));
    ivec2 cellBase = (t >> 4) << 4;
    ivec2 cellMax = min(cellBase + ivec2(15), atlasSize - ivec2(1));

    float hL = luminance(texelFetch(gtexture, ivec2(max(t.x - 1, cellBase.x), t.y), 0).rgb);
    float hR = luminance(texelFetch(gtexture, ivec2(min(t.x + 1, cellMax.x), t.y), 0).rgb);
    float hU = luminance(texelFetch(gtexture, ivec2(t.x, max(t.y - 1, cellBase.y)), 0).rgb);
    float hD = luminance(texelFetch(gtexture, ivec2(t.x, min(t.y + 1, cellMax.y)), 0).rgb);

    float dx = clamp((hR - hL) * 0.5, -0.25, 0.25);
    float dy = clamp((hD - hU) * 0.5, -0.25, 0.25);
    if (dx == 0.0 && dy == 0.0) {
        return n;
    }
    float strength = (distSq <= 144.0) ? 0.55 : 0.55 * (1.0 - smoothstep(12.0, 24.0, sqrt(distSq)));
    return safeNormalize(n - (T * dx + B * dy) * strength, n);
}
#else
vec3 applyAutoNormals(vec3 n, vec3 feetPos, vec2 uv) { return n; }
#endif
#endif // GBUFFER_TERRAIN

#endif // LIB_MODULES_SURFACE_DEPTH_GLSL
