#ifndef LIB_SHADOW_PASS_GLSL
#define LIB_SHADOW_PASS_GLSL

#if defined(VERTEX_SHADER) && defined(IRIS_FEATURE_CUSTOM_IMAGES) && !defined(SHADOW_SOLID) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#extension GL_ARB_shader_image_load_store : require
#define WRITE_ICE_BOUNDARIES
#endif

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/iris_compat.glsl"

#if defined(VERTEX_SHADER)

#include "/lib/shadows.glsl"

#ifdef SHADOW_SOLID

in vec3 vaPosition;

uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform vec3 chunkOffset;

void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
#else
    vec3 modelPos = vaPosition + chunkOffset;
    gl_Position = distortShadowClip(projectionMatrix * modelViewMatrix * vec4(modelPos, 1.0));
#endif
}

#else

in vec3 vaPosition;
in vec2 vaUV0;
in vec4 mc_Entity;

uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 textureMatrix;
uniform vec3 chunkOffset;

#ifdef MC_RENDER_STAGE_ENTITIES
uniform mat4 shadowModelViewInverse;
uniform int renderStage;

flat out int vIsEntity;
out vec3 vEntityFeetPos;
#endif
#ifdef WRITE_ICE_BOUNDARIES
#include "/lib/ice_thickness.glsl"
in vec4 at_midBlock;
in vec3 vaNormal;
uniform vec3 cameraPosition;
layout(r32ui) uniform coherent uimage3D iceBoundaryImage;
#endif
out vec2 vUv;

void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
  #ifdef MC_RENDER_STAGE_ENTITIES
    vIsEntity = 0;
    vEntityFeetPos = vec3(0.0);
  #endif
    vUv = vec2(0.0);
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    return;
#else
    int blockId = int(mc_Entity.x + 0.5);

    // Cull water from shadow pass so sunlight reaches seafloor & no shadowtex1 copy is needed.
    // Foliage stays steady in shadow pass so thin cutouts don't crawl across shadow texels.
    if (blockId == BLOCK_WATER) {
  #ifdef MC_RENDER_STAGE_ENTITIES
        vIsEntity = 0;
        vEntityFeetPos = vec3(0.0);
  #endif
        vUv = vec2(0.0);
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }

    vec3 modelPos = vaPosition + chunkOffset;
#ifdef WRITE_ICE_BOUNDARIES
    if (blockId == BLOCK_ICE && (gl_VertexID & 3) == 0) {
        vec3 center = modelPos + at_midBlock.xyz * (1.0 / 64.0) + fract(cameraPosition);
        ivec3 cell = ivec3(floor(center)) + ICE_GRID_ORIGIN;
        if (iceGridContains(cell)) {
            int axis = iceMajorAxis(vaNormal);
            uint face = iceFaceBit(axis, vaNormal[axis] > 0.0);
            imageAtomicOr(iceBoundaryImage, iceFaceTexel(cell), face << iceFaceShift(cell));
            memoryBarrier();
        }
    }
#endif
    vec4 viewPos = modelViewMatrix * vec4(modelPos, 1.0);

  #ifdef MC_RENDER_STAGE_ENTITIES
    vIsEntity = (renderStage == MC_RENDER_STAGE_ENTITIES) ? 1 : 0;
    vEntityFeetPos = (vIsEntity == 1) ? (shadowModelViewInverse * viewPos).xyz : vec3(0.0);
  #endif
    // Canopy leaves remain steady in shadow pass so 1-pixel alpha cutouts don't crawl across texels
    vUv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    gl_Position = distortShadowClip(projectionMatrix * viewPos);
#endif
}

#endif // SHADOW_SOLID

#elif defined(FRAGMENT_SHADER)

#ifdef SHADOW_SOLID

// Pure depth-only solid pass: zero discard, zero texture fetch -> full Hi-Z / Early-Z!
void main() {
}

#else

uniform sampler2D gtexture;
uniform float alphaTestRef;

#ifdef MC_RENDER_STAGE_ENTITIES
flat in int vIsEntity;
in vec3 vEntityFeetPos;
#endif
in vec2 vUv;

// Depth-only pass: no color outputs -> zero shadowcolor VRAM allocation or ROP traffic
void main() {
#if defined(DIMENSION_NETHER) || defined(DIMENSION_END)
    discard;
#else
  #ifdef MC_RENDER_STAGE_ENTITIES
    // Hard-cap entity/player shadow casting at 64 blocks regardless of shadowDistance setting
    if (vIsEntity == 1 && dot(vEntityFeetPos, vEntityFeetPos) > 4096.0) {
        discard;
    }
  #endif
    if (alphaTestRef > 0.0 && texture(gtexture, vUv).a < alphaTestRef) {
        discard;
    }
#endif
}

#endif // SHADOW_SOLID

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_SHADOW_PASS_GLSL
