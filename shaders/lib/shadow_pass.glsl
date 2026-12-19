#ifndef LIB_SHADOW_PASS_GLSL
#define LIB_SHADOW_PASS_GLSL

#include "/lib/thickness_options.glsl"
#include "/lib/light_options.glsl"
#include "/lib/modules/cloud_collision_options.glsl"

#if !defined(SHADOW_SOLID) && !defined(SHADOW_CUTOUT) && !defined(SHADOW_TRANSLUCENT) && !defined(SHADOW_ENTITIES)
#define SHADOW_FALLBACK
#endif

#if defined(VERTEX_SHADER) && defined(USE_LIGHT_GRID) && !defined(SHADOW_ENTITIES)
#extension GL_ARB_shader_image_load_store : require
#define SHADOW_RECORD_LIGHT
#endif

#if defined(VERTEX_SHADER) && defined(CLOUD_COLLISION) && defined(IRIS_FEATURE_CUSTOM_IMAGES) && defined(IRIS_FEATURE_COMPUTE_SHADERS) && !defined(SHADOW_ENTITIES) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#extension GL_ARB_shader_image_load_store : require
#endif

#if defined(VERTEX_SHADER) && (defined(TRACE_ICE) || defined(TRACE_GLASS)) && (defined(SHADOW_TRANSLUCENT) || defined(SHADOW_FALLBACK))
#extension GL_ARB_shader_image_load_store : require
#define WRITE_BOUNDARIES
#endif

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/iris_compat.glsl"
#include "/lib/modules/cloud_grid.glsl"

#if defined(VERTEX_SHADER) && defined(USE_CLOUD_GRID) && !defined(SHADOW_ENTITIES)
#define SHADOW_RECORD_CLOUDS
#endif

#if defined(VERTEX_SHADER)

#include "/lib/shadows.glsl"

#if defined(SHADOW_FALLBACK) || defined(SHADOW_CUTOUT) || defined(SHADOW_TRANSLUCENT) || defined(SHADOW_RECORD_LIGHT) || defined(SHADOW_RECORD_CLOUDS)
in vec4 mc_Entity;
in vec4 at_midBlock;
uniform vec3 cameraPosition;
#endif

#ifdef SHADOW_RECORD_CLOUDS
layout(r32ui) uniform writeonly uimage3D pilgrimCloudBlocks;

void recordCloudBlock(vec3 modelPos, int blockId) {
    if (blockId == BLOCK_WATER || blockId == BLOCK_FOLIAGE_GROUND) return;
    vec3 worldPos = modelPos + at_midBlock.xyz * (1.0 / 64.0) + cameraPosition;
    if (worldPos.y < CLOUD_GRID_Y_MIN || worldPos.y >= CLOUD_GRID_Y_MAX) return;
    ivec3 cell = cloudGridCell(worldPos, cameraPosition);
    if (!cloudCellInBounds(cell)) return;
    imageStore(pilgrimCloudBlocks, cloudSourceTexel(cell, cameraPosition), uvec4(1u));
}
#endif

#ifdef SHADOW_RECORD_LIGHT
#include "/lib/light_grid.glsl"
layout(r32ui) uniform coherent uimage3D pilgrimSources;

void recordLight(vec3 pos, int id) {
    if (id >= 11000) id -= 1000;
    int slot = (id == BLOCK_LAVA || id == 10123) ? 9 : id == BLOCK_PORTAL ? 6 : id == 10109 ? 4 : id - 10200;
    if (slot < 0 || slot >= 12) return;
    vec3 center = lightGridPosition(pos + at_midBlock.xyz / 64.0, cameraPosition);
    ivec3 cell = ivec3(floor(center));
    if (!lightCellInBounds(cell)) return;
    // Duplicate faces are idempotent. Store occupied thirds along each axis.
    uvec3 sub = uvec3(fract(center) * 3.0);
    uint bits = (1u << uint(slot)) | (4096u << sub.x) | (32768u << sub.y) | (262144u << sub.z);
    imageAtomicOr(pilgrimSources, lightSourceTexel(cell, cameraPosition), bits);
}
#endif

in vec3 vaPosition;
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform vec3 chunkOffset;

#if defined(SHADOW_SOLID)

