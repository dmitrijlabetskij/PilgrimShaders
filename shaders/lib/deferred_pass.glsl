#ifndef LIB_DEFERRED_PASS_GLSL
#define LIB_DEFERRED_PASS_GLSL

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
const int colortex0Format = RGBA16F;
const int colortex1Format = RGBA8;
*/
const bool colortex0Clear = true;
const bool colortex1Clear = true;
const bool colortex0MipmapEnabled = false;
const bool colortex1MipmapEnabled = false;
const float shadowDistanceRenderMul = 1.25;
// Iris multiplies the terrain caster range by this factor before submitting entities.
// The shadow fragment shader still applies the existing 64-block spherical limit.
const float entityShadowDistanceMul = ENTITY_SHADOW_RANGE;

uniform sampler2D colortex0;
uniform sampler2D colortex1;
uniform sampler2D depthtex0;
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
uniform sampler2DShadow shadowtex0;
uniform sampler2D shadowtex1;
uniform ivec2 eyeBrightness;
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
float sampleScreenSpaceShadow(float linearZ, float viewDist, vec2 fragCoord) {
    vec3 viewPos = vec3(vViewRayXY * linearZ, -linearZ);
    float rayLen = clamp(viewDist * 0.065, 0.55, 16.0);
    float maxThickness = clamp(rayLen * 0.45, 0.35, 2.5);
    const int SSS_STEPS = 12;
    float bias = max(0.045, linearZ * 0.0045);
    float jitter = ign(fragCoord + vec2(17.0, 31.0));
    const float invSteps = 1.0 / float(SSS_STEPS);

    for (int i = 0; i < SSS_STEPS; ++i) {
        float u = (float(i) + jitter) * invSteps;
        float t = u * (0.35 + 0.65 * u);
        vec3 p = viewPos + vLightViewDir * (t * rayLen);
        if (p.z >= -0.05) {
            break;
        }
        vec2 uv = (p.xy * vProjScale) / (-p.z) * 0.5 + 0.5;
        if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
            break;
        }
        float sampleDepth = textureLod(depthtex0, uv, 0.0).r;
        if (sampleDepth < 0.999999) {
            float sampleLinearZ = 1.0 / max(vDepthCoeff.x * sampleDepth + vDepthCoeff.y, 1e-6);
            float diff = (-p.z) - sampleLinearZ;
            if (diff > bias && diff < maxThickness) {
                float edgeFade = smoothstep(0.0, 0.04, min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y)));
                return 1.0 - edgeFade;
            }
        }
    }
    return 1.0;
}
#endif

void writeOpaqueScene(vec3 color) {
    vec3 hdrColor = max(color, vec3(0.0));
    outColor0 = vec4(hdrColor, 1.0);
}

void main() {
    ivec2 texel = ivec2(gl_FragCoord.xy);
    float depth = texelFetch(depthtex0, texel, 0).r;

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
#if defined(DIMENSION_NETHER)
        skyColor = getNetherFogAndSkyColor(fogColor);
#elif defined(DIMENSION_END)
        skyColor = evalEndSky(viewDir, frameTimeCounter);
#else
        if (isEyeInWater == 1) {
            skyColor = evalLitUnderwaterFogColor(viewDir, atmo, eyeBrightness, nightVision);
        } else if (isEyeInWater == 2) {
            skyColor = vec3(1.10, 0.28, 0.04);
        } else if (isEyeInWater == 3) {
            skyColor = vec3(0.65, 0.78, 0.90);
        } else {
            skyColor = evalOverworldSky(viewDir, atmo, frameTimeCounter, getCelestialProjection());
#ifdef CLOUDS_ENABLED
            skyColor = compositeClouds(skyColor);
#else
            skyColor = blendSimpleClouds(skyColor, viewDir, cameraPosition, SIMPLE_CLOUD_FAR, atmo, frameTimeCounter, 1.0);
#endif
        }
#endif
        float blindSky = clamp01(max(blindness, darknessFactor));
        skyColor *= (1.0 - blindSky);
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
    float skyLight = clamp01(gbuf1.b);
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
    lin.handLightLevel = max(float(heldBlockLightValue), float(heldBlockLightValue2)) / 15.0;
    lin.nightVision = nightVision;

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

    vec3 lit = shadeOverworldSurface(lin, atmo) * distantShade;
    vec2 airFogExposure = overworldAirFogExposure(skyLight, eyeBrightnessSmooth.y);
    lit = applyOverworldMediumAndFog(
        lit, viewDir, feetPos, viewDist, far, atmo, cameraPosition.y, airFogExposure,
        isEyeInWater, eyeBrightness, nightVision, blindness, darknessFactor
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
    writeOpaqueScene(lit);
}

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_DEFERRED_PASS_GLSL
