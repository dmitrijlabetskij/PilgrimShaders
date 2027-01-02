#ifndef LIB_WATER_PASS_GLSL
#define LIB_WATER_PASS_GLSL

#include "/lib/thickness_options.glsl"
#include "/lib/light_options.glsl"
#if defined(VERTEX_SHADER) && defined(USE_LIGHT_GRID)
#define WATER_RECORD_LIGHT
#endif
#if defined(VERTEX_SHADER) && defined(TRACE_ICE)
#define WATER_READ_ICE_MASK
#endif
#if defined(FRAGMENT_SHADER) && (defined(TRACE_ICE) || defined(TRACE_GLASS))
#define READ_BOUNDARIES
#endif
#if defined(WATER_RECORD_LIGHT) || defined(WATER_READ_ICE_MASK) || defined(READ_BOUNDARIES)
#extension GL_ARB_shader_image_load_store : require
#endif

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/shadows.glsl"
#include "/lib/light_inputs.glsl"
#include "/lib/lighting.glsl"
#if defined(FRAGMENT_SHADER) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#define WATER_NOISE_TABLE
#endif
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
#ifdef WATER_RECORD_LIGHT
in vec4 at_midBlock;
#include "/lib/light_grid.glsl"
layout(r32ui) uniform uimage3D pilgrimSources;

void recordPortalLight(vec3 pos) {
    vec3 center = lightGridPosition(pos + at_midBlock.xyz / 64.0, cameraPosition);
    ivec3 cell = ivec3(floor(center));
    if (!lightCellInBounds(cell)) return;
    uvec3 sub = uvec3(fract(center) * 3.0);
    uint bits = (1u << 6u) | (1u << 21u) | (4096u << sub.x) | (32768u << sub.y) | (262144u << sub.z);
    ivec3 texel = lightSourceTexel(cell, cameraPosition);
    if ((imageLoad(pilgrimSources, texel).r & bits) != bits) {
        imageAtomicOr(pilgrimSources, texel, bits);
    }
}
#endif
#ifdef WATER_READ_ICE_MASK
#include "/lib/volume_grid.glsl"
layout(r32ui) uniform readonly uimage3D boundaryImage;
flat out uint vIceTiles;
#endif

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
out vec3 vShadowClip;
flat out vec3 vShadowC0;
flat out vec3 vShadowC1;
flat out vec3 vShadowC2;
#endif

uniform int isEyeInWater;
#include "/lib/cloud_resolve.glsl"

void main() {
    vUv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    vLm = remapLightmap((TEXTURE_MATRIX_2 * vec4(vaUV2, 0.0, 1.0)).xy);
    vColor = vaColor;

    int blockId = blockMaterialId(int(mc_Entity.x + 0.5));
    vIsWater = (blockId == BLOCK_WATER) ? 1.0 : 0.0;
    vIsPortal = (blockId == BLOCK_PORTAL) ? 1.0 : 0.0;
    vBlockId = blockId;
#ifdef WATER_READ_ICE_MASK
    vIceTiles = (blockId == BLOCK_ICE) ? imageLoad(boundaryImage, ICE_MASK).r : 0u;
#endif

    vec3 viewNormal = safeNormalize(normalMatrix * vaNormal, vec3(0.0, 1.0, 0.0));
    vWorldNormal = safeNormalize(mat3(gbufferModelViewInverse) * viewNormal, vec3(0.0, 1.0, 0.0));

    vec3 modelPos = vaPosition + chunkOffset;
#ifdef WATER_RECORD_LIGHT
    if (blockId == BLOCK_PORTAL && (gl_VertexID & 3) == 0) {
        recordPortalLight(modelPos);
    }
#endif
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
#ifdef CLOUD_IMMERSION
    vCloudFog = cameraCloudFog(atmo);
#endif
    packAtmosphereVaryings(atmo, vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect, vAtmoAmbSky);
    vAtmoAmbGround = atmo.ambientGroundColor;
    vAtmoSunDir    = atmo.sunDir;
    vAtmoShadowDir = atmo.shadowLightDir;

    mat4 shadowVP = shadowProjection * shadowModelView;
    vShadowClip = (shadowVP * vec4(feetPos, 1.0)).xyz;
    vShadowC0 = shadowVP[0].xyz;
    vShadowC1 = shadowVP[1].xyz;
    vShadowC2 = shadowVP[2].xyz;
#endif
    gl_Position = projectionMatrix * viewPos;
}

