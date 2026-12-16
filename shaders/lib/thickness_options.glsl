// Included before #extension directives in the three participating programs.
#define ICE_THICKNESS
#define GLASS_THICKNESS

#if defined(IRIS_FEATURE_CUSTOM_IMAGES) && !defined(DIMENSION_NETHER) && !defined(DIMENSION_END)
    #ifdef ICE_THICKNESS
        #define TRACE_ICE
    #endif
    #ifdef GLASS_THICKNESS
        #define TRACE_GLASS
    #endif
#endif
