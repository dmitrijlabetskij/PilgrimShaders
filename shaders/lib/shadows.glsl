#ifndef LIB_SHADOWS_GLSL
#define LIB_SHADOWS_GLSL

#include "/lib/settings.glsl"
#include "/lib/math.glsl"

// =============================================================================
// Distorted Shadow Mapping with stable PCF or optional soft PCSS
// - Radial clip-space distortion concentrates ~70% texels near player
// - shadowtex0 (HW 2x2 PCF) + shadowtex1 (blocker distance -> realistic soft penumbra)
// - Adaptive normal-offset bias scaled by local distorted texel size
// - Stable PCF uses only shadowtex0. Screen-space noise is confined to optional PCSS.
// =============================================================================

// Distances in units of Iris' orthographic half-width. The terrain culler
// must cover SHADOW_MAP_EDGE times this width (shadowDistanceRenderMul).
const float SHADOW_NEAR_END = 0.35;
const float SHADOW_FADE_START = 1.00;
const float SHADOW_MAP_EDGE = 1.25;

float shadowProjectedRadius(float radius) {
    // Keep the near projection and its slope at the join. Spend most of
    // the remaining texels at a constant radial density across the far band.
    const float nearFactor = 1.0 - SHADOW_DISTORTION + SHADOW_NEAR_END * SHADOW_DISTORTION;
    const float nearRadius = SHADOW_NEAR_END / nearFactor;
    const float nearSlope = (1.0 - SHADOW_DISTORTION) / (nearFactor * nearFactor);
    const float farSpan = SHADOW_MAP_EDGE - SHADOW_NEAR_END;
    const float farSlope = 0.8 * (1.0 - nearRadius) / farSpan;
    const float transitionGain = 3.0 * (1.0 - nearRadius - farSlope * farSpan);
    const float transitionWidth = transitionGain / (nearSlope - farSlope);
    const float invTransitionWidth = 1.0 / transitionWidth;
    float distancePastNear = radius - SHADOW_NEAR_END;
    float t = min(distancePastNear * invTransitionWidth, 1.0);
    float transition = t * (1.0 - t + t * t * (1.0 / 3.0));
    return nearRadius + farSlope * distancePastNear + transitionGain * transition;
}

float shadowRadialStretch(float radius) {
    if (radius <= SHADOW_NEAR_END) {
        return mix(1.0, radius, SHADOW_DISTORTION);
    }
    const float nearFactor = 1.0 - SHADOW_DISTORTION + SHADOW_NEAR_END * SHADOW_DISTORTION;
    const float nearRadius = SHADOW_NEAR_END / nearFactor;
    const float nearSlope = (1.0 - SHADOW_DISTORTION) / (nearFactor * nearFactor);
    const float farSpan = SHADOW_MAP_EDGE - SHADOW_NEAR_END;
    const float farSlope = 0.8 * (1.0 - nearRadius) / farSpan;
    const float slopeDelta = nearSlope - farSlope;
    const float invTransitionWidth = slopeDelta / (3.0 * (1.0 - nearRadius - farSlope * farSpan));
    float t = min((radius - SHADOW_NEAR_END) * invTransitionWidth, 1.0);
    return 1.0 / (farSlope + slopeDelta * sq(1.0 - t));
}

float shadowDistortFactor(float radius) {
    if (radius <= SHADOW_NEAR_END) {
        return mix(1.0, radius, SHADOW_DISTORTION);
    }
    return radius / shadowProjectedRadius(radius);
}

vec4 distortShadowClip(vec4 clipPos) {
    float radius = length(clipPos.xy);
    if (radius <= SHADOW_NEAR_END) {
        clipPos.xy /= mix(1.0, radius, SHADOW_DISTORTION);
    } else {
        clipPos.xy *= shadowProjectedRadius(radius) / radius;
    }
    clipPos.z *= 0.5;
    return clipPos;
}

