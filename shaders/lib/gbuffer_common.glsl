#ifndef LIB_GBUFFER_COMMON_GLSL
#define LIB_GBUFFER_COMMON_GLSL

// =============================================================================
// Shared Opaque G-Buffer Pass Logic (Vertex & Fragment)
// Used by gbuffers_terrain, gbuffers_entities, gbuffers_block, gbuffers_hand,
// gbuffers_damagedblock, gbuffers_basic, gbuffers_line, gbuffers_spidereyes, etc.
// =============================================================================

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/packing.glsl"
#include "/lib/gloss_options.glsl"
#include "/lib/iris_compat.glsl"

#if defined(VERTEX_SHADER)

#include "/lib/waving.glsl"

in vec3 vaPosition;
in vec4 vaColor;
in vec3 vaNormal;
in vec2 vaUV0;
in ivec2 vaUV2;

uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 textureMatrix;
uniform mat3 normalMatrix;
uniform vec3 chunkOffset;

uniform mat4 gbufferModelView;
uniform mat4 gbufferModelViewInverse;
uniform vec3 cameraPosition;
uniform float frameTimeCounter;
uniform float rainStrength;

#ifdef USE_MC_ENTITY
in vec4 mc_Entity;
in vec2 mc_midTexCoord;
#endif

out vec2 vUv;
out vec2 vLm;
out vec4 vColor;
out vec3 vWorldNormal;
flat out int vMatId;
#ifdef GBUFFER_TERRAIN
flat out int vNoMipmaps;
out vec3 vFeetPos;
#endif
#ifdef GBUFFER_HAND
out float vHandX;
#endif

void main() {
    vUv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    vLm = remapLightmap((TEXTURE_MATRIX_2 * vec4(vaUV2, 0.0, 1.0)).xy);
    vColor = vaColor;

    // Terrain chunk normals are already in world space; entities/hand need view->world transform
#ifdef GBUFFER_TERRAIN
    vec3 worldNormal = safeNormalize(vaNormal, vec3(0.0, 1.0, 0.0));
#else
    vec3 viewNormal = safeNormalize(normalMatrix * vaNormal, vec3(0.0, 1.0, 0.0));
    vec3 worldNormal = safeNormalize(mat3(gbufferModelViewInverse) * viewNormal, vec3(0.0, 1.0, 0.0));
#endif

    int blockId = 0;
    int matId = MAT_DEFAULT;
#ifdef GBUFFER_TERRAIN
    vNoMipmaps = 0;
#endif

#ifdef GBUFFER_HAND
    matId = MAT_HAND;
#endif
#ifdef GBUFFER_EMISSIVE
    matId = MAT_EMISSIVE;
#endif

#ifdef USE_MC_ENTITY
    int mappedBlockId = int(mc_Entity.x + 0.5);
    blockId = blockMaterialId(mappedBlockId);
#ifdef GBUFFER_TERRAIN
    vNoMipmaps = int(blockUsesBaseMip(mappedBlockId));
    if (blockId >= 10100 && blockId <= 10148) matId = blockId;
#endif
    bool isGroundFoliage = blockId == BLOCK_FOLIAGE_GROUND;
    if (isGroundFoliage) {
        matId = MAT_GROUND_FOLIAGE;
    } else if (blockId == BLOCK_FOLIAGE_CANOPY) {
        matId = MAT_FOLIAGE;
    } else if (blockId == BLOCK_EMISSIVE) {
        matId = MAT_EMISSIVE;
    } else if (blockId == BLOCK_LAVA) {
        matId = MAT_LAVA;
    } else if (blockId == BLOCK_SPECULAR || blockId == BLOCK_ICE) {
        matId = MAT_SPECULAR;
    }

    // Flatten crossed-quad normals on grass/flowers so they match ground lighting seamlessly
    if (isGroundFoliage) {
        worldNormal = normalize(mix(worldNormal, vec3(0.0, 1.0, 0.0), 0.78));
    }
#endif

    vWorldNormal = worldNormal;
    vMatId = matId;

    vec3 modelPos = vaPosition + chunkOffset;
    vec4 viewPos = modelViewMatrix * vec4(modelPos, 1.0);
    vec3 feetPos = (gbufferModelViewInverse * viewPos).xyz;

#if defined(USE_MC_ENTITY) && defined(WAVE_ANIMATION) && !defined(NO_WAVING)
    if (isGroundFoliage || blockId == BLOCK_FOLIAGE_CANOPY) {
        vec3 worldMod64 = getWorldPosMod64(feetPos, cameraPosition);
        // Minecraft atlas V runs top (0) -> bottom (1), so UV.y < midTexCoord.y is top half
        float isTop = clamp((mc_midTexCoord.y - vaUV0.y) * 32.0, 0.0, 1.0);
        vec3 wave = calcWavingOffset(worldMod64, blockId, isTop, frameTimeCounter, rainStrength);
        viewPos.xyz += mat3(gbufferModelView) * wave;
    }
#endif
#ifdef GBUFFER_TERRAIN
    vFeetPos = feetPos;
#endif
#ifdef GBUFFER_HAND
    vHandX = viewPos.x;
#endif

    gl_Position = projectionMatrix * viewPos;
}

