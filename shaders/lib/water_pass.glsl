#ifndef LIB_WATER_PASS_GLSL
#define LIB_WATER_PASS_GLSL

#if defined(FRAGMENT_SHADER) && defined(IRIS_FEATURE_CUSTOM_IMAGES) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#extension GL_ARB_shader_image_load_store : require
#define READ_ICE_BOUNDARIES
#endif

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/shadows.glsl"
#include "/lib/lighting.glsl"
#include "/lib/water.glsl"
#include "/lib/iris_compat.glsl"

#if defined(VERTEX_SHADER)

#include "/lib/waving.glsl"

in vec3 vaPosition;
in vec4 vaColor;
in vec3 vaNormal;
in vec2 vaUV0;
in ivec2 vaUV2;
in vec4 mc_Entity;

uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 textureMatrix;
uniform mat3 normalMatrix;
uniform vec3 chunkOffset;

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjectionInverse;
uniform mat4 shadowModelView;
uniform mat4 shadowProjection;
uniform vec3 cameraPosition;
uniform vec3 sunPosition;
uniform vec3 shadowLightPosition;
uniform float frameTimeCounter;
uniform float rainStrength;

out vec2 vUv;
out vec2 vLm;
out vec4 vColor;
out vec3 vWorldNormal;
out vec3 vFeetPos;
out float vWaterLinearZ;
flat out vec2 vDepthCoeff;
flat out float vIsWater;
flat out float vIsPortal;
flat out int vBlockId;
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
flat out vec4 vAtmoZenith;
flat out vec4 vAtmoHorizon;
flat out vec4 vAtmoMie;
flat out vec4 vAtmoDirect;
flat out vec4 vAtmoAmbSky;
flat out vec3 vAtmoAmbGround;
flat out vec3 vAtmoSunDir;
flat out vec3 vAtmoShadowDir;
flat out vec4 vShadowC0;
flat out vec4 vShadowC1;
flat out vec4 vShadowC2;
flat out vec4 vShadowC3;
#endif

void main() {
    vUv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    vLm = remapLightmap((TEXTURE_MATRIX_2 * vec4(vaUV2, 0.0, 1.0)).xy);
    vColor = vaColor;

    int blockId = int(mc_Entity.x + 0.5);
    vIsWater = (blockId == BLOCK_WATER) ? 1.0 : 0.0;
    vIsPortal = (blockId == BLOCK_PORTAL) ? 1.0 : 0.0;
    vBlockId = blockId;

    vec3 viewNormal = safeNormalize(normalMatrix * vaNormal, vec3(0.0, 1.0, 0.0));
    vWorldNormal = safeNormalize(mat3(gbufferModelViewInverse) * viewNormal, vec3(0.0, 1.0, 0.0));

    vec3 modelPos = vaPosition + chunkOffset;
    vec4 viewPos = modelViewMatrix * vec4(modelPos, 1.0);
    vec3 feetPos = (gbufferModelViewInverse * viewPos).xyz;

#ifdef WAVE_ANIMATION
    if (blockId == BLOCK_WATER) {
        vec3 worldMod64 = getWorldPosMod64(feetPos, cameraPosition);
        vec3 wave = calcWavingOffset(worldMod64, BLOCK_WATER, 1.0, frameTimeCounter, rainStrength);
        feetPos += wave;
        viewPos.xyz += mat3(gbufferModelView) * wave;
    }
#endif

    vFeetPos = feetPos;
    vWaterLinearZ = -viewPos.z;
    vDepthCoeff = vec2(
        2.0 * gbufferProjectionInverse[2][3],
        gbufferProjectionInverse[3][3] - gbufferProjectionInverse[2][3]
    );

#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
    vec3 sunDir = viewDirToWorld(sunPosition, gbufferModelViewInverse);
    vec3 shadowDir = viewDirToWorld(shadowLightPosition, gbufferModelViewInverse);
    AtmosphereState atmo = buildAtmosphere(sunDir, shadowDir, rainStrength);
    packAtmosphereVaryings(atmo, vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect, vAtmoAmbSky);
    vAtmoAmbGround = atmo.ambientGroundColor;
    vAtmoSunDir    = atmo.sunDir;
    vAtmoShadowDir = atmo.shadowLightDir;

    mat4 shadowVP = shadowProjection * shadowModelView;
    vShadowC0 = shadowVP[0];
    vShadowC1 = shadowVP[1];
    vShadowC2 = shadowVP[2];
    vShadowC3 = shadowVP[3];
#endif
    gl_Position = projectionMatrix * viewPos;
}

