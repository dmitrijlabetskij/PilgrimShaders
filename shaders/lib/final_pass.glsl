#ifndef LIB_FINAL_PASS_GLSL
#define LIB_FINAL_PASS_GLSL

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/noise.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/tonemap.glsl"
#include "/lib/iris_compat.glsl"

#ifdef GOD_RAYS
#if !defined(RAY_PASS) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#define RESOLVE_RAYS
#endif
#endif

#if defined(FXAA) && !defined(RAY_PASS)
#define USE_FXAA
#endif

#if defined(VERTEX_SHADER)
#ifdef RESOLVE_RAYS
flat out int vAirRaysActive;
flat out vec3 vSunDir;
#endif

in vec3 vaPosition;

uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;

#if defined(RAY_PASS) || defined(RESOLVE_RAYS) || defined(USE_FXAA)
uniform mat4 gbufferProjectionInverse;
flat out vec2 vDepthCoeff;
#endif
#if defined(RAY_PASS) || defined(RESOLVE_RAYS)
uniform mat4 gbufferModelViewInverse;
uniform vec3 sunPosition;
uniform vec3 shadowLightPosition;
uniform float rainStrength;

out vec3 vWorldRay;
#ifdef RAY_PASS
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform int isEyeInWater;
#include "/lib/cloud_resolve.glsl"
#endif
#endif

#if defined(RAY_PASS)
uniform mat4 gbufferProjection;

out vec2 vScreenUV;
flat out vec2 vSunScreenUV;
flat out float vSunScreenValid;
flat out vec3 vSunDir;
flat out vec3 vDirectColor;
flat out vec3 vMieColor;
flat out float vRainStrength;
#endif

void main() {
    vec4 clipPos = projectionMatrix * modelViewMatrix * vec4(vaPosition, 1.0);
#if defined(RAY_PASS) || defined(RESOLVE_RAYS) || defined(USE_FXAA)
    vec2 ndcXY = clipPos.xy / clipPos.w;
    vDepthCoeff = vec2(
        2.0 * gbufferProjectionInverse[2][3],
        gbufferProjectionInverse[3][3] - gbufferProjectionInverse[2][3]
    );
#endif
#if defined(RAY_PASS) || defined(RESOLVE_RAYS)
    vec3 viewRay = vec3(
        ndcXY.x * gbufferProjectionInverse[0][0],
        ndcXY.y * gbufferProjectionInverse[1][1],
        -1.0
    );
    vWorldRay = mat3(gbufferModelViewInverse) * viewRay;
#endif

#if defined(RAY_PASS)
    vec3 sunDir = viewDirToWorld(sunPosition, gbufferModelViewInverse);
    vec3 shadowDir = viewDirToWorld(shadowLightPosition, gbufferModelViewInverse);
    AtmosphereState atmo = buildAtmosphere(sunDir, shadowDir, rainStrength);
#ifdef CLOUD_IMMERSION
    vCloudFog = cameraCloudFog(atmo);
#endif
    vScreenUV = ndcXY * 0.5 + 0.5;
    vSunDir       = atmo.sunDir;
    vDirectColor  = atmo.directLightColor;
    vMieColor     = atmo.mieColor;
    vRainStrength = atmo.rainStrength;

    // Project view-space sun position once per vertex (4 quad vertices) for screen-space god rays
    vec3 sunView = safeNormalize(sunPosition, vec3(0.0, 1.0, 0.0)) * 100.0;
    vec4 sunClip = gbufferProjection * vec4(sunView, 1.0);
    vSunScreenValid = (sunClip.w > 0.08) ? 1.0 : 0.0;
    vSunScreenUV = (sunClip.xy / max(sunClip.w, 0.08)) * 0.5 + 0.5;
#endif
#ifdef RESOLVE_RAYS
    vec3 sunWorld = viewDirToWorld(sunPosition, gbufferModelViewInverse);
    vSunDir = sunWorld;
    vAirRaysActive = int(sunPosition.z < 0.0 && sunWorld.y > -0.04
                         && weatherSunDetail(rainStrength) > 0.0);
#endif
    gl_Position = clipPos;
}

#elif defined(FRAGMENT_SHADER)

uniform sampler2D colortex0;
uniform int isEyeInWater;
#if defined(RAY_PASS) || defined(RESOLVE_RAYS) || defined(USE_FXAA)
uniform sampler2D depthtex0;
flat in vec2 vDepthCoeff;
#endif
#if defined(RAY_PASS) || defined(RESOLVE_RAYS)
uniform vec3 cameraPosition;
uniform float blindness;
uniform float darknessFactor;

