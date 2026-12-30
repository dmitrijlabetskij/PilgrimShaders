#include "/lib/modules/voxel_light_grid.glsl"
#ifdef USE_VOXEL_LIGHT
#include "/lib/light_palette.glsl"

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(16, 8, 16);

layout(r32ui) uniform readonly uimage3D pilgrimVoxelBlocks;
#if VOXEL_GI_PASS == 0
layout(rgba16f) uniform readonly image3D pilgrimVoxelGI0;
layout(rgba16f) uniform writeonly image3D pilgrimVoxelGI1;
#define SRC_GI pilgrimVoxelGI0
#define DST_GI pilgrimVoxelGI1
#else
layout(rgba16f) uniform readonly image3D pilgrimVoxelGI1;
layout(rgba16f) uniform writeonly image3D pilgrimVoxelGI0;
#define SRC_GI pilgrimVoxelGI1
#define DST_GI pilgrimVoxelGI0
#endif

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform int frameCounter;

const ivec3 GI_SIZE = ivec3(64, 32, 64);
const ivec3 GI_HALF = ivec3(32, 16, 32);
const ivec3 GI_MASK = ivec3(63, 31, 63);

void main() {
    ivec3 cell = ivec3(gl_GlobalInvocationID);
    ivec3 camCell = voxelCameraCell(cameraPosition);
    ivec3 worldCell = camCell + cell - GI_HALF;
    ivec3 giT = worldCell & GI_MASK;

    ivec3 voxelCell = worldCell - camCell + VOXEL_HALF_GRID;
    if (!voxelCellInBounds(voxelCell)) {
        imageStore(DST_GI, giT, vec4(0.0));
        return;
    }

#if VOXEL_GI_PASS == 0
    ivec3 prevCamCell = voxelCameraCell(previousCameraPosition);
    ivec3 prevCell = worldCell - prevCamCell + GI_HALF;
    if (frameCounter == 0 || any(lessThan(prevCell, ivec3(0))) || any(greaterThanEqual(prevCell, GI_SIZE))) {
        imageStore(DST_GI, giT, vec4(0.0));
        return;
    }
#endif

    uint bits = imageLoad(pilgrimVoxelBlocks, voxelToroidalTexel(worldCell)).r;
    uint emitMask = (bits >> 1u) & 4095u;
    if ((bits & 1u) != 0u && emitMask == 0u) {
        imageStore(DST_GI, giT, vec4(0.0));
        return;
    }
    if (emitMask != 0u) {
        vec3 sum = vec3(0.0);
        float count = 0.0;
        uint m = emitMask;
        while (m != 0u) {
            sum += LIGHT_COLORS[findLSB(m)];
            count += 1.0;
            m &= m - 1u;
        }
        uint lvl = (bits >> 13u) & 3u;
        float strength = (lvl == 0u) ? 1.0 : ((lvl == 1u) ? 0.50 : ((lvl == 2u) ? 0.26 : 0.085));
        imageStore(DST_GI, giT, vec4((sum / max(count, 1.0)) * strength, 1.0));
        return;
    }

    vec3 sumOpen = vec3(0.0);
    vec3 maxRGB = vec3(0.0);
    float openCount = 0.0;
    const ivec3 offs[6] = ivec3[6](
        ivec3(1, 0, 0), ivec3(-1, 0, 0),
        ivec3(0, 1, 0), ivec3(0, -1, 0),
        ivec3(0, 0, 1), ivec3(0, 0, -1)
    );
    for (int i = 0; i < 6; ++i) {
        ivec3 nc = cell + offs[i];
        if (any(lessThan(nc, ivec3(0))) || any(greaterThanEqual(nc, GI_SIZE))) continue;
        ivec3 nt = (worldCell + offs[i]) & GI_MASK;
        vec4 s = imageLoad(SRC_GI, nt);
        if (s.a > 0.5) {
            sumOpen += s.rgb;
            maxRGB = max(maxRGB, s.rgb);
            openCount += 1.0;
        }
    }
    vec3 prop = (openCount > 0.0) ? mix(sumOpen / openCount, maxRGB, 0.85) * 0.87 : vec3(0.0);
    imageStore(DST_GI, giT, vec4(prop, 1.0));
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
