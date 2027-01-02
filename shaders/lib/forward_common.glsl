#ifndef LIB_FORWARD_COMMON_GLSL
#define LIB_FORWARD_COMMON_GLSL

// =============================================================================
// Shared Post-Deferred Forward Pass (Particles, Weather, Hand Translucent)
// Runs AFTER deferred.fsh so output must be forward-lit HDR + atmospheric fog.
// =============================================================================

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/shadows.glsl"
#include "/lib/light_inputs.glsl"
#include "/lib/lighting.glsl"
#include "/lib/iris_compat.glsl"

#if defined(FORWARD_WEATHER) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#include "/lib/precipitation.glsl"
#endif

#if defined(VERTEX_SHADER)

in vec3 vaPosition;
in vec4 vaColor;
in vec3 vaNormal;
in vec2 vaUV0;
in ivec2 vaUV2;

uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 textureMatrix;
uniform mat3 normalMatrix;
uniform vec3 chunkOffset;

uniform mat4 gbufferModelViewInverse;
#if defined(FORWARD_SHADOWS) || (defined(FORWARD_VERTEX_LIT) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END))
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;
#endif
#if defined(FORWARD_VERTEX_LIT) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
uniform sampler2DShadow shadowtex0;
#endif
uniform vec3 sunPosition;
uniform vec3 shadowLightPosition;
uniform float rainStrength;
#ifdef FORWARD_VERTEX_LIT
uniform vec3 fogColor;
uniform float nightVision;
#endif

out vec2 vUv;
out vec2 vLm;
out vec4 vColor;
out vec3 vWorldNormal;
out vec3 vFeetPos;
#ifdef FORWARD_VERTEX_LIT
out vec3 vVertexLight;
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
#ifdef FORWARD_SHADOWS
out vec3 vShadowClip;
flat out vec3 vShadowC0;
flat out vec3 vShadowC1;
flat out vec3 vShadowC2;
#endif
#endif

uniform float frameTimeCounter;
uniform int isEyeInWater;
#include "/lib/cloud_resolve.glsl"

void main() {
#ifdef CUSTOM_PRECIPITATION
    // Java 1.21.1 rain vertices use U=0/1. Snow adds a drifting U offset.
    vSnow = int(vaUV0.x != 0.0 && vaUV0.x != 1.0);
#endif
    vUv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    vLm = remapLightmap((TEXTURE_MATRIX_2 * vec4(vaUV2, 0.0, 1.0)).xy);
    vColor = vaColor;

    vec3 modelPos = vaPosition + chunkOffset;
    vec4 viewPos = modelViewMatrix * vec4(modelPos, 1.0);
    vFeetPos = (gbufferModelViewInverse * viewPos).xyz;

#ifdef FORWARD_WEATHER
    vWorldNormal = vec3(0.0, 1.0, 0.0);
#else
    vec3 viewNormal = safeNormalize(normalMatrix * vaNormal, vec3(0.0, 1.0, 0.0));
    vWorldNormal = safeNormalize(mat3(gbufferModelViewInverse) * viewNormal, vec3(0.0, 1.0, 0.0));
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
#ifdef FORWARD_SHADOWS
    mat4 shadowVP = shadowProjection * shadowModelView;
    vShadowClip = (shadowVP * vec4(vFeetPos, 1.0)).xyz;
    vShadowC0 = shadowVP[0].xyz;
    vShadowC1 = shadowVP[1].xyz;
    vShadowC2 = shadowVP[2].xyz;
#endif
#endif

#ifdef FORWARD_VERTEX_LIT
    LightingInputs vlin;
    vlin.albedoLinear = vec3(1.0);
    vlin.viewDir = safeNormalize(vFeetPos, vec3(0.0, 0.0, -1.0));
    vlin.worldNormal = -vlin.viewDir;
    vlin.feetPos = vFeetPos;
    vlin.skyLight = vLm.y;
    vlin.blockLight = vLm.x;
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
    float vShadow = 0.0;
    if (vLm.y > DIRECT_SKYLIGHT_MIN && atmo.shadowFade > 0.001) {
        vec3 sClip = (shadowProjection * shadowModelView * vec4(vFeetPos, 1.0)).xyz;
        float r = length(sClip.xy);
        if (r < SHADOW_MAP_EDGE) {
            sClip.xy /= shadowDistortFactor(r);
            sClip.z *= 0.5;
            vec3 sUV = sClip * 0.5 + 0.5;
            if (sUV.z > 0.0 && sUV.z < 1.0) {
                sUV.z -= 0.0005;
                vShadow = texture(shadowtex0, sUV);
            } else {
                vShadow = mix(0.65, 1.0, clamp01(vLm.y));
            }
        } else {
            vShadow = mix(0.65, 1.0, clamp01(vLm.y));
        }
    }
    vlin.shadowFactor = vShadow;
#else
    vlin.shadowFactor = 1.0;
#endif
    vlin.matId = MAT_DEFAULT;
    vlin.handLightLevel = getHandLightLevel();
    vlin.nightVision = nightVision;
  #if defined(DIMENSION_NETHER)
    vVertexLight = shadeNetherOrEndSurface(vlin, false, fogColor);
  #elif defined(DIMENSION_END)
    vVertexLight = shadeNetherOrEndSurface(vlin, true, fogColor);
  #else
    vVertexLight = shadeOverworldSurface(vlin, atmo, GLOSS_GLASS, isEyeInWater == 1, cameraPosition.y + vFeetPos.y);
  #endif
#endif

    gl_Position = projectionMatrix * viewPos;
}