#elif defined(FRAGMENT_SHADER)

uniform sampler2D gtexture;
uniform sampler2D depthtex1;
uniform sampler2D colortex4;
#ifdef TRACE_ICE
#if !defined(CLOUDS_ENABLED) || defined(DIMENSION_NETHER) || defined(DIMENSION_END)
uniform float viewWidth;
#endif
#endif
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
uniform mat4 gbufferModelView;
#endif
#ifdef READ_BOUNDARIES
#include "/lib/volume_grid.glsl"
layout(r32ui) uniform readonly uimage3D boundaryImage;
#ifdef TRACE_ICE
flat in uint vIceTiles;
#endif
#endif

#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
uniform sampler2DShadow shadowtex0;
uniform sampler2D shadowtex1;
#endif

uniform vec3 fogColor;
uniform float frameTimeCounter;
uniform float far;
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
in vec3 vShadowClip;
flat in vec3 vShadowC0;
flat in vec3 vShadowC1;
flat in vec3 vShadowC2;
#endif

/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor0;

vec4 composeTranslucent(vec3 color, float alpha, float iceWeight) {
    color = max(color, vec3(0.0));
#ifdef TRACE_ICE
    if (iceWeight > 0.0) {
        vec3 opaque = texelFetch(colortex4, ivec2(gl_FragCoord.xy), 0).rgb;
        // Crossfade the transmitted background in premultiplied space.
        float transmitted = (1.0 - alpha) * iceWeight;
        float coverage = alpha + transmitted;
        return vec4((color * alpha + opaque * transmitted) / coverage, coverage);
    }
#endif
    return vec4(color, alpha);
}

#ifdef READ_BOUNDARIES
uint readVolumeFacesCached(ivec3 cell, uint material, inout ivec3 cachedTexel, inout uint cachedWord) {
    ivec3 texel = volumeFaceTexel(cell);
    if (texel != cachedTexel) {
        cachedTexel = texel;
        cachedWord = imageLoad(boundaryImage, texel).r;
    }
    uint entry = (cachedWord >> volumeFaceShift(cell)) & 255u;
    return (entry >> 6u) == material ? (entry & 63u) : 0u;
}

