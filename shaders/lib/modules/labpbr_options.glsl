#ifndef LIB_MODULES_LABPBR_OPTIONS_GLSL
#define LIB_MODULES_LABPBR_OPTIONS_GLSL

#define LABPBR_NORMALS
#define LABPBR_SPECULAR
#define POM_ENABLED
#define POM_MODE 0       // [0 1]  0 = Voxel / Crisp, 1 = Smooth
#define POM_DEPTH 0.12   // [0.04 0.08 0.12 0.16 0.20 0.25 0.35 0.50]
#define POM_DISTANCE 24  // [12 16 24 32 48]
#define POM_SAMPLES 16   // [8 12 16 24 32]
#define POM_SELF_SHADOW

#if defined(LABPBR_NORMALS) && defined(MC_NORMAL_MAP)
#define USE_LABPBR_NORMALS
#endif

#if defined(LABPBR_SPECULAR) && defined(MC_SPECULAR_MAP)
#define USE_LABPBR_SPECULAR
#endif

#if defined(POM_ENABLED) && defined(MC_NORMAL_MAP)
#define USE_LABPBR_POM
#endif

#if defined(USE_LABPBR_POM) && defined(POM_SELF_SHADOW)
#define USE_POM_SELF_SHADOW
#endif

#endif // LIB_MODULES_LABPBR_OPTIONS_GLSL
