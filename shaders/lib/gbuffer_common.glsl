#ifndef LIB_GBUFFER_COMMON_GLSL
#define LIB_GBUFFER_COMMON_GLSL

// =============================================================================
// Shared Opaque G-Buffer Pass Logic (Vertex & Fragment)
// Used by gbuffers_terrain, gbuffers_entities, gbuffers_block, gbuffers_hand,
// gbuffers_damagedblock, gbuffers_basic, gbuffers_line, gbuffers_spidereyes, etc.
// =============================================================================

#include "/lib/light_options.glsl"
#include "/lib/modules/voxel_light_options.glsl"
#if defined(VERTEX_SHADER) && defined(GBUFFER_TERRAIN) && defined(USE_LIGHT_GRID)
#define GBUFFER_RECORD_LIGHT
#endif
#if defined(VERTEX_SHADER) && defined(GBUFFER_TERRAIN) && defined(USE_VOXEL_LIGHT)
#define GBUFFER_RECORD_VOXELS
#endif
#if defined(GBUFFER_RECORD_LIGHT) || defined(GBUFFER_RECORD_VOXELS)
#extension GL_ARB_shader_image_load_store : require
#endif

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/packing.glsl"
#include "/lib/gloss_options.glsl"
#include "/lib/iris_compat.glsl"

#if defined(VERTEX_SHADER)

#include "/lib/waving.glsl"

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

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform float rainStrength;

#ifdef USE_MC_ENTITY
in vec4 mc_Entity;
in vec2 mc_midTexCoord;
#endif

out vec2 vUv;
out vec2 vLm;
out vec4 vColor;
out vec3 vWorldNormal;
flat out int vMatId;
#ifdef GBUFFER_TERRAIN
flat out int vNoMipmaps;
#endif
#if defined(GBUFFER_TERRAIN) || defined(GBUFFER_DAMAGED)
out vec3 vFeetPos;
#endif
#ifdef GBUFFER_HAND
out float vHandX;
#endif

#if defined(GBUFFER_RECORD_LIGHT) || defined(GBUFFER_RECORD_VOXELS)
in vec4 at_midBlock;
#endif
#ifdef GBUFFER_RECORD_LIGHT
#include "/lib/light_grid.glsl"
layout(r32ui) uniform uimage3D pilgrimSources;

void recordTerrainLight(vec3 pos, int id) {
    int origId = id;
    if (id >= 11000) id -= 1000;
    int slot = (id == BLOCK_LAVA || id == 10123) ? 9
             : (id == BLOCK_PORTAL) ? 6
             : (id == 10109) ? 4
             : (id - 10200);
    if (slot < 0 || slot >= 12) return;
    vec3 center = lightGridPosition(pos + at_midBlock.xyz / 64.0, cameraPosition);
    ivec3 cell = ivec3(floor(center));
    if (!lightCellInBounds(cell)) return;
    uvec3 sub = uvec3(fract(center) * 3.0);
    uint colorMask = (origId == 11207) ? ((1u << 7u) | (1u << 9u)) : (1u << uint(slot));
    uint bits = colorMask | (4096u << sub.x) | (32768u << sub.y) | (262144u << sub.z) | (1u << 22u);
    ivec3 texel = lightSourceTexel(cell, cameraPosition);
    if ((imageLoad(pilgrimSources, texel).r & bits) != bits) {
        imageAtomicOr(pilgrimSources, texel, bits);
    }
}
#endif
#ifdef GBUFFER_RECORD_VOXELS
#include "/lib/modules/voxel_light_grid.glsl"
layout(r32ui) uniform uimage3D pilgrimVoxelBlocks;

