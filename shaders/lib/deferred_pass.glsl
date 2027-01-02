#ifndef LIB_DEFERRED_PASS_GLSL
#define LIB_DEFERRED_PASS_GLSL

#if defined(FRAGMENT_SHADER) && defined(GL_ARB_texture_gather)
#extension GL_ARB_texture_gather : enable
#endif

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/packing.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/shadows.glsl"
#define DEFERRED_LIGHTING
#include "/lib/light_inputs.glsl"
#include "/lib/lighting.glsl"
#include "/lib/iris_compat.glsl"

#if defined(VERTEX_SHADER)

in vec3 vaPosition;

uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjectionInverse;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;
uniform vec3 sunPosition;
uniform vec3 shadowLightPosition;
uniform float rainStrength;

out vec3 vWorldRay;
flat out vec3 vCameraOffset;
flat out vec2 vDepthCoeff;
flat out float vHandLightLevel;
#ifdef COLORED_HANDLIGHT
flat out vec3 vHandTint;
#endif
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
flat out vec4 vAtmoZenith;
flat out vec4 vAtmoHorizon;
flat out vec4 vAtmoMie;
flat out vec4 vAtmoDirect;
flat out vec4 vAtmoAmbSky;
flat out vec3 vAtmoAmbGround;
flat out vec3 vAtmoSunDir;
flat out vec3 vAtmoShadowDir;
out vec3 vShadowRay;
flat out vec3 vShadowOrigin;
flat out vec3 vShadowC0;
flat out vec3 vShadowC1;
flat out vec3 vShadowC2;
#ifdef SCREEN_SPACE_SHADOWS
out vec2 vViewRayXY;
flat out vec2 vProjScale;
flat out vec3 vLightViewDir;
#endif
#endif

uniform float frameTimeCounter;
uniform int isEyeInWater;
#include "/lib/cloud_resolve.glsl"

void main() {
    vec4 clipPos = projectionMatrix * modelViewMatrix * vec4(vaPosition, 1.0);
    vec2 ndcXY = clipPos.xy / clipPos.w;
    vec3 viewRay = vec3(
        ndcXY.x * gbufferProjectionInverse[0][0],
        ndcXY.y * gbufferProjectionInverse[1][1],
        -1.0
    );
    vWorldRay = mat3(gbufferModelViewInverse) * viewRay;
    vCameraOffset = gbufferModelViewInverse[3].xyz;
    vDepthCoeff = vec2(
        2.0 * gbufferProjectionInverse[2][3],
        gbufferProjectionInverse[3][3] - gbufferProjectionInverse[2][3]
    );
    vHandLightLevel = getHandLightLevel();
#ifdef COLORED_HANDLIGHT
    vHandTint = handTint();
#endif

#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
    vec3 sunDir = viewDirToWorld(sunPosition, gbufferModelViewInverse);
    vec3 shadowDir = viewDirToWorld(shadowLightPosition, gbufferModelViewInverse);
    AtmosphereState atmo = buildAtmosphere(sunDir, shadowDir, rainStrength);

#ifdef CLOUD_IMMERSION
    vCloudFog = cameraCloudFog(atmo);
#endif
    packAtmosphereVaryings(atmo, vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect, vAtmoAmbSky);
    vAtmoAmbGround = atmo.ambientGroundColor;
    vAtmoSunDir    = atmo.sunDir;
    vAtmoShadowDir = atmo.shadowLightDir;
    mat4 shadowVP = shadowProjection * shadowModelView;
    vShadowRay = mat3(shadowVP) * vWorldRay;
    vShadowOrigin = (shadowVP * vec4(vCameraOffset, 1.0)).xyz;
    vShadowC0 = shadowVP[0].xyz;
    vShadowC1 = shadowVP[1].xyz;
    vShadowC2 = shadowVP[2].xyz;
#ifdef SCREEN_SPACE_SHADOWS
    vViewRayXY = viewRay.xy;
    vProjScale = vec2(1.0 / gbufferProjectionInverse[0][0], 1.0 / gbufferProjectionInverse[1][1]);
    vLightViewDir = safeNormalize(shadowLightPosition, vec3(0.0, 1.0, 0.0));
#endif
#endif

    gl_Position = clipPos;
}

#elif defined(FRAGMENT_SHADER)

