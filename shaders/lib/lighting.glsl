#ifndef LIB_LIGHTING_GLSL
#define LIB_LIGHTING_GLSL

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/atmosphere.glsl"

// =============================================================================
// Unified PBR-Lite Surface Lighting (Deferred Opaque + Forward Translucent)
#include "/lib/gloss_options.glsl"
// =============================================================================

struct LightingInputs {
    vec3 albedoLinear;
    vec3 worldNormal;
    vec3 feetPos;
    vec3 viewDir; // Normalized world ray from camera to surface
    float skyLight;
    float blockLight;
    float shadowFactor;
    int matId;
    float handLightLevel; // 0..15 normalized to 0..1
    float nightVision;
#ifdef DEFERRED_LIGHTING
    vec3 gloss;
#if defined(USE_VOXEL_LIGHT) && defined(VOXEL_HALF_RES)
    vec4 voxelLight;
#endif
#endif
};

#ifdef DEFERRED_LIGHTING
#include "/lib/glints.glsl"
#ifdef GLOWING_ORES
vec3 oreSelfEmission(vec3 albedo) {
    float peak = max(albedo.r, max(albedo.g, albedo.b));
    vec3 chroma = albedo / max(peak, 0.04);
    float luma = max(luminance(albedo), 0.22);
    return mix(albedo, chroma * luma, 0.45) * 1.15;
}
#endif
#endif

#ifdef USE_VOXEL_LIGHT
bool isVoxelOccluder(ivec3 cell, ivec3 targetCell, ivec3 camCell) {
    if (cell == targetCell || !voxelCellInBounds(cell)) return false;
    ivec3 texel = voxelToroidalTexel(camCell + cell - VOXEL_HALF_GRID);
    uint bits = texelFetch(pilgrimVoxelBlocksSampler, texel, 0).r;
    return (bits & 1u) != 0u && ((bits >> 1u) & 4095u) == 0u;
}