#elif defined(FRAGMENT_SHADER)

uniform sampler2D gtexture;
#ifdef RAIN_SPLASHES
#include "/lib/rain_splashes.glsl"
#endif
#if defined(FORWARD_SHADOWS) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
uniform sampler2DShadow shadowtex0;
uniform sampler2D shadowtex1;
#endif
#ifdef GBUFFER_ENTITY
uniform vec4 entityColor;
#include "/lib/noise.glsl"
#include "/lib/modules/held_emissives.glsl"
#endif
uniform vec3 fogColor;
uniform float frameTimeCounter;
uniform float far;
uniform float alphaTestRef;
uniform float nightVision;
uniform float blindness;
uniform float darknessFactor;
uniform int isEyeInWater;
#include "/lib/cloud_resolve.glsl"
uniform ivec2 eyeBrightnessSmooth;

in vec2 vUv;
in vec2 vLm;
in vec4 vColor;
in vec3 vWorldNormal;
in vec3 vFeetPos;
#ifdef FORWARD_VERTEX_LIT
in vec3 vVertexLight;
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
#ifdef FORWARD_SHADOWS
in vec3 vShadowClip;
flat in vec3 vShadowC0;
flat in vec3 vShadowC1;
flat in vec3 vShadowC2;
#endif
#endif

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor0;