/*
const int colortex0Format = R11F_G11F_B10F;
const int colortex1Format = RGBA8;
*/
const bool colortex0Clear = true;
const bool colortex1Clear = true;
const bool colortex0MipmapEnabled = false;
const bool colortex1MipmapEnabled = false;
const float shadowDistanceRenderMul = 1.25;
const float eyeBrightnessHalflife = 1.5;
// Iris multiplies the terrain caster range by this factor before submitting entities.
// The shadow fragment shader still applies the existing 64-block spherical limit.
const float entityShadowDistanceMul = ENTITY_SHADOW_RANGE;

uniform sampler2D colortex0;
uniform sampler2D colortex1;
#ifdef USE_VOXEL_BUFFER
uniform sampler2D colortex7;
#endif
uniform sampler2D depthtex0;
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
uniform sampler2DShadow shadowtex0;
uniform sampler2D shadowtex1;
uniform ivec2 eyeBrightnessSmooth;
#endif

uniform vec3 fogColor;
uniform float frameTimeCounter;
uniform float far;
uniform float nightVision;
uniform float blindness;
uniform float darknessFactor;
uniform int isEyeInWater;
#include "/lib/cloud_resolve.glsl"

in vec3 vWorldRay;
flat in vec3 vCameraOffset;
flat in vec2 vDepthCoeff;
flat in float vHandLightLevel;
#ifdef COLORED_HANDLIGHT
flat in vec3 vHandTint;
#endif
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
flat in vec4 vAtmoZenith;
flat in vec4 vAtmoHorizon;
flat in vec4 vAtmoMie;
flat in vec4 vAtmoDirect;
flat in vec4 vAtmoAmbSky;
flat in vec3 vAtmoAmbGround;
flat in vec3 vAtmoSunDir;
flat in vec3 vAtmoShadowDir;
in vec3 vShadowRay;
flat in vec3 vShadowOrigin;
flat in vec3 vShadowC0;
flat in vec3 vShadowC1;
flat in vec3 vShadowC2;
#ifdef SCREEN_SPACE_SHADOWS
in vec2 vViewRayXY;
flat in vec2 vProjScale;
flat in vec3 vLightViewDir;
#endif
#endif

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor0;

#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END) && defined(SCREEN_SPACE_SHADOWS)
#include "/lib/modules/sss_shadows.glsl"
#endif

#if defined(USE_VOXEL_LIGHT) && defined(VOXEL_HALF_RES)
float voxelFxaaLuma(vec3 c) {
    float l = max(luminance(c), 0.0);
    return sqrt(l / (1.0 + l));
}

bool voxelSamePlane(ivec2 h, ivec2 fullSize, float linearZ, vec3 worldNormal) {
    ivec2 hp = min(h * 2, fullSize - ivec2(1));
    float hDepth = texelFetch(depthtex0, hp, 0).r;
    if (hDepth >= 0.999999) return false;
    float hLinZ = 1.0 / max(vDepthCoeff.x * hDepth + vDepthCoeff.y, 1e-6);
    if (abs(linearZ - hLinZ) > max(0.10 * linearZ, 0.08)) return false;
    vec4 hGbuf = texelFetch(colortex1, hp, 0);
    float hBL; int hMat;
    unpackBlockLightAndMat(hGbuf.a, hBL, hMat);
    vec3 hNorm;
    if (hMat == MAT_GLINT) {
        ivec2 code = ivec2(round(hGbuf.rg * 255.0));
        int face = code.x >> 5;
        hNorm = vec3(0.0);
        hNorm[face >> 1] = (face & 1) == 0 ? 1.0 : -1.0;
    } else {
        hNorm = octDecode(hGbuf.rg);
    }
    return dot(worldNormal, hNorm) > 0.85;
}

