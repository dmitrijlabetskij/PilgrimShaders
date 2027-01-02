#ifndef LIB_WATER_GLSL
#define LIB_WATER_GLSL

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/noise.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/lighting.glsl"

// =============================================================================
// Clean MakeUp-UltraFast-Inspired Water Shader
// - Dual-scrolling anisotropic value-noise gradient ripples (0 normal textures)
// - Distance-only water turbidity (air distance before water surface excluded)
// - Light-intensity & light-tint driven water volume scattering
// - Analytical sky/cloud/sun/moon Fresnel reflections + 2-lobe specular glint
// =============================================================================

// MakeUp-UltraFast-inspired silky multi-angle C2 ripples (3 rotated torus layers, 0 textures)
vec3 calcWaterNormal(
    vec3 worldPosMod64,
    vec3 baseNormal,
    float viewDist,
    float timeSec,
    float rainStrength
) {
    float flatWeight = clamp01(abs(baseNormal.y));
    if (flatWeight < 0.1) {
        return baseNormal;
    }

    // Three rotated coordinate frames whose 64-block shifts land on exact integer period multiples
    const mat2 m1 = mat2(0.50,  0.25, -0.25, 0.50); // +26.6 deg, period 16
    const mat2 m2 = mat2(1.00, -0.50,  0.50, 1.00); // -26.6 deg, period 32
    const mat2 m3 = mat2(1.50,  1.00, -1.00, 1.50); // +33.7 deg, period 32

    vec2 p1 = m1 * worldPosMod64.xz + vec2(0.28, 0.16) * timeSec;
    vec3 w1 = valueNoise2DGradAniso(p1, ivec2(15, 15), ivec2(11, 29), 0);

    vec2 p2 = m2 * worldPosMod64.xz + vec2(-0.34, 0.24) * timeSec;
    vec3 w2 = valueNoise2DGradAniso(p2, ivec2(31, 31), ivec2(73, 137), 16);

    vec2 g3 = vec2(0.0);
    if (viewDist < 128.0) {
        vec2 p3 = m3 * worldPosMod64.xz + vec2(0.46, -0.38) * timeSec;
        vec3 w3 = valueNoise2DGradAniso(p3, ivec2(31), ivec2(191, 59), 48);
        float fade = (1.0 - smoothstep(80.0, 128.0, viewDist)) / (1.0 + viewDist * 0.036);
        g3 = vec2(dot(m3[0], w3.yz), dot(m3[1], w3.yz)) * fade;
    }
    float rainBoost = 1.0 + 0.55 * rainStrength;
    float distDamp = 1.0 / (1.0 + max(viewDist - 32.0, 0.0) * 0.0085);

    vec2 g1 = vec2(dot(m1[0], w1.yz), dot(m1[1], w1.yz));
    vec2 g2 = vec2(dot(m2[0], w2.yz), dot(m2[1], w2.yz));
    vec2 totalGrad = (g1 * 0.12 + g2 * 0.055 + g3 * 0.022) * (rainBoost * flatWeight * distDamp);

    return normalize(vec3(-totalGrad.x, baseNormal.y, -totalGrad.y));
}