#elif defined(FRAGMENT_SHADER)

uniform sampler2D gtexture;
uniform sampler2D depthtex1;
uniform sampler2D colortex4;
#ifdef READ_ICE_BOUNDARIES
#include "/lib/ice_thickness.glsl"
layout(r32ui) uniform coherent readonly uimage3D iceBoundaryImage;
#endif

#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
uniform sampler2DShadow shadowtex0;
uniform sampler2D shadowtex1;
#endif

uniform vec3 cameraPosition;
uniform vec3 fogColor;
uniform float frameTimeCounter;
uniform float far;
uniform float nightVision;
uniform float blindness;
uniform float darknessFactor;
uniform int isEyeInWater;
uniform int heldBlockLightValue;
uniform int heldBlockLightValue2;

in vec2 vUv;
in vec2 vLm;
in vec4 vColor;
in vec3 vWorldNormal;
in vec3 vFeetPos;
in float vWaterLinearZ;
flat in vec2 vDepthCoeff;
flat in float vIsWater;
flat in float vIsPortal;
flat in int vBlockId;
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
flat in vec4 vAtmoZenith;
flat in vec4 vAtmoHorizon;
flat in vec4 vAtmoMie;
flat in vec4 vAtmoDirect;
flat in vec4 vAtmoAmbSky;
flat in vec3 vAtmoAmbGround;
flat in vec3 vAtmoSunDir;
flat in vec3 vAtmoShadowDir;
flat in vec4 vShadowC0;
flat in vec4 vShadowC1;
flat in vec4 vShadowC2;
flat in vec4 vShadowC3;
#endif

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor0;

vec4 composeTranslucent(vec3 color, float alpha) {
    color = max(color, vec3(0.0));
    if (vBlockId == BLOCK_ICE) {
        // Transmit the lit opaque scene without previously blended water ripples.
        vec3 opaqueScene = texelFetch(colortex4, ivec2(gl_FragCoord.xy), 0).rgb;
        return vec4(mix(opaqueScene, color, alpha), 1.0);
    }
    return vec4(color, alpha);
}

#ifdef READ_ICE_BOUNDARIES
uint readIceFaces(ivec3 cell) {
    return (imageLoad(iceBoundaryImage, iceFaceTexel(cell)).r >> iceFaceShift(cell)) & 63u;
}
#endif