void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
  #ifdef SHADOW_RECORD_LIGHT
    if ((gl_VertexID & 3) == 0) recordLight(vaPosition + chunkOffset, int(mc_Entity.x + 0.5));
  #endif
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
#else
    vec3 modelPos = vaPosition + chunkOffset;
  #ifdef SHADOW_RECORD_LIGHT
    if ((gl_VertexID & 3) == 0) recordLight(modelPos, int(mc_Entity.x + 0.5));
  #endif
  #ifdef SHADOW_RECORD_CLOUDS
    if ((gl_VertexID & 3) == 0) recordCloudBlock(modelPos, blockMaterialId(int(mc_Entity.x + 0.5)));
  #endif
    gl_Position = distortShadowClip(projectionMatrix * modelViewMatrix * vec4(modelPos, 1.0));
#endif
}

#elif defined(SHADOW_TRANSLUCENT)

#ifdef WRITE_BOUNDARIES
#include "/lib/volume_grid.glsl"
in vec3 vaNormal;
layout(r32ui) uniform coherent uimage3D boundaryImage;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjection;

uint projectedVolumeTiles(vec3 center) {
    vec3 v = (gbufferModelView * vec4(center, 1.0)).xyz;
    if (v.z >= 0.9) return 0u;
    vec2 scale = vec2(gbufferProjection[0][0], gbufferProjection[1][1]);
    vec2 lo = v.xy - 0.9;
    vec2 hi = v.xy + 0.9;
    lo = lo * scale / max(vec2(-v.z) + sign(lo) * 0.9, vec2(0.001));
    hi = hi * scale / max(vec2(-v.z) - sign(hi) * 0.9, vec2(0.001));
    if (any(greaterThan(lo, vec2(1))) || any(lessThan(hi, vec2(-1)))) return 0u;
    ivec2 a = ivec2(clamp((lo + 1.0) * vec2(4, 2), vec2(0), vec2(7, 3)));
    ivec2 b = ivec2(clamp((hi + 1.0) * vec2(4, 2), vec2(0), vec2(7, 3)));
    uint row = ((2u << uint(b.x)) - (1u << uint(a.x)));
    uint mask = 0u;
    for (int y = a.y; y <= b.y; ++y) mask |= row << uint(8 * y);
    return mask;
}
#endif

void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
  #ifdef SHADOW_RECORD_LIGHT
    if ((gl_VertexID & 3) == 0) recordLight(vaPosition + chunkOffset, int(mc_Entity.x + 0.5));
  #endif
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
#else
    int mappedBlockId = int(mc_Entity.x + 0.5);
    int blockId = blockMaterialId(mappedBlockId);
    vec3 modelPos = vaPosition + chunkOffset;
  #ifdef SHADOW_RECORD_LIGHT
    if ((gl_VertexID & 3) == 0) recordLight(modelPos, mappedBlockId);
  #endif
    if (blockId == BLOCK_WATER) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }
  #ifdef SHADOW_RECORD_CLOUDS
    if ((gl_VertexID & 3) == 0) recordCloudBlock(modelPos, blockId);
  #endif
  #ifdef WRITE_BOUNDARIES
    uint material = volumeType(blockId);
    if (material != 0u && (gl_VertexID & 3) == 0) {
        vec3 center = modelPos + at_midBlock.xyz * (1.0 / 64.0) + fract(cameraPosition);
        ivec3 cell = ivec3(floor(center)) + VOLUME_GRID_ORIGIN;
        vec3 rel = vec3(cell - VOLUME_GRID_ORIGIN) + 0.5 - fract(cameraPosition);
        vec3 nearest = max(abs(rel) - 0.5, vec3(0.0));
        if (volumeGridContains(cell) && dot(nearest, nearest) < sq(VOLUME_FAR)) {
            uint tiles = projectedVolumeTiles(rel);
            if (tiles != 0u) {
    #ifdef TRACE_ICE
                if (material == VOLUME_ICE) imageAtomicOr(boundaryImage, ICE_MASK, tiles);
    #endif
                int axis = volumeMajorAxis(vaNormal);
                uint face = volumeFaceBit(axis, vaNormal[axis] > 0.0);
                imageAtomicOr(boundaryImage, volumeFaceTexel(cell), (face | (material << 6u)) << volumeFaceShift(cell));
            }
        }
    }
  #endif
  #ifndef GLASS_SHADOWS
    if (blockId == BLOCK_GLASS || blockId == BLOCK_STAINED_GLASS) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }
  #endif
    gl_Position = distortShadowClip(projectionMatrix * modelViewMatrix * vec4(modelPos, 1.0));
#endif
}

#elif defined(SHADOW_ENTITIES)

in vec2 vaUV0;
uniform mat4 textureMatrix;
uniform mat4 shadowModelViewInverse;

out vec2 vUv;
out vec3 vEntityFeetPos;

