#version 430 core
#include "/lib/settings.glsl"
#include "/lib/modules/cloud_grid.glsl"

#ifdef USE_CLOUD_GRID
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups = ivec3(CLOUD_GRID_WG_XZ, CLOUD_GRID_WG_Y, CLOUD_GRID_WG_XZ);
layout(r32ui) uniform writeonly uimage3D pilgrimCloudBlocks;

uniform vec3 cameraPosition;
uniform vec3 previousCameraPosition;
uniform mat4 gbufferModelView;
uniform mat4 gbufferProjection;
uniform int frameCounter;

void main() {
    ivec3 cell = ivec3(gl_GlobalInvocationID);
    ivec2 camXZ = cloudCameraCellXZ(cameraPosition);
    ivec2 prevCamXZ = cloudCameraCellXZ(previousCameraPosition);
    int halfXZ = CLOUD_GRID_XZ / 2;
    ivec3 worldCell = ivec3(camXZ.x + cell.x - halfXZ, cell.y, camXZ.y + cell.z - halfXZ);

    ivec2 prevCellXZ = worldCell.xz - prevCamXZ + halfXZ;
    bool wasOutOfBounds = any(lessThan(prevCellXZ, ivec2(0)))
                       || any(greaterThanEqual(prevCellXZ, ivec2(CLOUD_GRID_XZ)))
                       || frameCounter == 0;

    vec3 cellRelCenter = vec3(
        (float(cell.x - halfXZ) + 0.5 - fract(cameraPosition.x / CLOUD_CELL_SIZE)) * CLOUD_CELL_SIZE,
        CLOUD_GRID_Y_MIN + (float(cell.y) + 0.5) * CLOUD_CELL_SIZE - cameraPosition.y,
        (float(cell.z - halfXZ) + 0.5 - fract(cameraPosition.z / CLOUD_CELL_SIZE)) * CLOUD_CELL_SIZE
    );
    vec4 clip = gbufferProjection * gbufferModelView * vec4(cellRelCenter, 1.0);
    bool inView = clip.w > 0.0
               && abs(clip.x) <= clip.w * 0.94
               && abs(clip.y) <= clip.w * 0.94
               && clip.z >= -clip.w && clip.z <= clip.w;
    float sd = shadowDistance * 0.90;
    bool withinShadow = dot(cellRelCenter, cellRelCenter) <= sd * sd;

    if (wasOutOfBounds || (inView && withinShadow)) {
        imageStore(pilgrimCloudBlocks, cloudToroidalTexel(worldCell), uvec4(0u));
    }
}
#else
layout(local_size_x = 1) in;
const ivec3 workGroups = ivec3(1, 1, 1);
void main() {}
#endif
