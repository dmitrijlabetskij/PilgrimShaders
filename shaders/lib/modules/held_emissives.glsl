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

#ifdef GBUFFER_ENTITY
uniform int entityId;
uniform int currentRenderedItemId;

// Iris uses the default block state for BlockItem, item.properties otherwise.
int droppedItemPalette() {
    if (entityId != 4900) return 0;
    int id = currentRenderedItemId;
    if (id == 10123) return 11012; // magma
    if (id >= 10200 && id <= 10210 && id != 10209) return id + 800;
    if (id >= 11200 && id <= 11210) return id - 200;
    if (id >= 11000 && id <= 11012) return id;
    return 0;
}
#else
int heldItemPalette(float handX) {
    int activeHeldId = 0;
    if (heldItemId >= 11000 && heldItemId2 >= 11000) {
        activeHeldId = (handX >= 0.0) ? heldItemId : heldItemId2;
    } else if (heldItemId >= 11000 && handX >= -0.05) {
        activeHeldId = heldItemId;
    } else if (heldItemId2 >= 11000 && handX <= 0.05) {
        activeHeldId = heldItemId2;
    }
    return activeHeldId;
}
#endif

void applyItemEmission(inout int matId, inout float blockLight, inout vec3 albedoLinear, vec3 texRgb, vec2 uv, int paletteId, float timeSec) {
    if (paletteId == 11012) {
        ivec2 atlasSize = textureSize(gtexture, 0);
        ivec2 t = clamp(ivec2(floor(uv * vec2(atlasSize))), ivec2(0), atlasSize - ivec2(1));
        ivec2 cellBase = (t >> 4) << 4;
        ivec2 cellMax = min(cellBase + ivec2(15), atlasSize - ivec2(1));
        bool isCrack = (texRgb.r > 0.64 && texRgb.g > 0.24);
        if (isCrack) {
            vec2 pix = vec2(t - cellBase);
            float w1 = valueNoise2D(pix * 0.14 + vec2(timeSec * 0.50, -timeSec * 0.32));
            float w2 = valueNoise2D(pix * 0.24 - vec2(timeSec * 0.35, timeSec * 0.44) + vec2(7.3, 3.1));
            float pulse = 0.5 + 0.5 * sin(timeSec * 1.5 + (w1 + w2) * 3.14159);
            float flow = clamp01(w1 * 0.55 + w2 * 0.35 + pulse * 0.10);
            vec3 lavaFlow = mix(vec3(0.30, 0.018, 0.002), vec3(1.00, 0.25, 0.012), smoothstep(0.15, 0.72, flow));
            lavaFlow = mix(lavaFlow, vec3(1.00, 0.78, 0.18), smoothstep(0.68, 0.96, flow));
            matId = MAT_EMISSIVE;
            blockLight = 0.25;
            albedoLinear = mix(albedoLinear, lavaFlow, 0.85) * 0.55;
        } else {
            vec3 cL = texelFetch(gtexture, ivec2(max(t.x - 1, cellBase.x), t.y), 0).rgb;
            vec3 cR = texelFetch(gtexture, ivec2(min(t.x + 1, cellMax.x), t.y), 0).rgb;
            vec3 cU = texelFetch(gtexture, ivec2(t.x, max(t.y - 1, cellBase.y)), 0).rgb;
            vec3 cD = texelFetch(gtexture, ivec2(t.x, min(t.y + 1, cellMax.y)), 0).rgb;
            float hL = (cL.r > 0.64 && cL.g > 0.24) ? 0.0 : 1.0;
            float hR = (cR.r > 0.64 && cR.g > 0.24) ? 0.0 : 1.0;
            float hU = (cU.r > 0.64 && cU.g > 0.24) ? 0.0 : 1.0;
            float hD = (cD.r > 0.64 && cD.g > 0.24) ? 0.0 : 1.0;
            float edgeGlow = (4.0 - (hL + hR + hU + hD)) * 0.25;
            albedoLinear = albedoLinear * 0.58 + vec3(0.20, 0.03, 0.003) * edgeGlow;
            blockLight = max(blockLight, 0.18);
        }
        return;
    }
    if (paletteId >= 11000 && isHeldItemEmissivePixel(paletteId, texRgb)) {
        matId = MAT_EMISSIVE;
        blockLight = 1.0;
    } else if (paletteId == 11009) {
        // Subtle partial warm illumination on the iron bucket holding molten lava.
        blockLight = max(blockLight, 0.25);
    }
}

#endif // LIB_MODULES_HELD_EMISSIVES_GLSL