// Deterministic, noise-free analytic soft shadow over the toroidal voxel grid.
// Single 3D DDA ray: crisp at contact, smoothly widening penumbra with distance.
float traceVoxelSoftShadow(vec3 startGrid, vec3 targetGrid, vec3 worldNormal, ivec3 targetCell, ivec3 camCell, float emitterRadius) {
    vec3 ray = targetGrid - startGrid;
    float rayLen = length(ray);
    if (rayLen < 0.05) return 1.0;
    vec3 dir = ray / rayLen;

    ivec3 cell = ivec3(floor(startGrid));
    if (cell == targetCell) return 1.0;
    if (isVoxelOccluder(cell, targetCell, camCell)) {
        vec3 fStart = fract(startGrid);
        vec3 nudge = vec3(0.0);
        if (fStart.x < 0.015) nudge.x = -0.006;
        else if (fStart.x > 0.985) nudge.x = 0.006;
        if (fStart.y < 0.015) nudge.y = -0.006;
        else if (fStart.y > 0.985) nudge.y = 0.006;
        if (fStart.z < 0.015) nudge.z = -0.006;
        else if (fStart.z > 0.985) nudge.z = 0.006;
        startGrid += nudge;
        cell = ivec3(floor(startGrid));
        if (cell == targetCell) return 1.0;
        if (isVoxelOccluder(cell, targetCell, camCell)) return 0.0;
    }

    ivec3 stepDir = ivec3(
        dir.x >= 0.0 ? 1 : -1,
        dir.y >= 0.0 ? 1 : -1,
        dir.z >= 0.0 ? 1 : -1
    );
    vec3 invDir = vec3(
        abs(dir.x) > 1e-5 ? 1.0 / abs(dir.x) : 1e20,
        abs(dir.y) > 1e-5 ? 1.0 / abs(dir.y) : 1e20,
        abs(dir.z) > 1e-5 ? 1.0 / abs(dir.z) : 1e20
    );
    vec3 tMax = vec3(
        ((dir.x >= 0.0 ? float(cell.x + 1) : float(cell.x)) - startGrid.x) * (dir.x >= 0.0 ? invDir.x : -invDir.x),
        ((dir.y >= 0.0 ? float(cell.y + 1) : float(cell.y)) - startGrid.y) * (dir.y >= 0.0 ? invDir.y : -invDir.y),
        ((dir.z >= 0.0 ? float(cell.z + 1) : float(cell.z)) - startGrid.z) * (dir.z >= 0.0 ? invDir.z : -invDir.z)
    );

    float vis = 1.0;
    float t = 0.0;
    for (int i = 0; i < 22; ++i) {
        if (tMax.x < tMax.y) {
            if (tMax.x < tMax.z) {
                t = tMax.x;
                tMax.x += invDir.x;
                cell.x += stepDir.x;
            } else {
                t = tMax.z;
                tMax.z += invDir.z;
                cell.z += stepDir.z;
            }
        } else {
            if (tMax.y < tMax.z) {
                t = tMax.y;
                tMax.y += invDir.y;
                cell.y += stepDir.y;
            } else {
                t = tMax.z;
                tMax.z += invDir.z;
                cell.z += stepDir.z;
            }
        }
        if (cell == targetCell || t >= rayLen - 0.05) return vis;
        if (!voxelCellInBounds(cell)) return vis;

        if (isVoxelOccluder(cell, targetCell, camCell)) {
            return 0.0;
        }

        float tExit = min(min(tMax.x, tMax.y), min(tMax.z, rayLen));
        float tMid = 0.5 * (t + tExit);
        float rMid = clamp(emitterRadius * 1.4 * (tMid / rayLen), 0.0, 0.38) * smoothstep(0.25, 0.75, tMid);
        if (i < 12 && rMid > 0.01) {
            vec3 pMid = startGrid + dir * tMid;
            vec3 fMid = clamp(pMid - vec3(cell), 0.0, 1.0);
            float hSurf = dot(pMid - startGrid, worldNormal);
            bool skipNX = worldNormal.x > 0.5 && hSurf < rMid + 0.06;
            bool skipPX = worldNormal.x < -0.5 && hSurf < rMid + 0.06;
            bool skipNY = worldNormal.y > 0.5 && hSurf < rMid + 0.06;
            bool skipPY = worldNormal.y < -0.5 && hSurf < rMid + 0.06;
            bool skipNZ = worldNormal.z > 0.5 && hSurf < rMid + 0.06;
            bool skipPZ = worldNormal.z < -0.5 && hSurf < rMid + 0.06;
            if (!skipNX && fMid.x < rMid && isVoxelOccluder(cell + ivec3(-1, 0, 0), targetCell, camCell)) vis = min(vis, smoothstep(0.0, rMid, fMid.x));
            else if (!skipPX && 1.0 - fMid.x < rMid && isVoxelOccluder(cell + ivec3(1, 0, 0), targetCell, camCell)) vis = min(vis, smoothstep(0.0, rMid, 1.0 - fMid.x));
            if (!skipNY && fMid.y < rMid && isVoxelOccluder(cell + ivec3(0, -1, 0), targetCell, camCell)) vis = min(vis, smoothstep(0.0, rMid, fMid.y));
            else if (!skipPY && 1.0 - fMid.y < rMid && isVoxelOccluder(cell + ivec3(0, 1, 0), targetCell, camCell)) vis = min(vis, smoothstep(0.0, rMid, 1.0 - fMid.y));
            if (!skipNZ && fMid.z < rMid && isVoxelOccluder(cell + ivec3(0, 0, -1), targetCell, camCell)) vis = min(vis, smoothstep(0.0, rMid, fMid.z));
            else if (!skipPZ && 1.0 - fMid.z < rMid && isVoxelOccluder(cell + ivec3(0, 0, 1), targetCell, camCell)) vis = min(vis, smoothstep(0.0, rMid, 1.0 - fMid.z));
            if (vis <= 0.01) return 0.0;
        }
    }
    return vis;
}

