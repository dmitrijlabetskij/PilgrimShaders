#version 330 core
#include "/lib/thickness_options.glsl"
#ifdef TRACE_ICE
#extension GL_ARB_shader_image_load_store : require
#include "/lib/volume_grid.glsl"
layout(r32ui) uniform coherent readonly uimage3D boundaryImage;
#endif
in vec3 vaPosition;
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
flat out uint vTiles;
void main() {
#ifdef TRACE_ICE
    vTiles = imageLoad(boundaryImage, ICE_MASK).r;
#else
    vTiles = 0u;
#endif
    gl_Position = vTiles == 0u ? vec4(2,2,2,1) : projectionMatrix * modelViewMatrix * vec4(vaPosition, 1);
}
