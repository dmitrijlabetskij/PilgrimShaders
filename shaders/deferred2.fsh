#version 330 core
#include "/lib/volume_grid.glsl"
/* RENDERTARGETS: 4 */
/* const int colortex4Format = R11F_G11F_B10F; */
const bool colortex4Clear = false;
uniform sampler2D colortex0;
flat in uint vTiles;
layout(location = 0) out vec4 outOpaque;
void main() {
    vec2 uv = gl_FragCoord.xy / vec2(textureSize(colortex0, 0));
    if ((vTiles & iceTile(uv)) == 0u) discard;
    outOpaque = texelFetch(colortex0, ivec2(gl_FragCoord.xy), 0);
}
