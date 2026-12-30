// Iris-only inputs. Keep the portable lighting core free of backend uniforms.
#include "/lib/light_options.glsl"
#include "/lib/light_palette.glsl"
uniform vec3 cameraPosition;
uniform int heldBlockLightValue;
uniform int heldBlockLightValue2;
uniform int heldItemId;
uniform int heldItemId2;

float heldLightValue(int blockLightVal, int itemId) {
    // Lava bucket is not a BlockItem, so Iris reports 0; emit ~9/15 (weaker than torch's 14/15).
    if (itemId == 11009 && blockLightVal == 0) return 9.0;
    if (itemId == 11012) return max(float(blockLightVal), 5.0);
    return float(blockLightVal);
}

float getHandLightLevel() {
    return max(heldLightValue(heldBlockLightValue, heldItemId),
               heldLightValue(heldBlockLightValue2, heldItemId2)) / 15.0;
}

#ifdef COLORED_HANDLIGHT
vec3 heldTint(int item) {
    if (item == 11012) return LIGHT_COLORS[9];
    int i = item - 11000;
    return i >= 0 && i < 12 ? LIGHT_COLORS[i] : vec3(1.02, 0.75, 0.44);
}
vec3 handTint() {
    float a = heldLightValue(heldBlockLightValue, heldItemId);
    float b = heldLightValue(heldBlockLightValue2, heldItemId2);
    return (heldTint(heldItemId) * a + heldTint(heldItemId2) * b) / max(a + b, 1.0);
}
#endif

#ifdef USE_LIGHT_GRID
#include "/lib/gloss_options.glsl"
#include "/lib/light_grid.glsl"
uniform sampler3D pilgrimLightSampler;
#if defined(DIRECTIONAL_BLOCK_LIGHT) || defined(ORE_GLINTS) || defined(SOLID_GLINTS) || defined(TERRAIN_GLINTS)
#define USE_LIGHT_DIRECTION
uniform sampler3D pilgrimDirectionSampler;
#endif
vec3 gridUV(vec3 pos) {
    return lightGridPosition(pos, cameraPosition) / vec3(LIGHT_GRID_SIZE);
}
float gridFade(float dist) {
    return 1.0 - smoothstep(float(COLOR_VIEW_DISTANCE - 5), float(COLOR_VIEW_DISTANCE), dist);
}
float gridFade(vec3 pos) {
    return gridFade(length(pos));
}
#endif
#include "/lib/modules/voxel_light_grid.glsl"
#ifdef USE_VOXEL_LIGHT
uniform usampler3D pilgrimVoxelBlocksSampler;
uniform sampler2D pilgrimVoxelLightListSampler;
uniform usampler2D pilgrimVoxelLightCountSampler;
uniform usampler3D pilgrimVoxelClustersSampler;
uniform sampler3D pilgrimVoxelGI0Sampler;
#endif