void recordTerrainVoxel(vec3 pos, int id, bool allowSolid) {
    int origId = id;
    if (origId == 11207) return;
    if (id >= 11000) id -= 1000;
    int slot = (id == BLOCK_LAVA || id == 10123) ? 9 : id == BLOCK_PORTAL ? 6 : id == 10109 ? 4 : id - 10200;
    if (!allowSolid && uint(slot) >= 12u) return;
    ivec3 cell = ivec3(floor(voxelGridPos(pos + at_midBlock.xyz / 64.0, cameraPosition)));
    if (!voxelCellInBounds(cell)) return;
    uint bits = 0u;
    if (slot >= 0 && slot < 12) {
        bits |= (origId == 11207) ? ((1u << 8u) | (1u << 10u)) : (1u << uint(slot + 1));
        if (origId == 11208) {
            bits |= (3u << 13u);
        } else if (origId == 10211 || origId == 11204) {
            bits |= (2u << 13u);
        } else if (id == 10123 || id == 10109 || slot == 1 || slot == 2 || slot == 6) {
            bits |= (1u << 13u);
        }
    } else if (allowSolid) {
        int mat = blockMaterialId(origId);
        if (mat != BLOCK_FOLIAGE_GROUND && mat != BLOCK_FOLIAGE_CANOPY
            && mat != BLOCK_WATER && mat != BLOCK_GLASS && mat != BLOCK_STAINED_GLASS
            && mat != BLOCK_TINTED_GLASS && mat != BLOCK_ICE && mat != BLOCK_PORTAL
            && mat != BLOCK_NON_OCCLUDER && mat != 10313 && mat != 10321
            && mat != 10317 && mat != 10309 && mat != 10324) {
            bits |= 1u;
        }
    }
    if (bits != 0u) {
        ivec3 texel = voxelSourceTexel(cell, cameraPosition);
        uint writeBits = bits | (bits << 16u);
        if ((imageLoad(pilgrimVoxelBlocks, texel).r & writeBits) != writeBits) {
            imageAtomicOr(pilgrimVoxelBlocks, texel, writeBits);
        }
    }
}
#endif