#if SHADOW_SAMPLES > 1
float filterNearShadow(
    sampler2DShadow shadowTex,
    sampler2D shadowDepthTex,
    vec3 shadowUV,
    mat3 shadowBasis,
    float radialDist,
    float texelWorldSize,
    float shadowRes,
    vec2 fragCoord,
    float filterWeight
) {
#if SHADOW_PCSS == 0
  #if SHADOW_SAMPLES == 2
    const vec2 taps[2] = vec2[2](vec2(-0.25), vec2(0.25));
  #elif SHADOW_SAMPLES == 3
    // Equilateral triangle with a circumradius of half a texel.
    const vec2 taps[3] = vec2[3](
        vec2(0.0, 0.5), vec2(-0.433013, -0.25), vec2(0.433013, -0.25)
    );
  #else
    const vec2 taps[4] = vec2[4](
        vec2(-0.5, -0.5), vec2(0.5, -0.5), vec2(-0.5, 0.5), vec2(0.5, 0.5)
    );
  #endif
    float visibility = 0.0;
    for (int i = 0; i < SHADOW_SAMPLES; ++i) {
        visibility += texture(shadowTex, vec3(shadowUV.xy + taps[i] * (filterWeight / shadowRes), shadowUV.z));
    }
    visibility *= 1.0 / float(SHADOW_SAMPLES);
#else
    float worldPenumbra = mix(0.055, 0.12, smoothstep(0.05, 0.70, radialDist));
    float invRes = 1.0 / shadowRes;
    float visibility = 1.0;
    float noise = ign(fragCoord);
    float angle = noise * TAU;
    float s = sin(angle);
    float c = cos(angle);
    mat2 rot = mat2(c, -s, s, c);

    // Sparse blocker search in shadowtex1 (center + 3 triangle probes on sunlit borders).
    // Early-skips PCF sampling completely on open sunlit terrain.
    float minBlocker = textureLod(shadowDepthTex, shadowUV.xy, 0.0).r;
    if (minBlocker >= shadowUV.z) {
        float wideR = clamp(0.28 / max(texelWorldSize, 1e-4), 2.5, 8.0) * invRes;
        float d1 = textureLod(shadowDepthTex, shadowUV.xy + (rot * vec2( 0.00,  0.42)) * wideR, 0.0).r;
        float d2 = textureLod(shadowDepthTex, shadowUV.xy + (rot * vec2(-0.78, -0.45)) * wideR, 0.0).r;
        float d3 = textureLod(shadowDepthTex, shadowUV.xy + (rot * vec2( 0.78, -0.45)) * wideR, 0.0).r;
        minBlocker = min(min(minBlocker, d1), min(d2, d3));
    }

    if (minBlocker < shadowUV.z) {
        float uvZPerBlock = 0.25 * length(vec3(shadowBasis[0][2], shadowBasis[1][2], shadowBasis[2][2]));
        float casterDist = (shadowUV.z - minBlocker) / max(uvZPerBlock, 1e-5);

        // Keep standing/low objects sharp; widen penumbra cleanly above ~2.5 blocks height up to 0.32 blocks
        float pcssPenumbra = clamp(worldPenumbra + max(casterDist - 2.5, 0.0) * 0.011, worldPenumbra, 0.32);
        float texelRadius = pcssPenumbra / max(texelWorldSize, 1e-4);
        float radialJitter = 0.82 + 0.36 * fract(noise * 13.73);

        visibility = 0.0;
        if (texelRadius > 3.2) {
            // High casters (e.g. flying player): 8-tap Vogel disk softens silhouette without mushiness
            float radius = clamp(texelRadius, 3.2, 8.0) * invRes;
            const vec2 wideOffsets[8] = vec2[8](
                vec2( 0.250000,  0.000000),
                vec2(-0.319000,  0.292000),
                vec2( 0.049000, -0.556000),
                vec2( 0.440000,  0.490000),
                vec2(-0.740000, -0.055000),
                vec2( 0.530000, -0.630000),
                vec2(-0.105000,  0.880000),
                vec2(-0.620000, -0.740000)
            );
            for (int i = 0; i < 8; i++) {
                visibility += texture(shadowTex, vec3(shadowUV.xy + (rot * wideOffsets[i]) * (radius * radialJitter), shadowUV.z));
            }
            visibility *= 0.125;
        } else {
  #if SHADOW_SAMPLES == 2
            const int SHADOW_TAP_COUNT = 2;
            float radius = clamp(texelRadius, 0.90, 2.00) * invRes;
            const vec2 offsets[2] = vec2[2](vec2(0.32, 0.14), vec2(-0.74, -0.32));
  #elif SHADOW_SAMPLES == 3
            const int SHADOW_TAP_COUNT = 3;
            float radius = clamp(texelRadius, 1.15, 3.20) * invRes;
            const vec2 offsets[3] = vec2[3](
                vec2( 0.260000,  0.000000),
                vec2(-0.440000,  0.408000),
                vec2( 0.085000, -0.936000)
            );
  #else
            const int SHADOW_TAP_COUNT = 4;
            float radius = clamp(texelRadius, 1.35, 3.20) * invRes;
            const vec2 offsets[4] = vec2[4](
                vec2( 0.240000,  0.000000),
                vec2(-0.370000,  0.336000),
                vec2( 0.050000, -0.748000),
                vec2( 0.580000,  0.790000)
            );
  #endif
            for (int i = 0; i < SHADOW_TAP_COUNT; i++) {
                visibility += texture(shadowTex, vec3(shadowUV.xy + (rot * offsets[i]) * (radius * radialJitter), shadowUV.z));
            }
            visibility *= (1.0 / float(SHADOW_TAP_COUNT));
        }
    }

    // Fade the soft penumbra into the centered PCF before dropping blocker reads.
    if (filterWeight < 1.0) {
        visibility = mix(texture(shadowTex, shadowUV), visibility, filterWeight);
    }
#endif
    return visibility;
}
#endif