vec4 sampleVoxelHalfRes(ivec2 texel, float linearZ, vec3 worldNormal) {
    ivec2 halfSize = textureSize(colortex7, 0);
    ivec2 halfMax = halfSize - ivec2(1);
    ivec2 fullSize = textureSize(depthtex0, 0);
    ivec2 base = min(texel >> 1, halfMax);
    int ox = texel.x & 1;
    int oy = texel.y & 1;

    vec4 sM = texelFetch(colortex7, base, 0);
    vec4 baseSample = sM;
    if (ox != 0 || oy != 0) {
        vec4 accum = vec4(0.0);
        float wSum = 0.0;
        vec4 fallback = sM;
        float bestDz = 1e20;
        int xCount = (ox != 0) ? 2 : 1;
        int yCount = (oy != 0) ? 2 : 1;
        for (int dy = 0; dy < yCount; ++dy) {
            for (int dx = 0; dx < xCount; ++dx) {
                ivec2 h = clamp(base + ivec2(dx, dy), ivec2(0), halfMax);
                ivec2 hp = min(h * 2, fullSize - ivec2(1));
                float hDepth = texelFetch(depthtex0, hp, 0).r;
                if (hDepth >= 0.999999) continue;
                float hLinZ = 1.0 / max(vDepthCoeff.x * hDepth + vDepthCoeff.y, 1e-6);
                vec4 hGbuf = texelFetch(colortex1, hp, 0);
                float hBL; int hMat;
                unpackBlockLightAndMat(hGbuf.a, hBL, hMat);
                vec3 hNorm;
                if (hMat == MAT_GLINT) {
                    ivec2 code = ivec2(round(hGbuf.rg * 255.0));
                    int face = code.x >> 5;
                    hNorm = vec3(0.0);
                    hNorm[face >> 1] = (face & 1) == 0 ? 1.0 : -1.0;
                } else {
                    hNorm = octDecode(hGbuf.rg);
                }
                float dz = abs(linearZ - hLinZ);
                vec4 s = texelFetch(colortex7, h, 0);
                if (dz < bestDz) {
                    bestDz = dz;
                    fallback = s;
                }
                float w = exp(-dz / max(0.08 * linearZ, 0.06)) * pow(max(dot(worldNormal, hNorm), 0.0), 8.0);
                accum += s * w;
                wSum += w;
            }
        }
        baseSample = (wSum > 1e-4) ? (accum / wSum) : fallback;
    }

    // Geometry-aware FXAA over half-res voxel lighting buffer (preserves crisp block textures).
    float lumaM = voxelFxaaLuma(sM.rgb);
    float lumaN = voxelFxaaLuma(texelFetch(colortex7, ivec2(base.x, min(base.y + 1, halfMax.y)), 0).rgb);
    float lumaS = voxelFxaaLuma(texelFetch(colortex7, ivec2(base.x, max(base.y - 1, 0)), 0).rgb);
    float lumaE = voxelFxaaLuma(texelFetch(colortex7, ivec2(min(base.x + 1, halfMax.x), base.y), 0).rgb);
    float lumaW = voxelFxaaLuma(texelFetch(colortex7, ivec2(max(base.x - 1, 0), base.y), 0).rgb);

    float lumaMin = min(lumaM, min(min(lumaN, lumaS), min(lumaE, lumaW)));
    float lumaMax = max(lumaM, max(max(lumaN, lumaS), max(lumaE, lumaW)));
    float lumaRange = lumaMax - lumaMin;
    if (lumaRange < max(0.025, lumaMax * 0.08)) {
        return baseSample;
    }

    float lumaNW = voxelFxaaLuma(texelFetch(colortex7, clamp(base + ivec2(-1,  1), ivec2(0), halfMax), 0).rgb);
    float lumaNE = voxelFxaaLuma(texelFetch(colortex7, clamp(base + ivec2( 1,  1), ivec2(0), halfMax), 0).rgb);
    float lumaSW = voxelFxaaLuma(texelFetch(colortex7, clamp(base + ivec2(-1, -1), ivec2(0), halfMax), 0).rgb);
    float lumaSE = voxelFxaaLuma(texelFetch(colortex7, clamp(base + ivec2( 1, -1), ivec2(0), halfMax), 0).rgb);

    float edgeH = abs(lumaNW + lumaNE - 2.0 * lumaN) + 2.0 * abs(lumaE + lumaW - 2.0 * lumaM) + abs(lumaSW + lumaSE - 2.0 * lumaS);
    float edgeV = abs(lumaNW + lumaSW - 2.0 * lumaW) + 2.0 * abs(lumaN + lumaS - 2.0 * lumaM) + abs(lumaNE + lumaSE - 2.0 * lumaE);
    bool isHorizontal = edgeH >= edgeV;

    float luma1 = isHorizontal ? lumaS : lumaW;
    float luma2 = isHorizontal ? lumaN : lumaE;
    float grad1 = abs(luma1 - lumaM);
    float grad2 = abs(luma2 - lumaM);
    bool is1Steeper = grad1 >= grad2;
    float gradScaled = 0.25 * max(grad1, grad2);
    int stepDir = is1Steeper ? -1 : 1;
    float lumaLocalAvg = is1Steeper ? 0.5 * (luma1 + lumaM) : 0.5 * (luma2 + lumaM);

    ivec2 normalOffset = isHorizontal ? ivec2(0, stepDir) : ivec2(stepDir, 0);
    ivec2 hTarget = clamp(base + normalOffset, ivec2(0), halfMax);
    if (hTarget == base || !voxelSamePlane(hTarget, fullSize, linearZ, worldNormal)) {
        return baseSample;
    }

    int subN = isHorizontal ? oy : ox;
    if (subN == 1 && stepDir < 0) {
        return baseSample;
    }

    vec2 invHalfSize = 1.0 / vec2(halfSize);
    vec2 baseCenter = (vec2(base) + 0.5) * invHalfSize;
    vec2 tangentStep = isHorizontal ? vec2(invHalfSize.x, 0.0) : vec2(0.0, invHalfSize.y);
    vec2 edgeUV = baseCenter + 0.5 * vec2(normalOffset) * invHalfSize;

    vec2 uv1 = edgeUV - tangentStep;
    vec2 uv2 = edgeUV + tangentStep;
    float lumaEnd1 = voxelFxaaLuma(textureLod(colortex7, uv1, 0.0).rgb) - lumaLocalAvg;
    float lumaEnd2 = voxelFxaaLuma(textureLod(colortex7, uv2, 0.0).rgb) - lumaLocalAvg;
    bool reached1 = abs(lumaEnd1) >= gradScaled;
    bool reached2 = abs(lumaEnd2) >= gradScaled;

    const float STEP_SIZES[5] = float[5](1.0, 1.5, 2.0, 3.0, 5.0);
    for (int i = 1; i < 5 && !(reached1 && reached2); ++i) {
        if (!reached1) {
            uv1 -= tangentStep * STEP_SIZES[i];
            lumaEnd1 = voxelFxaaLuma(textureLod(colortex7, uv1, 0.0).rgb) - lumaLocalAvg;
            reached1 = abs(lumaEnd1) >= gradScaled;
        }
        if (!reached2) {
            uv2 += tangentStep * STEP_SIZES[i];
            lumaEnd2 = voxelFxaaLuma(textureLod(colortex7, uv2, 0.0).rgb) - lumaLocalAvg;
            reached2 = abs(lumaEnd2) >= gradScaled;
        }
    }

    float subT = (isHorizontal ? float(ox) : float(oy)) * 0.5;
    float dist1 = max((isHorizontal ? (baseCenter.x - uv1.x) * float(halfSize.x) : (baseCenter.y - uv1.y) * float(halfSize.y)) + subT, 0.0);
    float dist2 = max((isHorizontal ? (uv2.x - baseCenter.x) * float(halfSize.x) : (uv2.y - baseCenter.y) * float(halfSize.y)) - subT, 0.0);
    bool isDir1 = dist1 < dist2;
    bool goodSpan = ((isDir1 ? lumaEnd1 : lumaEnd2) < 0.0) != ((lumaM - lumaLocalAvg) < 0.0);
    if (!goodSpan) {
        return baseSample;
    }
    float edgeOffset = clamp(0.5 - min(dist1, dist2) / max(dist1 + dist2, 1e-4), 0.0, 0.5);
    float blendW = (subN == 1) ? (2.0 * edgeOffset) : edgeOffset;
    return mix(baseSample, texelFetch(colortex7, hTarget, 0), blendW);
}
#endif

