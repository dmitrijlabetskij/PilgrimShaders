#ifndef LIB_MODULES_HELD_EMISSIVES_GLSL
#define LIB_MODULES_HELD_EMISSIVES_GLSL

bool isHeldItemEmissivePixel(int id, vec3 c) {
    switch (id) {
        case 11000:
        case 11007:
        case 11009:
            return (c.r > 0.72 && c.r > c.b * 1.45 && c.g > 0.28)
                || (c.r > 0.92 && c.g > 0.85 && c.b < 0.88);
        case 11001:
            return c.b > 0.60 && c.g > 0.56 && c.b > c.r * 1.30;
        case 11002:
            return c.b > 0.52 && c.r > 0.35 && (c.r + c.b) > c.g * 1.65;
        case 11003:
            return c.g > 0.62 && c.g > c.r * 1.15;
        case 11004:
            return c.r > 0.65 && c.r > max(c.g, c.b) * 1.65;
        case 11005:
            return luminance(c) > 0.72 && c.b > 0.68;
        case 11008:
            return c.g > 0.64 && c.r > 0.48 && c.g > c.b * 1.35;
        case 11010:
            return (c.b > 0.55 && c.r > 0.42 && (c.r + c.b) > c.g * 1.55)
                || luminance(c) > 0.82;
        default:
            return false;
    }
}

void applyHeldItemEmission(inout int matId, inout float blockLight, vec3 texRgb, float handX) {
    int activeHeldId = 0;
    if (heldItemId >= 11000 && heldItemId2 >= 11000) {
        activeHeldId = (handX >= 0.0) ? heldItemId : heldItemId2;
    } else if (heldItemId >= 11000 && handX >= -0.05) {
        activeHeldId = heldItemId;
    } else if (heldItemId2 >= 11000 && handX <= 0.05) {
        activeHeldId = heldItemId2;
    }
    if (activeHeldId >= 11000 && isHeldItemEmissivePixel(activeHeldId, texRgb)) {
        matId = MAT_EMISSIVE;
        blockLight = 1.0;
    } else if (activeHeldId == 11009) {
        // Subtle partial warm illumination on the iron bucket holding molten lava.
        blockLight = max(blockLight, 0.25);
    }
}

#endif // LIB_MODULES_HELD_EMISSIVES_GLSL