void main() {
    vUv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    vLm = remapLightmap((TEXTURE_MATRIX_2 * vec4(vaUV2, 0.0, 1.0)).xy);
    vColor = vaColor;

    // Terrain chunk normals are already in world space; entities/hand need view->world transform
#ifdef GBUFFER_TERRAIN
    vec3 worldNormal = safeNormalize(vaNormal, vec3(0.0, 1.0, 0.0));
#else
    vec3 viewNormal = safeNormalize(normalMatrix * vaNormal, vec3(0.0, 1.0, 0.0));
    vec3 worldNormal = safeNormalize(mat3(gbufferModelViewInverse) * viewNormal, vec3(0.0, 1.0, 0.0));
#endif

    int blockId = 0;
    int matId = MAT_DEFAULT;
#ifdef GBUFFER_TERRAIN
    vNoMipmaps = 0;
#endif

#ifdef GBUFFER_HAND
    matId = MAT_HAND;
#endif
#ifdef GBUFFER_EMISSIVE
    matId = MAT_EMISSIVE;
#endif

#ifdef USE_MC_ENTITY
    int mappedBlockId = int(mc_Entity.x + 0.5);
    blockId = blockMaterialId(mappedBlockId);
#ifdef GBUFFER_TERRAIN
    vNoMipmaps = int(blockUsesBaseMip(mappedBlockId));
    if (blockId >= 10100 && blockId <= 10148) matId = blockId;
  #ifdef MASKED_EMISSION
    if (mappedBlockId == 11207) matId = 10300;
    else if (mappedBlockId == 10211) matId = 10302;
    else if (mappedBlockId == 11004) matId = 10306;
    else if (mappedBlockId == 10209) matId = 10338;
    else if (blockId >= 10300 && blockId <= 10344) matId = blockId;
  #endif
#endif
    bool isGroundFoliage = blockId == BLOCK_FOLIAGE_GROUND;
    if (isGroundFoliage) {
        matId = MAT_GROUND_FOLIAGE;
    } else if (blockId == BLOCK_FOLIAGE_CANOPY) {
        matId = MAT_FOLIAGE;
    } else if (blockId == BLOCK_EMISSIVE) {
#ifdef MASKED_EMISSION
        if (matId < 10300 || matId > 10344) matId = MAT_EMISSIVE;
#else
        matId = MAT_EMISSIVE;
#endif
    } else if (blockId == BLOCK_LAVA) {
        matId = MAT_LAVA;
    } else if (blockId == BLOCK_SPECULAR || blockId == BLOCK_ICE) {
        matId = MAT_SPECULAR;
    }

    // Flatten crossed-quad normals on grass/flowers so they match ground lighting seamlessly
    if (isGroundFoliage) {
        worldNormal = normalize(mix(worldNormal, vec3(0.0, 1.0, 0.0), 0.78));
    }
#endif

    vWorldNormal = worldNormal;
    vMatId = matId;

    vec3 modelPos = vaPosition + chunkOffset;
#if defined(GBUFFER_RECORD_LIGHT) && defined(USE_MC_ENTITY)
    if ((gl_VertexID & 3) == 0) {
        recordTerrainLight(modelPos, mappedBlockId);
    }
#endif
#if defined(GBUFFER_RECORD_VOXELS) && defined(USE_MC_ENTITY)
    if ((gl_VertexID & 3) == 0) {
  #ifdef NO_WAVING
        recordTerrainVoxel(modelPos, mappedBlockId, true);
  #else
        recordTerrainVoxel(modelPos, mappedBlockId, false);
  #endif
    }
#endif
    vec4 viewPos = modelViewMatrix * vec4(modelPos, 1.0);
    vec3 feetPos = (gbufferModelViewInverse * viewPos).xyz;
#ifdef GBUFFER_PARTICLES
    vWorldNormal = -safeNormalize(feetPos, vec3(0.0, 0.0, -1.0));
#endif

#if defined(USE_MC_ENTITY) && defined(WAVE_ANIMATION) && !defined(NO_WAVING)
    if (isGroundFoliage || blockId == BLOCK_FOLIAGE_CANOPY) {
        vec3 worldMod64 = getWorldPosMod64(feetPos, cameraPosition);
        // Minecraft atlas V runs top (0) -> bottom (1), so UV.y < midTexCoord.y is top half
        float isTop = clamp((mc_midTexCoord.y - vaUV0.y) * 32.0, 0.0, 1.0);
        vec3 wave = calcWavingOffset(worldMod64, blockId, isTop, frameTimeCounter, rainStrength);
        viewPos.xyz += mat3(gbufferModelView) * wave;
    }
#endif
#if defined(GBUFFER_TERRAIN) || defined(GBUFFER_DAMAGED)
    vFeetPos = feetPos;
#endif
#ifdef GBUFFER_HAND
    vHandX = viewPos.x;
#endif

    gl_Position = projectionMatrix * viewPos;
}

#elif defined(FRAGMENT_SHADER)

uniform sampler2D gtexture;
uniform float alphaTestRef;
#if defined(GBUFFER_PARTICLES) && defined(RAIN_SPLASHES)
uniform float rainStrength;
#include "/lib/rain_splashes.glsl"
#endif
#if defined(GBUFFER_HAND) || defined(GBUFFER_ENTITY)
uniform float frameTimeCounter;
#ifdef GBUFFER_HAND
uniform int heldItemId;
uniform int heldItemId2;
in float vHandX;
#endif
#include "/lib/noise.glsl"
#include "/lib/modules/held_emissives.glsl"
#endif
#ifdef GBUFFER_ENTITY
uniform vec4 entityColor;
#ifdef MASKED_EMISSION
#include "/lib/modules/mob_emission.glsl"
#endif
#endif
#if defined(GBUFFER_TERRAIN) && defined(MASKED_EMISSION)
#include "/lib/modules/masked_emission.glsl"
#endif

in vec2 vUv;
in vec2 vLm;
in vec4 vColor;
in vec3 vWorldNormal;
flat in int vMatId;
#ifdef GBUFFER_TERRAIN
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
in vec3 vFeetPos;
flat in int vNoMipmaps;
#include "/lib/noise.glsl"
#include "/lib/material_gloss.glsl"
#include "/lib/modules/surface_depth.glsl"
#elif defined(GBUFFER_DAMAGED)
in vec3 vFeetPos;
#include "/lib/modules/surface_depth.glsl"
#endif

