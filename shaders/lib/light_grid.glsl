#ifndef PILGRIM_LIGHT_GRID_GLSL
#define PILGRIM_LIGHT_GRID_GLSL

#define COLOR_VIEW_DISTANCE 42 // [24 30 36 42 48 54 60 66 72]

// Match the image sizes selected in shaders.properties.
#if COLOR_VIEW_DISTANCE <= 24
#define PILGRIM_GRID_WORKGROUPS 5
#elif COLOR_VIEW_DISTANCE <= 30
#define PILGRIM_GRID_WORKGROUPS 6
#elif COLOR_VIEW_DISTANCE <= 36
#define PILGRIM_GRID_WORKGROUPS 7
#elif COLOR_VIEW_DISTANCE <= 42
#define PILGRIM_GRID_WORKGROUPS 8
#elif COLOR_VIEW_DISTANCE <= 48
#define PILGRIM_GRID_WORKGROUPS 9
#elif COLOR_VIEW_DISTANCE <= 54
#define PILGRIM_GRID_WORKGROUPS 10
#elif COLOR_VIEW_DISTANCE <= 60
#define PILGRIM_GRID_WORKGROUPS 11
#elif COLOR_VIEW_DISTANCE <= 66
#define PILGRIM_GRID_WORKGROUPS 12
#else
#define PILGRIM_GRID_WORKGROUPS 13
#endif

const ivec3 LIGHT_GRID_SIZE = ivec3(PILGRIM_GRID_WORKGROUPS * 4);
const float LIGHT_CELL_SIZE = 3.0;
bool lightCellInBounds(ivec3 cell) {
    return all(greaterThanEqual(cell, ivec3(0))) && all(lessThan(cell, LIGHT_GRID_SIZE));
}

vec3 lightGridPosition(vec3 cameraRelative, vec3 cameraWorldPos) {
    return cameraRelative / LIGHT_CELL_SIZE
         + fract(cameraWorldPos / LIGHT_CELL_SIZE) + vec3(LIGHT_GRID_SIZE / 2);
}

ivec3 lightCameraCell(vec3 cameraWorldPos) {
    return ivec3(floor(cameraWorldPos / LIGHT_CELL_SIZE));
}

ivec3 lightToroidalTexel(ivec3 worldCell) {
    // Keep both operands of GLSL % nonnegative, including across world zero.
    ivec3 t = sign(worldCell) * (abs(worldCell) % LIGHT_GRID_SIZE);
    return t + ivec3(lessThan(t, ivec3(0))) * LIGHT_GRID_SIZE;
}

ivec3 lightSourceTexel(ivec3 cell, vec3 cameraWorldPos) {
    return lightToroidalTexel(lightCameraCell(cameraWorldPos) + cell - (LIGHT_GRID_SIZE / 2));
}

#endif
