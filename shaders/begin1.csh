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

    // Fresh geometry replaces the previous frame regardless of visibility.
    uint fresh = (prev >> 16u) & 0x7FFFu;
    if (fresh != 0u) {
        imageStore(pilgrimVoxelBlocks, texel, uvec4(fresh));
        return;
    }
    vec3 cellRelCenter = vec3(cell - VOXEL_HALF_GRID) + 0.5 - fract(cameraPosition);
    float voxelRadius = float(VOXEL_HALF_GRID.x);
    if (dot(cellRelCenter, cellRelCenter) > voxelRadius * voxelRadius) return;
    vec3 viewCenter = (gbufferModelView * vec4(cellRelCenter, 1.0)).xyz;
    vec4 clip = gbufferProjection * vec4(viewCenter, 1.0);
    vec2 pad = vec2(gbufferProjection[0][0], gbufferProjection[1][1]) * 0.90;
    bool nearPlayer = dot(cellRelCenter, cellRelCenter) <= 25.0 && viewCenter.z <= 1.0;
    bool inView = nearPlayer
               || (clip.w > 0.0
                   && abs(clip.x) <= clip.w * 0.94 + pad.x
                   && abs(clip.y) <= clip.w * 0.94 + pad.y
                   && clip.z >= -clip.w && clip.z <= clip.w);
    if (inView) {
        uint activeBits = prev & 0x7FFFu;
        if (activeBits == 0u) {
            imageStore(pilgrimVoxelBlocks, texel, uvec4(0u));
            return;
        }
        // Use unused bits 15 and 31 as a 2-bit miss counter so transient culling
        // while moving doesn't blink active voxel shadows out for a frame.
        uint misses = ((prev >> 15u) & 1u) | (((prev >> 31u) & 1u) << 1u);
        vec3 camDelta = cameraPosition - previousCameraPosition;
        bool moving = dot(camDelta, camDelta) > 1e-6;
        uint maxMisses = moving ? 3u : 1u;
        if (misses >= maxMisses) {
            imageStore(pilgrimVoxelBlocks, texel, uvec4(0u));
        } else {
            misses += 1u;
            uint packedMiss = ((misses & 1u) << 15u) | (((misses >> 1u) & 1u) << 31u);
            imageStore(pilgrimVoxelBlocks, texel, uvec4(activeBits | packedMiss));
        }
    }
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
