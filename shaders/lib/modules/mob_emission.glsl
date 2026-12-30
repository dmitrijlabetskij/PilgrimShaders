// Complementary Unbound r5.10.1 mob texture masks tuned for PilgrimShaders.
uniform ivec2 atlasSize;

bool mobPaletteColor(vec3 color, vec3 paletteRgb8) {
    return all(lessThanEqual(abs(color * 255.0 - paletteRgb8), vec3(0.5)));
}

vec3 mobNeighborTexel(sampler2D tex, vec2 uv, ivec2 offset) {
    ivec2 size = textureSize(tex, 0);
    ivec2 pixel = ivec2(uv * vec2(size)) + offset;
    return texelFetch(tex, clamp(pixel, ivec2(0), size - 1), 0).rgb;
}

float mobEmission(sampler2D tex, vec2 uv, vec3 c, inout vec3 albedo, float hurt) {
    if (entityId < 50012 || entityId > 50124 || currentRenderedItemId != 0) return 0.0;

    switch (entityId) {
        case 50012: // Iron golem eyes
            if (mobPaletteColor(c, vec3(141, 0, 42))) {
                albedo = vec3(1.0, 0.3, 0.4);
                return 1.0;
            }
            if (mobPaletteColor(c, vec3(30, 0, 14))) {
                albedo = vec3(0.2, 0.0, 0.0);
                return 0.35;
            }
            break;
        case 50020: // Blaze rods and head
            return abs(dot(c, c) - 1.5) > 1.4 ? 4.0 : min(c.r, 0.7) * 1.4;
        case 50024: // Blue charged-creeper layer
            return max(0.0, c.b - c.g - c.r) * 10.0;
        case 50028: // Drowned, including baby textures
            if (atlasSize.x < 900 &&
                (mobPaletteColor(c, vec3(143, 241, 215)) ||
                 mobPaletteColor(c, vec3(49, 173, 183)) ||
                 mobPaletteColor(c, vec3(101, 224, 221)) ||
                 mobPaletteColor(c, vec3(164, 255, 247)) ||
                 mobPaletteColor(c, vec3(116, 255, 254)) ||
                 mobPaletteColor(c, vec3(56, 199, 210)))) return 2.5;
            break;
        case 50032: // Guardian eye
            if (max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b)) < 0.1 &&
                c.b > 0.5 && c.b < 0.88) {
                albedo *= albedo;
                return 5.0 * c.b * c.b * c.b;
            }
            break;
        case 50036: // Elder guardian eye
            if (mobPaletteColor(c, vec3(203, 177, 165)) ||
                mobPaletteColor(c, vec3(214, 155, 126))) {
                albedo.r *= 1.2;
                return 10.0 * c.b * c.b * c.b;
            }
            break;
        case 50040: // Endermite eye
            if (mobPaletteColor(c, vec3(87, 23, 50))) return 4.0;
            break;
        case 50044: // Ghast's red attack face
            return hurt < 0.001 ? max(0.0, c.r - c.g - c.b) * 6.0 : 0.0;
        case 50048: // Glow squid spots and faint body glow
            return sq(sq(min(dot(c, c) * 0.65, 1.5))) + 0.45;
        case 50052: // Magma cube, strongest in its hot core
            return c.g * 6.0;
        case 50056: // Stray
            if (uv.y > 0.35 && mobPaletteColor(c, vec3(230, 242, 246))) return 1.75;
            break;
        case 50060: // Vex
            return sq(sq(c.r)) * 3.5 + 0.5;
        case 50064: // Witch potion
            return c.g * 1.5 > c.b + c.r ? 2.0 * c.g : 0.0;
        case 50068: // Wither and its projectile
            return dot(c, c) > 1.0 ? 3.0 : 0.0;
        case 50080: // Allay
            return atlasSize.x < 900 ? c.g + 5.0 * float(c.r > 0.9 && c.b > 0.9) : 0.0;
        case 50100: // Bogged eyes
            if (mobPaletteColor(c, vec3(239, 254, 194))) return 2.5;
            break;
        case 50104: // Piglin, hoglin and their variants
            if (atlasSize.x < 900 &&
                (mobPaletteColor(c, vec3(255)) || mobPaletteColor(c, vec3(255, 242, 246)))) {
                vec3 right = mobNeighborTexel(tex, uv, ivec2(1, 0));
                if (mobPaletteColor(right, vec3(201, 130, 101)) ||
                    mobPaletteColor(right, vec3(241, 158, 152)) ||
                    mobPaletteColor(right, vec3(223, 127, 119)) ||
                    mobPaletteColor(right, vec3(165, 99, 80)) ||
                    mobPaletteColor(right, vec3(213, 149, 122)) ||
                    mobPaletteColor(right, vec3(255))) return 1.0;
            }
            break;
        case 50108: // Creaking eyes
            if (c.r > 0.7 && c.r > c.g * 1.2 && c.g > c.b * 2.0) {
                albedo *= albedo;
                return 5.0 * c.g;
            }
            break;
        case 50120: // Parched eyes
            if (mobPaletteColor(c, vec3(254, 235, 194))) {
                vec3 below = mobNeighborTexel(tex, uv, ivec2(0, 1));
                if (mobPaletteColor(below, vec3(135, 126, 118)) ||
                    mobPaletteColor(below, vec3(106, 103, 98))) return 1.75;
            }
            break;
        case 50124: // Zombie nautilus eyes
            if (mobPaletteColor(c, vec3(143, 241, 215)) ||
                mobPaletteColor(c, vec3(101, 224, 221))) return 1.5;
            break;
    }
    return 0.0;
}

int mobEmissionLevel(float strength) {
    if (strength < 1.325) {
        if (strength < 0.50) return strength < 0.15 ? 0 : 1;
        return strength < 0.875 ? 2 : 3;
    }
    if (strength < 2.725) return strength < 1.925 ? 4 : 5;
    return strength < 3.60 ? 6 : 7;
}
