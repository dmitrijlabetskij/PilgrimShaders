#ifndef LIB_VOXEL_HALFRES_PASS_GLSL
#define LIB_VOXEL_HALFRES_PASS_GLSL

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/packing.glsl"
#define DEFERRED_LIGHTING
#include "/lib/light_inputs.glsl"
#include "/lib/lighting.glsl"

#if defined(VERTEX_SHADER)

in vec3 vaPosition;
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjectionInverse;

flat out vec3 vCameraOffset;
flat out vec2 vDepthCoeff;
flat out vec3 vRayBase;
flat out vec3 vRayDX;
flat out vec3 vRayDY;

void main() {
    gl_Position = projectionMatrix * modelViewMatrix * vec4(vaPosition, 1.0);
    vCameraOffset = gbufferModelViewInverse[3].xyz;
    vDepthCoeff = vec2(
        2.0 * gbufferProjectionInverse[2][3],
        gbufferProjectionInverse[3][3] - gbufferProjectionInverse[2][3]
    );
    float sx = gbufferProjectionInverse[0][0];
    float sy = gbufferProjectionInverse[1][1];
    mat3 mvInv = mat3(gbufferModelViewInverse);
    vRayBase = mvInv * vec3(-sx, -sy, -1.0);
    vRayDX   = mvInv * vec3(2.0 * sx, 0.0, 0.0);
    vRayDY   = mvInv * vec3(0.0, 2.0 * sy, 0.0);
}

#elif defined(FRAGMENT_SHADER)

#ifdef VOXEL_TEMPORAL
/* RENDERTARGETS: 7,3 */
/*
const int colortex7Format = RGBA16F;
const int colortex3Format = RGBA16F;
*/
const bool colortex7Clear = false;
const bool colortex3Clear = false;
#else
/* RENDERTARGETS: 7 */
/*
const int colortex7Format = RGBA16F;
*/
const bool colortex7Clear = false;
#endif

uniform sampler2D depthtex0;
uniform sampler2D colortex1;
#ifdef VOXEL_TEMPORAL
uniform sampler2D colortex7;
uniform sampler2D colortex3;
uniform mat4 gbufferPreviousModelView;
uniform mat4 gbufferPreviousProjection;
uniform vec3 previousCameraPosition;
uniform int frameCounter;
uniform float frameTime;
#endif

flat in vec3 vCameraOffset;
flat in vec2 vDepthCoeff;
flat in vec3 vRayBase;
flat in vec3 vRayDX;
flat in vec3 vRayDY;

layout(location = 0) out vec4 outVoxelLight;
#ifdef VOXEL_TEMPORAL
layout(location = 1) out vec4 outVoxelDepth;
#endif