vec3 evalVoxelDirectLight(vec3 pos, vec3 worldNormal, out float outUnshadowed) {
    outUnshadowed = 0.0;
    ivec3 camCell = voxelCameraCell(cameraPosition);
    vec3 camFrac = fract(cameraPosition);
    vec3 an = abs(worldNormal);
    vec3 geomNormal = (an.x >= an.y && an.x >= an.z) ? vec3(sign(worldNormal.x), 0.0, 0.0)
                    : (an.y >= an.z)                 ? vec3(0.0, sign(worldNormal.y), 0.0)
                                                     : vec3(0.0, 0.0, sign(worldNormal.z));
    float normalBias = clamp(0.002 + 0.0004 * length(pos), 0.002, 0.015);
    vec3 startFeet = pos + geomNormal * normalBias;
    vec3 startGrid = startFeet + camFrac + vec3(VOXEL_HALF_GRID);

    ivec3 cluster = clamp(ivec3(floor(startGrid)) >> 2, ivec3(0), VOXEL_CLUSTER_SIZE - 1);
    uint clusterBits = texelFetch(pilgrimVoxelClustersSampler, cluster, 0).r;
    if (clusterBits == 0xFFFFFFFFu) return vec3(0.0);

    vec3 accum = vec3(0.0);
    int traced = 0;
    for (int k = 0; k < 4; ++k) {
        int idx = int((clusterBits >> uint(k * 8)) & 0xFFu);
        if (idx >= MAX_VOXEL_LIGHTS) break;
        vec4 pStr = texelFetch(pilgrimVoxelLightListSampler, ivec2(idx, 0), 0);
        float strength = pStr.w;
        float maxRange = max(15.0 * strength + 1.5, 5.0);
        vec3 lightFeet = pStr.xyz + 0.5 - camFrac;
        vec3 toLight = lightFeet - startFeet;
        float distSq = dot(toLight, toLight);
        if (distSq > maxRange * maxRange) continue;
        float dist = sqrt(max(distSq, 1e-4));
        float edgeFade = 1.0 - smoothstep(maxRange * 0.72, maxRange, dist);
        float atten = edgeFade / (1.0 + 0.20 * distSq);
        outUnshadowed += max(strength, 0.35) * atten * 2.2;
        if (dot(geomNormal, lightFeet - pos) <= 0.0) continue;
        float rawNdotL = dot(worldNormal, toLight / dist);
        if (rawNdotL <= 0.0) continue;
        float wrapNdotL = clamp01(rawNdotL * 0.78 + 0.22 * smoothstep(0.0, 0.18, rawNdotL));
        float contrib = strength * atten * wrapNdotL;
        if (contrib < 0.012 || traced >= 3) continue;
        ++traced;
        vec4 colRad = texelFetch(pilgrimVoxelLightListSampler, ivec2(idx, 1), 0);
        ivec3 targetCell = ivec3(round(pStr.xyz)) + VOXEL_HALF_GRID;
        vec3 endGrid = vec3(targetCell) + 0.5;
        float vis = traceVoxelSoftShadow(startGrid, endGrid, geomNormal, targetCell, camCell, colRad.w);
        accum += colRad.rgb * (contrib * vis * 1.65);
    }
    return accum;
}
#endif

vec3 evalDynamicHandlight(vec3 feetPos, vec3 worldNormal, float handLightLevel) {
#ifndef DYNAMIC_HANDLIGHT
    return vec3(0.0);
#else
    if (handLightLevel <= 0.01) {
        return vec3(0.0);
    }
    float strength = handLightLevel;
    float maxRange = max(15.0 * strength + 1.5, 5.0);
    vec3 toLight = -feetPos;
    float distSq = dot(toLight, toLight);
    if (distSq > maxRange * maxRange) {
        return vec3(0.0);
    }
    float dist = sqrt(max(distSq, 1e-4));
    float edgeFade = 1.0 - smoothstep(maxRange * 0.72, maxRange, dist);
    float atten = edgeFade / (1.0 + 0.20 * distSq);
    float rawNdotL = dot(worldNormal, toLight / dist);
    if (rawNdotL <= 0.0) {
        return vec3(0.0);
    }
    float wrapNdotL = clamp01(rawNdotL * 0.78 + 0.22 * smoothstep(0.0, 0.18, rawNdotL));
#ifdef COLORED_HANDLIGHT
    vec3 tint = handTint();
#else
    vec3 tint = vec3(1.00, 0.53, 0.21);
#endif
    float vis = 1.0;
#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_LIGHT)
    float vFade = voxelLightFade(feetPos);
    if (vFade > 0.001) {
        vec3 an = abs(worldNormal);
        vec3 geomNormal = (an.x >= an.y && an.x >= an.z) ? vec3(sign(worldNormal.x), 0.0, 0.0)
                        : (an.y >= an.z)                 ? vec3(0.0, sign(worldNormal.y), 0.0)
                                                         : vec3(0.0, 0.0, sign(worldNormal.z));
        if (dot(geomNormal, toLight) <= 0.0) {
            return vec3(0.0);
        }
        ivec3 camCell = voxelCameraCell(cameraPosition);
        vec3 camFrac = fract(cameraPosition);
        float normalBias = clamp(0.002 + 0.0004 * dist, 0.002, 0.015);
        vec3 startGrid = feetPos + geomNormal * normalBias + camFrac + vec3(VOXEL_HALF_GRID);
        vec3 endGrid = camFrac + vec3(VOXEL_HALF_GRID);
        float vShadow = traceVoxelSoftShadow(startGrid, endGrid, geomNormal, VOXEL_HALF_GRID, camCell, 0.12);
        vis = mix(1.0, vShadow, vFade);
    }
#endif
    return tint * (strength * atten * wrapNdotL * vis * 1.65);
#endif
}

