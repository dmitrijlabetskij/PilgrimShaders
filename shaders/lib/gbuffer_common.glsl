#ifndef LIB_GBUFFER_COMMON_GLSL
#define LIB_GBUFFER_COMMON_GLSL

// =============================================================================
// Shared Opaque G-Buffer Pass Logic (Vertex & Fragment)
// Used by gbuffers_terrain, gbuffers_entities, gbuffers_block, gbuffers_hand,
// gbuffers_damagedblock, gbuffers_basic, gbuffers_line, gbuffers_spidereyes, etc.
// =============================================================================

#include "/lib/light_options.glsl"
#if defined(VERTEX_SHADER) && defined(GBUFFER_TERRAIN) && defined(USE_LIGHT_GRID) && (defined(DIMENSION_NETHER) || defined(DIMENSION_END))
#extension GL_ARB_shader_image_load_store : require
#define GBUFFER_RECORD_LIGHT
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
out vec3 vFeetPos;
#endif
#ifdef GBUFFER_HAND
out float vHandX;
#endif

#ifdef GBUFFER_RECORD_LIGHT
in vec4 at_midBlock;
#include "/lib/light_grid.glsl"
layout(r32ui) uniform coherent uimage3D pilgrimSources;

void recordTerrainLight(vec3 pos, int id) {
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
    uint bits = (1u << uint(slot)) | (4096u << sub.x) | (32768u << sub.y) | (262144u << sub.z);
    imageAtomicOr(pilgrimSources, lightSourceTexel(cell, cameraPosition), bits);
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
#endif
    bool isGroundFoliage = blockId == BLOCK_FOLIAGE_GROUND;
    if (isGroundFoliage) {
        matId = MAT_GROUND_FOLIAGE;
    } else if (blockId == BLOCK_FOLIAGE_CANOPY) {
        matId = MAT_FOLIAGE;
    } else if (blockId == BLOCK_EMISSIVE) {
        matId = MAT_EMISSIVE;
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
    vec4 viewPos = modelViewMatrix * vec4(modelPos, 1.0);
    vec3 feetPos = (gbufferModelViewInverse * viewPos).xyz;

#if defined(USE_MC_ENTITY) && defined(WAVE_ANIMATION) && !defined(NO_WAVING)
    if (isGroundFoliage || blockId == BLOCK_FOLIAGE_CANOPY) {
        vec3 worldMod64 = getWorldPosMod64(feetPos, cameraPosition);
        // Minecraft atlas V runs top (0) -> bottom (1), so UV.y < midTexCoord.y is top half
        float isTop = clamp((mc_midTexCoord.y - vaUV0.y) * 32.0, 0.0, 1.0);
        vec3 wave = calcWavingOffset(worldMod64, blockId, isTop, frameTimeCounter, rainStrength);
        viewPos.xyz += mat3(gbufferModelView) * wave;
    }
#endif
#ifdef GBUFFER_TERRAIN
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
#ifdef GBUFFER_ENTITY
uniform vec4 entityColor;
#endif
#ifdef GBUFFER_HAND
uniform int heldItemId;
uniform int heldItemId2;
uniform float frameTimeCounter;
in float vHandX;
#include "/lib/noise.glsl"
#include "/lib/modules/held_emissives.glsl"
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

#ifndef NO_ALPHA_TEST
    if (tex.a < alphaTestRef) {
        discard;
    }
#endif

    vec3 albedoSrgb = tex.rgb * vColor.rgb;

#ifdef GBUFFER_ENTITY
    // Hit flash (red) & creeper swell flash (white)
    albedoSrgb = mix(albedoSrgb, entityColor.rgb, entityColor.a);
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
    applyHeldItemEmission(matId, blockLight, albedoLinear, tex.rgb, vUv, vHandX, frameTimeCounter);
  #endif

#if defined(GBUFFER_TERRAIN)
    bool isMagmaCrack = false;
    if (matId == 10117 || matId == 10118) {
        albedoLinear = applySolidIceDepth(albedoLinear, vFeetPos, n, matId == 10118);
    } else if (matId == 10116) {
        albedoLinear = applyGemTextureDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, 1.0, 0.54);
    } else if (matId == 10112 || matId == 10113 || matId == 10120 || matId == 10121) {
        albedoLinear = applyGemTextureDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, 0.80, 0.40);
    } else if (matId == 10123) {
        albedoLinear = applyMagmaDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, tex.rgb, frameTimeCounter, isMagmaCrack);
    } else if ((matId >= 10100 && matId <= 10109 && matId != 10108) || matId == 10122) {
        int veinId = (matId == 10109) ? 10105 : matId;
        albedoLinear = applyOreVeinDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, veinId, tex.rgb);
    }