float estimateIcePath(vec3 viewDir, vec3 baseNormal, float viewDist) {
    float cosine = clamp01(dot(baseNormal, -viewDir));
    float singleBlockPath = 1.0 / max(cosine, 0.60);
#ifdef READ_ICE_BOUNDARIES
    // Start just inside the entry face, in the same camera-relative block grid
    // used by the shadow pass. Unmarked interior cells can lie inside solid ice.
    vec3 pos = vFeetPos + fract(cameraPosition) + viewDir * 0.004;
    ivec3 cell = ivec3(floor(pos)) + ICE_GRID_ORIGIN;
    if (!iceGridContains(cell)) {
        return singleBlockPath;
    }
    int entryAxis = iceMajorAxis(baseNormal);
    uint faces = readIceFaces(cell);
    if ((faces & iceFaceBit(entryAxis, baseNormal[entryAxis] > 0.0)) == 0u) {
        return singleBlockPath;
    }

    float opaqueDepth = texelFetch(depthtex1, ivec2(gl_FragCoord.xy), 0).r;
    float limit = ICE_TRACE_DISTANCE;
    if (opaqueDepth < 0.999999) {
        float opaqueZ = 1.0 / max(vDepthCoeff.x * opaqueDepth + vDepthCoeff.y, 1e-6);
        float behindEntry = viewDist * max(opaqueZ / max(vWaterLinearZ, 1e-4) - 1.0, 0.0);
        limit = min(limit, max(behindEntry - 0.004, 0.0));
    }

    bvec3 positive = greaterThanEqual(viewDir, vec3(0.0));
    ivec3 stepAxis = ivec3(positive) * 2 - 1;
    vec3 delta = 1.0 / max(abs(viewDir), vec3(1e-6));
    vec3 nextPlane = mix(fract(pos), 1.0 - fract(pos), positive) * delta;
    float icePath = 0.0;
    float iceEntry = 0.0;
    float lastIcePlane = 0.0;
    bool insideIce = true;
    bool foundExit = false;

    for (int i = 0; i < ICE_MAX_CELLS; ++i) {
        int axis = nextPlane.x <= min(nextPlane.y, nextPlane.z) ? 0
                 : (nextPlane.y <= nextPlane.z ? 1 : 2);
        float distanceAlongRay = nextPlane[axis];
        if (distanceAlongRay >= limit) {
            if (insideIce && faces != 0u) {
                lastIcePlane = limit;
            }
            break;
        }

        if (insideIce) {
            if (faces != 0u) {
                lastIcePlane = distanceAlongRay;
            }
            if ((faces & iceFaceBit(axis, positive[axis])) != 0u) {
                icePath += distanceAlongRay - iceEntry;
                if (icePath >= ICE_MAX_PATH) {
                    return ICE_MAX_PATH;
                }
                insideIce = false;
                foundExit = true;
            }
        }

        cell[axis] += stepAxis[axis];
        if (!iceGridContains(cell)) {
            break;
        }
        faces = readIceFaces(cell);
        if ((faces & iceFaceBit(axis, !positive[axis])) != 0u) {
            // A new entry starts a separate ice interval. If the preceding
            // exit was culled, stop it at the last known ice cell.
            if (insideIce) {
                icePath += lastIcePlane - iceEntry;
                foundExit = true;
            }
            insideIce = true;
            iceEntry = distanceAlongRay;
            lastIcePlane = distanceAlongRay;
        }
        nextPlane[axis] += delta[axis];
    }

    if (insideIce) {
        icePath += lastIcePlane - iceEntry;
    }
    if (!foundExit) {
        icePath = max(icePath, min(singleBlockPath, limit));
    }
    return min(icePath + 0.004, ICE_MAX_PATH);
#else
    return singleBlockPath;
#endif
}

