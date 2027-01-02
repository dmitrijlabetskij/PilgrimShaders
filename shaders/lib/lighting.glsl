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
    float viewDist;
#ifdef COLORED_HANDLIGHT
    vec3 handTint;
#endif
#ifdef USE_VOXEL_BUFFER
    vec4 voxelLight;
    float voxelFade;
#endif
#endif
};

#ifdef DEFERRED_LIGHTING
#include "/lib/glints.glsl"
#if defined(GLOWING_ORES) || defined(ACTIVE_REDSTONE)
vec3 oreSelfEmission(vec3 albedo) {
    float peak = max(albedo.r, max(albedo.g, albedo.b));
    if (peak < 1e-4) return vec3(0.0);
    // Exclude dark violet dragon egg spots sharing MAT_GLINT ore-facet encoding.
    if (albedo.r < 0.08 && albedo.g < 0.008 && albedo.b < 0.14) return vec3(0.0);
    float p = clamp01(peak);
    vec3 chroma = albedo / peak;
    float sat = 1.0 - min(chroma.r, min(chroma.g, chroma.b));
    vec3 richChroma = mix(chroma, pow(chroma, vec3(1.45)), smoothstep(0.08, 0.55, sat));
    float darkFade = smoothstep(0.18, 0.55, p);
    vec3 emitColor = mix(vec3(luminance(richChroma)), richChroma, mix(0.35, 1.0, darkFade));
    float core = pow(p, 2.80) * mix(0.03, 1.0, darkFade);
    float oreBoost = mix(1.70, 3.90, smoothstep(0.35, 0.85, sat));
    return emitColor * (core * oreBoost);
}
#endif
#endif

#ifdef USE_VOXEL_LIGHT
// Raw occupancy only. The caller checks bounds and handles the target cell.
bool voxelSolid(ivec3 cell, ivec3 gridToWorld) {
    ivec3 texel = voxelToroidalTexel(gridToWorld + cell);
    uint bits = texelFetch(pilgrimVoxelBlocksSampler, texel, 0).r;
    return (bits & 1u) != 0u && ((bits >> 1u) & 4095u) == 0u;
}

bool isVoxelOccluder(ivec3 cell, ivec3 targetCell, ivec3 gridToWorld) {
    return cell != targetCell && voxelCellInBounds(cell) && voxelSolid(cell, gridToWorld);
}

bool voxelStartBlocked(vec3 startGrid, ivec3 gridToWorld) {
    ivec3 cell = ivec3(floor(startGrid));
    return voxelCellInBounds(cell) && voxelSolid(cell, gridToWorld);
}

