#ifndef LIB_MODULES_LABPBR_GLSL
#define LIB_MODULES_LABPBR_GLSL

#include "/lib/modules/labpbr_options.glsl"

// =============================================================================
// labPBR 1.3 Normal Map (_n) & Parallax Occlusion Mapping (POM)
//   .rg : OpenGL tangent-space normal XY (+Y up)
//   .b  : Material ambient occlusion (0 = occluded, 1 = unoccluded)
//   .a  : Heightmap (0 = sentinel / missing, 1 = top surface)
// Phase 2 hook: sampleLabPBRSpecular() for optional _s (smoothness/F0/SSS/emissive).
// =============================================================================

#if defined(USE_LABPBR_NORMALS) || defined(USE_LABPBR_POM)

vec2 wrapAtlasUV(vec2 uv, vec4 tileAM) {
    vec2 rel = fract((uv - tileAM.xy) / max(tileAM.zw, vec2(1e-6)));
    return tileAM.xy + rel * tileAM.zw;
}

bool hasValidLabPBRNormal(vec4 nTex) {
    return (nTex.r > 0.0 || nTex.g > 0.0)
        && (abs(nTex.r - 0.5) + abs(nTex.g - 0.5) > 0.015
            || nTex.b < 0.99
            || (nTex.a > 0.002 && nTex.a < 0.998));
}

vec3 decodeLabPBRNormal(vec2 rg, mat3 tbn) {
    vec2 xy = rg * 2.0 - 1.0;
    float lenSq = dot(xy, xy);
    // Keep tbn[2] strictly dominant so axis-snapped geomNormal in voxel lighting/GI
    // never flips 90 degrees onto an adjacent face on steep bevel texels.
    if (lenSq > 0.4225) {
        xy *= 0.65 * inversesqrt(lenSq);
        lenSq = 0.4225;
    }
    float z = sqrt(max(0.0, 1.0 - lenSq));
    return safeNormalize(tbn * vec3(xy, z), tbn[2]);
}

#ifdef USE_LABPBR_POM
bool evalLabPBRPom(
    sampler2D normalMap,
    vec2 baseUv,
    vec4 tileAM,
    vec2 dUVdx,
    vec2 dUVdy,
    vec3 viewDirTS,
    float viewDist,
    mat3 tbn,
    out vec2 hitUv,
    out float hitHeight,
    out vec3 wallNormal,
    out bool hitWall
) {
    hitUv = baseUv;
    hitHeight = 1.0;
    wallNormal = tbn[2];
    hitWall = false;

    float maxDist = float(POM_DISTANCE);
    if (viewDist >= maxDist || tileAM.z < 1e-4 || tileAM.w < 1e-4) {
        return false;
    }

    float nDotV = abs(viewDirTS.z);
    if (nDotV < 0.08) {
        return false;
    }

    vec4 n0 = textureGrad(normalMap, baseUv, dUVdx, dUVdy);
    float h0 = n0.a;
    // labPBR sentinel: a == 0.0 means no heightmap data; a >= 0.998 means flat top.
    if (h0 <= 0.002 || h0 >= 0.998) {
        hitHeight = h0;
        return false;
    }

    float distFade = 1.0 - smoothstep(maxDist * 0.70, maxDist, viewDist);
    float grazeFade = smoothstep(0.08, 0.22, nDotV);
    float depthScale = float(POM_DEPTH) * distFade * grazeFade;
    if (depthScale <= 0.005) {
        hitHeight = h0;
        return h0 < 0.998;
    }

    vec2 maxShift = (vec2(-viewDirTS.x, viewDirTS.y) / max(nDotV, 0.15)) * depthScale * tileAM.zw;

#if POM_MODE == 0
    // Mode 0: Voxel / Crisp discrete 2D texel-grid DDA with analytical side-wall normals.
    ivec2 atlasSize = textureSize(normalMap, 0);
    vec2 tileTexSize = max(tileAM.zw * vec2(atlasSize), vec2(1.0));
    vec2 startRel = fract((baseUv - tileAM.xy) / max(tileAM.zw, vec2(1e-6)));
    vec2 texPos = startRel * tileTexSize;
    ivec2 cell = ivec2(floor(texPos));
    ivec2 tileI = max(ivec2(round(tileTexSize)), ivec2(1));

    vec2 rayTex = (vec2(-viewDirTS.x, viewDirTS.y) / max(nDotV, 0.15)) * depthScale * tileTexSize;
    float rayLen = length(rayTex);
    if (rayLen < 1e-4) {
        hitHeight = h0;
        return false;
    }

    vec2 dirTex = rayTex / rayLen;
    vec2 stepDir = vec2(dirTex.x >= 0.0 ? 1.0 : -1.0, dirTex.y >= 0.0 ? 1.0 : -1.0);
    vec2 invDir = vec2(
        abs(dirTex.x) > 1e-5 ? 1.0 / abs(dirTex.x) : 1e20,
        abs(dirTex.y) > 1e-5 ? 1.0 / abs(dirTex.y) : 1e20
    );
    vec2 tMax = vec2(
        ((dirTex.x >= 0.0 ? float(cell.x + 1) : float(cell.x)) - texPos.x) * (dirTex.x >= 0.0 ? invDir.x : -invDir.x),
        ((dirTex.y >= 0.0 ? float(cell.y + 1) : float(cell.y)) - texPos.y) * (dirTex.y >= 0.0 ? invDir.y : -invDir.y)
    );

    float curH = h0;
    vec2 curUv = baseUv;
    int maxSteps = clamp(POM_SAMPLES, 8, 32);
    for (int i = 0; i < 32; ++i) {
        if (i >= maxSteps) break;
        float tNext = min(tMax.x, tMax.y);
        float tClamped = min(tNext, rayLen);
        float nextLayerH = 1.0 - (tClamped / rayLen);
        // Check flat floor hit inside the current texel before stepping out of it.
        if (curH > 0.002 && curH >= nextLayerH) {
            float tHit = (1.0 - curH) * rayLen;
            hitUv = wrapAtlasUV(tileAM.xy + ((texPos + dirTex * tHit) / tileTexSize) * tileAM.zw, tileAM);
            hitHeight = curH;
            hitWall = false;
            return true;
        }
        if (tNext >= rayLen) break;

        int stepAxis;
        if (tMax.x < tMax.y) {
            tMax.x += invDir.x;
            cell.x += int(stepDir.x);
            stepAxis = 0;
        } else {
            tMax.y += invDir.y;
            cell.y += int(stepDir.y);
            stepAxis = 1;
        }

        vec2 wrappedCell = (vec2(cell - ivec2(floor(vec2(cell) / vec2(tileI))) * tileI) + 0.5) / vec2(tileI);
        curUv = tileAM.xy + wrappedCell * tileAM.zw;
        curH = textureGrad(normalMap, curUv, dUVdx, dUVdy).a;
        if (curH > 0.002 && curH >= nextLayerH) {
            hitUv = curUv;
            hitHeight = nextLayerH;
            hitWall = true;
            vec3 sideN = (stepAxis == 0) ? (-tbn[0] * stepDir.x) : (tbn[1] * stepDir.y);
            wallNormal = normalize(tbn[2] * 0.78 + sideN * 0.62);
            return true;
        }
    }
    hitUv = curUv;
    hitHeight = curH;
    return true;
#else
    // Mode 1: Smooth adaptive linear raymarch + 3-step binary refinement.
    float adaptive = mix(0.6, 1.0, 1.0 - nDotV) * distFade;
    int numSteps = clamp(int(ceil(float(POM_SAMPLES) * adaptive)), 6, 32);
    float layerStep = 1.0 / float(numSteps);
    vec2 uvStep = maxShift * layerStep;

    float currLayerH = 1.0;
    vec2 currUv = baseUv;
    float currH = h0;
    for (int i = 0; i < 32; ++i) {
        if (i >= numSteps || currLayerH <= currH) break;
        currUv = wrapAtlasUV(currUv + uvStep, tileAM);
        currH = textureGrad(normalMap, currUv, dUVdx, dUVdy).a;
        if (currH <= 0.002) currH = 1.0;
        currLayerH -= layerStep;
    }

    vec2 prevUv = wrapAtlasUV(currUv - uvStep, tileAM);
    float prevLayerH = currLayerH + layerStep;
    vec2 loUv = prevUv;
    vec2 hiUv = currUv;
    float loL = prevLayerH;
    float hiL = currLayerH;
    for (int k = 0; k < 3; ++k) {
        vec2 midUv = wrapAtlasUV(0.5 * (loUv + hiUv), tileAM);
        float midL = 0.5 * (loL + hiL);
        float midH = textureGrad(normalMap, midUv, dUVdx, dUVdy).a;
        if (midH <= 0.002) midH = 1.0;
        if (midH >= midL) {
            hiUv = midUv;
            hiL = midL;
        } else {
            loUv = midUv;
            loL = midL;
        }
    }
    hitUv = hiUv;
    hitHeight = textureGrad(normalMap, hitUv, dUVdx, dUVdy).a;
    return true;
#endif
}