void main() {
    float viewDist = length(vFeetPos);
    vec3 viewDir = vFeetPos / max(viewDist, 1e-4);

    if (vIsPortal > 0.5) {
        vec4 tex = texture(gtexture, vUv);
        float baseAlpha = clamp01(tex.a * vColor.a);
        if (baseAlpha < 0.004) {
            discard;
        }

        // Detect animated spiral streaks vs dark void background
        float luma = dot(tex.rgb, vec3(0.299, 0.587, 0.114));
        float swirl = smoothstep(0.16, 0.50, luma);
        float core = smoothstep(0.46, 0.78, luma);

        // Noticeable translucent background veil (0.18) with dense, sharp spirals (up to 0.82)
        float portalAlpha = mix(0.18, 0.82, swirl) * baseAlpha;

        // Rich royal-violet palette: bright and high-contrast, without eye-straining neon glare
        vec3 bgTint = vec3(0.035, 0.003, 0.150);
        vec3 spiralColor = vec3(0.320, 0.028, 0.820);
        vec3 coreGlow = vec3(0.250, 0.055, 0.450);

        vec3 portalColor = bgTint + spiralColor * swirl + coreGlow * core;
        // Subtle textural variation preserving animation ripples
        portalColor *= 0.85 + 0.30 * clamp01(luma);

#if defined(DIMENSION_NETHER)
        portalColor = mix(portalColor, getNetherFogAndSkyColor(fogColor), netherFogAmount(viewDist, far));
#elif defined(DIMENSION_END)
        portalColor = mix(portalColor, evalEndFogColor(viewDir), endFogAmount(viewDist));
#else
        AtmosphereState atmo = unpackAtmosphereVaryings(
            vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect,
            vAtmoAmbSky, vAtmoAmbGround, vAtmoSunDir, vAtmoShadowDir
        );
        portalColor = applyOverworldMediumAndFog(
            portalColor, viewDir, vFeetPos, viewDist, far, atmo, cameraPosition.y,
            isEyeInWater, blindness, darknessFactor
        );
#endif
        outColor0 = vec4(max(portalColor, vec3(0.0)), portalAlpha);
        return;
    }

    // Drop vanilla 16x16 pixelated water texture so ripples and reflections stay silky-clean;
    // Use the texture for glass, ice, slime, and honey.
    vec3 albedoLinear;
    float glassAlpha = 1.0;
    if (vIsWater > 0.5) {
        albedoLinear = srgbToLinear(vColor.rgb * 0.84);
    } else {
        vec4 tex = texture(gtexture, vUv);
        glassAlpha = clamp01(tex.a * vColor.a);
        if (glassAlpha < 0.004) {
            discard;
        }
        albedoLinear = srgbToLinear(tex.rgb * vColor.rgb);
    }

    vec3 baseNormal = safeNormalize(vWorldNormal, vec3(0.0, 1.0, 0.0));
    if (!gl_FrontFacing) {
        baseNormal = -baseNormal;
    }

    if (vBlockId == BLOCK_ICE) {
        float thickness = estimateIcePath(viewDir, baseNormal, viewDist);
        float extinction = mix(0.55, 1.10, glassAlpha);
        glassAlpha = 1.0 - exp(-extinction * max(thickness, 0.55));
    }

#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
    LightingInputs lin;
    lin.albedoLinear = albedoLinear;
    lin.worldNormal = baseNormal;
    lin.feetPos = vFeetPos;
    lin.viewDir = viewDir;
    lin.skyLight = vLm.y;
    lin.blockLight = vLm.x;
    lin.shadowFactor = 1.0;
    lin.matId = (vBlockId == BLOCK_LAVA) ? MAT_LAVA
              : ((vBlockId == BLOCK_EMISSIVE) ? MAT_EMISSIVE : MAT_DEFAULT);
    lin.handLightLevel = max(float(heldBlockLightValue), float(heldBlockLightValue2)) / 15.0;
    lin.nightVision = nightVision;

  #if defined(DIMENSION_NETHER)
    vec3 lit = shadeNetherOrEndSurface(lin, false, fogColor);
    lit = mix(lit, getNetherFogAndSkyColor(fogColor), netherFogAmount(viewDist, far));
  #else
    vec3 lit = shadeNetherOrEndSurface(lin, true, fogColor);
    lit = mix(lit, evalEndFogColor(viewDir), endFogAmount(viewDist));
  #endif
    float alpha = (vIsWater > 0.5) ? 0.65 : glassAlpha;
    outColor0 = composeTranslucent(lit, alpha);
#else
    AtmosphereState atmo = unpackAtmosphereVaryings(
        vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect,
        vAtmoAmbSky, vAtmoAmbGround, vAtmoSunDir, vAtmoShadowDir
    );
    // Both water and glass mask out direct light below this skylight level.
    float shadowFactor = 0.0;
    if (vLm.y > SKYLIGHT_CUTOFF) {
        mat4 shadowVP = mat4(vShadowC0, vShadowC1, vShadowC2, vShadowC3);

        shadowFactor = sampleShadowMap(
            shadowtex0,
            shadowtex1,
            shadowVP * vec4(vFeetPos, 1.0),
            baseNormal,
            dot(baseNormal, atmo.shadowLightDir),
            shadowVP,
            shadowDistance,
            float(shadowMapResolution),
            gl_FragCoord.xy,
            atmo.shadowFade,
            vLm.y,
            false
        );
    }

    vec4 outRgba;
    float handLightLevel = max(float(heldBlockLightValue), float(heldBlockLightValue2)) / 15.0;
    if (vIsWater > 0.5) {
        // Compute water-only path distance (air distance from eye to surface is excluded)
        float waterPathDist;
        if (isEyeInWater == 1) {
            waterPathDist = viewDist;
        } else {
            float opaqueDepth = texelFetch(depthtex1, ivec2(gl_FragCoord.xy), 0).r;
            if (opaqueDepth >= 0.999999) {
                waterPathDist = 48.0;
            } else {
                float opaqueLinearZ = 1.0 / (vDepthCoeff.x * opaqueDepth + vDepthCoeff.y);
                waterPathDist = viewDist * max(opaqueLinearZ / max(vWaterLinearZ, 1e-4) - 1.0, 0.0);
            }
        }
        vec3 worldMod64 = getWorldPosMod64(vFeetPos, cameraPosition);
        outRgba = shadeOverworldWater(
            albedoLinear,
            worldMod64,
            baseNormal,
            vFeetPos,
            viewDir,
            viewDist,
            cameraPosition,
            vLm.y,
            vLm.x,
            shadowFactor,
            waterPathDist,
            (isEyeInWater == 1),
            handLightLevel,
            nightVision,
            atmo,
            frameTimeCounter
        );
    } else {
        // Stained glass, ice, slime, honey, portal: sharp Fresnel sky reflection + clean tint
        float alpha = glassAlpha;
        bool isIce = (vBlockId == BLOCK_ICE);
        LightingInputs lin;
        lin.albedoLinear = albedoLinear;
        lin.worldNormal = baseNormal;
        lin.feetPos = vFeetPos;
        lin.viewDir = viewDir;
        lin.skyLight = vLm.y;
        lin.blockLight = vLm.x;
        lin.shadowFactor = shadowFactor;
        lin.matId = (vBlockId == BLOCK_LAVA) ? MAT_LAVA
                  : ((vBlockId == BLOCK_EMISSIVE) ? MAT_EMISSIVE
                  : (isIce ? MAT_DEFAULT : MAT_SPECULAR));
        lin.handLightLevel = handLightLevel;
        lin.nightVision = nightVision;

        vec3 glassLit = shadeOverworldSurface(lin, atmo);
        float fresnel = 0.0;
        if (isIce || vLm.y > 0.0) {
            fresnel = fresnelSchlick(clamp01(dot(baseNormal, -viewDir)), 0.04);
        }
        if (isIce) {
            // Clear when viewed from above, with a denser sheen at grazing angles.
            alpha += (1.0 - alpha) * (0.80 * fresnel);
        }
        if (vLm.y > 0.0) {
            vec3 reflDir = reflect(viewDir, baseNormal);
            reflDir.y = max(reflDir.y, 0.02);
            vec3 skyRefl = evalSkyGradient(reflDir, atmo) * (vLm.y * sqrt(vLm.y));
            vec3 reflected = skyRefl * fresnel;
            if (isIce) {
                // Use the unanimated face normal for both sky and sun glints.
                vec3 H = safeNormalize(atmo.shadowLightDir - viewDir, vec3(0.0));
                float NdotH = clamp01(dot(baseNormal, H));
                float glint = pow(NdotH, 96.0) * clamp01(dot(baseNormal, atmo.shadowLightDir));
                float sunVisibility = mix(1.0, shadowFactor, atmo.shadowFade) * vLm.y;
                reflected += atmo.directLightColor * (0.50 * glint * sunVisibility);
            }
            glassLit += reflected / max(alpha, 0.06);
        }
        outRgba = vec4(glassLit, alpha);
    }

    outRgba.rgb = applyOverworldMediumAndFog(
        outRgba.rgb, viewDir, vFeetPos, viewDist, far, atmo, cameraPosition.y,
        isEyeInWater, blindness, darknessFactor
    );
    outColor0 = composeTranslucent(outRgba.rgb, outRgba.a);
#endif
}

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_WATER_PASS_GLSL
