#version 330 core
/* RENDERTARGETS: 4 */
/*
const int colortex4Format = R11F_G11F_B10F;
*/
const bool colortex4Clear = false;
uniform sampler2D colortex0;
layout(location = 0) out vec4 outOpaque;
void main() {
    outOpaque = texelFetch(colortex0, ivec2(gl_FragCoord.xy), 0);
}