in vec3 vWorldRay;


float rayDistanceFromDepth(float depth, float rayLenWorld) {
    if (depth >= 0.999999) {
        return 1e5;
    }
    return rayLenWorld / (vDepthCoeff.x * depth + vDepthCoeff.y);
}
#endif

#if defined(RAY_PASS)
uniform float frameTimeCounter;
#include "/lib/cloud_resolve.glsl"
uniform sampler2D depthtex1;
uniform ivec2 eyeBrightness;
uniform ivec2 eyeBrightnessSmooth;

in vec2 vScreenUV;
flat in vec2 vSunScreenUV;
flat in float vSunScreenValid;
flat in vec3 vSunDir;
flat in vec3 vDirectColor;
flat in vec3 vMieColor;
flat in float vRainStrength;

// 3D volumetric underwater shafts: projects points along viewDir up through
// Snell-refracted water waves (avoids polar radial wheel stripes).
float evalUnderwaterColumns(vec3 viewDir, float maxDist, float jitter) {
    float marchLimit = min(maxDist, 30.0);
    if (marchLimit <= 2.2) {
        return 0.0;
    }

    // Snell refraction in water (IOR 1.333 => n_air/n_water = 0.75)
    float sinAir2 = max(1.0 - vSunDir.y * vSunDir.y, 0.0);
    float cosWater = sqrt(max(1.0 - 0.5625 * sinAir2, 0.4375));
    vec2 sunSlope = (vSunDir.xz * 0.75) / cosWater;

    const int STEPS = 5;
    float invSteps = 1.0 / float(STEPS);
    float beamSum = 0.0;
    float weightSum = 0.0;

    for (int i = 0; i < STEPS; ++i) {
        float t = (float(i) + jitter) * invSteps;
        float d = 1.8 + t * t * 28.2;
        if (d >= marchLimit) {
            break;
        }
        vec3 sampleWorld = cameraPosition + viewDir * d;
        vec2 waveUV = (sampleWorld.xz - sampleWorld.y * sunSlope) * 0.22;

        float n1 = valueNoise2D(waveUV + vec2(frameTimeCounter * 0.14, frameTimeCounter * 0.08));
        float n2 = valueNoise2D(waveUV * 1.9 + vec2(-frameTimeCounter * 0.10, frameTimeCounter * 0.13));
        float column = smoothstep(0.42, 0.84, n1 * 0.65 + n2 * 0.35);

        float stepFade = smoothstep(1.8, 5.5, d) * (1.0 - t) * clamp01((marchLimit - d) * 0.25);
        beamSum += column * stepFade;
        weightSum += stepFade;
    }

    return beamSum / max(weightSum, 0.25);
}

float evalScreenOcclusionShafts(bool underwater, float maxSpan, float jitter) {
    const int GOD_RAY_STEPS = 8;
    vec2 rayToSun = vSunScreenUV - vScreenUV;
    float rayLen = length(rayToSun);
    vec2 stepUV = rayToSun * (min(rayLen, maxSpan) / max(rayLen, 1e-4)) / float(GOD_RAY_STEPS);

    float accum = 0.0;
    float weightSum = 0.0;
    float decay = 1.0;

    for (int i = 0; i < GOD_RAY_STEPS; ++i) {
        vec2 sampleUV = clamp(vScreenUV + stepUV * (float(i) + jitter), vec2(0.001), vec2(0.999));
        float d = underwater
            ? textureLod(depthtex1, sampleUV, 0.0).r
            : textureLod(depthtex0, sampleUV, 0.0).r;
        accum += step(0.999999, d) * decay;
        weightSum += decay;
        decay *= 0.80;
    }

    return accum / max(weightSum, 1e-4);
}

