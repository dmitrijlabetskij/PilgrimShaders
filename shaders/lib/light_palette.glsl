// Source slots 102xx / 112xx in block.properties, 110xx in item.properties.
#ifdef DIMENSION_NETHER
const vec3 LIGHT_COLORS[12] = vec3[12](
    vec3(1.00, 0.58, 0.18), // fire / torch
    vec3(0.06, 0.78, 1.00), // soul fire
    vec3(0.78, 0.18, 1.00), // obsidian
    vec3(0.24, 1.00, 0.28), // verdant
    vec3(1.00, 0.08, 0.05), // redstone
    vec3(0.42, 0.90, 1.00), // sea lantern
    vec3(0.76, 0.10, 1.00), // portal
    vec3(1.00, 0.86, 0.32), // glowstone and lamps
    vec3(0.58, 1.00, 0.42), // sea pickle
    vec3(1.00, 0.19, 0.03), // lava and furnaces
    vec3(1.00, 0.38, 0.88), // pearlescent
    vec3(0.08, 0.86, 0.80)  // sculk
);
#else
const vec3 LIGHT_COLORS[12] = vec3[12](
    vec3(1.00, 0.53, 0.21), // fire
    vec3(0.16, 0.83, 1.00), // soul fire
    vec3(0.81, 0.34, 1.00), // obsidian
    vec3(0.51, 1.00, 0.48), // verdant
    vec3(1.00, 0.16, 0.10), // redstone
    vec3(0.80, 0.96, 1.00), // sea lantern
    vec3(0.77, 0.24, 1.00), // portal
    vec3(1.00, 0.81, 0.38), // glowstone and lamps
    vec3(0.86, 1.00, 0.78), // sea pickle
    vec3(1.00, 0.36, 0.10), // lava and furnaces
    vec3(1.00, 0.65, 0.94), // pearlescent
    vec3(0.20, 0.88, 0.84)  // sculk
);
#endif
