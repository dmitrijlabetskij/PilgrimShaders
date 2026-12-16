#ifndef LIB_VOLUME_GRID_GLSL
#define LIB_VOLUME_GRID_GLSL

#include "/lib/settings.glsl"

// Six exposed faces and two material bits per cell, four cells per texel.
const uint VOLUME_ICE = 1u;
const uint VOLUME_STAINED = 2u;
const uint VOLUME_TINTED = 3u;
uint volumeType(int blockId) {
#ifdef TRACE_ICE
    if (blockId == BLOCK_ICE) return VOLUME_ICE;
#endif
#ifdef TRACE_GLASS
    if (blockId == BLOCK_STAINED_GLASS) return VOLUME_STAINED;
    if (blockId == BLOCK_TINTED_GLASS) return VOLUME_TINTED;
#endif
    return 0u;
}

const ivec3 VOLUME_GRID_ORIGIN = ivec3(10);
const ivec3 VOLUME_GRID_SIZE = 2 * VOLUME_GRID_ORIGIN;
// The last plane in the image is reserved for a conservative 8 x 4 screen mask.
const ivec3 ICE_MASK = ivec3(0, 0, VOLUME_GRID_SIZE.z);
const float VOLUME_NEAR = 8.0;
const float VOLUME_FAR = float(VOLUME_GRID_ORIGIN.x);
uint iceTile(vec2 uv) {
    uvec2 tile = uvec2(clamp(uv * vec2(8, 4), vec2(0), vec2(7, 3)));
    return 1u << (tile.x + 8u * tile.y);
}
const float VOLUME_MAX_PATH = 8.0;
// At most ceil(10 * sqrt(3)) + 2 plane crossings, plus the starting cell.
const int VOLUME_MAX_CELLS = 21;

bool volumeGridContains(ivec3 cell) {
    return all(greaterThanEqual(cell, ivec3(0))) && all(lessThan(cell, VOLUME_GRID_SIZE));
}

ivec3 volumeFaceTexel(ivec3 cell) {
    return ivec3(cell.x / 4, cell.yz);
}

uint volumeFaceShift(ivec3 cell) {
    return uint((cell.x & 3) * 8);
}

int volumeMajorAxis(vec3 normal) {
    vec3 n = abs(normal);
    return n.x >= max(n.y, n.z) ? 0 : (n.y >= n.z ? 1 : 2);
}

uint volumeFaceBit(int axis, bool positive) {
    return 1u << uint(axis * 2 + (positive ? 1 : 0));
}

#endif