void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
    vUv = vec2(0.0);
    vEntityFeetPos = vec3(0.0);
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
#else
    vec4 viewPos = modelViewMatrix * vec4(vaPosition + chunkOffset, 1.0);
    vEntityFeetPos = (shadowModelViewInverse * viewPos).xyz;
    vUv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    gl_Position = distortShadowClip(projectionMatrix * viewPos);
#endif
}

#else // SHADOW_CUTOUT or SHADOW_FALLBACK

in vec2 vaUV0;
#ifdef WEATHER_SHADOWS
uniform float rainStrength;
#endif
uniform mat4 textureMatrix;

#if defined(SHADOW_FALLBACK) && defined(MC_RENDER_STAGE_ENTITIES)
uniform mat4 shadowModelViewInverse;
uniform int renderStage;

flat out int vIsEntity;
out vec3 vEntityFeetPos;
#endif

#ifdef WRITE_BOUNDARIES
#include "/lib/volume_grid.glsl"
in vec3 vaNormal;
layout(r32ui) uniform coherent uimage3D boundaryImage;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjection;

// Project a bounding sphere enclosing the whole block, including clipped faces.
uint projectedVolumeTiles(vec3 center) {
    vec3 v = (gbufferModelView * vec4(center, 1.0)).xyz;
    if (v.z >= 0.9) return 0u;
    vec2 scale = vec2(gbufferProjection[0][0], gbufferProjection[1][1]);
    vec2 lo = v.xy - 0.9;
    vec2 hi = v.xy + 0.9;
    lo = lo * scale / max(vec2(-v.z) + sign(lo) * 0.9, vec2(0.001));
    hi = hi * scale / max(vec2(-v.z) - sign(hi) * 0.9, vec2(0.001));
    if (any(greaterThan(lo, vec2(1))) || any(lessThan(hi, vec2(-1)))) return 0u;
    ivec2 a = ivec2(clamp((lo + 1.0) * vec2(4, 2), vec2(0), vec2(7, 3)));
    ivec2 b = ivec2(clamp((hi + 1.0) * vec2(4, 2), vec2(0), vec2(7, 3)));
    uint row = ((2u << uint(b.x)) - (1u << uint(a.x)));
    uint mask = 0u;
    for (int y = a.y; y <= b.y; ++y) mask |= row << uint(8 * y);
    return mask;
}
#endif

out vec2 vUv;
flat out int vNoMipmaps;

