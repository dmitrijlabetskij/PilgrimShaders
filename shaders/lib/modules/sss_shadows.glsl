#ifndef LIB_MODULES_SSS_SHADOWS_GLSL
#define LIB_MODULES_SSS_SHADOWS_GLSL

float sampleScreenSpaceShadow(float linearZ, float viewDist, vec2 fragCoord) {
    vec3 viewPos = vec3(vViewRayXY * linearZ, -linearZ);
    float rayLen = clamp(viewDist * 0.065, 0.55, 16.0);
    float maxThickness = clamp(rayLen * 0.45, 0.35, 2.5);
    const int SSS_STEPS = 12;
    float bias = max(0.045, linearZ * 0.0045);
    float jitter = ign(fragCoord + vec2(17.0, 31.0));
    const float invSteps = 1.0 / float(SSS_STEPS);

    for (int i = 0; i < SSS_STEPS; ++i) {
        float u = (float(i) + jitter) * invSteps;
        float t = u * (0.35 + 0.65 * u);
        vec3 p = viewPos + vLightViewDir * (t * rayLen);
        if (p.z >= -0.05) {
            break;
        }
        vec2 uv = (p.xy * vProjScale) / (-p.z) * 0.5 + 0.5;
        if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
            break;
        }
        float sampleDepth = textureLod(depthtex0, uv, 0.0).r;
        if (sampleDepth < 0.999999) {
            float sampleLinearZ = 1.0 / max(vDepthCoeff.x * sampleDepth + vDepthCoeff.y, 1e-6);
            float diff = (-p.z) - sampleLinearZ;
            if (diff > bias && diff < maxThickness) {
                float edgeFade = smoothstep(0.0, 0.04, min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y)));
                return 1.0 - edgeFade;
            }
        }
    }
    return 1.0;
}

#endif // LIB_MODULES_SSS_SHADOWS_GLSL
