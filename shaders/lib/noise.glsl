#ifndef LIB_NOISE_GLSL
#define LIB_NOISE_GLSL

// =============================================================================
// Pure-ALU Integer Hashes & Procedural Noise (Zero Texture Reads)
// Works identically in GLSL 330 and Vulkan GLSL 450.
// =============================================================================

uint pcgHash(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word  = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

float hash21(ivec2 p) {
    uint h = pcgHash(uint(p.x) * 374761393u + uint(p.y) * 668265263u);
    return float(h & 0x00FFFFFFu) * (1.0 / 16777216.0);
}

float hash31(ivec3 p) {
    uint h = pcgHash(uint(p.x) * 374761393u + uint(p.y) * 668265263u + uint(p.z) * 2147483647u);
    return float(h & 0x00FFFFFFu) * (1.0 / 16777216.0);
}

// Fast 2D bilinear value noise with cubic Hermite smoothing
float valueNoise2D(vec2 p) {
    vec2 i = floor(p);
    vec2 f = p - i;
    vec2 u = f * f * (3.0 - 2.0 * f);

    ivec2 ip = ivec2(i);
    uint base = uint(ip.x) * 374761393u + uint(ip.y) * 668265263u;
    const float scale = 1.0 / 16777216.0;
    float a = float(pcgHash(base) & 0x00FFFFFFu) * scale;
    float b = float(pcgHash(base + 374761393u) & 0x00FFFFFFu) * scale;
    float c = float(pcgHash(base + 668265263u) & 0x00FFFFFFu) * scale;
    float d = float(pcgHash(base + 1043026656u) & 0x00FFFFFFu) * scale;

    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Fast 3D trilinear value noise with cubic Hermite smoothing (0 texture reads)
float valueNoise3D(vec3 p) {
    vec3 i = floor(p);
    vec3 f = p - i;
    vec3 u = f * f * (3.0 - 2.0 * f);
    ivec3 ip = ivec3(i);
    uint base = uint(ip.x) * 374761393u + uint(ip.y) * 668265263u + uint(ip.z) * 2147483647u;
    const float scale = 1.0 / 16777216.0;
    float n000 = float(pcgHash(base) & 0x00FFFFFFu) * scale;
    float n100 = float(pcgHash(base + 374761393u) & 0x00FFFFFFu) * scale;
    float n010 = float(pcgHash(base + 668265263u) & 0x00FFFFFFu) * scale;
    float n110 = float(pcgHash(base + 1043026656u) & 0x00FFFFFFu) * scale;
    uint bz = base + 2147483647u;
    float n001 = float(pcgHash(bz) & 0x00FFFFFFu) * scale;
    float n101 = float(pcgHash(bz + 374761393u) & 0x00FFFFFFu) * scale;
    float n011 = float(pcgHash(bz + 668265263u) & 0x00FFFFFFu) * scale;
    float n111 = float(pcgHash(bz + 1043026656u) & 0x00FFFFFFu) * scale;
    float nx00 = mix(n000, n100, u.x);
    float nx10 = mix(n010, n110, u.x);
    float nx01 = mix(n001, n101, u.x);
    float nx11 = mix(n011, n111, u.x);
    return mix(mix(nx00, nx10, u.y), mix(nx01, nx11, u.y), u.z);
}

// World-anchored 3D trilinear value noise that avoids float precision loss and modulo jumps.
float valueNoise3DWorld(ivec3 cellOffset, vec3 localPos) {
    vec3 i = floor(localPos);
    vec3 f = localPos - i;
    vec3 u = f * f * (3.0 - 2.0 * f);
    ivec3 ip = cellOffset + ivec3(i);
    uint base = uint(ip.x) * 374761393u + uint(ip.y) * 668265263u + uint(ip.z) * 2147483647u;
    const float scale = 1.0 / 16777216.0;
    float n000 = float(pcgHash(base) & 0x00FFFFFFu) * scale;
    float n100 = float(pcgHash(base + 374761393u) & 0x00FFFFFFu) * scale;
    float n010 = float(pcgHash(base + 668265263u) & 0x00FFFFFFu) * scale;
    float n110 = float(pcgHash(base + 1043026656u) & 0x00FFFFFFu) * scale;
    uint bz = base + 2147483647u;
    float n001 = float(pcgHash(bz) & 0x00FFFFFFu) * scale;
    float n101 = float(pcgHash(bz + 374761393u) & 0x00FFFFFFu) * scale;
    float n011 = float(pcgHash(bz + 668265263u) & 0x00FFFFFFu) * scale;
    float n111 = float(pcgHash(bz + 1043026656u) & 0x00FFFFFFu) * scale;
    float nx00 = mix(n000, n100, u.x);
    float nx10 = mix(n010, n110, u.x);
    float nx01 = mix(n001, n101, u.x);
    float nx11 = mix(n011, n111, u.x);
    return mix(mix(nx00, nx10, u.y), mix(nx01, nx11, u.y), u.z);
}

#ifdef WATER_NOISE_TABLE
uniform sampler2D waterNoiseTable;
#endif

// C2-continuous quintic periodic 2D value noise + analytical gradient: vec3(val, ddx, ddz).
// Eliminates cubic crease lines in mirror-like water reflections while wrapping on 64-block torus.
vec3 valueNoise2DGradAniso(vec2 p, ivec2 periodMask, ivec2 seedOffset, int row) {
    vec2 i = floor(p);
    vec2 f = p - i;
    vec2 f2 = f * f;
    vec2 f1 = f - 1.0;
    vec2 u = f2 * f * (f * (f * 6.0 - 15.0) + 10.0);
    vec2 du = 30.0 * f2 * (f1 * f1);

    ivec2 ip0 = ivec2(i);
#ifdef WATER_NOISE_TABLE
    vec4 corners = texelFetch(waterNoiseTable, (ip0 & periodMask) + ivec2(0, row), 0);
    float a = corners.x, b = corners.y, c = corners.z, d = corners.w;
#else
    ivec2 p00 = (ip0 & periodMask) + seedOffset;
    ivec2 p10 = ((ip0 + ivec2(1, 0)) & periodMask) + seedOffset;
    ivec2 p01 = ((ip0 + ivec2(0, 1)) & periodMask) + seedOffset;
    ivec2 p11 = ((ip0 + ivec2(1, 1)) & periodMask) + seedOffset;

    float a = hash21(p00);
    float b = hash21(p10);
    float c = hash21(p01);
    float d = hash21(p11);
#endif

    float k1 = b - a;
    float k2 = c - a;
    float k3 = a - b - c + d;

    float val = a + k1 * u.x + k2 * u.y + k3 * u.x * u.y;
    vec2 grad = du * vec2(k1 + k3 * u.y, k2 + k3 * u.x);
    return vec3(val, grad);
}

// Fast 3-octave rotated FBM (nebula / general wispy noise, 0 texture reads)
float cloudFbm(vec2 p) {
    const mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
    float sum = 0.56 * valueNoise2D(p);
    p = rot * p * 2.08 + vec2(17.3, 9.1);
    sum += 0.29 * valueNoise2D(p);
    p = rot * p * 2.12 + vec2(11.7, 23.4);
    sum += 0.15 * valueNoise2D(p);
    return sum;
}

// Save the cell coefficients so callers can defer the gradient until needed.
float sampleValueNoise2D(vec2 p, out vec2 fraction, out vec3 coefficients) {
    ivec2 cell = ivec2(floor(p));
    fraction = fract(p);
    vec2 u = fraction * fraction * (3.0 - 2.0 * fraction);
    uint base = uint(cell.x) * 374761393u + uint(cell.y) * 668265263u;
    const float scale = 1.0 / 16777216.0;
    float a = float(pcgHash(base) & 0xffffffu) * scale;
    float b = float(pcgHash(base + 374761393u) & 0xffffffu) * scale;
    float c = float(pcgHash(base + 668265263u) & 0xffffffu) * scale;
    float d = float(pcgHash(base + 1043026656u) & 0xffffffu) * scale;
    coefficients = vec3(b - a, c - a, a - b - c + d);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float valueNoise2DSlope(vec2 fraction, vec3 coefficients, vec2 direction) {
    vec2 u = fraction * fraction * (3.0 - 2.0 * fraction);
    vec2 du = 6.0 * fraction * (1.0 - fraction);
    return dot(du * (coefficients.xy + coefficients.z * u.yx), direction);
}

#endif // LIB_NOISE_GLSL