vec4 shadeOverworldWater(
    vec3 baseWaterLinear,
    vec3 worldPosMod64,
    vec3 baseNormal,
    vec3 feetPos,
    vec3 viewDir,
    float viewDist,
    vec3 cameraPos,
    float skyLight,
    float blockLight,
    float shadowFactor,
    float waterPathDist,
    bool eyeInWater,
    float handLightLevel,
    float nightVision,
    AtmosphereState atmo,
    float timeSec,
    CelestialProjection celestialProjection,
    out vec3 outWaterNormal
) {
    vec3 N = calcWaterNormal(worldPosMod64, baseNormal, viewDist, timeSec, atmo.rainStrength);
    if (eyeInWater) {
        N = -N;
    }
    outWaterNormal = N;

    vec3 V = -viewDir;
    float NdotV = max(dot(N, V), 0.03);
    float fresnel = fresnelSchlick(NdotV, 0.02);

    // Turbidity strictly from distance inside water (air path excluded)
    float absorptionRate = eyeInWater ? 0.11 : 0.17;
    float depthAlpha = 1.0 - exp(-max(waterPathDist, 0.0) * absorptionRate);
    depthAlpha = clamp(depthAlpha, eyeInWater ? 0.02 : 0.05, 0.94);

    // Physical water fill driven by active light intensity & tint (day/sunset/night/shadow/torch)
    float skyVis = diffuseSkylightVisibility(skyLight);
    float skyLightMask = directSkylightVisibility(skyLight);
    float shadow = mix(1.0, shadowFactor, atmo.shadowFade) * skyLightMask;
    float NdotL = clamp01(dot(N, atmo.shadowLightDir));

    vec3 directWater  = atmo.directLightColor * ((0.18 + 0.82 * NdotL) * shadow);
    vec3 ambientWater = mix(atmo.ambientGroundColor, atmo.ambientSkyColor, 0.72) * (skyVis * 1.35);
    vec3 placedWater  = evalBlockLight(blockLight, feetPos);
    vec3 heldWater    = evalDynamicHandlight(feetPos, N, handLightLevel);
    vec3 torchWater   = placedWater + heldWater;
    if (nightVision > 0.01) {
        ambientWater += vec3(0.31, 0.415, 0.50) * nightVision;
    }
    vec3 waterIrradiance = directWater + ambientWater + torchWater;

    // Keep the biome tint, with more neutral shallows and a light blue cast at depth.
    vec3 waterTint = mix(baseWaterLinear, vec3(luminance(baseWaterLinear)), 0.32);
    vec3 biomeShallow = waterTint * vec3(0.92, 0.97, 0.99);
    vec3 biomeDeep = waterTint * vec3(0.16, 0.28, 0.37);
    vec3 waterAlbedo  = mix(biomeShallow, biomeDeep, depthAlpha);
    vec3 waterFill    = waterAlbedo * waterIrradiance;

    // Match the underwater fog chromaticity while retaining local light intensity.
    vec3 mediumTint = vec3(1.0);
    if (!eyeInWater) {
        mediumTint = waterMediumTint(atmo);
        waterFill = luminance(waterFill) * mediumTint;
    }

    // Physical Fresnel sky/cloud/sun/moon reflection (plus subtle cave wet reflection indoors)
    float openSkyWater = smoothstep(0.935, 0.995, skyLight);
    vec3 skyReflColor = vec3(0.0);
    if (eyeInWater) {
        if (skyVis > 0.0) {
            skyReflColor = (atmo.ambientSkyColor * skyVis + atmo.directLightColor * (0.20 * shadow)) * vec3(0.16, 0.38, 0.52);
        }
    } else if (skyVis > 0.0 && openSkyWater > 0.001) {
        vec3 reflDir = reflect(viewDir, N);
        if (reflDir.y < 0.0) {
            reflDir.y = -reflDir.y * 0.35 + 0.01;
            reflDir = normalize(reflDir);
        }
        celestialProjection.forward = reflect(celestialProjection.forward, N);
        skyReflColor = evalWaterReflectionSky(reflDir, cameraPos + feetPos, atmo, timeSec, celestialProjection) * skyVis;
        // Soften the blue sky cast while keeping cloud and sun highlights.
        vec3 reflectionTint = mix(vec3(1.0), mediumTint, 0.40);
        skyReflColor = mix(skyReflColor, luminance(skyReflColor) * reflectionTint, 0.72);
    }
    vec3 caveRefl = (placedWater * 0.55 + heldWater * 0.45 + ambientWater * 0.85) * vec3(0.72, 0.84, 0.94);
    vec3 reflColor = eyeInWater ? skyReflColor : mix(caveRefl, skyReflColor, openSkyWater);

    float detail = GLOSS_WATER * weatherSunDetail(atmo.rainStrength);
    vec3 sunSparkle = vec3(0.0);
    if (detail > 0.0 && (eyeInWater || openSkyWater > 0.001)) {
        // 2-lobe analytical sun/moon specular highlight (squarings avoid pow())
        vec3 H = safeNormalize(atmo.shadowLightDir + V, vec3(0.0));
        float NdotH = clamp01(dot(N, H));
        float h2 = NdotH * NdotH;
        float h4 = h2 * h2;
        float h8 = h4 * h4;
        float h16 = h8 * h8;
        float h32 = h16 * h16;
        float h64 = h32 * h32;
        float h512 = h64 * h64;
        h512 = h512 * h512;
        h512 = h512 * h512;

        float specStrength = shadow * (1.0 - 0.88 * atmo.rainStrength) * (eyeInWater ? 0.35 : openSkyWater);
        sunSparkle = atmo.directLightColor * ((h64 * 0.12 + h512 * 3.0) * specStrength * detail);
    }

    vec3 localSparkle = vec3(0.0);
    if (GLOSS_WATER > 0.0) {
        float vDot = clamp01(dot(N, V));
        float v2 = vDot * vDot;
        float v4 = v2 * v2;
        float v8 = v4 * v4;
        float v16 = v8 * v8;
        float v128 = v16 * v16;
        v128 = v128 * v128;
        v128 = v128 * v128;
        localSparkle += heldWater * ((v16 * 0.22 + v128 * 1.15) * GLOSS_WATER);

        vec3 pHalf = safeNormalize(V + vec3(0.0, 0.45, 0.0), N);
        float pDot = clamp01(dot(N, pHalf));
        float p2 = pDot * pDot;
        float p4 = p2 * p2;
        float p8 = p4 * p4;
        float p16 = p8 * p8;
        float p64 = p16 * p16;
        p64 = p64 * p64;
        localSparkle += placedWater * ((p16 * 0.14 + p64 * 0.65) * GLOSS_WATER);
    }

    // Energy-conserving OpenGL SRC_ALPHA / ONE_MINUS_SRC_ALPHA blend compensation
    float reflFresnel = eyeInWater ? fresnel : mix(fresnel * 0.55, fresnel, openSkyWater);
    float effectiveAlpha = clamp(1.0 - (1.0 - depthAlpha) * (1.0 - reflFresnel), 0.05, 0.98);
    vec3 outRgb = ((1.0 - reflFresnel) * depthAlpha * waterFill + reflFresnel * reflColor + sunSparkle + localSparkle) / effectiveAlpha;
    return vec4(max(outRgb, vec3(0.0)), effectiveAlpha);
}

vec4 shadeOverworldWater(
    vec3 baseWaterLinear,
    vec3 worldPosMod64,
    vec3 baseNormal,
    vec3 feetPos,
    vec3 viewDir,
    float viewDist,
    vec3 cameraPos,
    float skyLight,
    float blockLight,
    float shadowFactor,
    float waterPathDist,
    bool eyeInWater,
    float handLightLevel,
    float nightVision,
    AtmosphereState atmo,
    float timeSec,
    CelestialProjection celestialProjection
) {
    vec3 unusedNormal;
    return shadeOverworldWater(
        baseWaterLinear, worldPosMod64, baseNormal, feetPos, viewDir, viewDist,
        cameraPos, skyLight, blockLight, shadowFactor, waterPathDist, eyeInWater,
        handLightLevel, nightVision, atmo, timeSec, celestialProjection, unusedNormal
    );
}

#endif // LIB_WATER_GLSL
