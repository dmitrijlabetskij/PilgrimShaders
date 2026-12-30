// Only called for reflective texels. All terms are multiplied by incident light.
vec3 reflectedGlint(LightingInputs s, vec3 direct, vec3 sun, vec3 block, vec3 hand) {
    vec3 n = s.worldNormal;
    vec3 v = -s.viewDir;
    bool isSolidIce = (s.gloss.y == 1.0 && s.gloss.z >= 32.0);
    bool isBlueIce = isSolidIce && (int(s.gloss.z) & 16) != 0;
    bool ore = !isSolidIce && s.gloss.z >= 32.0;
    float power = isSolidIce ? (isBlueIce ? 96.0 : 56.0) : ((ore ? 5.0 : 12.0) * exp2(s.gloss.y));
    float strength = s.gloss.x;
    if (ore) {
        // World-locked per-texel crystal facet orientation & sensitivity (5-bit seed 0..31).
        float texSeed = s.gloss.z - 32.0;
        vec3 h = fract((texSeed + 1.0) * vec3(0.75487766, 0.56984029, 0.43829173));
        float facetFade = 1.0 - smoothstep(14.0, 42.0, s.viewDist);
        vec3 fn = normalize(n + (h * 2.0 - 1.0) * (0.50 * facetFade));
        float pixelScale = mix(1.0, mix(0.55, 1.50, h.y), facetFade);

        float viewAlign = clamp01(dot(fn, v));
        float viewAlign2 = viewAlign * viewAlign;
        vec3 spec = hand * (0.35 * viewAlign2 + 1.15 * pow(viewAlign, power * 0.35));
        float sunAlign = clamp01(dot(fn, safeNormalize(v + sun, fn)));
        spec += direct * (0.35 * pow(sunAlign, 2.2) + 1.20 * pow(sunAlign, power * 0.50));
        if (s.blockLight > 0.0) {
            float local = 0.30 * viewAlign2 + 0.55 * pow(viewAlign, power * 0.30);
#ifdef USE_LIGHT_DIRECTION
            float fade = gridFade(s.viewDist);
            if (fade > 0.0) {
                vec3 uv = gridUV(s.feetPos);
                vec4 source = textureLod(pilgrimDirectionSampler, uv, 0.0);
                vec3 delta = source.rgb - uv * source.a;
                vec3 l = safeNormalize(delta, v);
                float facing = clamp01(dot(s.worldNormal, l));
                float blockAlign = clamp01(dot(fn, safeNormalize(v + l, fn)));
                float dirLocal = facing * (0.35 * pow(blockAlign, 2.2) + 1.25 * pow(blockAlign, power * 0.42));
                local = mix(local, dirLocal, fade * smoothstep(0.05, 0.55, source.a));
            }
#endif
            spec += block * local;
        }
        vec3 incident = direct + hand + block;
        float bright = smoothstep(0.06, 0.75, luminance(incident));
        float broad = (0.28 + 0.52 * viewAlign2) * mix(1.30, 0.42, bright);
        spec = (spec * mix(1.25, 0.85, bright) + incident * broad) * pixelScale;

        vec3 c = s.albedoLinear;
        float maxC = max(c.r, max(c.g, c.b));
        vec3 veinChroma = c / max(0.04, maxC);
        bool isDarkSpecial = (s.gloss.y < 1.5) || (c.r < 0.08 && c.g < 0.008 && c.b < 0.14);
        float veinWeight = isDarkSpecial
            ? mix(0.45, 1.0, smoothstep(0.02, 0.25, maxC))
            : mix(0.06, 1.0, smoothstep(0.16, 0.52, maxC));
        vec3 oreTint = mix(vec3(1.0), veinChroma, 0.85) * veinWeight;
        return spec * oreTint * strength;
    }
#ifdef GRAIN_GLINTS
    float nearWeight = 1.0 - smoothstep(5.0, 18.0, s.viewDist);
    vec3 jitter = fract(s.gloss.z * vec3(0.75488, 0.56984, 0.43829)) - 0.5;
    n = normalize(n + jitter * ((isSolidIce ? 0.12 : 0.32) * nearWeight));
    strength *= 1.0 + jitter.y * nearWeight;
#endif
    float viewTerm = clamp01(dot(n, v));
    vec3 spec = hand * pow(viewTerm, power * 0.45);
    spec += direct * pow(clamp01(dot(n, safeNormalize(v + sun, n))), power);
    if (s.blockLight > 0.0) {
        // With only the vanilla scalar lightmap assume a broad local source.
        float local = 0.16 * pow(viewTerm, 4.0);
#ifdef USE_LIGHT_DIRECTION
        float fade = gridFade(s.feetPos);
        if (fade > 0.0) {
            vec3 uv = gridUV(s.feetPos);
            vec4 source = textureLod(pilgrimDirectionSampler, uv, 0.0);
            vec3 delta = source.rgb - uv * source.a;
            vec3 l = safeNormalize(delta, v);
            float facing = clamp01(dot(s.worldNormal, l));
            float highlight = pow(clamp01(dot(n, safeNormalize(v + l, n))), power * 0.55);
            local = mix(local, facing * highlight, fade * smoothstep(0.05, 0.55, source.a));
        }
#endif
        spec += block * local;
    }
    vec3 c = s.albedoLinear;
    vec3 tint = c / max(0.04, max(c.r, max(c.g, c.b)));
    return spec * mix(vec3(1.0), tint, 0.68) * strength;
}