void writeOpaqueScene(vec3 color) {
    vec3 hdrColor = max(color, vec3(0.0));
    outColor0 = vec4(hdrColor, 1.0);
}

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);

    // Heal 1-pixel sub-pixel T-junction pinholes between adjacent solid blocks.
    ivec2 size = textureSize(depthtex0, 0);
    ivec2 maxCoord = size - 1;
#ifdef GL_ARB_texture_gather
    // Two diagonally opposite texel corners cover the entire five-tap cross.
    // Clamp the outer row/column explicitly even if the sampler wraps.
    vec2 invSize = 1.0 / vec2(size);
    vec4 lo = textureGather(depthtex0, vec2(texel) * invSize);
    vec4 hi = textureGather(depthtex0, vec2(texel + 1) * invSize);
    float depth = lo.y;
    float dL = texel.x > 0          ? lo.x : depth;
    float dR = texel.x < maxCoord.x ? hi.z : depth;
    float dD = texel.y > 0          ? lo.z : depth;
    float dU = texel.y < maxCoord.y ? hi.x : depth;
#else
    float depth = texelFetch(depthtex0, texel, 0).r;
    float dL = texelFetch(depthtex0, ivec2(max(texel.x - 1, 0), texel.y), 0).r;
    float dR = texelFetch(depthtex0, ivec2(min(texel.x + 1, maxCoord.x), texel.y), 0).r;
    float dD = texelFetch(depthtex0, ivec2(texel.x, max(texel.y - 1, 0)), 0).r;
    float dU = texelFetch(depthtex0, ivec2(texel.x, min(texel.y + 1, maxCoord.y)), 0).r;