float estimateVolumePath(vec3 viewDir, vec3 baseNormal, float viewDist, uint material,
                         float singleBlockPath, float opaqueDepth, out float iceWeight) {
    iceWeight = 0.0;
    if (viewDist >= VOLUME_FAR) return singleBlockPath;
    float weight = 1.0 - smoothstep(VOLUME_NEAR, VOLUME_FAR, viewDist);
#ifdef TRACE_ICE
    if (material == VOLUME_ICE) {
        vec2 uv = gl_FragCoord.xy / vec2(viewWidth, viewHeight);
        if ((vIceTiles & iceTile(uv)) == 0u) return singleBlockPath;
        iceWeight = weight;
    }
#endif
    if (gl_FragCoord.z > opaqueDepth || dot(baseNormal, viewDir) >= 0.0) return singleBlockPath;
    // Start just inside the entry face, in the same camera-relative block grid
    // used by the shadow pass. Unmarked interior cells can lie inside solid blocks.
    vec3 pos = vFeetPos + fract(cameraPosition) + viewDir * 0.004;
    ivec3 cell = ivec3(floor(pos)) + VOLUME_GRID_ORIGIN;
    if (!volumeGridContains(cell)) {
        return singleBlockPath;
    }
    int entryAxis = volumeMajorAxis(baseNormal);
    ivec3 cachedTexel = volumeFaceTexel(cell);
    uint cachedWord = imageLoad(boundaryImage, cachedTexel).r;
    uint entryByte = (cachedWord >> volumeFaceShift(cell)) & 255u;
    uint faces = (entryByte >> 6u) == material ? (entryByte & 63u) : 0u;
    if ((faces & volumeFaceBit(entryAxis, baseNormal[entryAxis] > 0.0)) == 0u) {
        return singleBlockPath;
    }

    // The budget starts at the camera, including the air before the first hit.
    float limit = max(VOLUME_FAR - viewDist - 0.004, 0.0);
    float fallbackPath = max(singleBlockPath - 0.004, 0.0);
    if (opaqueDepth < 0.999999) {
        float opaqueZ = 1.0 / max(vDepthCoeff.x * opaqueDepth + vDepthCoeff.y, 1e-6);
        float behindEntry = viewDist * max(opaqueZ / max(vWaterLinearZ, 1e-4) - 1.0, 0.0);
        float available = max(behindEntry - 0.004, 0.0);
        limit = min(limit, available);
        fallbackPath = min(fallbackPath, available);
    }

    bvec3 positive = greaterThanEqual(viewDir, vec3(0.0));
    ivec3 stepAxis = ivec3(positive) * 2 - 1;
    vec3 delta = 1.0 / max(abs(viewDir), vec3(1e-6));
    vec3 nextPlane = mix(fract(pos), 1.0 - fract(pos), positive) * delta;
    float pathLength = 0.0;
    float entryDistance = 0.0;
    float lastPlane = 0.0;
    bool insideVolume = true;
    bool foundExit = false;

    for (int i = 0; i < VOLUME_MAX_CELLS; ++i) {
        int axis = nextPlane.x <= min(nextPlane.y, nextPlane.z) ? 0
                 : (nextPlane.y <= nextPlane.z ? 1 : 2);
        float distanceAlongRay = nextPlane[axis];
        if (distanceAlongRay >= limit) {
            if (insideVolume && faces != 0u) {
                lastPlane = limit;
            }
            break;
        }

        if (insideVolume) {
            if (faces != 0u) {
                lastPlane = distanceAlongRay;
            }
            if ((faces & volumeFaceBit(axis, positive[axis])) != 0u) {
                pathLength += distanceAlongRay - entryDistance;
                // Glass still uses normal alpha blending. A separate slab
                // behind air contributes its own fragment, so stop at the exit.
                if (material != VOLUME_ICE || pathLength >= VOLUME_MAX_PATH) {
                    return mix(singleBlockPath, min(pathLength + 0.004, VOLUME_MAX_PATH), weight);
                }
                insideVolume = false;
                foundExit = true;
            }
        }

        cell[axis] += stepAxis[axis];
        if (!volumeGridContains(cell)) {
            break;
        }
        faces = readVolumeFacesCached(cell, material, cachedTexel, cachedWord);
        if ((faces & volumeFaceBit(axis, !positive[axis])) != 0u) {
            if (material != VOLUME_ICE) break;
            // A new entry starts a separate interval. If the preceding
            // exit was culled, stop it at the last known cell.
            if (insideVolume) {
                pathLength += lastPlane - entryDistance;
                foundExit = true;
            }
            insideVolume = true;
            entryDistance = distanceAlongRay;
            lastPlane = distanceAlongRay;
        }
        nextPlane[axis] += delta[axis];
    }

    if (insideVolume) {
        pathLength += lastPlane - entryDistance;
    }
    if (!foundExit) {
        pathLength = max(pathLength, fallbackPath);
    }
    return mix(singleBlockPath, min(pathLength + 0.004, VOLUME_MAX_PATH), weight);
}
#endif

#ifdef SURFACE_PARALLAX
// Refracted 3D interior parallax and glacial fractures for regular translucent ice.
void applyTranslucentIceDepth(inout vec3 albedoLinear, inout float alpha, vec3 feetPos,
                              vec3 viewDir, vec3 n, float viewDist, float thickness) {
    if (viewDist >= 50.0 || viewDist < 1e-4) {
        return;
    }
    vec3 refracted = refract(viewDir, n, 0.7634);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    ivec3 camCell = ivec3(floor(cameraPosition));
    vec3 localBase = feetPos + fract(cameraPosition);
    const float depths[3] = float[3](0.16, 0.40, 0.72);
    const vec3 absorb = vec3(1.10, 0.65, 0.40);
    vec3 deepTint = vec3(0.24, 0.52, 0.74);
    vec3 crackTint = vec3(0.76, 0.93, 1.00);

    vec3 accum = vec3(0.0);
    float transmittance = 1.0;
    float crackDensity = 0.0;
    for (int k = 0; k < 3; ++k) {
        float d = depths[k];
        float depthMask = smoothstep(d - 0.15, d + 0.15, thickness);
        if (depthMask <= 0.0) break;
        vec3 sp = localBase + refracted * d;
        float n1 = valueNoise3DWorld(camCell * 2 + ivec3(0, k * 4, k * 2), sp * 2.0);
        float ridge = 1.0 - abs(n1 * 2.0 - 1.0);
        float crack = ridge * ridge * ridge * ridge;
        float pocket = valueNoise3DWorld(camCell + ivec3(k * 5, 1, 3), sp);
        float layerOpacity = clamp(0.12 + 0.54 * crack + 0.12 * pocket, 0.0, 0.84) * depthMask;
        vec3 layerColor = mix(deepTint, crackTint, clamp01(crack * 1.2 + pocket * 0.25)) * exp(-absorb * d);
        accum += transmittance * layerOpacity * layerColor;
        crackDensity += transmittance * crack * (1.0 - 0.25 * float(k)) * depthMask;
        transmittance *= 1.0 - layerOpacity;
    }
    vec3 interior = accum + transmittance * deepTint * exp(-absorb * 1.15);
    float nearFade = 1.0 - smoothstep(28.0, 50.0, viewDist);
    float grazing = pow(1.0 - clamp01(dot(n, -viewDir)), 3.0);
    float blend = 0.44 * (1.0 - 0.45 * grazing) * nearFade;
    albedoLinear = mix(albedoLinear, interior, blend);
    alpha = clamp01(alpha + crackDensity * 0.24 * (1.0 - alpha) * nearFade);
}
#endif