#elif defined(FRAGMENT_SHADER)

uniform sampler2D gtexture;
uniform float alphaTestRef;
#ifdef GBUFFER_ENTITY
uniform vec4 entityColor;
#endif
#ifdef GBUFFER_HAND
uniform int heldItemId;
uniform int heldItemId2;
in float vHandX;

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
#endif

in vec2 vUv;
in vec2 vLm;
in vec4 vColor;
in vec3 vWorldNormal;
flat in int vMatId;
#ifdef GBUFFER_TERRAIN
uniform vec3 cameraPosition;
in vec3 vFeetPos;
flat in int vNoMipmaps;
#include "/lib/noise.glsl"
#include "/lib/material_gloss.glsl"

// Refracted 3D interior parallax and glacial fractures for opaque packed/blue ice.
vec3 applySolidIceDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, bool isBlueIce) {
    float viewDist = length(feetPos);
    if (viewDist >= 52.0 || viewDist < 1e-4) {
        return surfaceAlbedo;
    }
    vec3 viewDir = feetPos / viewDist;
    vec3 refracted = refract(viewDir, n, 0.7634);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    ivec3 camCell = ivec3(floor(cameraPosition));
    vec3 localBase = feetPos + fract(cameraPosition);
    float depthScale = isBlueIce ? 0.72 : 1.00;
    vec3 absorb = isBlueIce ? vec3(2.35, 1.20, 0.48) : vec3(1.45, 0.90, 0.58);
    vec3 deepBase = isBlueIce ? vec3(0.06, 0.22, 0.56) : vec3(0.18, 0.42, 0.62);
    vec3 crackTint = isBlueIce ? vec3(0.42, 0.74, 1.00) : vec3(0.68, 0.88, 1.00);

    const float depths[4] = float[4](0.15, 0.36, 0.64, 0.98);
    vec3 accum = vec3(0.0);
    float transmittance = 1.0;
    for (int k = 0; k < 4; ++k) {
        float d = depths[k] * depthScale;
        vec3 sp = localBase + refracted * d;
        float n1 = valueNoise3DWorld(camCell * 2 + ivec3(0, k * 4, k * 2), sp * 2.0);
        float ridge = 1.0 - abs(n1 * 2.0 - 1.0);
        float crack = ridge * ridge * ridge * ridge;
        float pocket = valueNoise3DWorld(camCell + ivec3(k * 5, 1, 3), sp);
        float layerOpacity = clamp(0.14 + 0.52 * crack + 0.14 * pocket, 0.0, 0.85);
        vec3 layerColor = mix(deepBase, crackTint, clamp01(crack * 1.15 + pocket * 0.25)) * exp(-absorb * d);
        accum += transmittance * layerOpacity * layerColor;
        transmittance *= 1.0 - layerOpacity;
    }
    vec3 interior = accum + transmittance * deepBase * exp(-absorb * (1.25 * depthScale));
    float nearFade = 1.0 - smoothstep(32.0, 52.0, viewDist);
    float grazing = pow(1.0 - clamp01(dot(n, -viewDir)), 3.0);
    float clarity = (isBlueIce ? 0.38 : 0.50) * (1.0 - 0.55 * grazing) * nearFade;
    return mix(surfaceAlbedo, interior, clarity);
}

bool buildTangentBasis(vec3 n, vec3 feetPos, vec2 uv, out vec3 T, out vec3 B) {
    vec3 dpdx = dFdx(feetPos);
    vec3 dpdy = dFdy(feetPos);
    vec2 duvdx = dFdx(uv);
    vec2 duvdy = dFdy(uv);
    float det = duvdx.x * duvdy.y - duvdx.y * duvdy.x;
    if (abs(det) < 1e-10) {
        return false;
    }
    float invDet = 1.0 / det;
    T = (dpdx * duvdy.y - dpdy * duvdx.y) * invDet;
    B = (dpdy * duvdx.x - dpdx * duvdy.x) * invDet;
    T -= n * dot(n, T);
    B -= n * dot(n, B);
    float tLen = length(T);
    float bLen = length(B);
    if (tLen < 1e-5 || bLen < 1e-5) {
        return false;
    }
    T /= tLen;
    B /= bLen;
    return true;
}