#endif
    if (depth > min(max(dL, dR), max(dD, dU)) + 1e-5) {
        const float minDenom = 1.0 / 12.0;
        if (depth > max(dD, dU) + 1e-5) {
            float denomD = vDepthCoeff.x * dD + vDepthCoeff.y;
            float denomU = vDepthCoeff.x * dU + vDepthCoeff.y;
            if (min(denomD, denomU) > minDenom) {
                float linC = (depth >= 0.999999) ? 1e6 : 1.0 / max(vDepthCoeff.x * depth + vDepthCoeff.y, 1e-6);
                float linD = 1.0 / denomD;
                float linU = 1.0 / denomU;
                if (abs(linD - linU) < 0.15 && linC > max(linD, linU) + 0.35) {
                    texel.y = clamp(texel.y + ((dD <= dU) ? -1 : 1), 0, maxCoord.y);
                    depth = min(dD, dU);
                }
            }
        }
        if (depth > max(dL, dR) + 1e-5) {
            float denomL = vDepthCoeff.x * dL + vDepthCoeff.y;
            float denomR = vDepthCoeff.x * dR + vDepthCoeff.y;
            if (min(denomL, denomR) > minDenom) {
                float linC = (depth >= 0.999999) ? 1e6 : 1.0 / max(vDepthCoeff.x * depth + vDepthCoeff.y, 1e-6);
                float linL = 1.0 / denomL;
                float linR = 1.0 / denomR;
                if (abs(linL - linR) < 0.15 && linC > max(linL, linR) + 0.35) {
                    texel.x = clamp(texel.x + ((dL <= dR) ? -1 : 1), 0, maxCoord.x);
                    depth = min(dL, dR);
                }
            }
        }
    }

#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
    AtmosphereState atmo = unpackAtmosphereVaryings(
        vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect,
        vAtmoAmbSky, vAtmoAmbGround, vAtmoSunDir, vAtmoShadowDir
    );
