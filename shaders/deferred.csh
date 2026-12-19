#version 430 core
#include "/lib/settings.glsl"
#include "/lib/modules/cloud_grid.glsl"

#ifdef USE_CLOUD_GRID
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(CLOUD_GRID_WG_XZ, CLOUD_GRID_WG_Y, CLOUD_GRID_WG_XZ);
layout(r32ui) uniform readonly uimage3D pilgrimCloudBlocks;
layout(rgba8) uniform writeonly image3D pilgrimCloudField;
uniform vec3 cameraPosition;

shared uint occ[216];

bool isCloudBlock(ivec3 cell) {
    if (!cloudCellInBounds(cell)) return false;
    return imageLoad(pilgrimCloudBlocks, cloudSourceTexel(cell, cameraPosition)).r != 0u;
}

void main() {
    for (int i = int(gl_LocalInvocationIndex); i < 216; i += 64) {
        ivec3 c = ivec3(gl_WorkGroupID) * 4 + ivec3(i % 6, i / 6 % 6, i / 36) - 1;
        occ[i] = isCloudBlock(c) ? 1u : 0u;
    }
    barrier();

    ivec3 cell = ivec3(gl_GlobalInvocationID);
    ivec3 local = ivec3(gl_LocalInvocationID);
    int base = local.x + 6 * local.y + 36 * local.z;

    if (occ[base + 1 + 6 + 36] != 0u) {
        imageStore(pilgrimCloudField, cell, vec4(0.5, 0.5, 0.5, 0.0));
        return;
    }

    vec3 repel = vec3(0.0);
    float minDistCells = 16.0;
    for (int i = 0; i < 27; ++i) {
        ivec3 delta = ivec3(i % 3, i / 3 % 3, i / 9);
        int j = base + delta.x + 6 * delta.y + 36 * delta.z;
        if (occ[j] == 0u) continue;
        vec3 d = vec3(delta - 1);
        float d2 = dot(d, d);
        if (d2 > 0.0) {
            minDistCells = min(minDistCells, sqrt(d2));
            repel -= d / d2;
        }
    }

    const ivec3 probeDirs[6] = ivec3[6](
        ivec3(1, 0, 0), ivec3(-1, 0, 0),
        ivec3(0, 1, 0), ivec3(0, -1, 0),
        ivec3(0, 0, 1), ivec3(0, 0, -1)
    );
    const int probeSteps[4] = int[4](2, 4, 7, 11);
    for (int d = 0; d < 6; ++d) {
        for (int k = 0; k < 4; ++k) {
            int s = probeSteps[k];
            ivec3 pCell = cell + probeDirs[d] * s;
            if (!cloudCellInBounds(pCell)) break;
            if (isCloudBlock(pCell)) {
                float fs = float(s);
                minDistCells = min(minDistCells, fs);
                repel -= vec3(probeDirs[d]) * (1.5 / fs);
                break;
            }
        }
    }

    float minDistBlocks = minDistCells * CLOUD_CELL_SIZE;
    float rLen = length(repel);
    float pushScale = 1.0 - smoothstep(1.0, 12.0, minDistBlocks);
    vec3 pushDir = (rLen > 1e-4) ? (repel / rLen) * pushScale : vec3(0.0);
    float clearance = smoothstep(0.0, 6.0, minDistBlocks);

    if (cameraPosition.y >= CLOUD_GRID_Y_MIN - 32.0 && cameraPosition.y <= CLOUD_GRID_Y_MAX + 32.0) {
        vec3 cellWorld = vec3(
            (float(cell.x - CLOUD_GRID_XZ / 2) + 0.5 - fract(cameraPosition.x / CLOUD_CELL_SIZE)) * CLOUD_CELL_SIZE + cameraPosition.x,
            CLOUD_GRID_Y_MIN + (float(cell.y) + 0.5) * CLOUD_CELL_SIZE,
            (float(cell.z - CLOUD_GRID_XZ / 2) + 0.5 - fract(cameraPosition.z / CLOUD_CELL_SIZE)) * CLOUD_CELL_SIZE + cameraPosition.z
        );
        vec3 dCam = cellWorld - cameraPosition;
        if (dot(dCam, dCam) <= 32.0 * 32.0) {
            int maxSteps = clamp(int(24.0 / CLOUD_CELL_SIZE), 5, 16);
            bool ceilingHit = false;
            int stepAcc = 0;
            for (int s = 1; s <= maxSteps; ++s) {
                stepAcc += (s <= 4 ? 1 : 2);
                ivec3 upCell = cell + ivec3(0, stepAcc, 0);
                if (!cloudCellInBounds(upCell)) break;
                if (isCloudBlock(upCell)) {
                    ceilingHit = true;
                    break;
                }
            }
            if (ceilingHit) {
                const ivec2 horizDirs[8] = ivec2[8](
                    ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1),
                    ivec2(1, 1), ivec2(1, -1), ivec2(-1, 1), ivec2(-1, -1)
                );
                int horizHits = 0;
                for (int d = 0; d < 8; ++d) {
                    int hAcc = 0;
                    for (int s = 1; s <= maxSteps; ++s) {
                        hAcc += (s <= 4 ? 1 : 2);
                        ivec3 hCell = cell + ivec3(horizDirs[d].x * hAcc, 0, horizDirs[d].y * hAcc);
                        if (!cloudCellInBounds(hCell)) break;
                        if (isCloudBlock(hCell)) {
                            horizHits++;
                            break;
                        }
                    }
                }
                if (horizHits >= 5) {
                    clearance *= 1.0 - smoothstep(4.0, 7.0, float(horizHits));
                }
            }
        }
    }

    imageStore(pilgrimCloudField, cell, vec4(pushDir * 0.5 + 0.5, clearance));
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
