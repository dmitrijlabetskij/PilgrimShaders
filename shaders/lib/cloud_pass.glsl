#if defined(FRAGMENT_SHADER) && defined(GL_ARB_texture_gather)
#extension GL_ARB_texture_gather : enable
#endif
#include "/lib/atmosphere.glsl"
#include "/lib/iris_compat.glsl"

#ifdef VERTEX_SHADER
in vec3 vaPosition;
uniform mat4 modelViewMatrix, projectionMatrix;
uniform mat4 gbufferModelViewInverse, gbufferProjectionInverse;
uniform vec3 sunPosition, shadowLightPosition;
uniform float rainStrength;
out vec3 vRay;
out vec2 vUV;
flat out vec3 vShadowDir, vDirect, vAmbient, vHorizon;
void main() {
#ifndef CLOUDS_ENABLED
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    vRay = vec3(0.0);
    vUV = vec2(0.0);
    vShadowDir = vec3(0.0);
    vDirect = vec3(0.0);
    vAmbient = vec3(0.0);
    vHorizon = vec3(0.0);
    return;
#endif
    gl_Position = projectionMatrix * modelViewMatrix * vec4(vaPosition, 1.0);
    vec2 ndc = gl_Position.xy / gl_Position.w;
    vUV = ndc * 0.5 + 0.5;
    vec2 slope = vec2(gbufferProjectionInverse[0][0], gbufferProjectionInverse[1][1]);
    vRay = mat3(gbufferModelViewInverse) * vec3(ndc * slope, -1.0);
    vShadowDir = viewDirToWorld(shadowLightPosition, gbufferModelViewInverse);
    AtmosphereState a = buildAtmosphere(viewDirToWorld(sunPosition, gbufferModelViewInverse),
                                        vShadowDir, rainStrength);
    vDirect = a.directLightColor;
    vAmbient = a.ambientSkyColor;
    vHorizon = a.horizonColor;
}
#else
/* RENDERTARGETS: 5 */
/*
const int colortex5Format = RGBA16F;
*/
const bool colortex5Clear = false;
uniform sampler2D depthtex0;
uniform int isEyeInWater;
uniform vec3 cameraPosition;
uniform float frameTimeCounter, rainStrength, far;
uniform mat4 gbufferProjectionInverse;
in vec3 vRay;
in vec2 vUV;
flat in vec3 vShadowDir, vDirect, vAmbient, vHorizon;
layout(location = 0) out vec4 outCloud;

#ifdef CLOUDS_ENABLED
bool cloudInFrontOfDepth(float depth, float entryViewZ) {
    if (depth >= 0.999999) return true;
    float invZ = (depth * 2.0 - 1.0) * gbufferProjectionInverse[2][3] + gbufferProjectionInverse[3][3];
    return entryViewZ * invZ < 1.0;
}

// Include neighbouring background pixels in the reconstruction footprint at silhouettes.
bool needsCloud(vec3 dir, vec2 interval) {
    ivec2 size = textureSize(depthtex0, 0);
    ivec2 p = ivec2(gl_FragCoord.xy) * 2;
    float depth = texelFetch(depthtex0, p, 0).r;
    if (depth >= 0.999999) return true;
    float entryViewZ = interval.x / length(vRay);
    if (cloudInFrontOfDepth(depth, entryViewZ)) return true;
    if (cameraPosition.y > CLOUD_BASE - 24.0) {
        float invZ = (depth * 2.0 - 1.0) * gbufferProjectionInverse[2][3] + gbufferProjectionInverse[3][3];
        if (length(vRay.xz) >= 0.66 * far * invZ) return true;
    }
#ifdef GL_ARB_texture_gather
    vec2 uv = vec2(p) / vec2(size);
    vec2 dx = vec2(2.0 / float(size.x), 0.0);
    vec2 dy = vec2(0.0, 2.0 / float(size.y));
    vec4 depthMax = max(max(textureGather(depthtex0, uv), textureGather(depthtex0, uv + dx)),
                        max(textureGather(depthtex0, uv + dy), textureGather(depthtex0, uv + dx + dy)));
    float maxDepth = max(max(depthMax.x, depthMax.y), max(depthMax.z, depthMax.w));
    return cloudInFrontOfDepth(maxDepth, entryViewZ);
#else
    for (int y = -1; y <= 2; ++y)
        for (int x = -1; x <= 2; ++x)
            if (x != 0 || y != 0) {
                float neighbourDepth = texelFetch(depthtex0, clamp(p + ivec2(x, y), ivec2(0), size - 1), 0).r;
                if (cloudInFrontOfDepth(neighbourDepth, entryViewZ))
                    return true;
            }
    return false;
#endif
}
#endif

void main() {
    outCloud = vec4(0.0);
#ifdef CLOUDS_ENABLED
    vec3 dir = normalize(vRay);
    vec2 interval = vec2(0.0);
    if (isEyeInWater != 0 || !intersectCloudLayer(dir, cameraPosition.y, interval)) return;
    if (!needsCloud(dir, interval)) return;
    AtmosphereState a = unpackAtmosphereVaryings(
        vec4(0.0), vec4(vHorizon, 0.0), vec4(0.0), vec4(vDirect, 0.0),
        vec4(vAmbient, rainStrength), vec3(0.0), vec3(0.0), vShadowDir);
    float angle = abs(gbufferProjectionInverse[1][1]) / (0.25 * float(textureSize(depthtex0, 0).y));
    vec4 cloud = evalProceduralClouds(dir, cameraPosition, a, frameTimeCounter, angle, ignCentered(gl_FragCoord.xy), interval);
    outCloud = vec4(cloud.rgb * cloud.a, cloud.a);
#endif
}
#endif
