// One vanilla weather quad spans a block horizontally and repeats every
// four blocks vertically. Keep the game's fall speed, wind and biome choice.
#define ROUNDED_RAIN
#define FINE_SNOW

#ifdef FINE_SNOW
#define CUSTOM_PRECIPITATION
#elif defined(ROUNDED_RAIN)
#define CUSTOM_PRECIPITATION
#endif

#ifdef CUSTOM_PRECIPITATION
#ifdef VERTEX_SHADER
flat out int vSnow;
#else
flat in int vSnow;

// A periodic jittered pattern in the moving UVs keeps each particle stable.
// Evaluate distances in blocks so round drops stay round on the 1:4 sheet.
vec4 weatherParticle(vec2 uv, bool snow) {
    vec2 grid = snow ? vec2(4, 16) : vec2(5, 10);
    vec2 cell = fract(uv) * grid;
    vec2 span = vec2(1.0, 4.0) / grid;
    vec2 footprint = fwidth(uv) * vec2(1.0, 4.0);
    float aa = clamp(0.55 * max(footprint.x, footprint.y), 0.0007, 0.015);
    uint h = pcgHash(uint(cell.x) + 32u * uint(cell.y));
    vec4 randoms = vec4((uvec4(h) >> uvec4(0, 8, 16, 24)) & 255u) / 255.0;
    vec2 p = (fract(cell) - 0.5) * span;
    p -= (randoms.xy - 0.5) * (span - (snow ? vec2(0.064) : vec2(0.054, 0.15)));

    // Most fragments on the sheet are empty. Reject them before shading.
    vec2 bounds = snow ? vec2(0.030) : vec2(0.009, 0.061);
    if (any(greaterThan(abs(p), bounds + aa))) discard;

    if (snow) {
        float radius = mix(0.006, 0.014, randoms.z);
        p.x += (randoms.w - 0.5) * p.y * 0.7;
        p.y *= mix(0.82, 1.20, randoms.x);
        float edge = max(aa, radius * 0.30);
        // Small lobes give close flakes uneven outlines. The pixel filter
        // merges them into a single soft fleck at a distance.
        vec2 axis = vec2(randoms.y - 0.5, 0.4) * radius;
        float core = length(p) - radius * 0.83;
        float lobes = min(length(p - axis), length(p + axis)) - radius * 0.61;
        float coverage = 1.0 - smoothstep(-edge, edge, min(core, lobes));
        coverage *= min(1.0, radius / edge);
        float value = mix(0.84, 1.0, randoms.w);
        return vec4(vec3(0.96, 0.98, 1.0) * value, coverage * mix(0.5, 0.88, randoms.z));
    }

    // Rounded capsule with a thin tail, transparent core and a small catchlight.
    float radius = mix(0.0055, 0.009, randoms.z);
    float halfLen = mix(0.014, 0.052, randoms.w);
    float along = clamp(p.y / halfLen, -1.0, 1.0);
    float width = radius * (0.86 + 0.14 * along);
    vec2 q = vec2(p.x, p.y - along * halfLen);
    float dist = length(q);
    float coverage = (1.0 - smoothstep(width - aa, width + aa, dist)) * min(1.0, width / aa);
    float rim = clamp01(dist / width);
    float glint = smoothstep(0.70, 1.0, along) * clamp01(0.5 - p.x / radius);
    float alpha = coverage * (0.13 + 0.17 * rim + 0.16 * glint) * (0.83 + 0.17 * along);
    return vec4(vec3(0.76 + 0.16 * rim + 0.08 * glint), alpha);
}
#endif
#endif