#endif
    // Write only 8 bytes/pixel total: R11F_G11F_B10F (4B) + RGBA8 (4B)
#if defined(GBUFFER_ENTITY) || defined(GBUFFER_HAND)
    outColor0 = vec4(max(albedoLinear, vec3(0.0)), clamp01(tex.a * vColor.a));
#else
    outColor0 = vec4(max(albedoLinear, vec3(0.0)), 1.0);
#endif
#ifdef GBUFFER_TERRAIN
    if (matId >= 10100) {
        vec2 pixel = floor(vUv * vec2(textureSize(gtexture, 0)));
        float grain = ign(pixel);
        vec2 gloss = materialGloss(matId, tex.rgb, grain);
#ifdef ACTIVE_REDSTONE
        // Only active redstone emits, and only on its red veins.
        if (matId == 10109 && isVein(10105, tex.rgb)) outColor0.rgb += albedoLinear * 0.55;
#endif
        bool isSolidIce = (matId == 10117 || matId == 10118);
        bool isBlueIce = (matId == 10118);
        bool ore = !isSolidIce && (matId < 10110 || matId == 10122);
        int origMatId = matId;
        matId = MAT_DEFAULT;
        if (origMatId == 10123 && isMagmaCrack) {
            matId = MAT_EMISSIVE;
            outColor0.rgb *= 0.34;
        }
#ifdef GLOWING_ORES
        if (ore && origMatId != 10108 && isVein((origMatId == 10109) ? 10105 : origMatId, tex.rgb) && gloss.x <= 0.0) {
            matId = MAT_EMISSIVE;
        }
#endif
        vec3 a = abs(n);
        if (gloss.x > 0.0 && max(a.x, max(a.y, a.z)) > 0.9999) {
            // Reuse the two normal bytes on axis-aligned faces:
            // axis/sign + sqrt(strength) (3+5), sharpness + ore + texel seed (2+1+5).
            int axis = a.x > 0.9999 ? 0 : (a.y > 0.9999 ? 1 : 2);
            int face = axis * 2 + int(n[axis] < 0.0);
            float seed = isSolidIce
                ? floor(grain * 16.0) + (isBlueIce ? 16.0 : 0.0) + 32.0
                : floor(grain * 32.0) + (ore ? 32.0 : 0.0);
            float sharpness = isSolidIce ? 1.0 : gloss.y;
            vec2 code = vec2(float(face * 32) + max(1.0, round(sqrt(gloss.x) * 31.0)), sharpness * 64.0 + seed);
            outColor1 = vec4(code / 255.0, skyLight, packBlockLightAndMat(blockLight, MAT_GLINT, ign(gl_FragCoord.xy)));
            return;
        }
    }
#endif
#if defined(GBUFFER_TERRAIN) && defined(AUTO_NORMALS)
    if (matId == MAT_DEFAULT) {
        n = applyAutoNormals(n, vFeetPos, vUv);
    }
#endif
    outColor1 = packGbufferData(n, skyLight, blockLight, matId, gl_FragCoord.xy);
#endif
}

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_GBUFFER_COMMON_GLSL