vec3 evalBlockLight(float blockLight, vec3 pos, vec3 worldNormal) {
    // Warm block light with a smooth falloff in linear space.
    float b0 = clamp01(blockLight);
    float b = b0;
    vec3 baseWarm = mix(vec3(1.00, 0.72, 0.42), vec3(1.05, 0.80, 0.52), b0 * b0);
    vec3 vanillaNeutral = (b0 > 0.0)
        ? baseWarm * (b0 * b0 * (0.75 + 0.55 * b0) * 0.95)
        : vec3(0.0);
    vec3 warmYellow = baseWarm;
#ifdef USE_LIGHT_GRID
    if (dot(pos, pos) < float(COLOR_VIEW_DISTANCE * COLOR_VIEW_DISTANCE)) {
        vec4 tint = textureLod(pilgrimLightSampler, gridUV(pos), 0.0);
        float fade = gridFade(pos);
        if (tint.a > 0.05) {
            vec3 hue = tint.rgb / tint.a;
#ifdef DIMENSION_NETHER
            float isLavaHue = smoothstep(0.82, 0.94, hue.r)
                            * (1.0 - smoothstep(0.24, 0.36, hue.g))
                            * (1.0 - smoothstep(0.06, 0.14, hue.b));
#else
            float isLavaHue = smoothstep(0.82, 0.94, hue.r)
                            * (1.0 - smoothstep(0.38, 0.48, hue.g))
                            * (1.0 - smoothstep(0.12, 0.20, hue.b));
#endif
#ifdef DIMENSION_NETHER
            b = max(b, 0.54 * tint.a * tint.a * isLavaHue * fade);
#else
            if (b0 > 0.001) {
                b = max(b, 0.54 * tint.a * tint.a * isLavaHue * fade);
            }
#endif
            warmYellow = mix(vec3(1.00, 0.72, 0.42), vec3(1.05, 0.80, 0.52), b * b);
        }
        warmYellow += (tint.rgb - warmYellow * tint.a) * fade;
    }
#endif
    vec3 vanillaOrGrid = (b > 0.0)
        ? warmYellow * (b * b * (0.75 + 0.55 * b) * 0.95)
        : vec3(0.0);
#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_LIGHT) && !defined(VOXEL_HALF_RES)
    float vFade = voxelLightFade(pos);
    if (b0 > 0.001 && vFade > 0.001) {
        float vUnshadowed;
        vec3 directVoxel = evalVoxelDirectLight(pos, worldNormal, vUnshadowed);
        float vanillaPeak = max(vanillaNeutral.r, max(vanillaNeutral.g, vanillaNeutral.b));
        float unknownShare = clamp01((vanillaPeak - vUnshadowed) / max(vanillaPeak, 1e-4));
        vec3 voxelColor = directVoxel + mix(vanillaNeutral * 0.16, vanillaOrGrid, unknownShare);
        return mix(vanillaOrGrid, voxelColor, vFade);
    }
#endif
    return vanillaOrGrid;
}

