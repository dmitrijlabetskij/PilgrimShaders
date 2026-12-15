#ifndef LIB_ICE_THICKNESS_GLSL
#define LIB_ICE_THICKNESS_GLSL

// One byte of exposed face flags per block, packed four blocks per texel.
const ivec3 ICE_GRID_ORIGIN = ivec3(64, 40, 64);
const ivec3 ICE_GRID_SIZE = 2 * ICE_GRID_ORIGIN;
const float ICE_MAX_PATH = 8.0;
const float ICE_TRACE_DISTANCE = 24.0;
const int ICE_MAX_CELLS = 45;

bool iceGridContains(ivec3 cell) {
    return all(greaterThanEqual(cell, ivec3(0))) && all(lessThan(cell, ICE_GRID_SIZE));
}

ivec3 iceFaceTexel(ivec3 cell) {
    return ivec3(cell.x / 4, cell.yz);
}

uint iceFaceShift(ivec3 cell) {
    return uint((cell.x & 3) * 8);
}

int iceMajorAxis(vec3 normal) {
    vec3 n = abs(normal);
    return n.x >= max(n.y, n.z) ? 0 : (n.y >= n.z ? 1 : 2);
}

uint iceFaceBit(int axis, bool positive) {
    return 1u << uint(axis * 2 + (positive ? 1 : 0));
}

#endif