// Deterministic, noise-free analytic soft shadow over the toroidal voxel grid.
// Single 3D DDA ray: crisp at contact, smoothly widening penumbra with distance.
float traceVoxelSoftShadow(vec3 startGrid, bool startBlocked, vec3 targetGrid, vec3 worldNormal, ivec3 targetCell, ivec3 gridToWorld, float emitterRadius, float softWeight) {
    vec3 ray = targetGrid - startGrid;
    float rayLen = length(ray);
    if (rayLen < 0.05) return 1.0;
    float invRayLen = 1.0 / rayLen;
    vec3 dir = ray * invRayLen;
    float radPerDist = emitterRadius * 1.4 * invRayLen;

    ivec3 cell = ivec3(floor(startGrid));
    if (cell == targetCell) return 1.0;
    if (startBlocked) {
        vec3 fStart = fract(startGrid);
        vec3 nudge = vec3(0.0);
        if (fStart.x < 0.015) nudge.x = -0.006;
        else if (fStart.x > 0.985) nudge.x = 0.006;
        if (fStart.y < 0.015) nudge.y = -0.006;
        else if (fStart.y > 0.985) nudge.y = 0.006;
        if (fStart.z < 0.015) nudge.z = -0.006;
        else if (fStart.z > 0.985) nudge.z = 0.006;
        startGrid += nudge;
        ivec3 nudgedCell = ivec3(floor(startGrid));
        if (nudgedCell == cell) return 0.0;
        if (nudgedCell == targetCell) return 1.0;
        if (isVoxelOccluder(nudgedCell, targetCell, gridToWorld)) return 0.0;
        cell = nudgedCell;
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
        int stepAxis;
        if (tMax.x < tMax.y) {
            if (tMax.x < tMax.z) {
                t = tMax.x;
                tMax.x += invDir.x;
                cell.x += stepDir.x;
                stepAxis = 0;
            } else {
                t = tMax.z;
                tMax.z += invDir.z;
                cell.z += stepDir.z;
                stepAxis = 2;
            }
        } else {
            if (tMax.y < tMax.z) {
                t = tMax.y;
                tMax.y += invDir.y;
                cell.y += stepDir.y;
                stepAxis = 1;
            } else {
                t = tMax.z;
                tMax.z += invDir.z;
                cell.z += stepDir.z;
                stepAxis = 2;
            }
        }
        if (cell == targetCell || t >= rayLen - 0.05) break;
        if (!voxelCellInBounds(cell)) break;

        if (voxelSolid(cell, gridToWorld)) return 0.0;
        // Keep the full obstruction ray at every LOD. Only the side probes fade out.
        if (i >= 12 || softWeight <= 0.0) continue;

        float tExit = min(min(tMax.x, tMax.y), min(tMax.z, rayLen));
        float tMid = 0.5 * (t + tExit);
        float rMid = clamp(radPerDist * tMid, 0.0, 0.38) * smoothstep(0.25, 0.75, tMid);
        if (rMid > 0.01) {
            vec3 pMid = startGrid + dir * tMid;
            vec3 fMid = clamp(pMid - vec3(cell), 0.0, 1.0);
            float hSurf = dot(pMid - startGrid, worldNormal);
            // rMid <= 0.38, so at most one neighbour per axis can touch the penumbra.
            // Skip stepAxis: the entry-side neighbour is always the already-empty previous cell.
            vec3 side = step(vec3(0.5), fMid) * 2.0 - 1.0;
            vec3 gap = min(fMid, 1.0 - fMid);
            vec3 facing = side * worldNormal;
            bool nearSurface = hSurf < rMid + 0.06;
            if (stepAxis != 0 && gap.x < rMid && !(nearSurface && facing.x < -0.5)) {
                float pen = smoothstep(0.0, rMid, gap.x);
                if (pen < vis && isVoxelOccluder(cell + ivec3(side.x, 0, 0), targetCell, gridToWorld))
                    vis = pen;
            }
            if (stepAxis != 1 && gap.y < rMid && !(nearSurface && facing.y < -0.5)) {
                float pen = smoothstep(0.0, rMid, gap.y);
                if (pen < vis && isVoxelOccluder(cell + ivec3(0, side.y, 0), targetCell, gridToWorld))
                    vis = pen;
            }
            if (stepAxis != 2 && gap.z < rMid && !(nearSurface && facing.z < -0.5)) {
                float pen = smoothstep(0.0, rMid, gap.z);
                if (pen < vis && isVoxelOccluder(cell + ivec3(0, 0, side.z), targetCell, gridToWorld))
                    vis = pen;
            }
            if (vis <= 0.01) {
                if (softWeight >= 1.0) return 0.0;
                vis = 0.0; // A solid blocker further along the ray can still occlude it.
            }
        }
    }
    return mix(1.0, vis, softWeight);
}