#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_LIGHT) && defined(VOXEL_HALF_RES)
vec3 evalBlockLight(float blockLight, vec3 pos, vec3 worldNormal, vec4 precomputedVoxel) {
    float b0 = clamp01(blockLight);
    if (b0 <= 0.001) return vec3(0.0);
    vec3 vanillaOrGrid = evalBlockLight(blockLight, pos, worldNormal);
    float vFade = voxelLightFade(pos);
    if (vFade <= 0.001) return vanillaOrGrid;
    vec3 baseWarm = mix(vec3(1.00, 0.72, 0.42), vec3(1.05, 0.80, 0.52), b0 * b0);
    vec3 vanillaNeutral = baseWarm * (b0 * b0 * (0.75 + 0.55 * b0) * 0.95);
    float vanillaPeak = max(vanillaNeutral.r, max(vanillaNeutral.g, vanillaNeutral.b));
    float unknownShare = clamp01((vanillaPeak - precomputedVoxel.a) / max(vanillaPeak, 1e-4));
    vec3 voxelColor = precomputedVoxel.rgb + mix(vanillaNeutral * 0.16, vanillaOrGrid, unknownShare);
    return mix(vanillaOrGrid, voxelColor, vFade);
}
#endif

vec3 evalBlockLight(float blockLight, vec3 pos) {
    return evalBlockLight(blockLight, pos, vec3(0.0, 1.0, 0.0));
}

bool isFoliageMaterial(int matId) {
    return matId == MAT_FOLIAGE || matId == MAT_GROUND_FOLIAGE;
}

vec3 shadeNetherLava(vec3 albedoLinear) {
    vec3 emission = albedoLinear * vec3(0.68, 0.68, 0.55);
    // Keep the red base bright as the animated yellow streaks approach their peak.
    emission.gb /= 1.0 + 4.0 * emission.g;
    return emission;
}

float emissionValue(vec3 c) {
#ifdef SATURATED_EMISSION
    return mix(luminance(c), max(c.r, max(c.g, c.b)), 0.45);
#else
    return luminance(c);
#endif
}

vec3 shadeOverworldSurface(LightingInputs inData, AtmosphereState atmo, float surfaceGloss) {
    vec3 N = inData.worldNormal;
    vec3 L = atmo.shadowLightDir;
    vec3 V = -inData.viewDir; // Toward camera

    bool isFoliage  = isFoliageMaterial(inData.matId);
    bool isLava     = (inData.matId == MAT_LAVA);
    bool isEmissive = (inData.matId == MAT_EMISSIVE) || isLava;
    bool isSpecular = (inData.matId == MAT_SPECULAR);
    bool isHand     = (inData.matId == MAT_HAND);

    // Direct sun / moon irradiance
    float rawNdotL = dot(N, L);
    float NdotL;
    if (isHand) {
        // Soft wrapped diffuse for first-person hand (prevents harsh dark edges & bobbing flicker)
        NdotL = clamp01(rawNdotL * 0.45 + 0.55);
    } else if (isFoliage) {
        NdotL = clamp((rawNdotL + 0.38) / 1.38, 0.0, 1.0);
    } else {
        NdotL = clamp01(rawNdotL);
    }

    // Weak skylight lights the surface diffusely. Direct light requires
    // local exposure and a visible light source in the shadow map.
    float skyVis = diffuseSkylightVisibility(inData.skyLight);
    float skyLightMask = directSkylightVisibility(inData.skyLight);
    float shadow = isHand
        ? inData.shadowFactor
        : mix(1.0, inData.shadowFactor, atmo.shadowFade) * skyLightMask;
    vec3 direct = atmo.directLightColor * (NdotL * shadow);
    if (isHand) {
        direct *= 0.55;
    }

    // Backlit foliage subsurface scattering (warm translucent leaf glow)
    if (isFoliage) {
        float bDot = clamp01(dot(-V, -L));
        float backScatter = bDot * bDot * bDot;
        direct += atmo.directLightColor * (backScatter * shadow * 0.42);
    }

    // Hemisphere sky ambient + subtle directional bounce contrast so shadow walls read 3D
    float hemi = N.y * 0.5 + 0.5;
    vec3 skyBounce = mix(atmo.ambientGroundColor, atmo.ambientSkyColor, hemi);
    float sunBounce = 0.85 + 0.15 * clamp(dot(N, vec3(-L.x, 0.4, -L.z)), -1.0, 1.0);
    vec3 ambient = skyBounce * (skyVis * sunBounce);
    if (AMBIENT_LIGHT > 1.05) {
        ambient += vec3(0.008, 0.010, 0.014) * ((float(AMBIENT_LIGHT) - 1.0) * (0.70 + 0.30 * hemi));
    }

    if (inData.nightVision > 0.01) {
        vec3 visionFloor = vec3(0.234, 0.260, 0.338) * inData.nightVision;
        ambient = max(ambient, visionFloor * (0.65 + 0.35 * hemi));
        ambient += vec3(0.22, 0.24, 0.26) * inData.nightVision;
    }

    // Block light + dynamic handlight
#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_LIGHT) && defined(VOXEL_HALF_RES)
    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos, N, inData.voxelLight);