#ifdef GBUFFER_COLOR_ONLY
/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor0;
#else
/* RENDERTARGETS: 0,1 */
layout(location = 0) out vec4 outColor0;
layout(location = 1) out vec4 outColor1;
#endif

void main() {
#ifdef NO_TEXTURE
    vec4 tex = vec4(1.0);
#elif defined(GBUFFER_TERRAIN) && !defined(NO_ALPHA_TEST)
    // Keep the original cutout mask for non-mipmapped blocks.
    vec4 tex = vNoMipmaps != 0 ? textureLod(gtexture, vUv, 0.0) : texture(gtexture, vUv);
#else
    vec4 tex = texture(gtexture, vUv);
#endif

#if defined(GBUFFER_DAMAGED) && defined(SURFACE_PARALLAX)
    vec3 nDamaged = safeNormalize(vWorldNormal, vec3(0.0, 1.0, 0.0));
    if (!gl_FrontFacing) {
        nDamaged = -nDamaged;
    }
    vec3 crackMul;
    if (!evalDamagedCrackParallax(vFeetPos, nDamaged, vUv, tex, crackMul)) {
        discard;
    }
    outColor0 = vec4(crackMul, 1.0);
    return;
#endif
#ifndef NO_ALPHA_TEST
#if defined(GBUFFER_PARTICLES) && defined(RAIN_SPLASHES)
    vec2 atlasPos = vUv * vec2(textureSize(gtexture, 0));
    vec2 pixel = fwidth(atlasPos);
    bool splash = isSplashTexel(tex);
    if (splash) {
        float rainFactor = smoothstep(0.05, 0.35, rainStrength) * smoothstep(0.88, 0.96, vLm.y);
        tex = evalSplashParticle(atlasPos, max(pixel.x, pixel.y), tex.r, rainFactor);
    }
    if (splash ? tex.a * vColor.a < 0.025 : tex.a < alphaTestRef) {
        discard;
    }
#else
    if (tex.a < alphaTestRef) {
        discard;
    }
#endif
#endif

    vec3 albedoSrgb = tex.rgb * vColor.rgb;

#ifdef GBUFFER_ENTITY
    // Hit flash (red) & creeper swell flash (white)
    albedoSrgb = mix(albedoSrgb, entityColor.rgb, entityColor.a);
    float mobEmitStr = 0.0;
#ifdef MASKED_EMISSION
    mobEmitStr = mobEmission(gtexture, vUv, tex.rgb, albedoSrgb, entityColor.a);
#endif
#endif

#ifdef GBUFFER_RAW_ALBEDO
    vec3 albedoLinear = albedoSrgb;
#else
    vec3 albedoLinear = srgbToLinear(albedoSrgb);
#endif

#ifdef GBUFFER_TERRAIN
    // Apply vanilla smooth-lighting AO linearly so dark blocks (obsidian, blackstone, coal)
    // are not double-squared into pitch-black voids
    float ao = mix(1.0, clamp01(vColor.a), 0.65);
    albedoLinear *= ao;
#endif

#ifdef GBUFFER_COLOR_ONLY
  #ifdef GBUFFER_EYES_BOOST
    albedoLinear *= 5.0;
  #endif
    outColor0 = vec4(max(albedoLinear, vec3(0.0)), clamp01(tex.a * vColor.a));
#else
    vec3 n = safeNormalize(vWorldNormal, vec3(0.0, 1.0, 0.0));
    if (!gl_FrontFacing) {
        n = -n;
    }

    float blockLight = vLm.x;
    float skyLight   = vLm.y;
    int matId        = vMatId;

  #ifdef GBUFFER_EMISSIVE
    blockLight = 1.0;
  #endif
  #ifdef GBUFFER_HAND
    applyItemEmission(matId, blockLight, albedoLinear, tex.rgb, vUv, heldItemPalette(vHandX), frameTimeCounter);
  #elif defined(GBUFFER_ENTITY)
    applyItemEmission(matId, blockLight, albedoLinear, tex.rgb, vUv, droppedItemPalette(), frameTimeCounter);
  #endif
  #ifdef GBUFFER_PARTICLES
    if (blockLight > 0.85 && luminance(albedoLinear) > 0.35) {
      #ifdef RAIN_SPLASHES
        if (!splash) matId = MAT_EMISSIVE;
      #else
        matId = MAT_EMISSIVE;
      #endif
    }
  #endif

#if defined(GBUFFER_TERRAIN)
    vec3 geoNormal = n;
    bool isMagmaCrack = false;
    bool knownOreVein = false;
    bool hasOreVein = false;
    if (matId == 10117 || matId == 10118) {
        albedoLinear = applySolidIceDepth(albedoLinear, vFeetPos, n, matId == 10118);
    } else if (matId == 10116) {
        albedoLinear = applyGemTextureDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, 1.0, 0.54);
    } else if (matId == 10112 || matId == 10113 || matId == 10120 || matId == 10121) {
        albedoLinear = applyGemTextureDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, 0.80, 0.40);
    } else if (matId == 10123) {
        albedoLinear = applyMagmaDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, tex.rgb, frameTimeCounter, isMagmaCrack);
    } else if ((matId >= 10100 && matId <= 10109) || matId == 10122) {
        albedoLinear = applyOreVeinDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, matId, tex.rgb, knownOreVein);
        hasOreVein = true;
    }
