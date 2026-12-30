#ifndef LIB_MODULES_FXAA_GLSL
#define LIB_MODULES_FXAA_GLSL

float fxaaLuma(vec3 c) {
    float l = max(luminance(c), 0.0);
    return sqrt(l / (1.0 + l));
}

// Distance-adaptive perceptual-luma FXAA 3.11: gentle up close, stronger at distance.
vec3 sampleFxaa(vec2 uv, vec2 invRes, ivec2 texel, inout float inoutDepth) {
    vec3 rgbM = textureLod(colortex0, uv, 0.0).rgb;
    float maxStrength = max(float(FXAA_NEAR_STRENGTH), float(FXAA_FAR_STRENGTH));
    if (maxStrength <= 0.001) {
        return rgbM;
    }

    float lumaM = fxaaLuma(rgbM);
    float lumaN = fxaaLuma(textureLod(colortex0, uv + vec2(0.0, invRes.y), 0.0).rgb);
    float lumaS = fxaaLuma(textureLod(colortex0, uv - vec2(0.0, invRes.y), 0.0).rgb);
    float lumaE = fxaaLuma(textureLod(colortex0, uv + vec2(invRes.x, 0.0), 0.0).rgb);
    float lumaW = fxaaLuma(textureLod(colortex0, uv - vec2(invRes.x, 0.0), 0.0).rgb);

    float lumaMin = min(lumaM, min(min(lumaN, lumaS), min(lumaE, lumaW)));
    float lumaMax = max(lumaM, max(max(lumaN, lumaS), max(lumaE, lumaW)));
    float lumaRange = lumaMax - lumaMin;
    float minEdgeThresh = mix(0.18, 0.063, maxStrength);
    if (lumaRange < max(0.0312, lumaMax * minEdgeThresh)) {
        return rgbM;
    }

    // Read depth and compute distance-adaptive curve only on edge pixels.
    float depth = texelFetch(depthtex0, texel, 0).r;
    inoutDepth = depth;
    float linearZ = (depth >= 0.999999) ? float(FXAA_FAR_DIST) : (1.0 / max(vDepthCoeff.x * depth + vDepthCoeff.y, 1e-6));
    float span = max(float(FXAA_FAR_DIST) - float(FXAA_NEAR_DIST), 1.0);
    float t = clamp01((linearZ - float(FXAA_NEAR_DIST)) / span);
    float smoothT = t * t * (3.0 - 2.0 * t);
    float distFactor;
    if (abs(float(FXAA_CURVE) - 1.0) < 1e-4) {
        distFactor = smoothT;
    } else if (abs(float(FXAA_CURVE) - 2.0) < 1e-4) {
        distFactor = smoothT * smoothT;
    } else if (abs(float(FXAA_CURVE) - 0.5) < 1e-4) {
        distFactor = sqrt(smoothT);
    } else {
        distFactor = pow(max(smoothT, 1e-5), float(FXAA_CURVE)) * step(1e-5, smoothT);
    }
    float strength = mix(float(FXAA_NEAR_STRENGTH), float(FXAA_FAR_STRENGTH), distFactor);
    if (strength <= 0.001) {
        return rgbM;
    }
    float edgeThresh = mix(0.18, 0.063, strength);
    if (lumaRange < max(0.0312, lumaMax * edgeThresh)) {
        return rgbM;
    }
    float subpixCap = 0.80 * strength * strength;
    float edgeScale = mix(0.35, 1.00, strength);

    float lumaNW = fxaaLuma(textureLod(colortex0, uv + vec2(-invRes.x, invRes.y), 0.0).rgb);
    float lumaNE = fxaaLuma(textureLod(colortex0, uv + vec2(invRes.x, invRes.y), 0.0).rgb);
    float lumaSW = fxaaLuma(textureLod(colortex0, uv + vec2(-invRes.x, -invRes.y), 0.0).rgb);
    float lumaSE = fxaaLuma(textureLod(colortex0, uv + vec2(invRes.x, -invRes.y), 0.0).rgb);

    float lumaNS = lumaN + lumaS;
    float lumaEW = lumaE + lumaW;
    float edgeH = abs(lumaNW + lumaNE - 2.0 * lumaN) + 2.0 * abs(lumaEW - 2.0 * lumaM) + abs(lumaSW + lumaSE - 2.0 * lumaS);
    float edgeV = abs(lumaNW + lumaSW - 2.0 * lumaW) + 2.0 * abs(lumaNS - 2.0 * lumaM) + abs(lumaNE + lumaSE - 2.0 * lumaE);
    bool isHorizontal = edgeH >= edgeV;

    float luma1 = isHorizontal ? lumaS : lumaW;
    float luma2 = isHorizontal ? lumaN : lumaE;
    float grad1 = abs(luma1 - lumaM);
    float grad2 = abs(luma2 - lumaM);
    bool is1Steeper = grad1 >= grad2;
    float gradScaled = 0.25 * max(grad1, grad2);

    float stepLength = isHorizontal ? invRes.y : invRes.x;
    float lumaLocalAvg = is1Steeper ? 0.5 * (luma1 + lumaM) : 0.5 * (luma2 + lumaM);
    if (is1Steeper) stepLength = -stepLength;

    vec2 normalStep = isHorizontal ? vec2(0.0, stepLength) : vec2(stepLength, 0.0);
    vec2 tangentStep = isHorizontal ? vec2(invRes.x, 0.0) : vec2(0.0, invRes.y);
    vec2 edgeUV = uv + 0.5 * normalStep;

    vec2 uv1 = edgeUV - tangentStep;
    vec2 uv2 = edgeUV + tangentStep;
    float lumaEnd1 = fxaaLuma(textureLod(colortex0, uv1, 0.0).rgb) - lumaLocalAvg;
    float lumaEnd2 = fxaaLuma(textureLod(colortex0, uv2, 0.0).rgb) - lumaLocalAvg;
    bool reached1 = abs(lumaEnd1) >= gradScaled;
    bool reached2 = abs(lumaEnd2) >= gradScaled;

    const float STEP_SIZES[6] = float[6](1.0, 1.5, 2.0, 2.0, 4.0, 8.0);
    for (int i = 1; i < 6 && !(reached1 && reached2); ++i) {
        if (!reached1) {
            uv1 -= tangentStep * STEP_SIZES[i];
            lumaEnd1 = fxaaLuma(textureLod(colortex0, uv1, 0.0).rgb) - lumaLocalAvg;
            reached1 = abs(lumaEnd1) >= gradScaled;
        }
        if (!reached2) {
            uv2 += tangentStep * STEP_SIZES[i];
            lumaEnd2 = fxaaLuma(textureLod(colortex0, uv2, 0.0).rgb) - lumaLocalAvg;
            reached2 = abs(lumaEnd2) >= gradScaled;
        }
    }

    float dist1 = isHorizontal ? (uv.x - uv1.x) : (uv.y - uv1.y);
    float dist2 = isHorizontal ? (uv2.x - uv.x) : (uv2.y - uv.y);
    bool isDir1 = dist1 < dist2;
    float distMin = min(dist1, dist2);
    float spanLength = max(dist1 + dist2, 1e-6);
    bool goodSpan = ((isDir1 ? lumaEnd1 : lumaEnd2) < 0.0) != ((lumaM - lumaLocalAvg) < 0.0);
    float edgeOffset = goodSpan ? (0.5 - distMin / spanLength) * edgeScale : 0.0;

    float lumaAvg = (2.0 * (lumaNS + lumaEW) + (lumaNW + lumaNE + lumaSW + lumaSE)) * (1.0 / 12.0);
    float subpix = clamp01(abs(lumaAvg - lumaM) / lumaRange);
    float subpixSmooth = (-2.0 * subpix + 3.0) * subpix * subpix;
    float subpixOffset = subpixSmooth * subpixSmooth * subpixCap;

    return textureLod(colortex0, uv + normalStep * max(edgeOffset, subpixOffset), 0.0).rgb;
}

#endif // LIB_MODULES_FXAA_GLSL