#else
    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos, N);
#endif
    vec3 held = evalDynamicHandlight(inData.feetPos, N, inData.handLightLevel);
    vec3 torch = isHand ? placed * 0.65 + held * 0.40 : placed + held;
    vec3 totalLight = direct + ambient + torch;
    if (isHand) {
        // Soft shoulder compression prevents blowout when standing directly beside lava or torches
        totalLight = totalLight / (1.0 + totalLight * 0.25) * 1.25;
    }

    vec3 color = inData.albedoLinear * totalLight;
#ifdef DEFERRED_LIGHTING
    if (inData.matId == MAT_GLINT) {
        color += reflectedGlint(inData, direct, L, placed, held);
#ifdef GLOWING_ORES
        if (inData.gloss.y >= 2.0 && inData.gloss.z >= 32.0) {
            color += oreSelfEmission(inData.albedoLinear);
        }
#endif
        if (inData.gloss.y == 1.0 && inData.gloss.z >= 32.0) {
            bool isBlueIce = (int(inData.gloss.z) & 16) != 0;
            vec3 sssTint = isBlueIce ? vec3(0.20, 0.56, 1.00) : vec3(0.46, 0.78, 1.00);
            float wrapNdotL = clamp01((dot(N, L) + 0.50) / 1.50);
            float backScatter = pow(clamp01(dot(-V, -L)), 3.0);
            float sssStrength = isBlueIce ? 0.22 : 0.34;
            vec3 sss = atmo.directLightColor * ((backScatter * 0.65 + wrapNdotL * 0.35) * shadow * sssStrength)
                     + atmo.ambientSkyColor * (skyVis * (isBlueIce ? 0.08 : 0.12))
                     + placed * (isBlueIce ? 0.14 : 0.22);
            color += sss * sssTint;

            float fresnel = fresnelSchlick(clamp01(dot(N, V)), 0.04);
            vec3 reflDir = reflect(inData.viewDir, N);
            reflDir.y = max(reflDir.y, 0.02);
            vec3 skyRefl = evalSkyGradient(reflDir, atmo) * (diffuseSkylightVisibility(inData.skyLight) * mix(0.22, 1.0, shadow));
            color += skyRefl * (fresnel * inData.gloss.x * (isBlueIce ? 1.05 : 0.75));
        }
    }
#endif

    // Specular highlight for metallic/gem/ice surfaces or outdoor rain-wet tops
    float openSky = smoothstep(0.945, 0.995, inData.skyLight);
    float wetness = atmo.rainStrength * openSky * clamp01(N.y);
    if (isSpecular || wetness > 0.05) {
        vec3 H = safeNormalize(L + V, vec3(0.0));
        float specPow = isSpecular ? 48.0 : 28.0;
        float specStrength = isSpecular ? 0.55 * surfaceGloss : (0.35 * wetness);
        float NdotH = clamp01(dot(N, H));
        float fresnel = fresnelSchlick(clamp01(dot(N, V)), isSpecular ? 0.08 : 0.02);
        vec3 spec = atmo.directLightColor * (pow(NdotH, specPow) * shadow * specStrength);
        vec3 reflTint = isSpecular ? mix(vec3(1.0), inData.albedoLinear, 0.45) : vec3(1.0);
        float reflWeight = isSpecular
            ? (0.35 * surfaceGloss * mix(0.22, 1.0, shadow))
            : (0.25 * wetness * openSky * mix(0.15, 1.0, shadow));
        vec3 skyRefl = mix(atmo.horizonColor, atmo.zenithColor, 0.5) * (fresnel * skyVis * reflWeight) * reflTint;
        color += spec * mix(vec3(1.0), inData.albedoLinear, isSpecular ? 0.5 : 0.0) + skyRefl;
    }

    // Self-emission for glowstone, torches, lava, froglights, and sea lanterns
    if (isEmissive) {
        float luma = isLava ? luminance(inData.albedoLinear) : emissionValue(inData.albedoLinear);
        float emitMask = smoothstep(0.06, 0.32, luma);
        color += inData.albedoLinear * (emitMask * 2.40);
    }

    // Lava's pale streaks carry more green than its orange base.
    // Roll off those bright peaks before tonemapping, preserving their hue.
    const float lavaPeakStart = 0.42;
    if (isLava && color.g > lavaPeakStart) {
        float peak = color.g - lavaPeakStart;
        float compressed = lavaPeakStart + peak / (1.0 + 0.85 * peak);
        color *= compressed / color.g;
    }

    return color;
}

