// Only called for reflective texels. All terms are multiplied by incident light.
vec3 reflectedGlint(LightingInputs s, vec3 direct, vec3 sun, vec3 block, vec3 hand) {
    vec3 n = s.worldNormal;
    vec3 v = -s.viewDir;
    bool isSolidIce = (s.gloss.y == 1.0 && s.gloss.z >= 32.0);
    bool isBlueIce = isSolidIce && (int(s.gloss.z) & 16) != 0;
    bool ore = !isSolidIce && s.gloss.z >= 32.0;
    float power = isSolidIce ? (isBlueIce ? 96.0 : 56.0) : ((ore ? 5.0 : 12.0) * exp2(s.gloss.y));
    float strength = s.gloss.x;
#ifdef GRAIN_GLINTS
    float nearWeight = 1.0 - smoothstep(5.0, 18.0, length(s.feetPos));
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
    if (ore) {
        // Unresolved crystal facets catch side light even outside the narrow peak.
        // Use the existing irradiance so the broad reflection also vanishes in darkness.
        vec3 incident = direct + hand + block;
        float bright = smoothstep(0.06, 0.75, luminance(incident));
        float broad = (0.65 + 0.45 * viewTerm) * mix(1.65, 0.38, bright);
        spec = spec * mix(1.45, 0.95, bright) + incident * broad;
    }
    vec3 c = s.albedoLinear;
    vec3 tint = c / max(0.04, max(c.r, max(c.g, c.b)));
    return spec * mix(vec3(1.0), tint, 0.68) * strength;
}