// Refracted texture-based interior depth for amethyst and gem blocks (no procedural lines).
vec3 applyGemTextureDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, vec2 uv,
                          vec3 vertexColor, float ao, float maxDepth, float maxClarity) {
    vec3 T, B;
    bool hasBasis = buildTangentBasis(n, feetPos, uv, T, B);
    float viewDist = length(feetPos);
    if (!hasBasis || viewDist >= 32.0 || viewDist < 1e-4) {
        return surfaceAlbedo;
    }
    vec3 viewDir = feetPos / viewDist;
    vec3 refracted = refract(viewDir, n, 0.65);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    vec2 shiftPerBlock = vec2(dot(refracted, T), dot(refracted, B)) / max(-dot(refracted, n), 0.35) * 16.0;
    ivec2 atlasSize = textureSize(gtexture, 0);
    vec2 texCoord = uv * vec2(atlasSize);
    ivec2 t = clamp(ivec2(floor(texCoord)), ivec2(0), atlasSize - ivec2(1));
    ivec2 cellBase = (t >> 4) << 4;

    const float depths[4] = float[4](0.08, 0.18, 0.32, 0.50);
    vec3 accum = vec3(0.0);
    float transmittance = 1.0;
    for (int k = 0; k < 4; ++k) {
        float d = depths[k] * maxDepth;
        ivec2 st = min(cellBase + ((ivec2(floor(texCoord + shiftPerBlock * d)) - cellBase) & 15), atlasSize - ivec2(1));
        vec3 sampleLin = srgbToLinear(texelFetch(gtexture, st, 0).rgb * vertexColor) * ao;
        vec3 layerColor = sampleLin * exp(-d * 2.8);
        const float layerOpacity = 0.38;
        accum += transmittance * layerOpacity * layerColor;
        transmittance *= 1.0 - layerOpacity;
    }
    vec3 interior = accum + transmittance * (surfaceAlbedo * 0.20 * exp(-maxDepth * 2.8));
    float nearFade = 1.0 - smoothstep(18.0, 32.0, viewDist);
    float grazing = pow(1.0 - clamp01(dot(n, -viewDir)), 3.0);
    float clarity = maxClarity * (1.0 - 0.45 * grazing) * nearFade;
    return mix(surfaceAlbedo, interior, clarity);
}

// Recessed texture-based depth for ore veins inside stone/deepslate.
vec3 applyOreVeinDepth(vec3 surfaceAlbedo, vec3 feetPos, vec3 n, vec2 uv,
                       vec3 vertexColor, float ao, int veinId, vec3 texRgb) {
    vec3 T, B;
    bool hasBasis = buildTangentBasis(n, feetPos, uv, T, B);
    float viewDist = length(feetPos);
    if (!hasBasis || !isVein(veinId, texRgb) || viewDist >= 24.0 || viewDist < 1e-4) {
        return surfaceAlbedo;
    }
    vec3 viewDir = feetPos / viewDist;
    vec3 refracted = refract(viewDir, n, 0.72);
    if (dot(refracted, refracted) < 1e-4) {
        refracted = viewDir;
    }
    vec2 texelStep = vec2(dot(refracted, T), dot(refracted, B)) / max(-dot(refracted, n), 0.40);
    ivec2 atlasSize = textureSize(gtexture, 0);
    vec2 texCoord = uv * vec2(atlasSize);
    ivec2 t = clamp(ivec2(floor(texCoord)), ivec2(0), atlasSize - ivec2(1));
    ivec2 cellBase = (t >> 4) << 4;
    ivec2 cellMax = min(cellBase + ivec2(15), atlasSize - ivec2(1));

    const float steps[2] = float[2](0.65, 1.35);
    vec3 interior = vec3(0.0);
    for (int k = 0; k < 2; ++k) {
        ivec2 st = clamp(ivec2(floor(texCoord + texelStep * steps[k])), cellBase, cellMax);
        vec3 sRgb = texelFetch(gtexture, st, 0).rgb;
        if (isVein(veinId, sRgb)) {
            interior += srgbToLinear(sRgb * vertexColor) * ao * (0.78 - 0.18 * float(k)) * 0.5;
        } else {
            interior += surfaceAlbedo * 0.24 * 0.5;
        }
    }
    float clarity = 0.62 * (1.0 - smoothstep(12.0, 24.0, viewDist));
    return mix(surfaceAlbedo, interior, clarity);
}

