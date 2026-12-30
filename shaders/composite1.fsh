#version 330 core
#include "/lib/modules/voxel_light_options.glsl"
/* RENDERTARGETS: 7,3 */
uniform sampler2D colortex7;
uniform sampler2D colortex3;
layout(location = 0) out vec4 outVoxelLight;
layout(location = 1) out vec4 outVoxelDepth;
void main() {
#if defined(USE_VOXEL_LIGHT) && defined(VOXEL_TEMPORAL)
    ivec2 p = ivec2(gl_FragCoord.xy);
    outVoxelLight = texelFetch(colortex7, p, 0);
    outVoxelDepth = texelFetch(colortex3, p, 0);
#else
    outVoxelLight = vec4(0.0);
    outVoxelDepth = vec4(0.0);
#endif
}
