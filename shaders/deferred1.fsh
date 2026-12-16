#version 330 core
#include "/lib/light_options.glsl"
#ifdef USE_LIGHT_GRID
#include "/lib/light_grid.glsl"

#if COLOR_VIEW_DISTANCE <= 24
const float voxelDistance = 30.0;
#elif COLOR_VIEW_DISTANCE <= 30
const float voxelDistance = 36.0;
#elif COLOR_VIEW_DISTANCE <= 36
const float voxelDistance = 42.0;
#elif COLOR_VIEW_DISTANCE <= 42
const float voxelDistance = 48.0;
#elif COLOR_VIEW_DISTANCE <= 48
const float voxelDistance = 54.0;
#elif COLOR_VIEW_DISTANCE <= 54
const float voxelDistance = 60.0;
#elif COLOR_VIEW_DISTANCE <= 60
const float voxelDistance = 66.0;
#elif COLOR_VIEW_DISTANCE <= 66
const float voxelDistance = 72.0;
#else
const float voxelDistance = 78.0;
#endif
#endif
#define FRAGMENT_SHADER
#include "/lib/deferred_pass.glsl"