vec3 evalVoxelDirectLight(vec3 pos, vec3 worldNormal, float receiverDist, out float outUnshadowed) {
    outUnshadowed = 0.0;
    ivec3 camCell = voxelCameraCell(cameraPosition);
    ivec3 gridToWorld = camCell - VOXEL_HALF_GRID;
    vec3 camFrac = fract(cameraPosition);
    vec3 an = abs(worldNormal);
    vec3 geomNormal = (an.x >= an.y && an.x >= an.z) ? vec3(sign(worldNormal.x), 0.0, 0.0)
                    : (an.y >= an.z)                 ? vec3(0.0, sign(worldNormal.y), 0.0)
                                                     : vec3(0.0, 0.0, sign(worldNormal.z));
#ifdef VOXEL_SHADOW_LOD
    float softWeight = 1.0 - smoothstep(12.0, 16.0, receiverDist);
#else
    const float softWeight = 1.0;
#endif
    float normalBias = clamp(0.002 + 0.0004 * receiverDist, 0.002, 0.015);
    vec3 startFeet = pos + geomNormal * normalBias;
    vec3 startGrid = startFeet + camFrac + vec3(VOXEL_HALF_GRID);

    ivec3 cluster = clamp((ivec3(floor(startGrid)) + (camCell & 3)) >> 2, ivec3(0), VOXEL_CLUSTER_SIZE - 1);
    uvec2 clusterBits = texelFetch(pilgrimVoxelClustersSampler, cluster, 0).rg;
    if (clusterBits.x == 0xFFFFFFFFu) return vec3(0.0);

    vec3 accum = vec3(0.0);
    bool startBlocked = false;
    int traced = 0;
    for (int k = 0; k < 8; ++k) {
        uint word = (k < 4) ? clusterBits.x : clusterBits.y;
        int idx = int((word >> uint((k & 3) * 8)) & 0xFFu);
        if (idx >= MAX_VOXEL_LIGHTS) break;
        vec4 pStr = texelFetch(pilgrimVoxelLightListSampler, ivec2(idx, 0), 0);
        float strength = pStr.w;
        float maxRange = max(15.0 * strength + 1.5, 5.0);
        float maxRangeSq = maxRange * maxRange;
        vec3 lightFeet = pStr.xyz + 0.5 - camFrac;
        vec3 toLight = lightFeet - startFeet;
        float distSq = dot(toLight, toLight);
        if (distSq >= maxRangeSq) continue;
        float lightEdge = voxelLightFade(lightFeet);
        if (lightEdge <= 0.001) continue;
        float r2 = distSq / maxRangeSq;
        float edgeFade = sq(1.0 - r2 * r2);
        float atten = edgeFade / (1.0 + 0.20 * distSq);
        outUnshadowed += max(strength, 0.35) * atten * lightEdge * 2.2;
        // Keep all unshadowed contributions for the ambient fallback.
        if (traced >= 5 || dot(geomNormal, lightFeet - pos) <= 0.0) continue;
        float dotNL = dot(worldNormal, toLight);
        if (dotNL <= 0.0) continue;
        float rawNdotL = dotNL * inversesqrt(max(distSq, 1e-4));
        float wrapNdotL = clamp01(rawNdotL * 0.78 + 0.22 * smoothstep(0.0, 0.18, rawNdotL));
        float contrib = strength * atten * wrapNdotL * lightEdge;
        float minContrib = min(0.012, strength * 0.045);
        if (contrib <= minContrib) continue;
        contrib *= smoothstep(minContrib, minContrib * 3.0, contrib);
        // Only fetch the common starting voxel if a light actually needs a ray.
        if (traced == 0) startBlocked = voxelStartBlocked(startGrid, gridToWorld);
        ++traced;
        vec4 colRad = texelFetch(pilgrimVoxelLightListSampler, ivec2(idx, 1), 0);
        vec3 endGrid = pStr.xyz + 0.5 + vec3(VOXEL_HALF_GRID);
        ivec3 targetCell = ivec3(floor(endGrid));
        float vis = traceVoxelSoftShadow(startGrid, startBlocked, endGrid, geomNormal, targetCell, gridToWorld, colRad.w, softWeight);
        accum += colRad.rgb * (contrib * vis * 1.65);
    }
    return accum;
}

vec3 evalVoxelDirectLight(vec3 pos, vec3 worldNormal, out float outUnshadowed) {
    return evalVoxelDirectLight(pos, worldNormal, length(pos), outUnshadowed);
}
#endif

