bool isVein(int blockId, vec3 c) {
    switch (blockId) {
        case 10100: return c.r - c.b > 0.08 && c.r - c.g > 0.015 && c.g > 0.24;
        case 10101: return (c.r - c.g > 0.09 && c.r - c.b > 0.16) || (c.g - c.r > 0.06 && max(c.g, c.b) - c.r > 0.07);
        case 10102: return c.g - c.b > 0.13 && c.r - c.b > 0.18 && c.g > 0.28;
        case 10103: return (c.g - c.r > 0.07 && c.b - c.r > 0.06) || (c.g > 0.80 && c.b > 0.78 && c.g >= c.r);
        case 10104: return (c.g - c.r > 0.07 && c.g - c.b > 0.04) || (c.g > 0.78 && c.g > c.r && c.g > c.b);
        case 10105: case 10109: return c.r - max(c.g, c.b) > 0.11 && c.r > 0.24;
        case 10106: return c.b - max(c.r, c.g) > 0.08 && c.b > 0.22;
        case 10107: return c.g > 0.36 && c.b > 0.32 && c.r - c.g < 0.20;
        case 10108: return max(c.r, max(c.g, c.b)) < 0.22;
        case 10122: return c.r > 0.36 && c.g > 0.24 && c.r - c.b > 0.06;
        case 10123: return c.r > 0.64 && c.g > 0.24;
        default: return false;
    }
}

// Atlas-relative grain selection, calibrated for vanilla textures.
vec2 grainGloss(float value, float low, float high, float coverage, float grain, float scale) {
    if (value * 255.0 < low || grain >= coverage) return vec2(0.0);
    float intensity = (value * 255.0 >= high && grain < coverage * 0.52) ? 0.22 : 0.08;
    return vec2(intensity * scale, 1.0);
}

// Strength and sharpness. Use the unshaded atlas color for the vein mask.
vec2 materialGloss(int id, vec3 c, float grain, bool knownOreVein) {
    if (id == 10109) id = 10105;
    if ((id < 10110 || id == 10122) && !knownOreVein) return vec2(0.0);
    switch (id) {
#ifdef ORE_GLINTS
        case 10100: return vec2(0.3 * GLOSS_ORE_IRON, 2.0);
        case 10101: return vec2(0.3 * GLOSS_ORE_COPPER, 2.0);
        case 10102: return vec2(0.3 * GLOSS_ORE_GOLD, 2.0);
        case 10103: return vec2(0.43 * GLOSS_ORE_DIAMOND, 3.0);
        case 10104: return vec2(0.43 * GLOSS_ORE_EMERALD, 3.0);
        case 10105: return vec2(0.3 * GLOSS_ORE_REDSTONE, 2.0);
        case 10106: return vec2(0.3 * GLOSS_ORE_LAPIS, 2.0);
        case 10107: return vec2(0.3 * GLOSS_ORE_QUARTZ, 2.0);
        case 10108: return vec2(0.09 * GLOSS_ORE_COAL, 0.0);
        case 10122: return vec2(0.30 * GLOSS_NETHERITE, 2.0);
#endif
#ifdef SOLID_GLINTS
        case 10110: return vec2(0.3 * GLOSS_IRON, 2.0);
        case 10111: return vec2(0.3 * GLOSS_GOLD, 2.0);
        case 10112: return vec2(0.43 * GLOSS_DIAMOND, 3.0);
        case 10113: return vec2(0.43 * GLOSS_EMERALD, 3.0);
        case 10114: return vec2(0.3 * GLOSS_NETHERITE, 2.0);
        case 10115: return vec2(0.3 * GLOSS_COPPER, 2.0);
        case 10116: return vec2(0.43 * GLOSS_AMETHYST, 3.0);
        case 10117: return vec2(0.3 * GLOSS_PACKED_ICE, 2.0);
        case 10118: return vec2(0.43 * GLOSS_BLUE_ICE, 3.0);
        case 10119: return vec2(0.3 * GLOSS_QUARTZ, 2.0);
        case 10120: return vec2(0.3 * GLOSS_REDSTONE, 2.0);
        case 10121: return vec2(0.3 * GLOSS_LAPIS, 2.0);
#endif
#ifdef TERRAIN_GLINTS
        case 10130: return grainGloss(c.g, 223.5, 231.5, 1.00, grain, GLOSS_SAND);
        case 10131: return grainGloss(c.r, 206.5, 213.5, 1.00, grain, GLOSS_RED_SAND);
        case 10132: return grainGloss(c.g, 223.5, 231.5, 0.68, grain, GLOSS_SANDSTONE);
        case 10133: return grainGloss(c.r, 200.0, 213.5, 0.68, grain, GLOSS_RED_SANDSTONE);
        case 10134: return grainGloss(c.r, 174.5, 190.5, 1.00, grain, GLOSS_GRANITE);
        case 10135: return grainGloss(c.g, 219.5, 232.5, 0.32, grain, GLOSS_DIORITE);
        case 10136: return grainGloss(c.g, 147.0, 163.0, 0.62, grain, GLOSS_ANDESITE);
        case 10137: return grainGloss(c.r, 174.5, 190.5, 0.86, grain, GLOSS_POLISHED_GRANITE);
        case 10138: return grainGloss(c.g, 221.0, 225.5, 0.66, grain, GLOSS_POLISHED_DIORITE);
        case 10139: return grainGloss(c.g, 154.5, 171.5, 0.78, grain, GLOSS_POLISHED_ANDESITE);
        case 10140: return grainGloss(c.g, 193.0, 202.5, 0.72, grain, GLOSS_PRISMARINE);
        case 10141: return grainGloss(c.g, 119.5, 129.5, 0.68, grain, GLOSS_DARK_PRISMARINE);
        case 10142: return grainGloss(c.g, 170.5, 179.5, 0.55, grain, GLOSS_CLAY);
        case 10143: return grainGloss(c.r, 182.0, 192.5, 0.68, grain, GLOSS_PURPUR);
        case 10144: return grainGloss(c.b, 125.0, 150.5, 0.58, grain, GLOSS_BEDROCK);
        case 10145: return grainGloss(c.g, 116.0, 124.0, 0.56, grain, GLOSS_PACKED_MUD);
        case 10146: return grainGloss(c.g, 116.5, 127.0, 0.56, grain, GLOSS_MUD_BRICKS);
        case 10147: return grainGloss(c.g, 122.0, 141.0, 0.56, grain, GLOSS_BRICKS);
        case 10148: return grainGloss(c.g, 191.0, 202.0, 0.72, grain, GLOSS_PRISMARINE_BRICKS);
#endif
        default: return vec2(0.0);
    }
}
