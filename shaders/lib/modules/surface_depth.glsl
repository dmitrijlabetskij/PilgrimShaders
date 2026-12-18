#ifndef LIB_MODULES_SURFACE_DEPTH_GLSL
#define LIB_MODULES_SURFACE_DEPTH_GLSL

#if defined(SURFACE_PARALLAX) || defined(AUTO_NORMALS)
bool buildTangentBasis(vec3 n, vec3 feetPos, vec2 uv, out vec3 T, out vec3 B) {
    vec3 dpdx = dFdx(feetPos);
    vec3 dpdy = dFdy(feetPos);
    vec2 duvdx = dFdx(uv);
    vec2 duvdy = dFdy(uv);
    float det = duvdx.x * duvdy.y - duvdx.y * duvdy.x;
    if (abs(det) < 1e-10) {
        return false;
    }
    float invDet = 1.0 / det;
    T = (dpdx * duvdy.y - dpdy * duvdx.y) * invDet;
    B = (dpdy * duvdx.x - dpdx * duvdy.x) * invDet;
    T -= n * dot(n, T);
    B -= n * dot(n, B);
    float tLen = length(T);
    float bLen = length(B);
    if (tLen < 1e-5 || bLen < 1e-5) {
        return false;
    }
    T /= tLen;
    B /= bLen;
    return true;
}
#endif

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
    vec3 T, B;
    bool hasBasis = buildTangentBasis(n, feetPos, uv, T, B);
    float viewDist = length(feetPos);
    if (!hasBasis || viewDist >= 32.0 || viewDist < 1e-4) {
        return surfaceAlbedo;
    }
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

// Recessed texture-based depth for ore veins inside stone/deepslate.
vec3 applyOreVeinDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, vec2 uv,
                       vec3 vertexColor, float ao, int veinId, vec3 texRgb) {
    vec3 T, B;
    bool hasBasis = buildTangentBasis(n, feetPos, uv, T, B);
    float viewDist = length(feetPos);
    if (!hasBasis || !isVein(veinId, texRgb) || viewDist >= 24.0 || viewDist < 1e-4) {
        return surfaceAlbedo;
    }
    vec3 viewDir = feetPos / viewDist;
    vec3 refracted = refract(viewDir, n, 0.72);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    vec2 texelStep = vec2(dot(refracted, T), dot(refracted, B)) / max(-dot(refracted, n), 0.40);
    ivec2 atlasSize = textureSize(gtexture, 0);
    vec2 texCoord = uv * vec2(atlasSize);
    ivec2 t = clamp(ivec2(floor(texCoord)), ivec2(0), atlasSize - ivec2(1));
    ivec2 cellBase = (t >> 4) << 4;
    ivec2 cellMax = min(cellBase + ivec2(15), atlasSize - ivec2(1));

    const float steps[2] = float[2](0.65, 1.35);
    vec3 interior = vec3(0.0);
    for (int k = 0; k < 2; ++k) {
        ivec2 st = clamp(ivec2(floor(texCoord + texelStep * steps[k])), cellBase, cellMax);
        vec3 sRgb = texelFetch(gtexture, st, 0).rgb;
        if (isVein(veinId, sRgb)) {
            interior += srgbToLinear(sRgb * vertexColor) * ao * (0.78 - 0.18 * float(k)) * 0.5;
        } else {
            interior += surfaceAlbedo * 0.24 * 0.5;
        }
    }
    float clarity = 0.62 * (1.0 - smoothstep(12.0, 24.0, viewDist));
    return mix(surfaceAlbedo, interior, clarity);
}
#else
vec3 applySolidIceDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, bool isBlueIce) { return surfaceAlbedo; }
vec3 applyGemTextureDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, vec2 uv, vec3 vertexColor, float ao, float maxDepth, float maxClarity) { return surfaceAlbedo; }
vec3 applyOreVeinDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, vec2 uv, vec3 vertexColor, float ao, int veinId, vec3 texRgb) { return surfaceAlbedo; }
#endif

#ifdef AUTO_NORMALS
vec3 applyAutoNormals(vec3 n, vec3 feetPos, vec2 uv) {
    vec3 T, B;
    bool hasBasis = buildTangentBasis(n, feetPos, uv, T, B);
    float viewDist = length(feetPos);
    if (!hasBasis || viewDist >= 24.0 || max(abs(n.x), max(abs(n.y), abs(n.z))) < 0.999) {
        return n;
    }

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
    float strength = 0.55 * (1.0 - smoothstep(12.0, 24.0, viewDist));
    return safeNormalize(n - (T * dx + B * dy) * strength, n);
}
#else
vec3 applyAutoNormals(vec3 n, vec3 feetPos, vec2 uv) { return n; }
#endif

#endif // LIB_MODULES_SURFACE_DEPTH_GLSL