#ifdef AUTO_NORMALS
vec3 applyAutoNormals(vec3 n, vec3 feetPos, vec2 uv) {
    vec3 T, B;
    bool hasBasis = buildTangentBasis(n, feetPos, uv, T, B);
    float viewDist = length(feetPos);
    if (!hasBasis || viewDist >= 24.0 || max(abs(n.x), max(abs(n.y), abs(n.z))) < 0.999) {
        return n;
    }

    ivec2 atlasSize = textureSize(gtexture, 0);
    ivec2 t = clamp(ivec2(floor(uv * vec2(atlasSize))), ivec2(0), atlasSize - ivec2(1));
    ivec2 cellBase = (t >> 4) << 4;
    ivec2 cellMax = min(cellBase + ivec2(15), atlasSize - ivec2(1));

    float hL = luminance(texelFetch(gtexture, ivec2(max(t.x - 1, cellBase.x), t.y), 0).rgb);
    float hR = luminance(texelFetch(gtexture, ivec2(min(t.x + 1, cellMax.x), t.y), 0).rgb);
    float hU = luminance(texelFetch(gtexture, ivec2(t.x, max(t.y - 1, cellBase.y)), 0).rgb);
    float hD = luminance(texelFetch(gtexture, ivec2(t.x, min(t.y + 1, cellMax.y)), 0).rgb);

    float dx = clamp((hR - hL) * 0.5, -0.25, 0.25);
    float dy = clamp((hD - hU) * 0.5, -0.25, 0.25);
    float strength = 0.55 * (1.0 - smoothstep(12.0, 24.0, viewDist));
    return safeNormalize(n - (T * dx + B * dy) * strength, n);
}
#endif
#endif

#ifdef GBUFFER_COLOR_ONLY
/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 outColor0;
#else
/* RENDERTARGETS: 0,1 */
layout(location = 0) out vec4 outColor0;
layout(location = 1) out vec4 outColor1;
#endif

void main() {
#ifdef NO_TEXTURE
    vec4 tex = vec4(1.0);
#elif defined(GBUFFER_TERRAIN) && !defined(NO_ALPHA_TEST)
    // Keep the original cutout mask for non-mipmapped blocks.
    vec4 tex = vNoMipmaps != 0 ? textureLod(gtexture, vUv, 0.0) : texture(gtexture, vUv);
#else
    vec4 tex = texture(gtexture, vUv);
#endif

#ifndef NO_ALPHA_TEST
    if (tex.a < alphaTestRef) {
        discard;
    }
#endif

    vec3 albedoSrgb = tex.rgb * vColor.rgb;

#ifdef GBUFFER_ENTITY
    // Hit flash (red) & creeper swell flash (white)
    albedoSrgb = mix(albedoSrgb, entityColor.rgb, entityColor.a);
#endif

#ifdef GBUFFER_RAW_ALBEDO
    vec3 albedoLinear = albedoSrgb;
#else
    vec3 albedoLinear = srgbToLinear(albedoSrgb);
#endif

#ifdef GBUFFER_TERRAIN
    // Apply vanilla smooth-lighting AO linearly so dark blocks (obsidian, blackstone, coal)
    // are not double-squared into pitch-black voids
    float ao = mix(1.0, clamp01(vColor.a), 0.65);
    albedoLinear *= ao;
#endif

#ifdef GBUFFER_COLOR_ONLY
  #ifdef GBUFFER_EYES_BOOST
    albedoLinear *= 5.0;
  #endif
    outColor0 = vec4(max(albedoLinear, vec3(0.0)), clamp01(tex.a * vColor.a));
#else
    vec3 n = safeNormalize(vWorldNormal, vec3(0.0, 1.0, 0.0));
    if (!gl_FrontFacing) {
        n = -n;
    }

    float blockLight = vLm.x;
    float skyLight   = vLm.y;
    int matId        = vMatId;

  #ifdef GBUFFER_EMISSIVE
    blockLight = 1.0;
  #endif
  #ifdef GBUFFER_HAND
    int activeHeldId = 0;
    if (heldItemId >= 11000 && heldItemId2 >= 11000) {
        activeHeldId = (vHandX >= 0.0) ? heldItemId : heldItemId2;
    } else if (heldItemId >= 11000 && vHandX >= -0.05) {
        activeHeldId = heldItemId;
    } else if (heldItemId2 >= 11000 && vHandX <= 0.05) {
        activeHeldId = heldItemId2;
    }
    if (activeHeldId >= 11000 && isHeldItemEmissivePixel(activeHeldId, tex.rgb)) {
        matId = MAT_EMISSIVE;
        blockLight = 1.0;
    } else if (activeHeldId == 11009) {
        // Subtle partial warm illumination on the iron bucket holding molten lava.
        blockLight = max(blockLight, 0.25);
    }
  #endif

#if defined(GBUFFER_TERRAIN)
    if (matId == 10117 || matId == 10118) {
        albedoLinear = applySolidIceDepth(albedoLinear, vFeetPos, n, matId == 10118);
    } else if (matId == 10116) {
        albedoLinear = applyGemTextureDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, 1.0, 0.54);
    } else if (matId == 10112 || matId == 10113 || matId == 10120 || matId == 10121) {
        albedoLinear = applyGemTextureDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, 0.80, 0.40);
    } else if (matId >= 10100 && matId <= 10109 && matId != 10108) {
        int veinId = (matId == 10109) ? 10105 : matId;
        albedoLinear = applyOreVeinDepth(albedoLinear, vFeetPos, n, vUv, vColor.rgb, ao, veinId, tex.rgb);
    }
