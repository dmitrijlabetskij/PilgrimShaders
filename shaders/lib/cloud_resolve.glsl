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
    if (cameraPosition.y <= CLOUD_BASE || cameraPosition.y >= CLOUD_TOP || isEyeInWater != 0)
        return vec4(0.0);
    vec2 cloud = sampleCloudVolume(cameraPosition, cloudWind(frameTimeCounter),
                                   mix(0.55, 0.35, rainStrength), atmo.shadowLightDir.xz, 1.0, 0.0);
    float extinction = smoothstep(0.02, 0.78, cloud.x) * mix(0.050, 0.079, rainStrength);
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
    vec2 uv = gl_FragCoord.xy / vec2(viewWidth, viewHeight);
    return textureLod(colortex5, uv, 0.0);
}

vec3 compositeClouds(vec3 sky) {
    vec4 cloud = readCloud();
    return sky * (1.0 - cloud.a) + cloud.rgb;
}

vec3 cloudSurface(vec3 color, vec3 viewDir, float viewDist, AtmosphereState atmo) {
    if (cameraPosition.y <= CLOUD_BASE || isEyeInWater != 0) return color;
    float horizontalDistance = length(viewDir.xz) * viewDist;
    float border = smoothstep(0.69, 0.93, horizontalDistance / max(far, 32.0))
                 * smoothstep(CLOUD_BASE, CLOUD_BASE + 4.0, cameraPosition.y);
    float overhead = viewDir.y < 0.0 ? cloudViewFromAbove(cameraPosition.y) : 0.0;
    vec2 interval;
    if (max(border, overhead) > 0.0 && intersectCloudLayer(viewDir, cameraPosition.y, interval) && interval.x < viewDist) {
        float visibility = 1.0 - clamp01(max(blindness, darknessFactor));
        vec4 cloud = readCloud();
        vec3 surface = color;
        if (overhead > 0.0 && cloud.a > 0.0) {
            // Approximate the optical depth for geometry inside the volume.
            if (viewDist < interval.y) {
                float fraction = (viewDist - interval.x) / (interval.y - interval.x);
                float opacity = 1.0 - pow(max(1.0 - cloud.a, 0.001), fraction);
                cloud *= opacity / cloud.a;
            }
            surface = mix(color, color * (1.0 - cloud.a * visibility) + cloud.rgb * visibility, overhead);
        }
        color = surface;
        if (border > 0.0) {
            float dither = skyDitherWeight(viewDir, atmo) * ignCentered(gl_FragCoord.xy);
            vec3 sky = evalOverworldSky(viewDir, atmo, frameTimeCounter, getCelestialProjection());
            sky = sky * (1.0 - cloud.a) + cloud.rgb;
            color = mix(color, sky * (visibility * (1.0 + dither / 64.0)), border);
        }
    }
    return mix(color, vCloudFog.rgb, cloudOpacity(viewDir, viewDist));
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