vec3 evalDynamicHandlight(vec3 feetPos, vec3 worldNormal, float handLightLevel, vec3 tint, bool isFoliage) {
#ifndef DYNAMIC_HANDLIGHT
    return vec3(0.0);
#else
    if (handLightLevel <= 0.01) {
        return vec3(0.0);
    }
    vec3 toLight = -feetPos;
    float strength = handLightLevel;
    float maxRange = max(15.0 * strength + 1.5, 5.0);
    float maxRangeSq = maxRange * maxRange;
    float distSq = dot(toLight, toLight);
    if (distSq >= maxRangeSq) {
        return vec3(0.0);
    }
    float dist = sqrt(max(distSq, 1e-4));
    float rawNdotL = dot(worldNormal, toLight) / dist;
    float wrapNdotL;
    if (isFoliage) {
        wrapNdotL = clamp((rawNdotL + 0.55) / 1.55, 0.25, 1.0);
    } else {
        float posNdotL = max(rawNdotL, 0.0);
        wrapNdotL = clamp01(posNdotL * 0.78 + 0.22 * smoothstep(-0.35, 0.18, rawNdotL));
    }
    if (wrapNdotL <= 0.0) {
        return vec3(0.0);
    }
    float r2 = distSq / maxRangeSq;
    float edgeFade = sq(1.0 - r2 * r2);
    float atten = edgeFade / (1.0 + 0.20 * distSq);
    float vis = 1.0;
#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_LIGHT)
    float vFade = voxelLightFade(feetPos);
    if (vFade > 0.001) {
        vec3 an = abs(worldNormal);
        vec3 geomNormal = (an.x >= an.y && an.x >= an.z) ? vec3(sign(worldNormal.x), 0.0, 0.0)
                        : (an.y >= an.z)                 ? vec3(0.0, sign(worldNormal.y), 0.0)
                                                         : vec3(0.0, 0.0, sign(worldNormal.z));
        if (!isFoliage && dot(geomNormal, toLight) <= 0.0) {
            return vec3(0.0);
        }
        ivec3 camCell = voxelCameraCell(cameraPosition);
        ivec3 gridToWorld = camCell - VOXEL_HALF_GRID;
        vec3 camFrac = fract(cameraPosition);
        float normalBias = clamp(0.002 + 0.0004 * dist, 0.002, 0.015);
        vec3 startGrid = feetPos + (isFoliage ? vec3(0.0) : geomNormal * normalBias) + camFrac + vec3(VOXEL_HALF_GRID);
        vec3 endGrid = camFrac + vec3(VOXEL_HALF_GRID);
        bool startBlocked = voxelStartBlocked(startGrid, gridToWorld);
        float vShadow = traceVoxelSoftShadow(startGrid, startBlocked, endGrid, geomNormal, VOXEL_HALF_GRID, gridToWorld, 0.12, 1.0);
        vis = mix(1.0, mix(0.03, 1.0, vShadow), vFade);
    }
#endif
    return tint * (strength * atten * wrapNdotL * vis * 1.65);
#endif
}

vec3 evalDynamicHandlight(vec3 feetPos, vec3 worldNormal, float handLightLevel, vec3 tint) {
    return evalDynamicHandlight(feetPos, worldNormal, handLightLevel, tint, false);
}

vec3 evalDynamicHandlight(vec3 feetPos, vec3 worldNormal, float handLightLevel) {
#ifdef COLORED_HANDLIGHT
    vec3 tint = handTint();
#else
    vec3 tint = vec3(1.00, 0.53, 0.21);
#endif
    return evalDynamicHandlight(feetPos, worldNormal, handLightLevel, tint, false);
}

#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_LIGHT)
vec3 sampleVoxelGI(vec3 pos, vec3 worldNormal) {
    vec3 an = abs(worldNormal);
    int axis = (an.x >= an.y && an.x >= an.z) ? 0 : ((an.y >= an.z) ? 1 : 2);
    vec3 geomNormal = vec3(0.0);
    geomNormal[axis] = (worldNormal[axis] >= 0.0) ? 1.0 : -1.0;

    vec3 camFrac = fract(cameraPosition);
    ivec3 camCell = voxelCameraCell(cameraPosition);
    vec3 sampleRel = pos + geomNormal * 0.5 + camFrac;

    float fadeXZ = 1.0 - smoothstep(26.0, 31.0, max(abs(sampleRel.x), abs(sampleRel.z)));
    float fadeY = 1.0 - smoothstep(12.0, 15.0, abs(sampleRel.y));
    float giFade = fadeXZ * fadeY;
    if (giFade <= 0.001) return vec3(0.0);

    int t1 = (axis == 0) ? 1 : 0;
    int t2 = (axis == 2) ? 1 : 2;
    vec3 p = sampleRel - 0.5;
    ivec3 base = ivec3(floor(p));
    vec3 f = fract(p);
    int airAxis = int(floor(sampleRel[axis]));

    vec3 accum = vec3(0.0);
    float wSum = 0.0;
    for (int j = 0; j < 2; ++j) {
        float w2 = (j == 0) ? (1.0 - f[t2]) : f[t2];
        for (int i = 0; i < 2; ++i) {
            float w1 = (i == 0) ? (1.0 - f[t1]) : f[t1];
            ivec3 relC = base;
            relC[axis] = airAxis;
            relC[t1] = base[t1] + i;
            relC[t2] = base[t2] + j;
            ivec3 texel = (camCell + relC) & ivec3(63, 31, 63);
            vec4 s = texelFetch(pilgrimVoxelGI0Sampler, texel, 0);
            if (s.a > 0.5) {
                float w = w1 * w2;
                accum += s.rgb * w;
                wSum += w;
            }
        }
    }
    return (wSum > 1e-4) ? (accum / wSum) * giFade : vec3(0.0);
}

