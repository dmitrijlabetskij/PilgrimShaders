#ifndef LIB_CELESTIAL_SCREEN_GLSL
#define LIB_CELESTIAL_SCREEN_GLSL

uniform mat4 gbufferModelViewInverse;
uniform mat4 gbufferProjection;
uniform float viewHeight;

CelestialProjection getCelestialProjection() {
    return CelestialProjection(-gbufferModelViewInverse[2].xyz, gbufferProjection[1][1],
                               1.0 / max(viewHeight, 1.0));
}

#endif