void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
  #if defined(SHADOW_FALLBACK) && defined(MC_RENDER_STAGE_ENTITIES)
    vIsEntity = 0;
    vEntityFeetPos = vec3(0.0);
  #endif
  #ifdef SHADOW_RECORD_LIGHT
    if ((gl_VertexID & 3) == 0) recordLight(vaPosition + chunkOffset, int(mc_Entity.x + 0.5));
  #endif
    vUv = vec2(0.0);
    vNoMipmaps = 0;
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    return;
#else
    int mappedBlockId = int(mc_Entity.x + 0.5);
    int blockId = blockMaterialId(mappedBlockId);
    vNoMipmaps = int(blockUsesBaseMip(mappedBlockId));

    vec3 modelPos = vaPosition + chunkOffset;
  #ifdef SHADOW_RECORD_LIGHT
    if ((gl_VertexID & 3) == 0) recordLight(modelPos, mappedBlockId);
  #endif
    // Cull whole plants by block center so no triangle straddles the cutoff.
    // Keep tree canopies, buildings and solid terrain in the outer band.
    bool skipCaster = false;
  #ifdef SHADOW_FALLBACK
    skipCaster = blockId == BLOCK_WATER;
  #endif
    if (blockId == BLOCK_FOLIAGE_GROUND) {
        vec3 offset = fract(cameraPosition);
        vec3 center = floor(modelPos + at_midBlock.xyz * (1.0 / 64.0) + offset) + 0.5 - offset;
        float plantRange = shadowDistance;
  #ifdef WEATHER_SHADOWS
        // Keep a guard band for short shadows cast into the visible area.
        plantRange *= mix(1.0, 0.60, smoothstep(0.75, 1.0, rainStrength));
  #endif
        skipCaster = dot(center, center) >= sq(plantRange);
    }
    if (skipCaster) {
  #if defined(SHADOW_FALLBACK) && defined(MC_RENDER_STAGE_ENTITIES)
        vIsEntity = 0;
        vEntityFeetPos = vec3(0.0);
  #endif
        vUv = vec2(0.0);
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }

  #ifdef SHADOW_RECORD_CLOUDS
    if ((gl_VertexID & 3) == 0) recordCloudBlock(modelPos, blockId);
  #endif

  #ifdef WRITE_BOUNDARIES
    uint material = volumeType(blockId);
    if (material != 0u && (gl_VertexID & 3) == 0) {
        vec3 center = modelPos + at_midBlock.xyz * (1.0 / 64.0) + fract(cameraPosition);
        ivec3 cell = ivec3(floor(center)) + VOLUME_GRID_ORIGIN;
        vec3 rel = vec3(cell - VOLUME_GRID_ORIGIN) + 0.5 - fract(cameraPosition);
        // A block straddling the cutoff may still have a visible near face.
        vec3 nearest = max(abs(rel) - 0.5, vec3(0.0));
        if (volumeGridContains(cell) && dot(nearest, nearest) < sq(VOLUME_FAR)) {
            uint tiles = projectedVolumeTiles(rel);
            if (tiles != 0u) {
    #ifdef TRACE_ICE
                if (material == VOLUME_ICE) imageAtomicOr(boundaryImage, ICE_MASK, tiles);
    #endif
                int axis = volumeMajorAxis(vaNormal);
                uint face = volumeFaceBit(axis, vaNormal[axis] > 0.0);
                imageAtomicOr(boundaryImage, volumeFaceTexel(cell), (face | (material << 6u)) << volumeFaceShift(cell));
            }
        }
    }
  #endif
  #ifndef GLASS_SHADOWS
    if (blockId == BLOCK_GLASS || blockId == BLOCK_STAINED_GLASS) {
    #if defined(SHADOW_FALLBACK) && defined(MC_RENDER_STAGE_ENTITIES)
        vIsEntity = 0;
        vEntityFeetPos = vec3(0.0);
    #endif
        vUv = vec2(0.0);
        vNoMipmaps = 0;
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }
  #endif
    vec4 viewPos = modelViewMatrix * vec4(modelPos, 1.0);

  #if defined(SHADOW_FALLBACK) && defined(MC_RENDER_STAGE_ENTITIES)
    vIsEntity = (renderStage == MC_RENDER_STAGE_ENTITIES) ? 1 : 0;
    vEntityFeetPos = (vIsEntity == 1) ? (shadowModelViewInverse * viewPos).xyz : vec3(0.0);
  #endif
    // Canopy leaves remain steady in shadow pass so 1-pixel alpha cutouts don't crawl across texels
    vUv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    gl_Position = distortShadowClip(projectionMatrix * viewPos);
#endif
}

#endif // Shadow vertex stage modes

#elif defined(FRAGMENT_SHADER)

#if defined(SHADOW_SOLID) || defined(SHADOW_TRANSLUCENT)

// Pure depth-only pass: zero discard, zero texture fetch -> full Hi-Z / Early-Z!
void main() {
}

#elif defined(SHADOW_ENTITIES)

uniform sampler2D gtexture;
uniform float alphaTestRef;

in vec2 vUv;
in vec3 vEntityFeetPos;

void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
    discard;
#else
    if (dot(vEntityFeetPos, vEntityFeetPos) > 4096.0) {
        discard;
    }
    if (alphaTestRef > 0.0 && texture(gtexture, vUv).a < alphaTestRef) {
        discard;
    }
#endif
}

#else // SHADOW_CUTOUT or SHADOW_FALLBACK

uniform sampler2D gtexture;
uniform float alphaTestRef;

#if defined(SHADOW_FALLBACK) && defined(MC_RENDER_STAGE_ENTITIES)
flat in int vIsEntity;
in vec3 vEntityFeetPos;
#endif
in vec2 vUv;
flat in int vNoMipmaps;

// Depth-only pass: no color outputs -> zero shadowcolor VRAM allocation or ROP traffic
void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
    discard;
#else
  #if defined(SHADOW_FALLBACK) && defined(MC_RENDER_STAGE_ENTITIES)
    // Hard-cap entity/player shadow casting at 64 blocks regardless of shadowDistance setting
    if (vIsEntity == 1 && dot(vEntityFeetPos, vEntityFeetPos) > 4096.0) {
        discard;
    }
  #endif
    if (alphaTestRef > 0.0) {
        float alpha = vNoMipmaps != 0 ? textureLod(gtexture, vUv, 0.0).a : texture(gtexture, vUv).a;
        if (alpha < alphaTestRef) {
            discard;
        }
    }
#endif
}

#endif // Shadow fragment stage modes

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_SHADOW_PASS_GLSL