#endif

    // Sky early-out: skips colortex0, colortex1, shadowtex0, and linearZ decode!
    if (depth >= 0.999999) {
        vec3 viewDir = safeNormalize(vWorldRay, vec3(0.0, 1.0, 0.0));
        vec3 skyColor;
        float skyDither = ignCentered(gl_FragCoord.xy);
#if defined(DIMENSION_NETHER)
        skyColor = getNetherFogAndSkyColor(fogColor);
#elif defined(DIMENSION_END)
        skyColor = evalEndSky(viewDir, frameTimeCounter);
#else
        if (isEyeInWater == 1) {
            skyColor = evalLitUnderwaterFogColor(viewDir, atmo, eyeBrightnessSmooth, nightVision, cameraPosition.y);
        } else if (isEyeInWater == 2) {
            skyColor = vec3(1.10, 0.28, 0.04);
        } else if (isEyeInWater == 3) {
            skyColor = vec3(0.65, 0.78, 0.90);
        } else {
            skyDither *= skyDitherWeight(viewDir, atmo);
            skyColor = evalOverworldSky(viewDir, atmo, frameTimeCounter, getCelestialProjection());
#ifdef CLOUDS_ENABLED
            skyColor = compositeClouds(skyColor, viewDir);
#else
            skyColor = blendSimpleClouds(skyColor, viewDir, cameraPosition, SIMPLE_CLOUD_FAR, atmo, frameTimeCounter, 1.0);
#endif
        }
#endif
        float blindSky = clamp01(max(blindness, darknessFactor));
        skyColor *= (1.0 - blindSky);
        // Micro-dither breaks 5-bit blue mantissa stepping in R11F_G11F_B10F sky gradients
        skyColor *= 1.0 + skyDither * (1.0 / 64.0);
#ifdef CLOUD_IMMERSION
        skyColor = mix(skyColor, vCloudFog.rgb, cloudOpacity(viewDir, 64.0));
#endif
        writeOpaqueScene(skyColor);
        return;
    }

    float denom = vDepthCoeff.x * depth + vDepthCoeff.y;
    float linearZ = 1.0 / max(denom, 1e-6);
    vec3 feetPos = vWorldRay * linearZ + vCameraOffset;
    float viewDist = length(feetPos);
    vec3 viewDir = (viewDist > 1e-4) ? (feetPos / viewDist) : vec3(0.0, 0.0, -1.0);
    viewDist = clamp(viewDist, 0.0, 4096.0);

    // Read packed G-buffer (only 2 color reads!)
    vec3 albedoLinear = max(texelFetch(colortex0, texel, 0).rgb, vec3(0.0));
    vec4 gbuf1 = texelFetch(colortex1, texel, 0);

    vec3 worldNormal;
    float skyLight;
    float pomShadow;
    unpackSkyAndPom(gbuf1.b, skyLight, pomShadow);
    float blockLight;
    int matId;
    unpackBlockLightAndMat(gbuf1.a, blockLight, matId);

    LightingInputs lin;
    lin.gloss = vec3(0.0);
    if (matId == MAT_GLINT) {
        ivec2 code = ivec2(round(gbuf1.rg * 255.0));
        int face = code.x >> 5;
        worldNormal = vec3(0.0);
        worldNormal[face >> 1] = (face & 1) == 0 ? 1.0 : -1.0;
        lin.gloss = vec3(sq(float(code.x & 31) / 31.0), float(code.y >> 6), float(code.y & 63));
    } else {
        worldNormal = octDecode(gbuf1.rg);
    }
    lin.albedoLinear = albedoLinear;
    lin.worldNormal = worldNormal;
    lin.feetPos = feetPos;
    lin.viewDir = viewDir;
    lin.skyLight = skyLight;
    lin.blockLight = blockLight;
    lin.matId = matId;
    lin.handLightLevel = vHandLightLevel;
#ifdef COLORED_HANDLIGHT
    lin.handTint = vHandTint;
#endif
    lin.viewDist = viewDist;
    lin.nightVision = nightVision;
#ifdef USE_VOXEL_BUFFER
    lin.voxelFade = voxelLightFade(feetPos);
#ifdef VOXEL_HALF_RES
    lin.voxelLight = (blockLight > 0.001 && lin.voxelFade > 0.001)
        ? sampleVoxelHalfRes(texel, linearZ, worldNormal)
        : vec4(0.0);
#else
    lin.voxelLight = (blockLight > 0.001 && lin.voxelFade > 0.001)
        ? texelFetch(colortex7, texel, 0)
        : vec4(0.0);
#endif
#endif

#if defined(DIMENSION_NETHER)
    lin.shadowFactor = 1.0;
    vec3 lit = shadeNetherOrEndSurface(lin, false, fogColor);
    lit = mix(lit, getNetherFogAndSkyColor(fogColor), netherFogAmount(viewDist, far));
#elif defined(DIMENSION_END)
    lin.shadowFactor = 1.0;
    vec3 lit = shadeNetherOrEndSurface(lin, true, fogColor);
    lit = mix(lit, evalEndFogColor(viewDir), endFogAmount(viewDist));