void main() {
    float opaqueDepth = texelFetch(depthtex1, ivec2(gl_FragCoord.xy), 0).r;
    if (gl_FragCoord.z > opaqueDepth + 1e-6) {
        discard;
    }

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
            overworldAirFogExposure(vLm.y, eyeBrightnessSmooth.y),
            isEyeInWater, eyeBrightnessSmooth, nightVision, blindness, darknessFactor
        );
#endif
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
        portalColor = cloudSurface(portalColor, viewDir, viewDist, atmo);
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

    float iceWeight = 0.0;
    if (vBlockId == BLOCK_ICE) {
        float thickness = 1.0 / max(clamp01(dot(baseNormal, -viewDir)), 0.60);
#ifdef TRACE_ICE
        thickness = estimateVolumePath(viewDir, baseNormal, viewDist, VOLUME_ICE, thickness, opaqueDepth, iceWeight);
#endif
        float extinction = mix(0.55, 1.10, glassAlpha);
        glassAlpha = 1.0 - exp(-extinction * max(thickness, 0.55));
#ifdef SURFACE_PARALLAX
        applyTranslucentIceDepth(albedoLinear, glassAlpha, vFeetPos, viewDir, baseNormal, viewDist, thickness);
#endif
    }
#ifdef TRACE_GLASS
    if ((vBlockId == BLOCK_STAINED_GLASS || vBlockId == BLOCK_TINTED_GLASS)
        && viewDist < VOLUME_FAR && glassAlpha < 1.0) {
        float cosine = max(abs(dot(baseNormal, viewDir)), 0.001);
        float path = estimateVolumePath(viewDir, baseNormal, viewDist, volumeType(vBlockId), 1.0 / cosine, opaqueDepth, iceWeight);
        float thickness = path * cosine;
        // Keep the original texture opacity for one block. Each extra block
        // multiplies transmission, with no opaque scene copy for glass.
        if (thickness > 1.0) glassAlpha = 1.0 - pow(1.0 - glassAlpha, thickness);
    }
#endif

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
    lin.handLightLevel = getHandLightLevel();
    lin.nightVision = nightVision;

  #if defined(DIMENSION_NETHER)
    vec3 lit = shadeNetherOrEndSurface(lin, false, fogColor);
    lit = mix(lit, getNetherFogAndSkyColor(fogColor), netherFogAmount(viewDist, far));
  #else
    vec3 lit = shadeNetherOrEndSurface(lin, true, fogColor);
    lit = mix(lit, evalEndFogColor(viewDir), endFogAmount(viewDist));
  #endif
    float alpha = (vIsWater > 0.5) ? 0.65 : glassAlpha;
    outColor0 = composeTranslucent(lit, alpha, iceWeight);