void main() {
#ifdef USE_VOXEL_BUFFER
    ivec2 fullSize = textureSize(depthtex0, 0);
#ifdef VOXEL_HALF_RES
    ivec2 p = min(ivec2(gl_FragCoord.xy) * 2, fullSize - ivec2(1));
#else
    ivec2 p = min(ivec2(gl_FragCoord.xy), fullSize - ivec2(1));
#endif
    float depth = texelFetch(depthtex0, p, 0).r;
    if (depth >= 0.999999) {
        outVoxelLight = vec4(0.0);
#ifdef VOXEL_TEMPORAL
        outVoxelDepth = vec4(0.0);
#endif
        return;
    }

    vec4 gbuf1 = texelFetch(colortex1, p, 0);
    float blockLight;
    int matId;
    unpackBlockLightAndMat(gbuf1.a, blockLight, matId);
    if (blockLight <= 0.001) {
        outVoxelLight = vec4(0.0);
#ifdef VOXEL_TEMPORAL
        outVoxelDepth = vec4(0.0);
#endif
        return;
    }

    vec2 uv = (vec2(p) + 0.5) / vec2(fullSize);
    vec3 worldRay = vRayBase + vRayDX * uv.x + vRayDY * uv.y;
    float linearZ = 1.0 / max(vDepthCoeff.x * depth + vDepthCoeff.y, 1e-6);
    vec3 feetPos = worldRay * linearZ + vCameraOffset;
    if (voxelLightFade(feetPos) <= 0.001) {
        outVoxelLight = vec4(0.0);
#ifdef VOXEL_TEMPORAL
        outVoxelDepth = vec4(0.0);
#endif
        return;
    }

    vec3 worldNormal;
    if (matId == MAT_GLINT) {
        ivec2 code = ivec2(round(gbuf1.rg * 255.0));
        int face = code.x >> 5;
        worldNormal = vec3(0.0);
        worldNormal[face >> 1] = (face & 1) == 0 ? 1.0 : -1.0;
    } else {
        worldNormal = octDecode(gbuf1.rg);
    }

    float vUnshadowed;
    vec3 directVoxel = evalVoxelDirectLight(feetPos, worldNormal, vUnshadowed);
    vec4 currVoxel = vec4(directVoxel, vUnshadowed);
#ifdef VOXEL_TEMPORAL
    vec3 prevFeet = feetPos + (cameraPosition - previousCameraPosition);
    vec4 prevView = gbufferPreviousModelView * vec4(prevFeet, 1.0);
    vec4 prevClip = gbufferPreviousProjection * prevView;
    vec4 finalVoxel = currVoxel;
    if (frameCounter > 0 && prevClip.w > 1e-4) {
        vec2 prevUV = (prevClip.xy / prevClip.w) * 0.5 + 0.5;
        if (all(greaterThanEqual(prevUV, vec2(0.0))) && all(lessThanEqual(prevUV, vec2(1.0)))) {
            ivec2 bufSize = textureSize(colortex7, 0);
            ivec2 bufMax = bufSize - ivec2(1);
#ifdef VOXEL_HALF_RES
            vec2 prevCoord = (prevUV * vec2(fullSize) - 0.5) * 0.5;
#else
            vec2 prevCoord = prevUV * vec2(fullSize) - 0.5;
#endif
            ivec2 p0 = ivec2(floor(prevCoord));
            vec2 f = prevCoord - vec2(p0);
            float expectedLinZ = -prevView.z;
            float depthTol = max(0.07 * expectedLinZ, 0.12);

            vec4 histAccum = vec4(0.0);
            float wSum = 0.0;
            for (int dy = 0; dy <= 1; ++dy) {
                float wy = (dy == 0) ? (1.0 - f.y) : f.y;
                int py = clamp(p0.y + dy, 0, bufMax.y);
                for (int dx = 0; dx <= 1; ++dx) {
                    float wx = (dx == 0) ? (1.0 - f.x) : f.x;
                    float w = wx * wy;
                    if (w <= 1e-4) continue;
                    int px = clamp(p0.x + dx, 0, bufMax.x);
                    vec4 hMeta = texelFetch(colortex3, ivec2(px, py), 0);
                    if (hMeta.a <= 0.5 || abs(hMeta.r - expectedLinZ) > depthTol) continue;
                    if (dot(worldNormal, octDecode(hMeta.gb)) < 0.90) continue;
                    histAccum += texelFetch(colortex7, ivec2(px, py), 0) * w;
                    wSum += w;
                }
            }
            if (wSum > 0.10) {
                vec4 histVoxel = histAccum / wSum;
                float dt = clamp(frameTime, 0.001, 0.1);
                float alpha = 1.0 - exp(-dt / 0.14);
                float currPeak = max(currVoxel.r, max(currVoxel.g, currVoxel.b));
                float histPeak = max(histVoxel.r, max(histVoxel.g, histVoxel.b));
                float brighten = smoothstep(histPeak * 1.5 + 0.02, histPeak * 2.5 + 0.06, currPeak);
                alpha = max(alpha, brighten);
                finalVoxel = mix(histVoxel, currVoxel, alpha);
            }
        }
    }
    outVoxelLight = finalVoxel;
    outVoxelDepth = vec4(linearZ, octEncode(worldNormal), 1.0);
#else
    outVoxelLight = currVoxel;
#endif
#else
    outVoxelLight = vec4(0.0);
#ifdef VOXEL_TEMPORAL
    outVoxelDepth = vec4(0.0);
#endif
#endif
}

#endif
#endif // LIB_VOXEL_HALFRES_PASS_GLSL
