#ifndef PILGRIM_VOXEL_LIGHT_GRID_GLSL
#define PILGRIM_VOXEL_LIGHT_GRID_GLSL

#include "/lib/modules/voxel_light_options.glsl"

#define VOXEL_LIGHT_DISTANCE 24 // [16 24 32 40 48 56 64]

#if VOXEL_LIGHT_DISTANCE <= 16
#define VOXEL_GRID_WG_XZ 8
#define VOXEL_GRID_WG_Y 6
#define VOXEL_TEX_XZ 32
#define VOXEL_TEX_Y 32
#define VOXEL_CLUSTER_WG_XZ 2
#define VOXEL_CLUSTER_WG_Y 3
#elif VOXEL_LIGHT_DISTANCE <= 24
#define VOXEL_GRID_WG_XZ 12
#define VOXEL_GRID_WG_Y 8
#define VOXEL_TEX_XZ 64
#define VOXEL_TEX_Y 32
#define VOXEL_CLUSTER_WG_XZ 3
#define VOXEL_CLUSTER_WG_Y 4
#elif VOXEL_LIGHT_DISTANCE <= 32
#define VOXEL_GRID_WG_XZ 16
#define VOXEL_GRID_WG_Y 10
#define VOXEL_TEX_XZ 64
#define VOXEL_TEX_Y 64
#define VOXEL_CLUSTER_WG_XZ 4
#define VOXEL_CLUSTER_WG_Y 5
#elif VOXEL_LIGHT_DISTANCE <= 40
#define VOXEL_GRID_WG_XZ 20
#define VOXEL_GRID_WG_Y 12
#define VOXEL_TEX_XZ 128
#define VOXEL_TEX_Y 64
#define VOXEL_CLUSTER_WG_XZ 5
#define VOXEL_CLUSTER_WG_Y 6
#elif VOXEL_LIGHT_DISTANCE <= 48
#define VOXEL_GRID_WG_XZ 24
#define VOXEL_GRID_WG_Y 14
#define VOXEL_TEX_XZ 128
#define VOXEL_TEX_Y 64
#define VOXEL_CLUSTER_WG_XZ 6
#define VOXEL_CLUSTER_WG_Y 7
#elif VOXEL_LIGHT_DISTANCE <= 56
#define VOXEL_GRID_WG_XZ 28
#define VOXEL_GRID_WG_Y 16
#define VOXEL_TEX_XZ 128
#define VOXEL_TEX_Y 64
#define VOXEL_CLUSTER_WG_XZ 7
#define VOXEL_CLUSTER_WG_Y 8
#else
#define VOXEL_GRID_WG_XZ 32
#define VOXEL_GRID_WG_Y 16
#define VOXEL_TEX_XZ 128
#define VOXEL_TEX_Y 64
#define VOXEL_CLUSTER_WG_XZ 8
#define VOXEL_CLUSTER_WG_Y 8
#endif

const int MAX_VOXEL_LIGHTS = 254;
const int VOXEL_GRID_XZ    = VOXEL_GRID_WG_XZ * 4;
const int VOXEL_GRID_Y     = VOXEL_GRID_WG_Y * 4;
const ivec3 VOXEL_GRID_SIZE    = ivec3(VOXEL_GRID_XZ, VOXEL_GRID_Y, VOXEL_GRID_XZ);
const ivec3 VOXEL_HALF_GRID    = VOXEL_GRID_SIZE / 2;
const ivec3 VOXEL_TEX_SIZE     = ivec3(VOXEL_TEX_XZ, VOXEL_TEX_Y, VOXEL_TEX_XZ);
const ivec3 VOXEL_TEX_MASK     = VOXEL_TEX_SIZE - 1;
const ivec3 VOXEL_CLUSTER_SIZE = ivec3(VOXEL_GRID_WG_XZ, VOXEL_GRID_WG_Y, VOXEL_GRID_WG_XZ);

bool voxelCellInBounds(ivec3 cell) {
    return all(greaterThanEqual(cell, ivec3(0))) && all(lessThan(cell, VOXEL_GRID_SIZE));
}

ivec3 voxelCameraCell(vec3 camPos) {
    return ivec3(floor(camPos));
}

vec3 voxelGridPos(vec3 feetPos, vec3 camPos) {
    return feetPos + fract(camPos) + vec3(VOXEL_HALF_GRID);
}

ivec3 voxelToroidalTexel(ivec3 worldCell) {
    return worldCell & VOXEL_TEX_MASK;
}

ivec3 voxelSourceTexel(ivec3 cell, vec3 camPos) {
    return voxelToroidalTexel(voxelCameraCell(camPos) + cell - VOXEL_HALF_GRID);
}

float voxelLightFade(vec3 feetPos) {
    const float innerY = float(VOXEL_HALF_GRID.y) - 8.0;
    const float outerY = float(VOXEL_HALF_GRID.y) - 1.5;
    float ay = abs(feetPos.y);
    if (ay >= outerY) return 0.0;
    const float innerXZ = float(VOXEL_HALF_GRID.x) - 10.0;
    const float outerXZ = float(VOXEL_HALF_GRID.x) - 2.0;
    float xz2 = dot(feetPos.xz, feetPos.xz);
    if (xz2 >= outerXZ * outerXZ) return 0.0;
    float fadeY = (ay <= innerY) ? 1.0 : (1.0 - smoothstep(innerY, outerY, ay));
    if (xz2 <= innerXZ * innerXZ) return fadeY;
    return (1.0 - smoothstep(innerXZ, outerXZ, sqrt(xz2))) * fadeY;
}

#endif // PILGRIM_VOXEL_LIGHT_GRID_GLSL