#else
    AtmosphereState atmo = unpackAtmosphereVaryings(
        vAtmoZenith, vAtmoHorizon, vAtmoMie, vAtmoDirect,
        vAtmoAmbSky, vAtmoAmbGround, vAtmoSunDir, vAtmoShadowDir
    );
    // Both water and glass mask out direct light below this skylight level.
    float shadowFactor = 0.0;
    float NdotL = dot(baseNormal, atmo.shadowLightDir);
    if (vLm.y > DIRECT_SKYLIGHT_MIN && atmo.shadowFade > 0.001 && NdotL > 0.0) {
        shadowFactor = sampleShadowMap(
            shadowtex0,
            shadowtex1,
            vShadowClip,
            baseNormal,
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

    vec4 outRgba;
    bool applyRefraction = false;
    vec3 refractedBg = vec3(0.0);
    float handLightLevel = getHandLightLevel();
    if (vIsWater > 0.5) {
        // Compute water-only path distance (air distance from eye to surface is excluded)
        float waterPathDist;
        if (isEyeInWater == 1) {
            waterPathDist = viewDist;
        } else {
            if (opaqueDepth >= 0.999999) {
                waterPathDist = 48.0;
            } else {
                float opaqueLinearZ = 1.0 / (vDepthCoeff.x * opaqueDepth + vDepthCoeff.y);
                waterPathDist = viewDist * max(opaqueLinearZ / max(vWaterLinearZ, 1e-4) - 1.0, 0.0);
            }
        }
        vec3 worldMod64 = getWorldPosMod64(vFeetPos, cameraPosition);
        vec3 waterNormal;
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
            frameTimeCounter,
            getCelestialProjection(),
            waterNormal
        );
        if (isEyeInWater != 1) {
            applyRefraction = true;
            vec2 screenSize = vec2(textureSize(colortex4, 0));
            vec2 screenUv = gl_FragCoord.xy / screenSize;
            vec3 rippleDeltaView = mat3(gbufferModelView) * (waterNormal - baseNormal);
            vec2 refractShift = rippleDeltaView.xy * (0.16 * clamp(waterPathDist + 0.15, 0.15, 1.2) / max(vWaterLinearZ * 0.25 + 0.75, 0.75));
            refractShift = clamp(refractShift, vec2(-0.022), vec2(0.022));
            vec2 halfTexel = vec2(0.5) / screenSize;
            vec2 refractUv = clamp(screenUv + refractShift, halfTexel, vec2(1.0) - halfTexel);
            float refrDepth = textureLod(depthtex1, refractUv, 0.0).r;
            if (refrDepth < 0.999999) {
                float refrLinearZ = 1.0 / (vDepthCoeff.x * refrDepth + vDepthCoeff.y);
                if (refrLinearZ < vWaterLinearZ - 0.05) {
                    refractUv = screenUv;
                }
            }
            refractedBg = textureLod(colortex4, refractUv, 0.0).rgb;
        }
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

        float surfaceGloss = isIce ? GLOSS_ICE
                           : vBlockId == BLOCK_HONEY ? GLOSS_HONEY
                           : vBlockId == BLOCK_SLIME ? GLOSS_SLIME
                           : vBlockId == BLOCK_STAINED_GLASS ? GLOSS_STAINED_GLASS
                           : vBlockId == BLOCK_TINTED_GLASS ? GLOSS_TINTED_GLASS : GLOSS_GLASS;
        vec3 glassLit = shadeOverworldSurface(lin, atmo, surfaceGloss);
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
            vec3 skyRefl = evalSkyGradient(reflDir, atmo) * (diffuseSkylightVisibility(vLm.y));
            vec3 reflected = skyRefl * fresnel;
            if (isIce) {
                // Use the unanimated face normal for both sky and sun glints.
                vec3 H = safeNormalize(atmo.shadowLightDir - viewDir, vec3(0.0));
                float NdotH = clamp01(dot(baseNormal, H));
                float glint = pow(NdotH, 96.0) * clamp01(dot(baseNormal, atmo.shadowLightDir));
                float sunVisibility = mix(1.0, shadowFactor, atmo.shadowFade) * directSkylightVisibility(vLm.y);
                reflected += atmo.directLightColor * (0.50 * glint * sunVisibility);
            }
            glassLit += reflected * surfaceGloss / max(alpha, 0.06);
        }
        outRgba = vec4(glassLit, alpha);
    }

    vec2 airFogExposure = overworldAirFogExposure(vLm.y, eyeBrightnessSmooth.y);
    outRgba.rgb = applyOverworldMediumAndFog(
        outRgba.rgb, viewDir, vFeetPos, viewDist, far, atmo, cameraPosition.y, airFogExposure,
        isEyeInWater, eyeBrightnessSmooth, nightVision, blindness, darknessFactor
    );
    outRgba.rgb = cloudSurface(outRgba.rgb, viewDir, viewDist, atmo);
    if (applyRefraction) {
        outRgba.rgb = mix(refractedBg, outRgba.rgb, outRgba.a);
        outColor0 = vec4(max(outRgba.rgb, vec3(0.0)), 1.0);
    } else {
        outColor0 = composeTranslucent(outRgba.rgb, outRgba.a, iceWeight);
    }
#endif
}

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_WATER_PASS_GLSL