vec3 evalScreenSpaceGodRays(vec3 viewDir, ivec2 texel) {
    if (isEyeInWater > 1) {
        return vec3(0.0);
    }

    float sunVis = smoothstep(-0.04, 0.14, vSunDir.y)
                 * (1.0 - 0.85 * vRainStrength)
                 * (1.0 - clamp01(max(blindness, darknessFactor)));
    bool underwater = (isEyeInWater == 1);
    if (underwater) {
        sunVis *= underwaterSkyVisibility(eyeBrightness.y);
    } else {
        sunVis *= directSkylightVisibility(float(eyeBrightnessSmooth.y) / 240.0)
                * weatherSunDetail(vRainStrength);
    }
    if (sunVis <= 0.001) {
        return vec3(0.0);
    }

    float sunDot = dot(viewDir, vSunDir);
    float minDot = underwater ? -0.15 : 0.18;
    if (sunDot <= minDot) {
        return vec3(0.0);
    }

    float jitter = ign(gl_FragCoord.xy);
    float rayLenWorld = length(vWorldRay);

    if (underwater) {
        float opaqueDist = rayDistanceFromDepth(texelFetch(depthtex1, texel, 0).r, rayLenWorld);
        float distMask   = smoothstep(0.8, 10.0, opaqueDist);
        if (distMask <= 0.001) {
            return vec3(0.0);
        }

        // Clamping by surfDist keeps 3D wave shafts strictly underneath the water surface
        float surfDist = rayDistanceFromDepth(texelFetch(depthtex0, texel, 0).r, rayLenWorld);
        float columns = evalUnderwaterColumns(viewDir, min(opaqueDist, surfDist), jitter);
        float shadowMask = 1.0;
        if (vSunScreenValid > 0.5 && sunDot > 0.18) {
            float shafts = evalScreenOcclusionShafts(true, 0.44, jitter);
            // Fade in occlusion to avoid a visible arc at the angular cutoff.
            float occlusionWeight = smoothstep(0.18, 0.42, sunDot);
            shadowMask = mix(1.0, mix(0.32, 1.0, shafts), occlusionWeight);
        }

        float halo = smoothstep(0.05, 0.90, sunDot);
        halo *= halo;
        float shaftWeight = columns * smoothstep(-0.15, 0.55, sunDot);

        vec3 uwTint = vDirectColor * vec3(0.085, 0.34, 0.48);
        return uwTint * ((halo * 0.42 + shaftWeight * 0.68) * 0.24 * shadowMask * sunVis);
    }

    if (vSunScreenValid <= 0.5) {
        return vec3(0.0);
    }

    float viewDist = rayDistanceFromDepth(texelFetch(depthtex0, texel, 0).r, rayLenWorld);
    float distMask = smoothstep(1.5, 20.0, viewDist);
    if (distMask <= 0.001) {
        return vec3(0.0);
    }

    float cone = smoothstep(0.18, 0.82, sunDot);
    cone *= cone;
    float shafts = evalScreenOcclusionShafts(false, 0.54, jitter);

    float golden = 1.0 - smoothstep(0.08, 0.45, max(vSunDir.y, 0.0));
    vec3 airTint = mix(
        vDirectColor * vec3(1.0, 0.96, 0.88),
        vMieColor * 1.15 + vDirectColor * 0.35,
        0.45 + 0.35 * golden
    );
#ifdef CLOUD_IMMERSION
    airTint *= 1.0 - cloudOpacity(viewDir, viewDist);
#endif
    return airTint * (0.050 * cone * shafts * sunVis);
}
#endif


#ifdef RAY_PASS
/* RENDERTARGETS: 6 */
/*
const int colortex6Format = R11F_G11F_B10F;
*/
const bool colortex6Clear = false;
layout(location = 0) out vec4 outRays;
void main() {
    ivec2 texel = ivec2(vScreenUV * vec2(textureSize(depthtex0, 0)));
    outRays = vec4(evalScreenSpaceGodRays(normalize(vWorldRay), texel), 1.0);
}
#else
#ifdef RESOLVE_RAYS
flat in int vAirRaysActive;
flat in vec3 vSunDir;
uniform sampler2D colortex6;
uniform sampler2D depthtex1;

vec3 resolveSunRays(vec2 uv, float rayLen) {
    if (isEyeInWater == 0 && (vAirRaysActive == 0 || dot(vWorldRay, vSunDir) <= 0.14 * rayLen)) {
        return vec3(0.0);
    }
    if (isEyeInWater != 0)
        return textureLod(colortex6, uv, 0.0).rgb;

    // Four bilinear taps smooth the jittered shaft mask before the full-res
    // distance test. Scene colour, sun disc and underwater caustics stay sharp.
    vec2 d = vec2(0.75) / vec2(textureSize(colortex6, 0));
    vec2 e = vec2(d.x, -d.y);
    return 0.25 * (textureLod(colortex6, uv + d, 0.0).rgb
                 + textureLod(colortex6, uv - d, 0.0).rgb
                 + textureLod(colortex6, uv + e, 0.0).rgb
                 + textureLod(colortex6, uv - e, 0.0).rgb);
}
#endif
#ifdef USE_FXAA
float fxaaLuma(vec3 c) {
    float l = max(luminance(c), 0.0);
    return sqrt(l / (1.0 + l));
}