vec3 evalVoxelGIBounce(vec3 voxelGI) {
    float peak = max(voxelGI.r, max(voxelGI.g, voxelGI.b));
    return (peak > 1e-5) ? voxelGI * (pow(peak, -0.25) * 0.13) : vec3(0.0);
}

vec3 blendVoxelBlockLight(vec3 directVoxel, float vUnshadowed, vec3 vanillaNeutral, vec3 vanillaOrGrid, float vFade, vec3 voxelGI) {
    float vanillaPeak = max(vanillaNeutral.r, max(vanillaNeutral.g, vanillaNeutral.b));
    float voxelPeak = max(directVoxel.r, max(directVoxel.g, directVoxel.b));
    // Softly compress summed multi-light voxel energy toward vanilla's max-based ceiling
    // so crossing VOXEL_LIGHT_DISTANCE keeps brightness consistent without softening shadows.
    float targetPeak = vanillaPeak * 0.84;
    if (voxelPeak > targetPeak && voxelPeak > 1e-4) {
        float excess = voxelPeak - targetPeak;
        float compressed = targetPeak + excess / (1.0 + 3.0 * excess);
        directVoxel *= compressed / voxelPeak;
    }
    float unknownShare = clamp01((vanillaPeak - vUnshadowed) / max(vanillaPeak, 1e-4));
    vec3 giBounce = max(vanillaNeutral * 0.02, evalVoxelGIBounce(voxelGI));
    vec3 voxelColor = directVoxel + mix(giBounce, vanillaOrGrid, unknownShare);
    return mix(vanillaOrGrid, voxelColor, vFade);
}
#endif

vec3 evalGridBlockLight(float b0, vec3 baseWarm, vec3 pos, vec3 worldNormal, float viewDist, float vFade) {
    float b = b0;
    vec3 warmYellow = baseWarm;
#ifdef USE_LIGHT_GRID
    if (viewDist < float(COLOR_VIEW_DISTANCE)) {
        vec3 uv = gridUV(pos);
        vec4 tint = textureLod(pilgrimLightSampler, uv, 0.0);
        float fade = gridFade(viewDist);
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
#if defined(DIRECTIONAL_BLOCK_LIGHT) && defined(DEFERRED_LIGHTING)
        // The scalar lightmap still sets the energy ceiling. Modulate only the
        // fallback so a probe behind a wall cannot add light or replace a DDA hit.
        float gridShare = fade;
#ifdef USE_VOXEL_LIGHT
        gridShare *= 1.0 - vFade;
#endif
        if (gridShare > 0.0 && tint.a > 0.05) {
            vec4 source = textureLod(pilgrimDirectionSampler, uv, 0.0);
            // Subtract in premultiplied space. Opposing lights can cancel, so
            // fade back to ambient when the centroid coincides with the receiver.
            vec3 delta = (source.rgb - uv * source.a) * (LIGHT_CELL_SIZE * float(LIGHT_GRID_SIZE.x));
            float d2 = dot(delta, delta);
            float facing = clamp01(dot(worldNormal, delta) * inversesqrt(max(d2, 1e-6)));
            float confidence = smoothstep(0.05, 0.55, source.a) * smoothstep(0.0, 0.25, d2);
            warmYellow *= 1.0 - 0.32 * gridShare * confidence * (1.0 - facing);
        }
#endif
    }
#endif
    return (b > 0.0)
        ? warmYellow * (b * b * (0.75 + 0.55 * b) * 0.95)
        : vec3(0.0);
}

