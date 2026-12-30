#version 430 core
#include "/lib/modules/voxel_light_grid.glsl"
#ifdef USE_VOXEL_LIGHT
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(4, 4, 4);
layout(r32ui) uniform uimage3D pilgrimVoxelBlocks;

uniform sampler2D depthtex0;
uniform vec3 cameraPosition;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjection;
uniform mat4 gbufferProjectionInverse;

void main() {
    ivec3 offset = ivec3(gl_GlobalInvocationID) - ivec3(8);
    ivec3 cell = VOXEL_HALF_GRID + offset;
    if (!voxelCellInBounds(cell)) return;

    ivec3 worldCell = voxelCameraCell(cameraPosition) + offset;
    ivec3 texel = voxelToroidalTexel(worldCell);
    uint prev = imageLoad(pilgrimVoxelBlocks, texel).r;
    if ((prev & 1u) == 0u || ((prev >> 1u) & 4095u) != 0u || ((prev >> 16u) & 0x7FFFu) != 0u) return;

    vec3 cellRelCenter = vec3(offset) + 0.5 - fract(cameraPosition);
    vec3 camFwd = -vec3(gbufferModelView[0][2], gbufferModelView[1][2], gbufferModelView[2][2]);
    float projAlongFwd = dot(cellRelCenter, camFwd);
    if (projAlongFwd <= -0.5) return;

    vec3 testPt = clamp(camFwd * max(projAlongFwd, 0.25), cellRelCenter - 0.42, cellRelCenter + 0.42);
    vec3 viewTest = (gbufferModelView * vec4(testPt, 1.0)).xyz;
    if (viewTest.z >= -0.05) return;

    vec4 clip = gbufferProjection * vec4(viewTest, 1.0);
    if (clip.w <= 0.0) return;

    vec2 ndc = clip.xy / clip.w;
    if (abs(ndc.x) > 0.99 || abs(ndc.y) > 0.99) return;

    float sceneDepth = texture(depthtex0, ndc * 0.5 + 0.5).r;
    bool empty = sceneDepth >= 0.999999;
    if (!empty) {
        vec4 projPos = gbufferProjectionInverse * vec4(ndc, sceneDepth * 2.0 - 1.0, 1.0);
        float sceneLinearZ = -projPos.z / projPos.w;
        empty = sceneLinearZ > -viewTest.z + 0.05;
    }
    if (empty) {
        imageStore(pilgrimVoxelBlocks, texel, uvec4(0u));
    }
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
