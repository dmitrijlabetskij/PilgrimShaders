#include "/lib/modules/voxel_light_grid.glsl"
#ifdef USE_VOXEL_LIGHT
#include "/lib/light_palette.glsl"

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(VOXEL_GRID_WG_XZ, VOXEL_GRID_WG_Y, VOXEL_GRID_WG_XZ);

layout(r32ui) uniform readonly uimage3D pilgrimVoxelBlocks;
layout(rgba16f) uniform writeonly image2D pilgrimVoxelLightList;
layout(r32ui) uniform coherent uimage2D pilgrimVoxelLightCount;

uniform vec3 cameraPosition;

void decodeVoxelLight(uint bits, out vec3 outColor, out float outStrength, out float outRadius) {
    uint mask = (bits >> 1u) & 4095u;
    uint lvl = (bits >> 13u) & 3u;
    vec3 sum = vec3(0.0);
    float count = 0.0;
    uint m = mask;
    while (m != 0u) {
        sum += LIGHT_COLORS[findLSB(m)];
        count += 1.0;
        m &= m - 1u;
    }
    outColor = sum / max(count, 1.0);
    outStrength = (lvl == 0u) ? 1.0 : ((lvl == 1u) ? 0.50 : ((lvl == 2u) ? 0.26 : 0.085));
    outRadius = 0.18;
    if (lvl >= 2u || mask == (1u << 9u) || (mask & (1u << 6u)) != 0u) {
        outRadius = 0.24;
    } else if ((mask & ((1u << 0u) | (1u << 4u))) != 0u) {
        outRadius = 0.12;
    }
}

void main() {
    ivec3 cell = ivec3(gl_GlobalInvocationID);
    ivec3 camCell = voxelCameraCell(cameraPosition);
    ivec3 worldCell = camCell + cell - VOXEL_HALF_GRID;

    uint bits = imageLoad(pilgrimVoxelBlocks, voxelToroidalTexel(worldCell)).r;
    uint mask = (bits >> 1u) & 4095u;
    if (mask == 0u) return;

    uint lvl = (bits >> 13u) & 3u;
    vec3 rel = vec3(cell - VOXEL_HALF_GRID);
    float distSq = dot(rel, rel);
    if (lvl == 3u && distSq > 196.0) return;

    vec3 outPos = rel;
    vec3 outColor;
    float outStrength;
    float outRadius;

    int mergeSize = (distSq < 100.0) ? 1 : ((distSq < 400.0) ? 2 : 4);
    if (mergeSize == 1) {
        decodeVoxelLight(bits, outColor, outStrength, outRadius);
    } else {
        ivec3 base = worldCell & ~(mergeSize - 1);
        ivec3 local = worldCell - base;
        int myOrder = (local.z * mergeSize + local.y) * mergeSize + local.x;

        vec3 posSum = vec3(0.0);
        vec3 colorSum = vec3(0.0);
        float weightSum = 0.0;
        float maxStrength = 0.0;
        float maxRadius = 0.0;
        float nCount = 0.0;

        for (int oz = 0; oz < mergeSize; ++oz) {
            for (int oy = 0; oy < mergeSize; ++oy) {
                for (int ox = 0; ox < mergeSize; ++ox) {
                    ivec3 nWorld = base + ivec3(ox, oy, oz);
                    ivec3 nCell = nWorld - camCell + VOXEL_HALF_GRID;
                    if (!voxelCellInBounds(nCell)) continue;
                    uint nBits = imageLoad(pilgrimVoxelBlocks, voxelToroidalTexel(nWorld)).r;
                    if (((nBits >> 1u) & 4095u) == 0u) continue;
                    vec3 nRel = vec3(nCell - VOXEL_HALF_GRID);
                    uint nLvl = (nBits >> 13u) & 3u;
                    if (nLvl == 3u && dot(nRel, nRel) > 196.0) continue;

                    int order = (oz * mergeSize + oy) * mergeSize + ox;
                    if (order < myOrder) return;

                    vec3 nColor;
                    float nStrength;
                    float nRadius;
                    decodeVoxelLight(nBits, nColor, nStrength, nRadius);
                    posSum += nRel;
                    colorSum += nColor * nStrength;
                    weightSum += nStrength;
                    maxStrength = max(maxStrength, nStrength);
                    maxRadius = max(maxRadius, nRadius);
                    nCount += 1.0;
                }
            }
        }
        outPos = posSum / max(nCount, 1.0);
        ivec3 centroidWorld = camCell + ivec3(round(outPos));
        uint cBits = imageLoad(pilgrimVoxelBlocks, voxelToroidalTexel(centroidWorld)).r;
        if ((cBits & 1u) != 0u && ((cBits >> 1u) & 4095u) == 0u) {
            outPos = rel;
        }
        outColor = colorSum / max(weightSum, 1e-4);
        outStrength = maxStrength;
        outRadius = max(maxRadius, mergeSize == 2 ? 0.24 : 0.32);
    }

    uint idx = imageAtomicAdd(pilgrimVoxelLightCount, ivec2(0, 0), 1u);
    if (idx >= uint(MAX_VOXEL_LIGHTS)) return;

    imageStore(pilgrimVoxelLightList, ivec2(int(idx), 0), vec4(outPos, outStrength));
    imageStore(pilgrimVoxelLightList, ivec2(int(idx), 1), vec4(outColor, outRadius));
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
