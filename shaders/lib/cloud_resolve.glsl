// Fog each layer at its own depth, before blending. In particular, the first
// person hand must never shorten the cloud path of the scene behind it.
#if defined(FRAGMENT_SHADER) && !defined(RAY_PASS) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#include "/lib/celestial_screen.glsl"
#endif

#if defined(CLOUDS_ENABLED) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
#define CLOUD_IMMERSION
#ifdef VERTEX_SHADER
flat out vec4 vCloudFog;

vec4 cameraCloudFog(AtmosphereState atmo) {
    if (cameraPosition.y <= CLOUD_BASE - 8.0 || cameraPosition.y >= CLOUD_TOP + 8.0 || isEyeInWater != 0)
        return vec4(0.0);
    vec2 cloud = sampleCloudVolume(cameraPosition, cloudWind(frameTimeCounter),
                                   mix(0.55, 0.35, rainStrength), atmo.shadowLightDir.xz, 1.0, 0.0);
#ifdef USE_CLOUD_GRID
    float clearance = min(
        sampleCloudField(cameraPosition, cameraPosition).a,
        sampleCloudField(cameraPosition + vec3(0.0, 1.0, 0.0), cameraPosition).a
    );
    if (clearance <= 0.01) return vec4(0.0);
    cloud.x *= clearance;
#endif
    float layerFade = smoothstep(CLOUD_BASE - 8.0, CLOUD_BASE + 16.0, cameraPosition.y)
                    * (1.0 - smoothstep(CLOUD_TOP - 16.0, CLOUD_TOP + 8.0, cameraPosition.y));
    float extinction = smoothstep(0.02, 0.78, cloud.x) * mix(0.050, 0.079, rainStrength) * layerFade;
    return vec4(cloudRadiance(cloud.y, 0.0, atmo), extinction);
}
#else
flat in vec4 vCloudFog;

float cloudOpacity(vec3 viewDir, float viewDist) {
    if (vCloudFog.a < 0.0001) return 0.0;
    float boundary = viewDir.y > 0.0 ? CLOUD_TOP : CLOUD_BASE;
    float layerExit = abs(boundary - cameraPosition.y) / max(abs(viewDir.y), 1e-5);
    float distanceInCloud = min(min(viewDist, layerExit), 64.0);
    float visibility = 1.0 - clamp01(max(blindness, darknessFactor));
    return (1.0 - exp(-vCloudFog.a * distanceInCloud)) * visibility;
}

#ifndef RAY_PASS
uniform sampler2D colortex5;
uniform float viewWidth;

vec4 readCloud() {
    vec2 invSize = vec2(1.0) / vec2(viewWidth, viewHeight);
    vec2 uv = gl_FragCoord.xy * invSize;
    vec2 d = 1.5 * invSize;
    vec2 e = vec2(d.x, -d.y);
    return 0.25 * (textureLod(colortex5, uv + d, 0.0)
                 + textureLod(colortex5, uv - d, 0.0)
                 + textureLod(colortex5, uv + e, 0.0)
                 + textureLod(colortex5, uv - e, 0.0));
}

vec3 compositeClouds(vec3 sky) {
    vec4 cloud = readCloud();
    return sky * (1.0 - cloud.a) + cloud.rgb;
}

vec3 cloudSurface(vec3 color, vec3 viewDir, float viewDist, AtmosphereState atmo) {
    if (isEyeInWater != 0) return color;
    float appliedCloudAlpha = 0.0;
    vec2 interval;
    if (intersectCloudLayer(viewDir, cameraPosition.y, interval) && interval.x < viewDist) {
        float visibility = 1.0 - clamp01(max(blindness, darknessFactor));
        vec4 fullCloud = vec4(0.0);
        bool hasFullCloud = false;
        if (viewDist < interval.y) {
            const int steps = 8;
            float pixelAngle = 2.0 / max(viewHeight, 1.0);
            vec4 seg = evalProceduralClouds(
                viewDir, cameraPosition, atmo, frameTimeCounter,
                pixelAngle, ignCentered(gl_FragCoord.xy), vec2(interval.x, viewDist), steps
            );
            if (seg.a > 0.0) {
                appliedCloudAlpha = seg.a * visibility;
                color = mix(color, seg.rgb, appliedCloudAlpha);
            }
        } else {
            fullCloud = readCloud();
            hasFullCloud = true;
            if (fullCloud.a > 0.0) {
                appliedCloudAlpha = fullCloud.a * visibility;
                color = color * (1.0 - appliedCloudAlpha) + fullCloud.rgb * visibility;
            }
        }
        if (cameraPosition.y > CLOUD_BASE - 24.0) {
            float horizontalDistance = length(viewDir.xz) * viewDist;
            float border = smoothstep(0.69, 0.93, horizontalDistance / max(far, 32.0))
                         * smoothstep(CLOUD_BASE - 24.0, CLOUD_BASE + 16.0, cameraPosition.y);
            if (border > 0.0) {
                if (!hasFullCloud) fullCloud = readCloud();
                vec3 sky = evalOverworldSky(viewDir, atmo, frameTimeCounter, getCelestialProjection());
                sky = sky * (1.0 - fullCloud.a) + fullCloud.rgb;
                color = mix(color, sky * visibility, border);
            }
        }
    }
    float localFog = cloudOpacity(viewDir, viewDist) * (1.0 - appliedCloudAlpha);
    return mix(color, vCloudFog.rgb, localFog);
}
#endif
#endif
#elif defined(FRAGMENT_SHADER) && !defined(RAY_PASS) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
vec3 cloudSurface(vec3 color, vec3 viewDir, float viewDist, AtmosphereState atmo) {
    if (isEyeInWater != 0) return color;
    float visibility = 1.0 - clamp01(max(blindness, darknessFactor));
    return blendSimpleClouds(color, viewDir, cameraPosition, viewDist, atmo, frameTimeCounter, visibility);
}
#endif