#ifdef USE_POM_SELF_SHADOW
float evalLabPBRSelfShadow(
    sampler2D normalMap,
    vec2 hitUv,
    float hitHeight,
    vec4 tileAM,
    vec2 dUVdx,
    vec2 dUVdy,
    vec3 lightDirTS
) {
    if (lightDirTS.z <= 0.05 || hitHeight >= 0.995) {
        return 1.0;
    }
    vec2 maxShift = (vec2(lightDirTS.x, -lightDirTS.y) / max(lightDirTS.z, 0.15)) * float(POM_DEPTH) * tileAM.zw;
    const int steps = 5;
    float layerStep = (1.0 - hitHeight) / float(steps);
    vec2 uvStep = maxShift * layerStep;
    float shadow = 1.0;
    float currLayerH = hitHeight;
    vec2 currUv = hitUv;
    for (int i = 1; i <= steps; ++i) {
        currUv = wrapAtlasUV(currUv + uvStep, tileAM);
        currLayerH += layerStep;
        float h = textureGrad(normalMap, currUv, dUVdx, dUVdy).a;
        if (h > currLayerH + 0.015) {
            float occ = clamp((h - currLayerH) * (1.0 - float(i) / float(steps + 1)) * 3.0, 0.0, 1.0);
            shadow = min(shadow, 1.0 - occ);
        }
    }
    return clamp01(shadow);
}
#endif
#endif // USE_LABPBR_POM

#endif // USE_LABPBR_NORMALS || USE_LABPBR_POM

#ifdef USE_LABPBR_SPECULAR
struct LabPBRSpecular {
    float smoothness;
    float f0;
    bool isMetal;
    float emissive;
    bool valid;
};

LabPBRSpecular decodeLabPBRSpecular(vec4 sTex) {
    LabPBRSpecular s;
    s.smoothness = clamp01(sTex.r);
    s.isMetal = sTex.g >= (229.5 / 255.0);
    s.f0 = s.isMetal ? 1.0 : clamp01(sTex.g);
    // labPBR 1.3 sentinel: 255/255 (1.0) means zero emission.
    s.emissive = (sTex.a > 0.002 && sTex.a < 0.998) ? sTex.a : 0.0;
    s.valid = (s.smoothness > 0.01) || (sTex.g > 0.01) || (s.emissive > 0.002);
    return s;
}
#endif

#endif // LIB_MODULES_LABPBR_GLSL