#endif
    // Write only 8 bytes/pixel total: R11F_G11F_B10F (4B) + RGBA8 (4B)
#if defined(GBUFFER_ENTITY) || defined(GBUFFER_HAND) || defined(GBUFFER_PARTICLES)
    outColor0 = vec4(max(albedoLinear, vec3(0.0)), clamp01(tex.a * vColor.a));
#else
    outColor0 = vec4(max(albedoLinear, vec3(0.0)), 1.0);
#endif
#if defined(GBUFFER_ENTITY) && defined(MASKED_EMISSION)
    if (mobEmitStr > 0.0) {
        int mLvl = mobEmissionLevel(mobEmitStr);
        if (mLvl >= 4) {
            matId = MAT_EMISSIVE;
            float peak = max(outColor0.r, max(outColor0.g, outColor0.b));
            float t = clamp01(float(mLvl - 4) / 3.0);
            float minPeak = mix(0.20, 0.38, t);
            if (peak > 1e-4 && peak < minPeak) {
                outColor0.rgb *= minPeak / peak;
            } else {
                outColor0.rgb *= mix(0.45, 0.78, t);
            }
        } else if (mLvl > 0) {
            blockLight = max(blockLight, 0.28 + 0.14 * float(mLvl));
        }
    }
#endif
#ifdef GBUFFER_TERRAIN
    if (matId >= 10300 && matId <= 10344) {
#ifdef MASKED_EMISSION
        int origMaskedId = matId;
        int mLvl = maskedEmissionLevel(matId, tex.rgb, n);
        matId = MAT_DEFAULT;
        if (origMaskedId == 10317 && mLvl > 0) {
            float spotTone = clamp01((tex.b - 0.10) / 0.14);
            outColor0.rgb = mix(vec3(0.028, 0.002, 0.058), vec3(0.058, 0.005, 0.115), spotTone) * ao;
            vec3 a = abs(n);
            if (max(a.x, max(a.y, a.z)) > 0.9999) {
                int axis = a.x > 0.9999 ? 0 : (a.y > 0.9999 ? 1 : 2);
                int face = axis * 2 + int(n[axis] < 0.0);
                vec2 pixel = floor(vUv * vec2(textureSize(gtexture, 0)));
                float seed = floor(ign(pixel) * 32.0) + 32.0;
                vec2 code = vec2(float(face * 32) + max(1.0, round(sqrt(0.24) * 31.0)), 2.0 * 64.0 + seed);
                outColor1 = vec4(code / 255.0, skyLight, packBlockLightAndMat(blockLight, MAT_GLINT, ign(gl_FragCoord.xy)));
                return;
            }
        } else if (mLvl >= 4) {
            matId = MAT_EMISSIVE;
            float peak = max(outColor0.r, max(outColor0.g, outColor0.b));
            float t = clamp01(float(mLvl - 4) / 3.0);
            float minPeak = mix(0.20, 0.38, t);
            if (peak > 1e-4 && peak < minPeak) {
                outColor0.rgb *= minPeak / peak;
            } else {
                outColor0.rgb *= mix(0.45, 0.78, t);
            }
        } else if (mLvl > 0) {
            blockLight = max(blockLight, 0.28 + 0.14 * float(mLvl));
        }
#else
        matId = MAT_DEFAULT;
#endif
    } else if (matId >= 10100) {
        vec2 pixel = floor(vUv * vec2(textureSize(gtexture, 0)));
        float grain = ign(pixel);
        bool isSolidIce = (matId == 10117 || matId == 10118);
        bool isBlueIce = (matId == 10118);
        bool ore = !isSolidIce && (matId < 10110 || matId == 10122);
        bool oreVein = hasOreVein ? knownOreVein : (ore && isVein((matId == 10109) ? 10105 : matId, tex.rgb));
        vec2 gloss = materialGloss(matId, tex.rgb, grain, oreVein);
#if !defined(ACTIVE_REDSTONE) && !defined(GLOWING_ORES)
        oreVein = false;
#else
        if (matId == 10108) oreVein = false;
#endif
        int origMatId = matId;
        matId = MAT_DEFAULT;
        if (origMatId == 10123 && isMagmaCrack) {
            matId = MAT_EMISSIVE;
            outColor0.rgb *= 0.34;
        }
        bool glowOre = false;
#ifdef GLOWING_ORES
        glowOre = oreVein;
#elif defined(ACTIVE_REDSTONE)
        glowOre = (origMatId == 10109 && oreVein);
#endif
        vec3 faceN = ore ? geoNormal : n;
        vec3 a = abs(faceN);
        if ((gloss.x > 0.0 || glowOre) && max(a.x, max(a.y, a.z)) > 0.9999) {
            // Reuse the two normal bytes on axis-aligned faces:
            // axis/sign + sqrt(strength) (3+5), sharpness + ore + texel seed (2+1+5).
            int axis = a.x > 0.9999 ? 0 : (a.y > 0.9999 ? 1 : 2);
            int face = axis * 2 + int(faceN[axis] < 0.0);
            float oreGrain = grain;
            if (ore) {
                vec3 blockCell = floor(getWorldPosMod64(vFeetPos - faceN * 0.01, cameraPosition));
                oreGrain = ign(pixel + vec2(blockCell.x * 17.0 + blockCell.y * 31.0, blockCell.z * 23.0 + blockCell.y * 13.0));
            }
            float seed = isSolidIce
                ? floor(grain * 16.0) + (isBlueIce ? 16.0 : 0.0) + 32.0
                : floor((ore ? oreGrain : grain) * 32.0) + (ore ? 32.0 : 0.0);
            float sharpness = isSolidIce ? 1.0 : ((origMatId == 10109 && glowOre) ? 3.0 : (glowOre ? max(gloss.y, 2.0) : gloss.y));
            float strengthCode = (gloss.x > 0.0) ? max(1.0, round(sqrt(gloss.x) * 31.0)) : 0.0;
            vec2 code = vec2(float(face * 32) + strengthCode, sharpness * 64.0 + seed);
            outColor1 = vec4(code / 255.0, skyLight, packBlockLightAndMat(blockLight, MAT_GLINT, ign(gl_FragCoord.xy)));
            return;
        }
        if (glowOre) {
            matId = MAT_EMISSIVE;
        }
    }
#endif
#if defined(GBUFFER_TERRAIN) && defined(AUTO_NORMALS) && !defined(DIMENSION_NETHER)
    if (matId == MAT_DEFAULT) {
        n = applyAutoNormals(n, vFeetPos, vUv);
    }
#endif
    outColor1 = packGbufferData(n, skyLight, blockLight, matId, gl_FragCoord.xy);
#endif
}

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_GBUFFER_COMMON_GLSL
