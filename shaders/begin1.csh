#version 430 core
#include "/lib/modules/voxel_light_grid.glsl"
#ifdef USE_VOXEL_LIGHT
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(VOXEL_GRID_WG_XZ, VOXEL_GRID_WG_Y, VOXEL_GRID_WG_XZ);
layout(r32ui) uniform uimage3D pilgrimVoxelBlocks;

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjection;
uniform int frameCounter;

void main() {
    ivec3 cell = ivec3(gl_GlobalInvocationID);
    ivec3 camCell = voxelCameraCell(cameraPosition);
    ivec3 prevCamCell = voxelCameraCell(previousCameraPosition);
    ivec3 worldCell = camCell + cell - VOXEL_HALF_GRID;

    ivec3 texel = voxelToroidalTexel(worldCell);
    uint prev = imageLoad(pilgrimVoxelBlocks, texel).r;
    bool wasOutOfBounds = !voxelCellInBounds(worldCell - prevCamCell + VOXEL_HALF_GRID) || frameCounter == 0;
    if (wasOutOfBounds) {
        if (prev != 0u) {
            imageStore(pilgrimVoxelBlocks, texel, uvec4(0u));
        }
        return;
    }
    if (prev == 0u) return;

    vec3 cellRelCenter = vec3(cell - VOXEL_HALF_GRID) + 0.5 - fract(cameraPosition);
    vec4 clip = gbufferProjection * gbufferModelView * vec4(cellRelCenter, 1.0);
    bool inView = clip.w > 0.0
               && abs(clip.x) <= clip.w * 0.94
               && abs(clip.y) <= clip.w * 0.94
               && clip.z >= -clip.w && clip.z <= clip.w;
    float voxelRadius = float(VOXEL_HALF_GRID.x);
    bool withinShadow = dot(cellRelCenter, cellRelCenter) <= voxelRadius * voxelRadius;

    uint fresh = prev >> 16u;
    uint next = (fresh != 0u || (inView && withinShadow)) ? fresh : (prev & 0xFFFFu);
    if (next != prev) {
        imageStore(pilgrimVoxelBlocks, texel, uvec4(next));
    }
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
