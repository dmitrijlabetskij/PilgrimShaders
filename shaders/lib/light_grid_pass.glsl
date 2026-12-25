#include "/lib/light_options.glsl"
#include "/lib/gloss_options.glsl"
#ifdef USE_LIGHT_GRID
#if defined(ORE_GLINTS) || defined(SOLID_GLINTS) || defined(TERRAIN_GLINTS)
#define USE_LIGHT_DIRECTION
#endif
#include "/lib/light_grid.glsl"
#include "/lib/light_palette.glsl"
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(PILGRIM_GRID_WORKGROUPS, PILGRIM_GRID_WORKGROUPS, PILGRIM_GRID_WORKGROUPS);
layout(r32ui) uniform readonly uimage3D pilgrimSources;
layout(rgba8) uniform writeonly image3D pilgrimLight;
#ifdef USE_LIGHT_DIRECTION
layout(rgba8) uniform writeonly image3D pilgrimDirection;
#endif
uniform vec3 cameraPosition;

// Cache one cell of halo around the work group. Average occupied subcells
// independently on each axis to locate isolated lights to the nearest block.
shared vec4 colors[216];
shared vec3 offsets[216];
float axisOffset(uint bits) {
    return (float((bits >> 2u) & 1u) - float(bits & 1u)) / (3.0 * float(bitCount(bits & 7u)));
}

void main() {
    for (int i = int(gl_LocalInvocationIndex); i < 216; i += 64) {
        ivec3 cell = ivec3(gl_WorkGroupID) * 4 + ivec3(i % 6, i / 6 % 6, i / 36) - 1;
        uint bits = lightCellInBounds(cell) ? imageLoad(pilgrimSources, lightSourceTexel(cell, cameraPosition)).r : 0u;
        uint mask = bits & 4095u;
        colors[i] = vec4(0.0);
        if (mask == 0u) continue;
        offsets[i] = vec3(axisOffset(bits >> 12u), axisOffset(bits >> 15u), axisOffset(bits >> 18u));
        while (mask != 0u) {
            colors[i] += vec4(LIGHT_COLORS[findLSB(mask)], 1.0);
            mask &= mask - 1u;
        }
    }
    barrier();
    ivec3 cell = ivec3(gl_GlobalInvocationID);
    ivec3 local = ivec3(gl_LocalInvocationID);
    int base = local.x + 6 * local.y + 36 * local.z;
    vec4 sum = vec4(0.0);
#ifdef USE_LIGHT_DIRECTION
    vec3 center = vec3(0.0);
#endif
#ifdef DIMENSION_NETHER
    const float LIGHT_FALLOFF = 4.5;
#else
    const float LIGHT_FALLOFF = 3.0;
#endif
    for (int i = 0; i < 27; ++i) {
        ivec3 delta = ivec3(i % 3, i / 3 % 3, i / 9);
        int j = base + delta.x + 6 * delta.y + 36 * delta.z;
        if (colors[j].a == 0.0) continue;
        vec3 d = vec3(delta - 1) + offsets[j];
        vec4 contribution = colors[j] / (1.0 + LIGHT_FALLOFF * dot(d, d));
        sum += contribution;
#ifdef USE_LIGHT_DIRECTION
        center += d * contribution.a;
#endif
    }
    if (sum.a == 0.0) return; // images cleared by Iris
    float weight = min(1.0, LIGHT_FALLOFF * sum.a);
    imageStore(pilgrimLight, cell, vec4(sum.rgb / sum.a, 1.0) * weight);
#ifdef USE_LIGHT_DIRECTION
    vec3 source = (vec3(cell) + 0.5 + center / sum.a) / vec3(LIGHT_GRID_SIZE);
    imageStore(pilgrimDirection, cell, vec4(source, 1.0) * weight);
#endif
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1,1,1);
void main() {}
#endif