vec3 evalBlockLight(float blockLight, vec3 pos, vec3 worldNormal, float viewDist) {
    // Warm block light with a smooth falloff in linear space.
    float b0 = clamp01(blockLight);
#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_LIGHT)
    float vFade = voxelLightFade(pos);
    if (b0 <= 0.001) {
        return (vFade > 0.001) ? evalVoxelGIBounce(sampleVoxelGI(pos, worldNormal)) * vFade : vec3(0.0);
    }
    vec3 baseWarm = mix(vec3(1.00, 0.72, 0.42), vec3(1.05, 0.80, 0.52), b0 * b0);
#if !defined(USE_VOXEL_BUFFER)
    if (vFade > 0.001) {
        vec3 vanillaNeutral = baseWarm * (b0 * b0 * (0.75 + 0.55 * b0) * 0.95);
        float vanillaPeak = max(vanillaNeutral.r, max(vanillaNeutral.g, vanillaNeutral.b));
        float vUnshadowed;
        vec3 directVoxel = evalVoxelDirectLight(pos, worldNormal, viewDist, vUnshadowed);
        vec3 vanillaOrGrid = (vFade >= 1.0 && vUnshadowed >= vanillaPeak)
            ? vec3(0.0)
            : evalGridBlockLight(b0, baseWarm, pos, worldNormal, viewDist, vFade);
        vec3 voxelGI = sampleVoxelGI(pos, worldNormal);
        return blendVoxelBlockLight(directVoxel, vUnshadowed, vanillaNeutral, vanillaOrGrid, vFade, voxelGI);
    }
#endif
    return evalGridBlockLight(b0, baseWarm, pos, worldNormal, viewDist, vFade);
#else
#ifndef DIMENSION_NETHER
    // Only the Nether allows a lava tint to raise zero block light.
    if (b0 == 0.0) return vec3(0.0);
#endif
    vec3 baseWarm = mix(vec3(1.00, 0.72, 0.42), vec3(1.05, 0.80, 0.52), b0 * b0);
    return evalGridBlockLight(b0, baseWarm, pos, worldNormal, viewDist, 0.0);
#endif
}

vec3 evalBlockLight(float blockLight, vec3 pos, vec3 worldNormal) {
    return evalBlockLight(blockLight, pos, worldNormal, length(pos));
}

#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_BUFFER)
vec3 evalBlockLight(float blockLight, vec3 pos, vec3 worldNormal, float viewDist, vec4 precomputedVoxel, float vFade) {
    float b0 = clamp01(blockLight);
    if (b0 <= 0.001) {
        return (vFade > 0.001) ? evalVoxelGIBounce(sampleVoxelGI(pos, worldNormal)) * vFade : vec3(0.0);
    }
    vec3 baseWarm = mix(vec3(1.00, 0.72, 0.42), vec3(1.05, 0.80, 0.52), b0 * b0);
    if (vFade <= 0.001) return evalGridBlockLight(b0, baseWarm, pos, worldNormal, viewDist, 0.0);
    vec3 vanillaNeutral = baseWarm * (b0 * b0 * (0.75 + 0.55 * b0) * 0.95);
    float vanillaPeak = max(vanillaNeutral.r, max(vanillaNeutral.g, vanillaNeutral.b));
    vec3 vanillaOrGrid = (vFade >= 1.0 && precomputedVoxel.a >= vanillaPeak)
        ? vec3(0.0)
        : evalGridBlockLight(b0, baseWarm, pos, worldNormal, viewDist, vFade);
    vec3 voxelGI = sampleVoxelGI(pos, worldNormal);
    return blendVoxelBlockLight(precomputedVoxel.rgb, precomputedVoxel.a, vanillaNeutral, vanillaOrGrid, vFade, voxelGI);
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

vec3 shadeOverworldSurface(LightingInputs inData, AtmosphereState atmo, float surfaceGloss, bool underwater, float worldY) {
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
    float uwVis = underwaterDepthVisibility(inData.skyLight, worldY);
    float skyVis = underwater ? uwVis : diffuseSkylightVisibility(inData.skyLight);
    float skyLightMask = underwater ? uwVis : directSkylightVisibility(inData.skyLight);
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
#if defined(DEFERRED_LIGHTING) && defined(USE_VOXEL_BUFFER)
    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos, N, inData.viewDist, inData.voxelLight, inData.voxelFade);
#elif defined(DEFERRED_LIGHTING)
    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos, N, inData.viewDist);
#else
    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos, N);
#endif
#if defined(DEFERRED_LIGHTING) && defined(COLORED_HANDLIGHT)
    vec3 held = evalDynamicHandlight(inData.feetPos, N, inData.handLightLevel, inData.handTint, isFoliage);
