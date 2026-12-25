#ifndef PILGRIM_CLOUD_GRID_GLSL
#define PILGRIM_CLOUD_GRID_GLSL

#include "/lib/modules/cloud_collision_options.glsl"

#ifdef CLOUDS_ENABLED
#ifdef CLOUD_COLLISION
#if defined(IRIS_FEATURE_CUSTOM_IMAGES) && defined(IRIS_FEATURE_COMPUTE_SHADERS)
#if !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#define USE_CLOUD_GRID
#endif
#endif
#endif
#endif

#if CLOUD_COLLISION_STEP == 1
#define CLOUD_GRID_WG_Y 18
#if CLOUD_COLLISION_RANGE <= 24
#define CLOUD_GRID_WG_XZ 12
#elif CLOUD_COLLISION_RANGE <= 32
#define CLOUD_GRID_WG_XZ 16
#elif CLOUD_COLLISION_RANGE <= 48
#define CLOUD_GRID_WG_XZ 24
#elif CLOUD_COLLISION_RANGE <= 64
#define CLOUD_GRID_WG_XZ 32
#elif CLOUD_COLLISION_RANGE <= 96
#define CLOUD_GRID_WG_XZ 48
#else
#define CLOUD_GRID_WG_XZ 64
#endif
#elif CLOUD_COLLISION_STEP == 2
#define CLOUD_GRID_WG_Y 9
#if CLOUD_COLLISION_RANGE <= 24
#define CLOUD_GRID_WG_XZ 6
#elif CLOUD_COLLISION_RANGE <= 32
#define CLOUD_GRID_WG_XZ 8
#elif CLOUD_COLLISION_RANGE <= 48
#define CLOUD_GRID_WG_XZ 12
#elif CLOUD_COLLISION_RANGE <= 64
#define CLOUD_GRID_WG_XZ 16
#elif CLOUD_COLLISION_RANGE <= 96
#define CLOUD_GRID_WG_XZ 24
#else
#define CLOUD_GRID_WG_XZ 32
#endif
#else
#define CLOUD_GRID_WG_Y 5
#if CLOUD_COLLISION_RANGE <= 24
#define CLOUD_GRID_WG_XZ 3
#elif CLOUD_COLLISION_RANGE <= 32
#define CLOUD_GRID_WG_XZ 4
#elif CLOUD_COLLISION_RANGE <= 48
#define CLOUD_GRID_WG_XZ 6
#elif CLOUD_COLLISION_RANGE <= 64
#define CLOUD_GRID_WG_XZ 8
#elif CLOUD_COLLISION_RANGE <= 96
#define CLOUD_GRID_WG_XZ 12
#else
#define CLOUD_GRID_WG_XZ 16
#endif
#endif

const int CLOUD_GRID_XZ = CLOUD_GRID_WG_XZ * 4;
const int CLOUD_GRID_Y  = CLOUD_GRID_WG_Y * 4;
const ivec3 CLOUD_GRID_SIZE = ivec3(CLOUD_GRID_XZ, CLOUD_GRID_Y, CLOUD_GRID_XZ);
const float CLOUD_CELL_SIZE = float(CLOUD_COLLISION_STEP);
const float CLOUD_GRID_Y_MIN = 168.0;
const float CLOUD_GRID_Y_MAX = CLOUD_GRID_Y_MIN + float(CLOUD_GRID_Y) * CLOUD_CELL_SIZE;

bool cloudCellInBounds(ivec3 cell) {
    return all(greaterThanEqual(cell, ivec3(0))) && all(lessThan(cell, CLOUD_GRID_SIZE));
}

ivec2 cloudCameraCellXZ(vec3 cameraWorldPos) {
    return ivec2(floor(cameraWorldPos.xz / CLOUD_CELL_SIZE));
}

ivec3 cloudWorldCell(vec3 worldPos) {
    return ivec3(
        int(floor(worldPos.x / CLOUD_CELL_SIZE)),
        int(floor((worldPos.y - CLOUD_GRID_Y_MIN) / CLOUD_CELL_SIZE)),
        int(floor(worldPos.z / CLOUD_CELL_SIZE))
    );
}

ivec3 cloudGridCell(vec3 worldPos, vec3 cameraWorldPos) {
    ivec3 wc = cloudWorldCell(worldPos);
    ivec2 camXZ = cloudCameraCellXZ(cameraWorldPos);
    return ivec3(wc.x - camXZ.x + CLOUD_GRID_XZ / 2, wc.y, wc.z - camXZ.y + CLOUD_GRID_XZ / 2);
}

ivec3 cloudToroidalTexel(ivec3 worldCell) {
    ivec2 t = worldCell.xz % CLOUD_GRID_XZ;
    t += ivec2(lessThan(t, ivec2(0))) * CLOUD_GRID_XZ;
    return ivec3(t.x, worldCell.y, t.y);
}

ivec3 cloudSourceTexel(ivec3 cell, vec3 cameraWorldPos) {
    ivec2 camXZ = cloudCameraCellXZ(cameraWorldPos);
    return cloudToroidalTexel(ivec3(camXZ.x + cell.x - CLOUD_GRID_XZ / 2, cell.y, camXZ.y + cell.z - CLOUD_GRID_XZ / 2));
}

vec3 cloudFieldUVW(vec3 worldPos, vec3 cameraWorldPos) {
    vec2 camFrac = fract(cameraWorldPos.xz / CLOUD_CELL_SIZE);
    vec3 rel = vec3(
        (worldPos.x - cameraWorldPos.x) / CLOUD_CELL_SIZE + camFrac.x + float(CLOUD_GRID_XZ / 2),
        (worldPos.y - CLOUD_GRID_Y_MIN) / CLOUD_CELL_SIZE,
        (worldPos.z - cameraWorldPos.z) / CLOUD_CELL_SIZE + camFrac.y + float(CLOUD_GRID_XZ / 2)
    );
    return rel / vec3(CLOUD_GRID_SIZE);
}

#endif
