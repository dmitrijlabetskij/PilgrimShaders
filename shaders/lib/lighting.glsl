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

vec3 evalDynamicHandlight(vec3 feetPos, vec3 worldNormal, float handLightLevel) {
#ifndef DYNAMIC_HANDLIGHT
    return vec3(0.0);
#else
    if (handLightLevel <= 0.01) {
        return vec3(0.0);
    }
    float distSq = dot(feetPos, feetPos);
    float radius = 14.0 * handLightLevel;
    if (distSq > radius * radius) {
        return vec3(0.0);
    }
    vec3 toEye = safeNormalize(-feetPos, vec3(0.0, 1.0, 0.0));
    float atten = 1.0 / (1.0 + 0.16 * distSq);
    float falloff = 1.0 - smoothstep(radius * 0.25, radius, sqrt(distSq));
    float wrapNdotL = 0.35 + 0.65 * max(dot(worldNormal, toEye), 0.0);
#ifdef COLORED_HANDLIGHT
    vec3 tint = handTint();
#else
    vec3 tint = vec3(1.02, 0.75, 0.44);
#endif
    return tint * (handLightLevel * atten * falloff * wrapNdotL * 0.95);
#endif
}

vec3 evalBlockLight(float blockLight, vec3 pos) {
    // Warm block light with a smooth falloff in linear space.
    float b = clamp01(blockLight);
    vec3 warmYellow = mix(vec3(1.00, 0.72, 0.42), vec3(1.05, 0.80, 0.52), b * b);
#ifdef USE_LIGHT_GRID
    if (dot(pos, pos) < float(COLOR_VIEW_DISTANCE * COLOR_VIEW_DISTANCE)) {
        vec4 tint = textureLod(pilgrimLightSampler, gridUV(pos), 0.0);
        float fade = gridFade(pos);
        if (tint.a > 0.05) {
            vec3 hue = tint.rgb / tint.a;
            float isLavaHue = smoothstep(0.82, 0.94, hue.r)
                            * (1.0 - smoothstep(0.24, 0.36, hue.g))
                            * (1.0 - smoothstep(0.06, 0.14, hue.b));
            b = max(b, 0.54 * tint.a * tint.a * isLavaHue * fade);
            warmYellow = mix(vec3(1.00, 0.72, 0.42), vec3(1.05, 0.80, 0.52), b * b);
        }
        warmYellow += (tint.rgb - warmYellow * tint.a) * fade;
    }
#endif
    float curve = b * b * (0.75 + 0.55 * b);
    return warmYellow * (curve * 0.95);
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
    vec3 placed = evalBlockLight(inData.blockLight, inData.feetPos);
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
            vec3 skyRefl = evalSkyGradient(reflDir, atmo) * diffuseSkylightVisibility(inData.skyLight);
            color += skyRefl * (fresnel * inData.gloss.x * (isBlueIce ? 1.05 : 0.75));
        }
    }
#endif

    // Specular highlight for metallic/gem/ice surfaces or outdoor rain-wet tops
    float wetness = atmo.rainStrength * smoothstep(0.65, 0.98, inData.skyLight) * clamp01(N.y);
    if (isSpecular || wetness > 0.05) {
        vec3 H = safeNormalize(L + V, vec3(0.0));
        float specPow = isSpecular ? 48.0 : 28.0;
        float specStrength = isSpecular ? 0.55 * surfaceGloss : (0.35 * wetness);
        float NdotH = clamp01(dot(N, H));
        float fresnel = fresnelSchlick(clamp01(dot(N, V)), isSpecular ? 0.08 : 0.02);
        vec3 spec = atmo.directLightColor * (pow(NdotH, specPow) * shadow * specStrength);
        vec3 reflTint = isSpecular ? mix(vec3(1.0), inData.albedoLinear, 0.45) : vec3(1.0);
        vec3 skyRefl = mix(atmo.horizonColor, atmo.zenithColor, 0.5) * (fresnel * skyVis * (isSpecular ? 0.35 * surfaceGloss : 0.25 * wetness)) * reflTint;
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