float shadowMapFade(float rangeRatio) {
    return smoothstep(SHADOW_FADE_START, SHADOW_MAP_EDGE, rangeRatio);
}

float sampleShadowMap(
    sampler2DShadow shadowTex,
    sampler2D shadowDepthTex,
    vec3 unbiasedClip,
    vec3 worldNormal,
    float NdotL,
    mat3 shadowBasis,
    float shadowDist,
    float viewDist,
    float shadowRes,
    vec2 fragCoord,
    float shadowFade,
    float rain,
    float skyLight,
    bool isFoliage
) {
    // Early-out on backfacing opaque surfaces and near horizon transitions (0 texture reads!)
    if (shadowFade <= 0.001 || (!isFoliage && NdotL <= 0.0)) {
        return 0.0;
    }

    // View distance also limits rays that project close to the light axis.
    float radialDistSq = dot(unbiasedClip.xy, unbiasedClip.xy);
    // Keep open terrain fully lit. Reduced skylight suggests overhead cover.
    float distantVisibility = mix(0.65, 1.0, clamp01(skyLight));
    float rangeRatio = viewDist / shadowDist;
    // Shorten the receiver range only. Projection, bias and texel density
    // must still match the full-size shadow pass and its voxel grids.
    float receiverRatio = rangeRatio;
#ifdef WEATHER_SHADOWS
    float reach = mix(1.0, 0.25, smoothstep(0.75, 1.0, rain));
    receiverRatio /= reach;
#endif
    if (receiverRatio >= SHADOW_MAP_EDGE || radialDistSq >= SHADOW_MAP_EDGE * SHADOW_MAP_EDGE) {
        return distantVisibility;
    }

    float radialDist = sqrt(radialDistSq);
    float distortFactor = shadowDistortFactor(radialDist);
    float biasStretch = mix(distortFactor, min(shadowRadialStretch(radialDist), 3.0), 0.65);
    float texelWorldSize = (2.0 * shadowDist / shadowRes) * biasStretch;

    // Normal-offset bias paired with PCF radius so slopes never self-shadow,
    // without pushing past thin walls or indoor block corners.
    float biasScale = isFoliage ? 1.55 : (1.35 + 1.25 * (1.0 - max(NdotL, 0.0)));
    vec3 normalClipDelta = shadowBasis * (worldNormal * (texelWorldSize * biasScale));
    vec3 shadowClip = unbiasedClip + normalClipDelta;
    shadowClip.xy *= (1.0 / distortFactor);
    shadowClip.z *= 0.5;

    vec3 shadowUV = shadowClip * 0.5 + 0.5;
    if (shadowUV.z <= 0.0 || shadowUV.z >= 1.0) {
        return distantVisibility;
    }

    // Receiver Z bias scaled by radial stretch to eliminate grazing acne on distant slopes
    shadowUV.z -= 0.00095 * biasStretch;

    float visibility;
#if SHADOW_SAMPLES > 1
    float filterEnd = SHADOW_NEAR_END;
#ifdef WEATHER_SHADOWS
    filterEnd *= 1.0 - smoothstep(0.25, 0.50, rain);
#endif
    if (rangeRatio < filterEnd) {
        // Keep a finite transition width as the near band collapses to zero.
        float filterWeight = 1.0 - smoothstep(filterEnd - 0.10, filterEnd, rangeRatio);
        visibility = filterNearShadow(
            shadowTex, shadowDepthTex, shadowUV, shadowBasis, radialDist,
            texelWorldSize, shadowRes, fragCoord, filterWeight
        );
    } else
#endif
    {
        // Keep the hardware PCF footprint inside the map even after normal bias.
        float margin = 0.5 / shadowRes;
#if SHADOW_SAMPLES > 1
        if (filterEnd > 0.001) {
  #if SHADOW_SAMPLES >= 3
            vec2 off = vec2(0.5 / shadowRes);
            vec2 lo = clamp(shadowUV.xy - off, vec2(margin), vec2(1.0 - margin));
            vec2 hi = clamp(shadowUV.xy + off, vec2(margin), vec2(1.0 - margin));
            visibility = 0.25 * (texture(shadowTex, vec3(lo.x, lo.y, shadowUV.z))
                               + texture(shadowTex, vec3(hi.x, lo.y, shadowUV.z))
                               + texture(shadowTex, vec3(lo.x, hi.y, shadowUV.z))
                               + texture(shadowTex, vec3(hi.x, hi.y, shadowUV.z)));
  #else
            vec2 off = vec2(0.45 / shadowRes);
            vec2 uv0 = clamp(shadowUV.xy - off, vec2(margin), vec2(1.0 - margin));
            vec2 uv1 = clamp(shadowUV.xy + off, vec2(margin), vec2(1.0 - margin));
            visibility = 0.5 * (texture(shadowTex, vec3(uv0, shadowUV.z))
                              + texture(shadowTex, vec3(uv1, shadowUV.z)));
  #endif
        } else {
            shadowUV.xy = clamp(shadowUV.xy, vec2(margin), vec2(1.0 - margin));
            visibility = texture(shadowTex, shadowUV);
        }
#else
        shadowUV.xy = clamp(shadowUV.xy, vec2(margin), vec2(1.0 - margin));
        visibility = texture(shadowTex, shadowUV);
#endif
    }

    // Gentle terminator smoothing on grazing angles and blend to skylight near the map edge
    if (!isFoliage) {
        visibility *= smoothstep(0.0, 0.08, NdotL);
    }
    float edgeFade = shadowMapFade(max(receiverRatio, radialDist));
    return mix(visibility, distantVisibility, edgeFade);
}

#endif // LIB_SHADOWS_GLSL
