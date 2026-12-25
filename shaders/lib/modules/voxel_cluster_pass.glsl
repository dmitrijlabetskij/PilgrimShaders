#include "/lib/modules/voxel_light_grid.glsl"
#ifdef USE_VOXEL_LIGHT
layout(local_size_x = 4, local_size_y = 2, local_size_z = 4) in;
const ivec3 workGroups = ivec3(VOXEL_CLUSTER_WG_XZ, VOXEL_CLUSTER_WG_Y, VOXEL_CLUSTER_WG_XZ);

layout(rgba16f) uniform readonly image2D pilgrimVoxelLightList;
layout(r32ui) uniform readonly uimage2D pilgrimVoxelLightCount;
layout(r32ui) uniform writeonly uimage3D pilgrimVoxelClusters;

uniform vec3 cameraPosition;

void main() {
    ivec3 c = ivec3(gl_GlobalInvocationID);
    int lightCount = min(int(imageLoad(pilgrimVoxelLightCount, ivec2(0, 0)).r), MAX_VOXEL_LIGHTS);
    if (lightCount <= 0) {
        imageStore(pilgrimVoxelClusters, c, uvec4(0xFFFFFFFFu));
        return;
    }

    ivec3 camCell = voxelCameraCell(cameraPosition);
    vec3 bMin = vec3(c * 4 - VOXEL_HALF_GRID);
    vec3 bMax = bMin + 4.0;
    vec3 cCenter = bMin + 2.0;

    int i0 = 255, i1 = 255, i2 = 255, i3 = 255;
    float w0 = 0.0, w1 = 0.0, w2 = 0.0, w3 = 0.0;

    for (int i = 0; i < lightCount; ++i) {
        vec4 pStr = imageLoad(pilgrimVoxelLightList, ivec2(i, 0));
        float strength = pStr.w;
        float maxRange = max(15.0 * strength + 1.5, 5.0);
        vec3 lightPos = pStr.xyz + 0.5;
        vec3 dBox = lightPos - clamp(lightPos, bMin, bMax);
        if (dot(dBox, dBox) > maxRange * maxRange) continue;
        vec3 dCenter = lightPos - cCenter;
        float tie = fract(dot(pStr.xyz + vec3(camCell), vec3(0.13, 0.29, 0.47))) * 1e-4;
        float weight = strength / (1.0 + 0.20 * dot(dCenter, dCenter)) + tie;
        if (weight > w0) {
            w3 = w2; i3 = i2; w2 = w1; i2 = i1; w1 = w0; i1 = i0; w0 = weight; i0 = i;
        } else if (weight > w1) {
            w3 = w2; i3 = i2; w2 = w1; i2 = i1; w1 = weight; i1 = i;
        } else if (weight > w2) {
            w3 = w2; i3 = i2; w2 = weight; i2 = i;
        } else if (weight > w3) {
            w3 = weight; i3 = i;
        }
    }

    uint clusterBits = uint(i0)
                     | (uint(i1) << 8u)
                     | (uint(i2) << 16u)
                     | (uint(i3) << 24u);
    imageStore(pilgrimVoxelClusters, c, uvec4(clusterBits));
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
