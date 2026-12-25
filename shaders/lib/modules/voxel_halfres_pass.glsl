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

/* RENDERTARGETS: 7 */
/*
const int colortex7Format = RGBA16F;
*/
const bool colortex7Clear = false;

uniform sampler2D depthtex0;
uniform sampler2D colortex1;

flat in vec3 vCameraOffset;
flat in vec2 vDepthCoeff;
flat in vec3 vRayBase;
flat in vec3 vRayDX;
flat in vec3 vRayDY;

layout(location = 0) out vec4 outVoxelLight;

void main() {
#if defined(USE_VOXEL_LIGHT) && defined(VOXEL_HALF_RES)
    ivec2 fullSize = textureSize(depthtex0, 0);
    ivec2 p = min(ivec2(gl_FragCoord.xy) * 2, fullSize - ivec2(1));
    float depth = texelFetch(depthtex0, p, 0).r;
    if (depth >= 0.999999) {
        outVoxelLight = vec4(0.0);
        return;
    }

    vec4 gbuf1 = texelFetch(colortex1, p, 0);
    float blockLight;
    int matId;
    unpackBlockLightAndMat(gbuf1.a, blockLight, matId);
    if (blockLight <= 0.001) {
        outVoxelLight = vec4(0.0);
        return;
    }

    vec2 uv = (vec2(p) + 0.5) / vec2(fullSize);
    vec3 worldRay = vRayBase + vRayDX * uv.x + vRayDY * uv.y;
    float linearZ = 1.0 / max(vDepthCoeff.x * depth + vDepthCoeff.y, 1e-6);
    vec3 feetPos = worldRay * linearZ + vCameraOffset;
    if (voxelLightFade(feetPos) <= 0.001) {
        outVoxelLight = vec4(0.0);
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
    outVoxelLight = vec4(directVoxel, vUnshadowed);
#else
    outVoxelLight = vec4(0.0);
#endif
}

#endif
#endif // LIB_VOXEL_HALFRES_PASS_GLSL