#elif defined(DEFERRED_LIGHTING)
    vec3 held = evalDynamicHandlight(inData.feetPos, N, inData.handLightLevel, vec3(1.00, 0.53, 0.21), isFoliage);
#else
    vec3 held = evalDynamicHandlight(inData.feetPos, N, inData.handLightLevel);
#endif
    vec3 torch = isHand ? placed * 0.65 + held * 0.40 : placed + held;
    vec3 totalLight = direct + ambient + torch;
    if (isHand) {
        // Soft shoulder compression prevents blowout when standing directly beside lava or torches
        totalLight = totalLight / (1.0 + totalLight * 0.25) * 1.25;
    }

    vec3 color = inData.albedoLinear * totalLight;
#ifdef DEFERRED_LIGHTING
    if (inData.matId == MAT_GLINT) {
        if (inData.gloss.x > 0.0) {
            color += reflectedGlint(inData, direct, L, placed, held);
        }
#ifdef GLOWING_ORES
        if (inData.gloss.y >= 2.0 && inData.gloss.z >= 32.0) {
            color += oreSelfEmission(inData.albedoLinear);
        }
#elif defined(ACTIVE_REDSTONE)
        if (inData.gloss.y == 3.0 && inData.gloss.z >= 32.0
            && inData.albedoLinear.r > max(inData.albedoLinear.g, inData.albedoLinear.b) * 1.5) {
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
    float openSky = (atmo.rainStrength > 0.05) ? smoothstep(0.945, 0.995, inData.skyLight) : 0.0;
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
        if (isSpecular) {
            float viewAlign = clamp01(dot(N, V));
            vec3 localSpec = held * (pow(viewAlign, 28.0) * 0.45) + placed * (pow(viewAlign, 16.0) * 0.22);
            color += localSpec * mix(vec3(1.0), inData.albedoLinear, 0.55) * surfaceGloss;
        }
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

vec3 shadeOverworldSurface(LightingInputs inData, AtmosphereState atmo, float surfaceGloss) {
    return shadeOverworldSurface(inData, atmo, surfaceGloss, false, 62.0);
}

vec3 shadeOverworldSurface(LightingInputs inData, AtmosphereState atmo) {
    return shadeOverworldSurface(inData, atmo, GLOSS_GLASS, false, 62.0);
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

#ifdef DEFERRED_LIGHTING
    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos, N, inData.viewDist);
#ifdef COLORED_HANDLIGHT
    vec3 held = evalDynamicHandlight(inData.feetPos, N, inData.handLightLevel, inData.handTint, isFoliageMaterial(inData.matId));
#else
    vec3 held = evalDynamicHandlight(inData.feetPos, N, inData.handLightLevel, vec3(1.00, 0.53, 0.21), isFoliageMaterial(inData.matId));
#endif
#else
    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos, N);
    vec3 held = evalDynamicHandlight(inData.feetPos, N, inData.handLightLevel);
#endif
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
        if (inData.gloss.x > 0.0) {
            color += reflectedGlint(inData, vec3(0.0), N, placed, held);
        }
#ifdef GLOWING_ORES
        if (inData.gloss.y >= 2.0 && inData.gloss.z >= 32.0) {
            color += oreSelfEmission(inData.albedoLinear);
        }
#elif defined(ACTIVE_REDSTONE)
        if (inData.gloss.y == 3.0 && inData.gloss.z >= 32.0
            && inData.albedoLinear.r > max(inData.albedoLinear.g, inData.albedoLinear.b) * 1.5) {
            color += oreSelfEmission(inData.albedoLinear);
        }
#endif
    }
#endif

    if (inData.matId == MAT_SPECULAR) {
        float viewAlign = clamp01(dot(N, -inData.viewDir));
        vec3 localSpec = held * (pow(viewAlign, 28.0) * 0.45) + placed * (pow(viewAlign, 16.0) * 0.22);
        color += localSpec * mix(vec3(1.0), inData.albedoLinear, 0.55) * GLOSS_GLASS;
    }
    if (inData.matId == MAT_EMISSIVE) {
        float emitMask = smoothstep(0.05, 0.28, emissionValue(inData.albedoLinear));
        float boost = isEnd ? 2.40 : 3.36;
        color += inData.albedoLinear * (emitMask * boost);
    }
    return color;
}

#endif // LIB_LIGHTING_GLSL