#endif
    // Write only 8 bytes/pixel total: R11F_G11F_B10F (4B) + RGBA8 (4B)
#if defined(GBUFFER_ENTITY) || defined(GBUFFER_HAND)
    outColor0 = vec4(max(albedoLinear, vec3(0.0)), clamp01(tex.a * vColor.a));
#else
    outColor0 = vec4(max(albedoLinear, vec3(0.0)), 1.0);
#endif
#ifdef GBUFFER_TERRAIN
    if (matId >= 10100) {
        vec2 pixel = floor(vUv * vec2(textureSize(gtexture, 0)));
        float grain = ign(pixel);
        vec2 gloss = materialGloss(matId, tex.rgb, grain);
#ifdef ACTIVE_REDSTONE
        // Only active redstone emits, and only on its red veins.
        if (matId == 10109 && isVein(10105, tex.rgb)) outColor0.rgb += albedoLinear * 0.55;
#endif
        bool isSolidIce = (matId == 10117 || matId == 10118);
        bool isBlueIce = (matId == 10118);
        bool ore = !isSolidIce && matId < 10110;
        int origMatId = matId;
        matId = MAT_DEFAULT;
#ifdef GLOWING_ORES
        if (ore && origMatId != 10108 && isVein((origMatId == 10109) ? 10105 : origMatId, tex.rgb) && gloss.x <= 0.0) {
            matId = MAT_EMISSIVE;
        }
#endif
        vec3 a = abs(n);
        if (gloss.x > 0.0 && max(a.x, max(a.y, a.z)) > 0.9999) {
            // Reuse the two normal bytes on axis-aligned faces:
            // axis/sign + sqrt(strength) (3+5), sharpness + ore + texel seed (2+1+5).
            int axis = a.x > 0.9999 ? 0 : (a.y > 0.9999 ? 1 : 2);
            int face = axis * 2 + int(n[axis] < 0.0);
            float seed = isSolidIce
                ? floor(grain * 16.0) + (isBlueIce ? 16.0 : 0.0) + 32.0
                : floor(grain * 32.0) + (ore ? 32.0 : 0.0);
            float sharpness = isSolidIce ? 1.0 : gloss.y;
            vec2 code = vec2(float(face * 32) + max(1.0, round(sqrt(gloss.x) * 31.0)), sharpness * 64.0 + seed);
            outColor1 = vec4(code / 255.0, skyLight, packBlockLightAndMat(blockLight, MAT_GLINT, ign(gl_FragCoord.xy)));
            return;
        }
    }
#endif
#if defined(GBUFFER_TERRAIN) && defined(AUTO_NORMALS)
    if (matId == MAT_DEFAULT) {
        n = applyAutoNormals(n, vFeetPos, vUv);
    }
#endif
    outColor1 = packGbufferData(n, skyLight, blockLight, matId, gl_FragCoord.xy);
#endif
}

#endif // VERTEX_SHADER / FRAGMENT_SHADER
#endif // LIB_GBUFFER_COMMON_GLSL
