// Classify emissive texels from the original atlas color before tint or AO.
int maskedEmissionLevel(int id, vec3 c, vec3 n) {
    float maxChannel = max(c.r, max(c.g, c.b));
    float minChannel = min(c.r, min(c.g, c.b));
    bool warmFruit = c.r > c.b + 0.18 && c.g > c.b + 0.08 && c.r > 0.40;
    bool red = c.r > max(c.g, c.b) + 0.22;
    bool sculk = c.g > c.r + 0.045 && c.b > c.r + 0.08;
    bool violet = c.b > c.g + 0.10 && c.r > c.g + 0.04;
    switch (id) {
        case 10300: return warmFruit ? 6 : 0; // Glow berries
        case 10301: return sculk ? 2 : 0; // Sculk patches
        case 10302: return sculk ? 3 : 0; // Sculk catalyst
        case 10303: return sculk ? 2 : 0; // Sculk veins
        case 10304: return sculk ? 2 : 0; // Sculk sensors
        case 10305: return sculk ? 6 : 0; // Active sculk sensor
        case 10306: return sculk ? 4 : 0; // Sculk shrieker
        case 10307: return violet ? 4 : sculk ? 2 : 0; // Calibrated sensor
        case 10308: return violet || sculk ? 5 : 0; // Active calibrated sensor
        case 10309: return (distance(c, vec3(110, 4, 83) / 255.0) < 0.18 || (c.r > c.g * 1.6 && c.b > c.g * 1.6 && max(c.r, c.b) > 0.18)) ? 7 : 0; // Spawner
        case 10310: return (c.r > 0.74 && c.r - c.b > 0.44 && c.g > 0.22 && c.b < 0.38) ? 6 : 0; // Active trial spawner and vault
        case 10311: return sculk && c.g + c.b > 1.0 ? 6 : 0; // Ominous trial spawner and vault
        case 10313: return n.y > 0.75 && sculk ? 5 : 0; // Eye in End portal frame
        case 10314: return c.r > max(0.20, c.b * 2.5) ? 5 : 0; // Crimson bark
        case 10315: return c.b > 0.16 && (c.r < 0.37 * c.b || c.r + c.g * 3.0 < 3.4 * c.b) ? 5 : 0; // Warped bark
        case 10316: return c.r + c.g + c.b > 1.40 ? 4 : 0; // Chorus flowers
        case 10317: return c.b > 0.10 ? 2 : 0; // Dragon egg
        case 10318: return c.r > max(c.g, c.b) + 0.02 ? 5 : 0; // Powered redstone dust
        case 10319: return red && c.r > 0.50 ? 6 : 0; // Powered repeaters and comparators
        case 10320: return red && c.r > 0.50 ? 5 : 0; // Comparator in subtract mode
        case 10321: return n.y > 0.75 && c.r > 0.65 && c.r - c.b > 0.38 ? 6 : 0; // Lava cauldron
        case 10322: return warmFruit ? 4 : 0; // Torchflower
        case 10323: return warmFruit && c.g > 0.41 ? 4 : 0; // Potted torchflower
        case 10324: return (c.r > 0.68 && c.r - c.b > 0.38 && c.g > 0.25) ? 5 : 0; // Brewing stand
        case 10325: return warmFruit && c.g > 0.28 ? 5 : 0; // Open eyeblossom
        case 10326: return warmFruit && c.g > 0.40 ? 5 : 0; // Potted open eyeblossom
        case 10327: return (c.r > 0.68 && c.r - c.b > 0.40 && c.g > 0.20 && c.b < 0.32) ? 6 : 0; // Active creaking heart
        case 10328: return sculk || c.b > 0.55 ? 3 : 0; // Ice crystal
        case 10331: return c.r > 0.91 ? 4 : 0; // Nether fungi
        case 10332: return c.r > 0.91 ? 4 : 0; // Potted Nether fungi
        case 10333: return c.r > 0.91 ? 4 : 0; // Nether vines
        case 10335: return c.r + c.g + c.b > 1.83 && maxChannel - minChannel > 0.28 ? 4 : 0; // Command blocks
        case 10336: return minChannel > 0.67 ? 4 : 0; // Structure and test blocks
        case 10337: return c.r + c.g > 1.30 && c.b < 0.55 ? 4 : 0; // Firefly bush
        case 10338: return abs(n.y) < 0.5
            ? ((c.r > 0.85 && c.g > 0.68 && c.r - c.b > 0.18) ? 7
            : (((c.r > 0.68 && c.r - c.b > 0.40) || (c.r > 0.55 && c.r > c.g * 2.2 && c.r > c.b * 3.0)) ? 6 : 0))
            : 0; // Furnace, smoker & blast furnace fire
        case 10339: return violet ? 1 : 0; // Inactive respawn anchor
        case 10340: return c.r > c.g + c.b ? 5 : 0; // Active target
        case 10341: return c.r > 2.5 * (c.g + c.b) ? 5 : 0; // Crafter indicator
        case 10342: return c.r * 0.5 > c.g + c.b ? 5 : 0; // Lever indicator
        case 10343: return red && c.r > 0.50 ? 5 : 0; // Powered rail indicator
        case 10344: return c.g > c.r && c.b > c.r * 1.25 && c.b > 0.15 ? 1 : 0; // Reinforced deepslate flecks
        default: return 0;
    }
}
