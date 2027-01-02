#include "/lib/modules/voxel_light_grid.glsl"
#ifdef USE_VOXEL_LIGHT
layout(local_size_x = 4, local_size_y = 2, local_size_z = 4) in;
const ivec3 workGroups = ivec3(VOXEL_CLUSTER_WG_XZ, VOXEL_CLUSTER_WG_Y, VOXEL_CLUSTER_WG_XZ);

layout(rgba16f) uniform readonly image2D pilgrimVoxelLightList;
layout(r32ui) uniform readonly uimage2D pilgrimVoxelLightCount;
layout(rg32ui) uniform writeonly uimage3D pilgrimVoxelClusters;

uniform vec3 cameraPosition;

shared vec4 sLightPosRangeSq[MAX_VOXEL_LIGHTS];
shared vec2 sLightStrTie[MAX_VOXEL_LIGHTS];
shared uint sWgMask[8];

void main() {
    ivec3 c = ivec3(gl_GlobalInvocationID);
    int lightCount = min(int(imageLoad(pilgrimVoxelLightCount, ivec2(0, 0)).r), MAX_VOXEL_LIGHTS);
    if (lightCount <= 0) {
        imageStore(pilgrimVoxelClusters, c, uvec4(0xFFFFFFFFu, 0xFFFFFFFFu, 0u, 0u));
        return;
    }

    if (gl_LocalInvocationIndex < 8u) {
        sWgMask[gl_LocalInvocationIndex] = 0u;
    }
    barrier();

    ivec3 camCell = voxelCameraCell(cameraPosition);
    vec3 clusterOffset = vec3((camCell & ~3) - camCell);
    vec3 wgMin = vec3(ivec3(gl_WorkGroupID) * ivec3(16, 8, 16) - VOXEL_HALF_GRID) + clusterOffset;
    vec3 wgMax = wgMin + vec3(16.0, 8.0, 16.0);

    for (int i = int(gl_LocalInvocationIndex); i < lightCount; i += 32) {
        vec4 pStr = imageLoad(pilgrimVoxelLightList, ivec2(i, 0));
        float strength = pStr.w;
        float maxRange = max(15.0 * strength + 1.5, 5.0);
        float maxRangeSq = maxRange * maxRange;
        vec3 lightPos = pStr.xyz + 0.5;
        vec3 dWg = lightPos - clamp(lightPos, wgMin, wgMax);
        if (dot(dWg, dWg) <= maxRangeSq) {
            float tie = fract(dot(pStr.xyz + vec3(camCell), vec3(0.13, 0.29, 0.47))) * 1e-4;
            sLightPosRangeSq[i] = vec4(lightPos, maxRangeSq);
            sLightStrTie[i] = vec2(max(strength, 0.25), tie);
            atomicOr(sWgMask[i >> 5], 1u << uint(i & 31));
        }
    }
    barrier();

    if ((sWgMask[0] | sWgMask[1] | sWgMask[2] | sWgMask[3]
       | sWgMask[4] | sWgMask[5] | sWgMask[6] | sWgMask[7]) == 0u) {
        imageStore(pilgrimVoxelClusters, c, uvec4(0xFFFFFFFFu, 0xFFFFFFFFu, 0u, 0u));
        return;
    }

    vec3 bMin = vec3(c * 4 - VOXEL_HALF_GRID) + clusterOffset;
    vec3 bMax = bMin + 4.0;

    int idx[8] = int[8](255, 255, 255, 255, 255, 255, 255, 255);
    float wt[8] = float[8](0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);

    for (int w = 0; w < 8; ++w) {
        uint m = sWgMask[w];
        while (m != 0u) {
            int bit = findLSB(m);
            m &= m - 1u;
            int i = (w << 5) | bit;
            vec4 posRangeSq = sLightPosRangeSq[i];
            vec3 dBox = posRangeSq.xyz - clamp(posRangeSq.xyz, bMin, bMax);
            float boxDistSq = dot(dBox, dBox);
            if (boxDistSq > posRangeSq.w) continue;
            vec2 strTie = sLightStrTie[i];
            float weight = strTie.x / (1.0 + 0.35 * boxDistSq) + strTie.y;
            if (weight > wt[7]) {
                int pos = 7;
                while (pos > 0 && weight > wt[pos - 1]) {
                    wt[pos] = wt[pos - 1];
                    idx[pos] = idx[pos - 1];
                    --pos;
                }
                wt[pos] = weight;
                idx[pos] = i;
            }
        }
    }

    uint lo = uint(idx[0])
            | (uint(idx[1]) << 8u)
            | (uint(idx[2]) << 16u)
            | (uint(idx[3]) << 24u);
    uint hi = uint(idx[4])
            | (uint(idx[5]) << 8u)
            | (uint(idx[6]) << 16u)
            | (uint(idx[7]) << 24u);
    imageStore(pilgrimVoxelClusters, c, uvec4(lo, hi, 0u, 0u));
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