vec3 shadeOverworldSurface(LightingInputs inData, AtmosphereState atmo) {
    return shadeOverworldSurface(inData, atmo, GLOSS_GLASS);
}

vec3 getNetherFogAndSkyColor(vec3 fogCol) {
    return srgbToLinear(fogCol);
}

vec3 shadeNetherOrEndSurface(LightingInputs inData, bool isEnd, vec3 fogCol) {
    if (inData.matId == MAT_LAVA) {
        vec3 albedo = inData.albedoLinear;
        return isEnd ? albedo * (0.72 / (1.0 + 3.05 * luminance(albedo))) : shadeNetherLava(albedo);
    }

    vec3 N = inData.worldNormal;
    float hemi = N.y * 0.5 + 0.5;
    bool isHand = (inData.matId == MAT_HAND);

    vec3 amb;
    if (isEnd) {
        amb = mix(vec3(0.12, 0.09, 0.22), vec3(0.34, 0.28, 0.48), hemi);
    } else {
        vec3 safeFog = max(fogCol, vec3(0.0));
        float maxComp = max(safeFog.r, max(safeFog.g, safeFog.b));
        vec3 biomeNorm = (maxComp > 0.01) ? (safeFog / maxComp) : vec3(1.0, 0.28, 0.08);

        // Grim, moody cavern ambient: dark rock silhouettes, subtle lava bounce on ceilings
        vec3 baseAmbient = biomeNorm * 0.004 + vec3(0.003, 0.0015, 0.0015);
        vec3 topLight = biomeNorm * (0.002 + 0.003 * hemi);
        vec3 lavaBounce = vec3(0.06, 0.018, 0.004) * (max(-N.y, 0.0) * 0.35);

        amb = baseAmbient + topLight + lavaBounce;
    }
    amb += vec3(0.35) * inData.nightVision;

    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos);
    vec3 held = evalDynamicHandlight(inData.feetPos, N, inData.handLightLevel);
    if (!isHand) {
        placed *= isEnd ? 1.15 : 0.62;
        held *= isEnd ? 1.00 : 0.65;
    }
    vec3 torch = isHand ? placed * 0.40 + held * 0.30 : placed + held;
    vec3 totalLight = amb + torch;
    if (isHand) {
        totalLight = totalLight / (1.0 + totalLight * 0.25) * 1.25;
    }
    vec3 color = inData.albedoLinear * totalLight;
#ifdef DEFERRED_LIGHTING
    if (inData.matId == MAT_GLINT) {
        color += reflectedGlint(inData, vec3(0.0), N, placed, held);
#ifdef GLOWING_ORES
        if (inData.gloss.y >= 2.0 && inData.gloss.z >= 32.0) {
            color += oreSelfEmission(inData.albedoLinear);
        }
#endif
    }
#endif

    if (inData.matId == MAT_EMISSIVE) {
        float emitMask = smoothstep(0.05, 0.28, emissionValue(inData.albedoLinear));
        float boost = isEnd ? 2.40 : 3.36;
        color += inData.albedoLinear * (emitMask * boost);
    }
    return color;
}

#endif // LIB_LIGHTING_GLSL