#else
    float distantShade = 1.0;
    // Skip shadow sampling completely inside sealed caves (skyLight <= DIRECT_SKYLIGHT_MIN)
    // or on first-person hand (matId == MAT_HAND) to avoid third-person self-shadow jitter
    if (skyLight <= DIRECT_SKYLIGHT_MIN || matId == MAT_HAND) {
        lin.shadowFactor = (matId == MAT_HAND) ? smoothstep(0.40, 0.95, skyLight) : 0.0;
    } else {
        float NdotL = dot(worldNormal, atmo.shadowLightDir);
        bool isFoliage = isFoliageMaterial(matId);
        if (atmo.shadowFade <= 0.001 || (!isFoliage && NdotL <= 0.0)) {
            lin.shadowFactor = 0.0;
        } else {
            vec3 shadowClip = vShadowRay * linearZ + vShadowOrigin;
            lin.shadowFactor = sampleShadowMap(
                shadowtex0,
                shadowtex1,
                shadowClip,
                worldNormal,
                NdotL,
                mat3(vShadowC0, vShadowC1, vShadowC2),
                shadowDistance, viewDist,
                float(shadowMapResolution),
                gl_FragCoord.xy,
                atmo.shadowFade,
                atmo.rainStrength,
                skyLight,
                isFoliage
            );
        }
#ifdef SCREEN_SPACE_SHADOWS
        if (!isFoliage && lin.shadowFactor > 0.01 && matId != MAT_EMISSIVE && matId != MAT_LAVA) {
            lin.shadowFactor *= sampleScreenSpaceShadow(linearZ, viewDist, gl_FragCoord.xy);
        }
#endif
#ifdef USE_VOXEL_LIGHT
        if (!isFoliage && lin.shadowFactor > 0.01 && matId != MAT_EMISSIVE && matId != MAT_LAVA && voxelLightFade(feetPos) > 0.001) {
            vec3 an = abs(worldNormal);
            vec3 gN = (an.x >= an.y && an.x >= an.z) ? vec3(sign(worldNormal.x), 0.0, 0.0)
                    : (an.y >= an.z)                 ? vec3(0.0, sign(worldNormal.y), 0.0)
                                                     : vec3(0.0, 0.0, sign(worldNormal.z));
            if (dot(gN, atmo.shadowLightDir) <= 0.0) {
                lin.shadowFactor = 0.0;
            } else {
                ivec3 camCell = voxelCameraCell(cameraPosition);
                ivec3 gridToWorld = camCell - VOXEL_HALF_GRID;
                vec3 sGrid = feetPos + gN * 0.01 + fract(cameraPosition) + vec3(VOXEL_HALF_GRID);
                ivec3 c1 = ivec3(floor(sGrid + atmo.shadowLightDir * 0.07));
                ivec3 c2 = ivec3(floor(sGrid + atmo.shadowLightDir * 0.20));
                if ((voxelCellInBounds(c1) && voxelSolid(c1, gridToWorld))
                    || (voxelCellInBounds(c2) && voxelSolid(c2, gridToWorld))) {
                    lin.shadowFactor = 0.0;
                }
            }
        }
#endif

#ifdef USE_POM_SELF_SHADOW
        if (matId != MAT_EMISSIVE && matId != MAT_LAVA) {
            lin.shadowFactor = min(lin.shadowFactor, pomShadow);
        }
#endif
        float rangeRatio = viewDist / shadowDistance;
        if (matId != MAT_EMISSIVE && matId != MAT_LAVA && rangeRatio > SHADOW_FADE_START) {
            // Skylight alone leaves exposed foliage as bright as the terrain.
            // Approximate occlusion by material and orientation beyond the map.
            float faceShade = 0.75 + 0.25 * max(worldNormal.y, 0.0)
                                   - 0.07 * max(-worldNormal.y, 0.0);
            float materialShade = isFoliage ? faceShade * 0.84 : faceShade;
            if (matId == MAT_GROUND_FOLIAGE) {
                materialShade = 0.58;
            }
            distantShade = mix(1.0, materialShade, shadowMapFade(rangeRatio));
        }
    }

    vec3 lit = shadeOverworldSurface(lin, atmo, GLOSS_GLASS, isEyeInWater == 1, cameraPosition.y + feetPos.y) * distantShade;
    vec2 airFogExposure = overworldAirFogExposure(skyLight, eyeBrightnessSmooth.y);
    lit = applyOverworldMediumAndFog(
        lit, viewDir, feetPos, viewDist, far, atmo, cameraPosition.y, airFogExposure,
        isEyeInWater, eyeBrightnessSmooth, nightVision, blindness, darknessFactor
    );
#endif

#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
    float bVal = max(blindness, darknessFactor);
    if (bVal > 0.001) {
        float blind = clamp01(bVal);
        lit *= mix(1.0, exp(-viewDist * 0.18), blind);
    }
#endif

#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
    lit = cloudSurface(lit, viewDir, viewDist, atmo);
#endif
    // Micro-dither breaks 6/6/5-bit R11F_G11F_B10F mantissa rings in dark cave light falloffs
    lit *= vec3(1.0) + ignCentered(gl_FragCoord.xy) * vec3(1.0 / 96.0, 1.0 / 96.0, 1.0 / 48.0);
    writeOpaqueScene(lit);
}

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_DEFERRED_PASS_GLSL