// Distance-adaptive perceptual-luma FXAA 3.11: gentle up close, stronger at distance.
vec3 sampleFxaa(vec2 uv, vec2 invRes, float depth) {
    float linearZ = (depth >= 0.999999) ? float(FXAA_FAR_DIST) : (1.0 / max(vDepthCoeff.x * depth + vDepthCoeff.y, 1e-6));
    float span = max(float(FXAA_FAR_DIST) - float(FXAA_NEAR_DIST), 1.0);
    float t = clamp01((linearZ - float(FXAA_NEAR_DIST)) / span);
    float smoothT = t * t * (3.0 - 2.0 * t);
    float distFactor = pow(max(smoothT, 1e-5), float(FXAA_CURVE)) * step(1e-5, smoothT);
    float strength = mix(float(FXAA_NEAR_STRENGTH), float(FXAA_FAR_STRENGTH), distFactor);

    vec3 rgbM = textureLod(colortex0, uv, 0.0).rgb;
    if (strength <= 0.001) {
        return rgbM;
    }
    float edgeThresh = mix(0.18, 0.063, strength);
    float subpixCap = 0.80 * strength * strength;
    float edgeScale = mix(0.35, 1.00, strength);
    float lumaM = fxaaLuma(rgbM);
    float lumaN = fxaaLuma(textureLod(colortex0, uv + vec2(0.0, invRes.y), 0.0).rgb);
    float lumaS = fxaaLuma(textureLod(colortex0, uv - vec2(0.0, invRes.y), 0.0).rgb);
    float lumaE = fxaaLuma(textureLod(colortex0, uv + vec2(invRes.x, 0.0), 0.0).rgb);
    float lumaW = fxaaLuma(textureLod(colortex0, uv - vec2(invRes.x, 0.0), 0.0).rgb);

    float lumaMin = min(lumaM, min(min(lumaN, lumaS), min(lumaE, lumaW)));
    float lumaMax = max(lumaM, max(max(lumaN, lumaS), max(lumaE, lumaW)));
    float lumaRange = lumaMax - lumaMin;
    if (lumaRange < max(0.0312, lumaMax * edgeThresh)) {
        return rgbM;
    }

    float lumaNW = fxaaLuma(textureLod(colortex0, uv + vec2(-invRes.x, invRes.y), 0.0).rgb);
    float lumaNE = fxaaLuma(textureLod(colortex0, uv + vec2(invRes.x, invRes.y), 0.0).rgb);
    float lumaSW = fxaaLuma(textureLod(colortex0, uv + vec2(-invRes.x, -invRes.y), 0.0).rgb);
    float lumaSE = fxaaLuma(textureLod(colortex0, uv + vec2(invRes.x, -invRes.y), 0.0).rgb);

    float lumaNS = lumaN + lumaS;
    float lumaEW = lumaE + lumaW;
    float edgeH = abs(lumaNW + lumaNE - 2.0 * lumaN) + 2.0 * abs(lumaEW - 2.0 * lumaM) + abs(lumaSW + lumaSE - 2.0 * lumaS);
    float edgeV = abs(lumaNW + lumaSW - 2.0 * lumaW) + 2.0 * abs(lumaNS - 2.0 * lumaM) + abs(lumaNE + lumaSE - 2.0 * lumaE);
    bool isHorizontal = edgeH >= edgeV;

    float luma1 = isHorizontal ? lumaS : lumaW;
    float luma2 = isHorizontal ? lumaN : lumaE;
    float grad1 = abs(luma1 - lumaM);
    float grad2 = abs(luma2 - lumaM);
    bool is1Steeper = grad1 >= grad2;
    float gradScaled = 0.25 * max(grad1, grad2);

    float stepLength = isHorizontal ? invRes.y : invRes.x;
    float lumaLocalAvg = is1Steeper ? 0.5 * (luma1 + lumaM) : 0.5 * (luma2 + lumaM);
    if (is1Steeper) stepLength = -stepLength;

    vec2 normalStep = isHorizontal ? vec2(0.0, stepLength) : vec2(stepLength, 0.0);
    vec2 tangentStep = isHorizontal ? vec2(invRes.x, 0.0) : vec2(0.0, invRes.y);
    vec2 edgeUV = uv + 0.5 * normalStep;

    vec2 uv1 = edgeUV - tangentStep;
    vec2 uv2 = edgeUV + tangentStep;
    float lumaEnd1 = fxaaLuma(textureLod(colortex0, uv1, 0.0).rgb) - lumaLocalAvg;
    float lumaEnd2 = fxaaLuma(textureLod(colortex0, uv2, 0.0).rgb) - lumaLocalAvg;
    bool reached1 = abs(lumaEnd1) >= gradScaled;
    bool reached2 = abs(lumaEnd2) >= gradScaled;

    const float STEP_SIZES[6] = float[6](1.0, 1.5, 2.0, 2.0, 4.0, 8.0);
    for (int i = 1; i < 6 && !(reached1 && reached2); ++i) {
        if (!reached1) {
            uv1 -= tangentStep * STEP_SIZES[i];
            lumaEnd1 = fxaaLuma(textureLod(colortex0, uv1, 0.0).rgb) - lumaLocalAvg;
            reached1 = abs(lumaEnd1) >= gradScaled;
        }
        if (!reached2) {
            uv2 += tangentStep * STEP_SIZES[i];
            lumaEnd2 = fxaaLuma(textureLod(colortex0, uv2, 0.0).rgb) - lumaLocalAvg;
            reached2 = abs(lumaEnd2) >= gradScaled;
        }
    }

    float dist1 = isHorizontal ? (uv.x - uv1.x) : (uv.y - uv1.y);
    float dist2 = isHorizontal ? (uv2.x - uv.x) : (uv2.y - uv.y);
    bool isDir1 = dist1 < dist2;
    float distMin = min(dist1, dist2);
    float spanLength = max(dist1 + dist2, 1e-6);
    bool goodSpan = ((isDir1 ? lumaEnd1 : lumaEnd2) < 0.0) != ((lumaM - lumaLocalAvg) < 0.0);
    float edgeOffset = goodSpan ? (0.5 - distMin / spanLength) * edgeScale : 0.0;

    float lumaAvg = (2.0 * (lumaNS + lumaEW) + (lumaNW + lumaNE + lumaSW + lumaSE)) * (1.0 / 12.0);
    float subpix = clamp01(abs(lumaAvg - lumaM) / lumaRange);
    float subpixSmooth = (-2.0 * subpix + 3.0) * subpix * subpix;
    float subpixOffset = subpixSmooth * subpixSmooth * subpixCap;

    return textureLod(colortex0, uv + normalStep * max(edgeOffset, subpixOffset), 0.0).rgb;
}
#endif

