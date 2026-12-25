// Java 1.21.1 shares the four splash sprites between rain, water and fishing.
// Identify their opaque palette before vertex tint, independent of atlas layout.
bool isSplashTexel(vec4 tex) {
    ivec4 c = ivec4(round(tex * 255.0));
    return c.ba == ivec2(204, 255) && (c.rg == ivec2(71, 106)
        || c.rg == ivec2(24, 72) || c.rg == ivec2(0, 54));
}

// Each occupied sprite texel becomes a bead. The two upper beads lean
// outwards, while the darker impact at the base spreads along the surface.
vec4 splashBead(vec2 atlasPos, float footprint, float red) {
    vec2 p = fract(atlasPos) - 0.5;
    bool base = red < 0.04;
    float side = red > 0.20 ? -1.0 : 1.0;
    if (base) {
        p.y *= 1.85;
    } else {
        p.x += side * p.y * 0.36;
        p.y *= 0.83;
    }
    float radius = base ? 0.45 : (side < 0.0 ? 0.33 : 0.28);
    float edge = clamp(0.55 * footprint, 0.035, 0.35);
    float d = length(p);
    float coverage = 1.0 - smoothstep(radius - edge, radius + edge, d);
    float rim = clamp01(d / radius);
    vec2 spot = p / radius + vec2(0.30, 0.36);
    float glint = 1.0 - smoothstep(0.04, 0.38, dot(spot, spot));
    float opacity = (0.28 + 0.22 * rim + 0.32 * glint) * coverage;
    return vec4(vec3(0.75 + 0.14 * rim + 0.11 * glint), opacity);
}

// Foamy water-spray droplet style for non-rain splashes (swimming, boats, fishing).
vec4 waterSplashBead(vec2 atlasPos, float footprint, float red) {
    vec2 p = fract(atlasPos) - 0.5;
    bool base = red < 0.04;
    float side = red > 0.20 ? -1.0 : 1.0;
    if (base) {
        p.y *= 1.32;
    } else {
        p.x += side * p.y * 0.20;
        p.y *= 0.94;
    }
    float radius = base ? 0.47 : (side < 0.0 ? 0.40 : 0.35);
    float edge = clamp(0.55 * footprint, 0.035, 0.35);
    float d = length(p);
    float coverage = 1.0 - smoothstep(radius - edge, radius + edge, d);
    float rim = clamp01(d / radius);
    vec2 spot = p / radius + vec2(0.28, 0.34);
    float glint = 1.0 - smoothstep(0.05, 0.42, dot(spot, spot));

    float microCov = 0.0;
    if (!base) {
        vec2 p2 = p - vec2(side * 0.22, -0.20);
        float d2 = length(p2);
        microCov = 1.0 - smoothstep(0.14 - edge, 0.14 + edge, d2);
    }

    vec3 edgeTint = vec3(0.62, 0.86, 0.98);
    vec3 foamCore = vec3(0.96, 0.99, 1.00);
    vec3 color = mix(edgeTint, foamCore, clamp01(0.45 * rim + 0.70 * glint + 0.65 * microCov));
    float opacity = clamp01((0.36 + 0.24 * rim + 0.34 * glint) * coverage + 0.55 * microCov);
    return vec4(color, opacity);
}

vec4 evalSplashParticle(vec2 atlasPos, float footprint, float red, float rainFactor) {
    if (rainFactor <= 0.001) return waterSplashBead(atlasPos, footprint, red);
    if (rainFactor >= 0.999) return splashBead(atlasPos, footprint, red);
    return mix(
        waterSplashBead(atlasPos, footprint, red),
        splashBead(atlasPos, footprint, red),
        rainFactor
    );
}
