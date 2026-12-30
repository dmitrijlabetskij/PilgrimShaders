#ifndef LIB_SETTINGS_GLSL
#define LIB_SETTINGS_GLSL

// =============================================================================
// PilgrimShaders Configuration & Material IDs (Iris / Vulkan-Aperture Portable)
// =============================================================================

// --- Shadow Settings ---
const int shadowMapResolution = 1024; // [512 1024 1536 2048]
const float shadowDistance = 64.0;    // [48.0 64.0 80.0 96.0 128.0 160.0]
const float sunPathRotation = -35.0;
const float shadowIntervalSize = 0.5;
const bool shadowHardwareFiltering = true;
const bool shadowtex0HardwareFiltering = true;

#define ENTITY_SHADOW_RANGE 0.4   // [0.2 0.25 0.34 0.4 0.5]
#define WEATHER_SHADOWS
#define GLASS_SHADOWS
#define SCREEN_SPACE_SHADOWS
#define SHADOW_SAMPLES 3          // [1 2 3 4]
#define SHADOW_PCSS 0             // [0 1]
#define SHADOW_DISTORTION 0.78    // [0.50 0.65 0.75 0.78 0.85 0.90]

// --- Visual Features (Pure ALU / Zero-Extra-Pass) ---
#define CLOUDS_ENABLED
#define WAVE_ANIMATION
#define DYNAMIC_HANDLIGHT
#define GOD_RAYS
#define FXAA
#define FXAA_NEAR_STRENGTH 0.30   // [0.00 0.15 0.30 0.45 0.60 0.75 1.00]
#define FXAA_FAR_STRENGTH 0.75    // [0.25 0.45 0.60 0.75 0.90 1.00]
#define FXAA_NEAR_DIST 10.0       // [0.0 4.0 8.0 10.0 12.0 16.0 24.0 32.0]
#define FXAA_FAR_DIST 48.0        // [24.0 36.0 48.0 64.0 96.0 128.0]
#define FXAA_CURVE 1.00           // [0.50 0.75 1.00 1.50 2.00 3.00]

// --- Color & Atmosphere ---
#define TONEMAP_MODE 0            // [0 1]  0 = AgX (Filmic), 1 = ACES (Vibrant)
#define EXPOSURE 1.00             // [0.75 0.90 1.00 1.15 1.30 1.45]
#define SATURATION 1.12           // [0.85 0.95 1.05 1.12 1.20 1.30]
#define CONTRAST 1.08             // [0.90 1.00 1.08 1.14 1.22]
#define LIGHT_WARMTH 0.00         // [-1.00 -0.75 -0.50 -0.25 0.00 0.25 0.50 0.75 1.00]
#define AMBIENT_LIGHT 1.00        // [0.25 0.50 0.75 1.00 1.25 1.50 1.75 2.00]
#define FOG_DENSITY 0.85          // [0.00 0.45 0.70 0.85 1.20 1.60]

// --- Material Classification IDs (Packed in 3 bits: 0..7) ---
const int MAT_DEFAULT     = 0;
const int MAT_FOLIAGE     = 1;
const int MAT_EMISSIVE    = 2;
const int MAT_SPECULAR    = 3;
const int MAT_GLINT       = 4;
const int MAT_HAND        = 5;
const int MAT_GROUND_FOLIAGE = 6;
const int MAT_LAVA        = 7;

// --- Block Properties IDs (Matching block.properties) ---
const int BLOCK_WATER           = 10001;
const int BLOCK_FOLIAGE_GROUND  = 10002;
const int BLOCK_FOLIAGE_CANOPY  = 10003;
const int BLOCK_EMISSIVE        = 10004;
const int BLOCK_SPECULAR        = 10005;
const int BLOCK_GLASS           = 10006;
const int BLOCK_PORTAL          = 10007;
const int BLOCK_ICE             = 10008;
const int BLOCK_LAVA            = 10009;
const int BLOCK_STAINED_GLASS   = 10010;
const int BLOCK_TINTED_GLASS    = 10011;
const int BLOCK_SLIME           = 10012;
const int BLOCK_HONEY           = 10013;
const int BLOCK_NON_OCCLUDER    = 10014;
const int BLOCK_NO_MIPMAP_OFFSET = 1000;

bool blockUsesBaseMip(int blockId) {
    return blockId >= 11000 && blockId < 11400;
}

int blockMaterialId(int blockId) {
    int id = blockUsesBaseMip(blockId) ? blockId - BLOCK_NO_MIPMAP_OFFSET : blockId;
    // Furnaces supply a light direction without making their stone casing glow.
    if (id == 10209) return 0;
    return (id >= 10200 && id < 10212) ? BLOCK_EMISSIVE : id;
}

#endif // LIB_SETTINGS_GLSL
