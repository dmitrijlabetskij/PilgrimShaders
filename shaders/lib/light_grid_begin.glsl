#include "/lib/light_options.glsl"
#ifdef USE_LIGHT_GRID
#include "/lib/light_grid.glsl"
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(PILGRIM_GRID_WORKGROUPS, PILGRIM_GRID_WORKGROUPS, PILGRIM_GRID_WORKGROUPS);
layout(r32ui) uniform uimage3D pilgrimSources;

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjection;
uniform int frameCounter;

void main() {
    ivec3 cell = ivec3(gl_GlobalInvocationID);
    ivec3 camCell = lightCameraCell(cameraPosition);
    ivec3 prevCamCell = lightCameraCell(previousCameraPosition);
    ivec3 halfGrid = LIGHT_GRID_SIZE / 2;
    ivec3 worldCell = camCell + cell - halfGrid;

    ivec3 texel = lightToroidalTexel(worldCell);
    uint prev = imageLoad(pilgrimSources, texel).r;
    bool wasOutOfBounds = !lightCellInBounds(worldCell - prevCamCell + halfGrid) || frameCounter == 0;
    if (wasOutOfBounds) {
        if (prev != 0u) {
            imageStore(pilgrimSources, texel, uvec4(0u));
        }
        return;
    }
    if (prev == 0u) return;

    vec3 cellRelCenter = (vec3(cell - halfGrid) + 0.5 - fract(cameraPosition / LIGHT_CELL_SIZE)) * LIGHT_CELL_SIZE;
    vec4 clip = gbufferProjection * gbufferModelView * vec4(cellRelCenter, 1.0);
    bool inView = clip.w > 0.0
               && abs(clip.x) <= clip.w * 0.92
               && abs(clip.y) <= clip.w * 0.92
               && clip.z >= -clip.w && clip.z <= clip.w;
    if (inView) {
        if ((prev & (1u << 22u)) != 0u) {
            imageStore(pilgrimSources, texel, uvec4(prev & ~(1u << 22u)));
        } else {
            uint keep = ((prev & (1u << 21u)) != 0u) ? (prev & ((1u << 6u) | 0x1FF000u)) : 0u;
            imageStore(pilgrimSources, texel, uvec4(keep));
        }
    }
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