layout(location = 0) out vec4 outColor;

void main() {
    if (isEyeInWater == 2) {
        // Vanilla lava fog in the final display color space.
        outColor = vec4(vec3(153.0, 25.0, 0.0) / 255.0, 1.0);
        return;
    }
    ivec2 texel = ivec2(gl_FragCoord.xy);
    vec2 invRes = 1.0 / vec2(textureSize(colortex0, 0));
    vec2 uv = gl_FragCoord.xy * invRes;
#ifdef USE_FXAA
    float sceneDepth = texelFetch(depthtex0, texel, 0).r;
    vec3 hdrColor = sampleFxaa(uv, invRes, sceneDepth);
#else
    vec3 hdrColor = texelFetch(colortex0, texel, 0).rgb;
#endif
#ifdef RESOLVE_RAYS
    if (isEyeInWater != 0 || vAirRaysActive != 0) {
        float rayLen = length(vWorldRay);
        vec3 rays = resolveSunRays(uv, rayLen);
        // Keep the distance mask at native resolution to avoid bleeding onto the hand and walls.
        if (any(greaterThan(rays, vec3(0.0)))) {
            bool underwater = isEyeInWater == 1;
#ifdef USE_FXAA
            float depth = underwater ? texelFetch(depthtex1, texel, 0).r : sceneDepth;
#else
            float depth = underwater ? texelFetch(depthtex1, texel, 0).r : texelFetch(depthtex0, texel, 0).r;
#endif
            float distanceToScene = rayDistanceFromDepth(depth, rayLen);
            hdrColor += rays * (underwater ? smoothstep(0.8, 10.0, distanceToScene)
                                           : smoothstep(1.5, 20.0, distanceToScene));
        }
    }
#endif
    vec3 finalSrgb = applyGradingAndTonemap(hdrColor, gl_FragCoord.xy);
    outColor = vec4(finalSrgb, 1.0);
}

#endif // RAY_PASS
#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_FINAL_PASS_GLSL