void main() {
#ifdef CUSTOM_PRECIPITATION
    bool snow = vSnow != 0;
#if defined(ROUNDED_RAIN) && defined(FINE_SNOW)
    bool customWeather = true;
#elif defined(ROUNDED_RAIN)
    bool customWeather = !snow;
#else
    bool customWeather = snow;
#endif
    vec4 tex = customWeather ? weatherParticle(vUv, snow) : texture(gtexture, vUv);
    float alpha = tex.a * vColor.a;
    if (alpha < (customWeather ? 0.008 : 0.05)) discard;
    if (!customWeather) alpha *= 0.55;
#else
    vec4 tex = texture(gtexture, vUv);
#ifdef RAIN_SPLASHES
    // Evaluate derivatives before the per-texel branch and alpha test.
    vec2 atlasPos = vUv * vec2(textureSize(gtexture, 0));
    vec2 pixel = fwidth(atlasPos);
    bool splash = isSplashTexel(tex);
    if (splash) {
        float rainFactor = smoothstep(0.05, 0.35, vAtmoAmbSky.a) * smoothstep(0.88, 0.96, vLm.y);
        tex = evalSplashParticle(atlasPos, max(pixel.x, pixel.y), tex.r, rainFactor);
    }
#else
    const bool splash = false;
#endif
    float alpha = tex.a * vColor.a;
#ifdef FORWARD_WEATHER
    if (alpha < 0.05) discard;
    alpha *= 0.55;
#else
    if (splash ? alpha < 0.025 : (tex.a < alphaTestRef || alpha < 0.004)) discard;
#endif
#endif

    vec3 albedoSrgb = tex.rgb * vColor.rgb;
#ifdef GBUFFER_ENTITY
    albedoSrgb = mix(albedoSrgb, entityColor.rgb, entityColor.a);
#endif
    vec3 albedoLinear = srgbToLinear(albedoSrgb);
    float viewDist = length(vFeetPos);
    vec3 viewDir = vFeetPos / max(viewDist, 1e-4);

#ifdef FORWARD_VERTEX_LIT
    vec3 lit = albedoLinear * vVertexLight;
    // Subtle self-glow for bright particles (flames/sparks/enchant)
    if (!splash && vLm.x > 0.85 && luminance(albedoLinear) > 0.35) {
        lit += albedoLinear * 1.1;
    }
  #if defined(DIMENSION_NETHER)
    lit = mix(lit, getNetherFogAndSkyColor(fogColor), netherFogAmount(viewDist, far));
  #elif defined(DIMENSION_END)
    lit = mix(lit, evalEndFogColor(viewDir), endFogAmount(viewDist));
  #else
    AtmosphereState atmo = unpackAtmosphereVaryings(
        vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect,
        vAtmoAmbSky, vAtmoAmbGround, vAtmoSunDir, vAtmoShadowDir
    );
#ifdef RAIN_SPLASHES
    if (splash) lit *= rainWaterTint(atmo);
#endif
    lit = applyOverworldMediumAndFog(
        lit, viewDir, vFeetPos, viewDist, far, atmo, cameraPosition.y,
        overworldAirFogExposure(vLm.y, eyeBrightnessSmooth.y),
        isEyeInWater, eyeBrightnessSmooth, nightVision, blindness, darknessFactor
    );
  #endif
#else
    LightingInputs lin;
    lin.albedoLinear = albedoLinear;
#ifdef FORWARD_WEATHER
    // Rain/snow drops have subtle vertical shading rather than harsh cube face normal
    lin.worldNormal = vec3(0.0, 1.0, 0.0);
#else
    vec3 n = safeNormalize(vWorldNormal, vec3(0.0, 1.0, 0.0));
    if (!gl_FrontFacing) {
        n = -n;
    }
    lin.worldNormal = n;
#endif
    lin.feetPos = vFeetPos;
    lin.viewDir = viewDir;
    lin.skyLight = vLm.y;
    lin.blockLight = vLm.x;
#ifdef GBUFFER_ENTITY
    lin.matId = MAT_DEFAULT;
    applyItemEmission(lin.matId, lin.blockLight, lin.albedoLinear, tex.rgb, vUv, droppedItemPalette(), frameTimeCounter);
#elif defined(FORWARD_HAND)
    lin.matId = MAT_HAND;
#else
    lin.matId = MAT_DEFAULT;
#endif
    lin.handLightLevel = getHandLightLevel();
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
    AtmosphereState atmo = unpackAtmosphereVaryings(
        vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect,
        vAtmoAmbSky, vAtmoAmbGround, vAtmoSunDir, vAtmoShadowDir
    );
  #ifdef FORWARD_WEATHER
    float skyVis = diffuseSkylightVisibility(vLm.y);
    float skyLightMask = directSkylightVisibility(vLm.y);
    vec3 weatherLight = atmo.ambientSkyColor * (skyVis * 1.35)
                      + atmo.directLightColor * (0.50 * skyLightMask)
                      + evalBlockLight(vLm.x, vFeetPos)
                      + evalDynamicHandlight(vFeetPos, vec3(0.0, 1.0, 0.0), lin.handLightLevel)
                      + vec3(0.198, 0.242, 0.308) * nightVision;
#ifdef ROUNDED_RAIN
    if (!snow) albedoLinear *= rainWaterTint(atmo);
#endif
    vec3 lit = albedoLinear * weatherLight;
  #else
    #ifdef FORWARD_SHADOWS
    #ifdef FORWARD_HAND
    lin.shadowFactor = smoothstep(0.40, 0.95, vLm.y);
    #else
    float NdotL = dot(lin.worldNormal, atmo.shadowLightDir);
    if (atmo.shadowFade <= 0.001 || NdotL <= 0.0) {
        lin.shadowFactor = 0.0;
    } else {
        lin.shadowFactor = sampleShadowMap(
            shadowtex0,
            shadowtex1,
            vShadowClip,
            lin.worldNormal,
            NdotL,
            mat3(vShadowC0, vShadowC1, vShadowC2),
            shadowDistance, viewDist,
            float(shadowMapResolution),
            gl_FragCoord.xy,
            atmo.shadowFade,
            atmo.rainStrength,
            vLm.y,
            false
        );
    }
    #endif
    #else
    lin.shadowFactor = 1.0; // Skip shadow read on particles for speed
    #endif
    vec3 lit = shadeOverworldSurface(lin, atmo, GLOSS_GLASS, isEyeInWater == 1, cameraPosition.y + vFeetPos.y);

    // Subtle self-glow for bright particles (flames/sparks/enchant)
    if (vLm.x > 0.85 && luminance(albedoLinear) > 0.35) {
        lit += albedoLinear * 1.1;
    }
  #endif

    lit = applyOverworldMediumAndFog(
        lit, viewDir, vFeetPos, viewDist, far, atmo, cameraPosition.y,
        overworldAirFogExposure(vLm.y, eyeBrightnessSmooth.y),
        isEyeInWater, eyeBrightnessSmooth, nightVision, blindness, darknessFactor
    );
#endif
#endif // !FORWARD_VERTEX_LIT

#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
    float blind = clamp01(max(blindness, darknessFactor));
    lit *= mix(1.0, exp(-viewDist * 0.18), blind);
#endif

#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
    lit = cloudSurface(lit, viewDir, viewDist, atmo);
#endif
    outColor0 = vec4(max(lit, vec3(0.0)), alpha);
}

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_FORWARD_COMMON_GLSL
