#ifndef LIB_ATMOSPHERE_GLSL
#define LIB_ATMOSPHERE_GLSL

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/noise.glsl"

// =============================================================================
// Analytical Atmosphere, Procedural Sun/Moon/Stars, Clouds & Aerial Fog
// Zero LUT / sky-texture reads. Pure analytical scattering approximations.
// =============================================================================

const float DIRECT_SKYLIGHT_MIN = 0.20;

float diffuseSkylightVisibility(float skyLight) {
    return skyLight * sqrt(max(skyLight, 0.0));
}

float directSkylightVisibility(float skyLight) {
    return smoothstep(DIRECT_SKYLIGHT_MIN, 0.67, skyLight);
}

struct AtmosphereState {
    vec3 sunDir;
    vec3 moonDir;
    vec3 shadowLightDir;
    float dayFactor;
    float sunsetFactor;
    float nightFactor;
    float rainStrength;
    float shadowFade;
    vec3 zenithColor;
    vec3 horizonColor;
    vec3 mieColor;
    vec3 directLightColor;
    vec3 ambientSkyColor;
    vec3 ambientGroundColor;
};

// Shared cutoff for the ray pass, full-resolution resolve and water glints.
float weatherSunDetail(float rain) {
#ifdef WEATHER_SHADOWS
    return 1.0 - smoothstep(0.75, 0.95, rain);
#else
    return 1.0;
#endif
}

AtmosphereState buildAtmosphere(vec3 sunDir, vec3 shadowLightDir, float rainStrength) {
    AtmosphereState atmo;
    atmo.sunDir = safeNormalize(sunDir, vec3(0.0, 1.0, 0.0));
    atmo.moonDir = -atmo.sunDir;
    atmo.shadowLightDir = safeNormalize(shadowLightDir, vec3(0.0, 1.0, 0.0));
    atmo.rainStrength = clamp01(rainStrength);

    float sunY = atmo.sunDir.y;
    float morningFactor = smoothstep(-0.15, 0.35, atmo.sunDir.x);
    atmo.dayFactor = smoothstep(-0.08, 0.22, sunY);
    atmo.nightFactor = 1.0 - smoothstep(-0.16, 0.06, sunY);
    atmo.sunsetFactor = clamp01(1.0 - abs(sunY - 0.04) * 3.8) * smoothstep(-0.18, -0.02, sunY);
    atmo.shadowFade = smoothstep(0.015, 0.14, atmo.shadowLightDir.y) * (1.0 - 0.80 * atmo.rainStrength);

    float skyDay = smoothstep(-0.32, 0.08, sunY);

    // Sky zenith palette: night (Lumenveil) -> dawn/dusk -> noon
    vec3 zenithNight    = vec3(0.007, 0.016, 0.034);
    vec3 zenithDawn     = vec3(0.068, 0.165, 0.440);
    vec3 zenithDusk     = vec3(0.045, 0.095, 0.320);
    vec3 zenithTwilight = mix(zenithDusk, zenithDawn, morningFactor);
    vec3 zenithDay      = vec3(0.052, 0.255, 0.800);
    vec3 zenith = mix(zenithNight, zenithDay, skyDay);
    zenith = mix(zenith, zenithTwilight, atmo.sunsetFactor * 0.82);

    // Sky horizon palette
    vec3 horizonNight    = vec3(0.032, 0.051, 0.085);
    vec3 horizonDawn     = vec3(1.320, 0.560, 0.220);
    vec3 horizonDusk     = vec3(0.960, 0.360, 0.145);
    vec3 horizonTwilight = mix(horizonDusk, horizonDawn, morningFactor);
    vec3 horizonDay      = vec3(0.360, 0.660, 0.940);
    vec3 horizon = mix(horizonNight, horizonDay, skyDay);
    horizon = mix(horizon, horizonTwilight, atmo.sunsetFactor * 0.90);

    // Moody slate blue during rain (Lumenveil night anchors blended into Pilgrim day overcast)
    float overcastLuma = mix(0.025, 0.30, atmo.dayFactor);
    vec3 rainZenith  = mix(vec3(0.006, 0.010, 0.020), vec3(0.72, 0.82, 0.95) * overcastLuma, skyDay);
    vec3 rainHorizon = mix(vec3(0.028, 0.039, 0.064), vec3(0.84, 0.90, 0.98) * (overcastLuma * 1.35), skyDay);
    atmo.zenithColor  = mix(zenith,  rainZenith,  atmo.rainStrength * mix(1.0, 0.82, skyDay));
    atmo.horizonColor = mix(horizon, rainHorizon, atmo.rainStrength * mix(1.0, 0.85, skyDay));

    // Mie forward-scattering tint around sun
    vec3 mieDay      = vec3(1.00, 0.95, 0.86);
    vec3 mieTwilight = mix(vec3(1.18, 0.48, 0.18), vec3(1.52, 0.68, 0.26), morningFactor);
    atmo.mieColor    = mix(mieDay, mieTwilight, atmo.sunsetFactor) * (1.0 - 0.80 * atmo.rainStrength);

    // Direct sun/moon light color (radiant orange dawn, neutral-warm noon, calmer amber dusk)
    vec3 sunLightNoon = vec3(2.05, 1.93, 1.74);
    vec3 sunLightDawn = vec3(2.12, 1.36, 0.72);
    vec3 sunLightDusk = vec3(1.68, 1.04, 0.58);
    vec3 sunLightLow  = mix(sunLightDusk, sunLightDawn, morningFactor);
    vec3 moonLight    = vec3(0.054, 0.062, 0.076) * float(AMBIENT_LIGHT);
    vec3 sunDirect = mix(sunLightLow, sunLightNoon, smoothstep(0.0, 0.42, max(sunY, 0.0)));
    vec3 direct = mix(moonLight, sunDirect, smoothstep(-0.04, 0.08, sunY));
    // Fade direct intensity softly during dawn/dusk shadow-flip transition
    float lightSwitchFade = smoothstep(0.01, 0.12, atmo.shadowLightDir.y);
    atmo.directLightColor = direct * lightSwitchFade * (1.0 - 0.78 * atmo.rainStrength);

    // Hemisphere sky ambient (soft fill at night so moon shadows aren't overly harsh)
    vec3 nightFloor = mix(vec3(0.006, 0.009, 0.016), vec3(0.010, 0.014, 0.022), atmo.dayFactor);
    vec3 skyIrradiance = mix(atmo.zenithColor, atmo.horizonColor, 0.45);
    skyIrradiance = mix(vec3(luminance(skyIrradiance)), skyIrradiance, mix(0.60, 0.48, atmo.dayFactor));
    float ambScale = float(AMBIENT_LIGHT);
    atmo.ambientSkyColor = (skyIrradiance * mix(0.42, 0.34, atmo.dayFactor) + nightFloor) * ambScale;
    atmo.ambientGroundColor = atmo.ambientSkyColor * mix(0.56, 0.44, atmo.dayFactor) * mix(1.0, 1.15, clamp01(ambScale - 1.0));

    float warmth = float(LIGHT_WARMTH);
    if (warmth > 0.0) {
        atmo.directLightColor *= mix(vec3(1.0), vec3(1.16, 1.04, 0.84), warmth);
        atmo.horizonColor = mix(atmo.horizonColor, atmo.horizonColor * vec3(1.14, 1.03, 0.92) + vec3(0.08, 0.04, 0.02) * atmo.dayFactor, warmth * 0.65);
        atmo.zenithColor = mix(atmo.zenithColor, atmo.zenithColor * vec3(1.02, 1.06, 1.12), warmth * 0.50);
    } else if (warmth < 0.0) {
        float cold = -warmth;
        vec3 coldTint = mix(vec3(1.0), vec3(0.84, 0.93, 1.08), cold);
        atmo.directLightColor = mix(atmo.directLightColor, vec3(luminance(atmo.directLightColor)), cold * 0.45) * coldTint;
        atmo.horizonColor = mix(atmo.horizonColor, vec3(luminance(atmo.horizonColor)), cold * 0.55) * coldTint;
        atmo.zenithColor = mix(atmo.zenithColor, vec3(luminance(atmo.zenithColor)), cold * 0.55) * coldTint;
        atmo.ambientSkyColor = mix(atmo.ambientSkyColor, vec3(luminance(atmo.ambientSkyColor)), cold * 0.40) * coldTint;
        atmo.ambientGroundColor = mix(atmo.ambientGroundColor, vec3(luminance(atmo.ambientGroundColor)), cold * 0.40) * coldTint;
    }

    return atmo;
}

void packAtmosphereVaryings(
    AtmosphereState atmo,
    out vec4 outZenith,
    out vec4 outHorizon,
    out vec4 outMie,
    out vec4 outDirect,
    out vec4 outAmbSky
) {
    outZenith  = vec4(atmo.zenithColor, atmo.dayFactor);
    outHorizon = vec4(atmo.horizonColor, atmo.sunsetFactor);
    outMie     = vec4(atmo.mieColor, atmo.nightFactor);
    outDirect  = vec4(atmo.directLightColor, atmo.shadowFade);
    outAmbSky  = vec4(atmo.ambientSkyColor, atmo.rainStrength);
}

AtmosphereState unpackAtmosphereVaryings(
    vec4 vZenith,
    vec4 vHorizon,
    vec4 vMie,
    vec4 vDirect,
    vec4 vAmbSky,
    vec3 vAmbGround,
    vec3 vSunDir,
    vec3 vShadowDir
) {
    AtmosphereState atmo;
    atmo.sunDir = vSunDir;
    atmo.moonDir = -vSunDir;
    atmo.shadowLightDir = vShadowDir;
    atmo.dayFactor = vZenith.a;
    atmo.sunsetFactor = vHorizon.a;
    atmo.nightFactor = vMie.a;
    atmo.rainStrength = vAmbSky.a;
    atmo.shadowFade = vDirect.a;
    atmo.zenithColor = vZenith.rgb;
    atmo.horizonColor = vHorizon.rgb;
    atmo.mieColor = vMie.rgb;
    atmo.directLightColor = vDirect.rgb;
    atmo.ambientSkyColor = vAmbSky.rgb;
    atmo.ambientGroundColor = vAmbGround;
    return atmo;
}

float rainCover(float rain) {
    return smoothstep(0.15, 0.85, rain);
}

vec3 stormGradient(vec3 dir, AtmosphereState atmo) {
    return mix(atmo.horizonColor, atmo.zenithColor, 0.42 * max(dir.y, 0.0));
}

// Base analytical Rayleigh + Mie sky without discs/stars/clouds (used for fog & base sky)
vec3 evalSkyGradient(vec3 viewDir, AtmosphereState atmo) {
    float elev = max(viewDir.y, 0.0);
    float horizonT = mix(exp(-elev * 5.2), sq(1.0 - elev), atmo.nightFactor);
    vec3 sky = mix(atmo.zenithColor, atmo.horizonColor, horizonT);

    // Subtle darkening below horizon for seamless reflections/sky dome bottom
    float belowHorizon = clamp01(-viewDir.y * 4.0);
    sky = mix(sky, atmo.horizonColor * 0.38, belowHorizon);

    // Smooth Henyey-Greenstein Mie sun halo (stronger near sunset/horizon)
    float sunDot = dot(viewDir, atmo.sunDir);
    if (sunDot > 0.0 && atmo.sunDir.y > -0.18) {
        float sunAboveHorizon = smoothstep(-0.18, 0.12, atmo.sunDir.y);
        float sunSep = 1.0 - sunDot;
        float mieBroad = (sunDot / sq(1.0 + 3.5 * sunSep)) * (0.16 + 0.55 * atmo.sunsetFactor);
        float mieTight = (sunDot / sq(1.0 + 18.0 * sunSep)) * (0.34 + 0.65 * atmo.sunsetFactor);
        sky += atmo.mieColor * (mieBroad + mieTight) * sunAboveHorizon;
    } else if (sunDot < 0.0 && atmo.nightFactor > 0.0) {
        // Smooth cool moon aura (moonDir == -sunDir)
        float moonCos = -sunDot;
        float moonSep = 1.0 - moonCos;
        float moonAura = (moonCos / sq(1.0 + 11.0 * moonSep)) * 0.068 * atmo.nightFactor * (1.0 - 0.85 * atmo.rainStrength);
        sky += vec3(0.35, 0.52, 0.85) * moonAura;
    }

    float nightCover = rainCover(atmo.rainStrength) * atmo.nightFactor;
    if (nightCover > 0.0) {
        sky = mix(sky, stormGradient(viewDir, atmo), nightCover);
    }

    return sky;
}

vec3 evalProceduralStars(vec3 viewDir, AtmosphereState atmo, float timeSec) {
    float starVisibility = atmo.nightFactor * (1.0 - atmo.rainStrength) * smoothstep(0.02, 0.25, viewDir.y);
    if (starVisibility <= 0.001) {
        return vec3(0.0);
    }

    // Spherical cell hash rotated with the celestial sphere (0 texture reads)
    const float tiltRad = radians(sunPathRotation);
    vec3 celestialPole = vec3(0.0, -sin(tiltRad), cos(tiltRad));
    vec3 starX = atmo.sunDir;
    vec3 starY = safeNormalize(cross(celestialPole, starX), vec3(0.0, 1.0, 0.0));
    vec3 starZ = cross(starX, starY);
    vec3 starDir = vec3(dot(viewDir, starX), dot(viewDir, starY), dot(viewDir, starZ));
    vec3 p = starDir * 220.0;
    ivec3 cell = ivec3(floor(p));
    vec3 f = fract(p) - 0.5;
    float h = hash31(cell);
    if (h < 0.986) {
        return vec3(0.0);
    }

    float dist = length(f);
    float shape = 1.0 - smoothstep(0.06, 0.42, dist);
    float twinkle = 0.72 + 0.28 * sin(timeSec * (1.8 + fract(h * 73.1) * 3.0) + h * 100.0);
    float temp = fract(h * 41.7);
    vec3 starTint = mix(vec3(1.0, 0.82, 0.68), vec3(0.75, 0.88, 1.0), temp);
    return starTint * (shape * twinkle * starVisibility * 1.45);
}

vec3 evalProceduralMeteors(vec3 viewDir, AtmosphereState atmo, float timeSec) {
    float visibility = atmo.nightFactor * (1.0 - atmo.rainStrength) * smoothstep(0.05, 0.22, viewDir.y);
    if (visibility <= 0.001) {
        return vec3(0.0);
    }

    // One meteor per 90s slot with [15s, 45s] offset -> 60-120s gap between consecutive meteors.
    const float SLOT_LEN = 90.0;
    float slot = floor(timeSec / SLOT_LEN);
    int slotId = int(slot);
    float offset = 15.0 + 30.0 * hash31(ivec3(slotId, 1, 17));
    float duration = 0.75 + 0.55 * hash31(ivec3(slotId, 2, 17));
    float localT = timeSec - (slot * SLOT_LEN + offset);
    if (localT < 0.0 || localT > duration) {
        return vec3(0.0);
    }

    float progress = localT / duration;
    float az = hash31(ivec3(slotId, 3, 17)) * 6.2831853;
    float elev = 0.30 + 0.52 * hash31(ivec3(slotId, 4, 17));
    vec3 startDir = vec3(cos(az) * cos(elev), sin(elev), sin(az) * cos(elev));
    vec3 east = vec3(-sin(az), 0.0, cos(az));
    vec3 upTan = safeNormalize(cross(startDir, east), vec3(0.0, 1.0, 0.0));
    float dirSign = (hash31(ivec3(slotId, 5, 17)) > 0.5) ? 1.0 : -1.0;
    float slope = 0.45 + 0.65 * hash31(ivec3(slotId, 6, 17));
    vec3 travelDir = safeNormalize(east * dirSign - upTan * slope, -upTan);

    float arcLen = 0.18 + 0.16 * hash31(ivec3(slotId, 7, 17));
    float trailLen = 0.07 + 0.05 * hash31(ivec3(slotId, 8, 17));
    float headAngle = progress * arcLen;
    float tailAngle = max(0.0, headAngle - trailLen);

    vec3 headDir = safeNormalize(startDir + travelDir * headAngle, startDir);
    vec3 tailDir = safeNormalize(startDir + travelDir * tailAngle, startDir);
    vec3 seg = headDir - tailDir;
    float segLenSq = dot(seg, seg);
    if (segLenSq <= 1e-6) {
        return vec3(0.0);
    }

    float u = clamp01(dot(viewDir - tailDir, seg) / segLenSq);
    vec3 closest = tailDir + seg * u;
    float d = length(viewDir - closest);

    float core = exp(-d * 1150.0);
    float glow = exp(-d * 240.0) * 0.25;
    float headBoost = smoothstep(0.82, 1.0, u);
    float taper = u * u * (0.45 + 0.95 * headBoost);
    float env = smoothstep(0.0, 0.12, progress) * (1.0 - smoothstep(0.65, 1.0, progress));

    vec3 tint = mix(vec3(0.68, 0.84, 1.0), vec3(1.0, 0.96, 0.90), headBoost);
    return tint * ((core + glow) * taper * env * visibility * 3.8);
}

vec2 cloudWind(float timeSec) {
    return vec2(0.0083, 0.0025) * timeSec;
}

#ifdef CLOUDS_ENABLED
const float CLOUD_BASE = 176.0;
const float CLOUD_TOP = 244.0;
const float CLOUD_UPPER_FADE_START = CLOUD_BASE - 16.0;
const float CLOUD_FAR = 1560.0;

float cloudViewFromAbove(float cameraY) {
    return smoothstep(CLOUD_UPPER_FADE_START, CLOUD_TOP, cameraY);
}

bool intersectCloudLayer(vec3 viewDir, float cameraY, out vec2 interval) {
    if (abs(viewDir.y) < 1e-5) {
        interval = vec2(0.0, CLOUD_FAR);
        return cameraY > CLOUD_BASE && cameraY < CLOUD_TOP;
    }
    vec2 planes = (vec2(CLOUD_BASE, CLOUD_TOP) - cameraY) / viewDir.y;
    interval = vec2(max(0.0, min(planes.x, planes.y)), min(CLOUD_FAR, max(planes.x, planes.y)));
    return interval.y > interval.x;
}

// Returns density and direct lighting. Empty probes skip the noise slopes.
vec2 sampleCloudVolume(vec3 worldPos, vec2 wind, float cutoff, vec2 lightDir, float detail, float footprint) {
    float h = clamp01((worldPos.y - CLOUD_BASE) / (CLOUD_TOP - CLOUD_BASE));
    vec2 p = worldPos.xz * (1.0 / 105.0) + wind;
    vec2 massFraction;
    vec3 massCoefficients;
    float mass = sampleValueNoise2D(p + vec2(-0.15, 0.27) * h, massFraction, massCoefficients);
    cutoff += 0.16 * h * h;

    // Widen the density ramp as fine structure falls below the sampling footprint.
    float filterWidth = 0.085 * (1.0 - detail) + 0.11 * smoothstep(48.0, 190.0, footprint);
    float billowStrength = 0.32 * detail;
    if (mass + 0.5 * billowStrength + filterWidth <= cutoff) {
        return vec2(0.0);
    }

    // Dense billows extend farther above and below their softer edges.
    float relief = mass - 0.5;
    float base = max(0.0, 0.025 - 0.07 * relief);
    float top = min(1.0, 0.97 + 0.10 * relief);
    float envelope = smoothstep(base, 0.15, h) * (1.0 - smoothstep(0.59 + 0.12 * relief, top, h));

    if (envelope <= 0.002) return vec2(0.0);
    const mat2 rotation = mat2(0.80, -0.60, 0.60, 0.80);
    vec2 billowFraction;
    vec3 billowCoefficients;
    float contour = mass;
    if (detail > 0.0) {
        vec2 rp = rotation * p;
        float billow = sampleValueNoise2D(rp * 2.85 + vec2(5.3, 17.1)
                                         + vec2(0.90, -0.67) * h, billowFraction, billowCoefficients);
        contour += (billow - 0.5) * billowStrength;
        float wispAmp = 0.14 * detail * detail;
        if (detail > 0.05 && contour + 0.5 * wispAmp + filterWidth > cutoff) {
            float wisp = valueNoise2D(rp * 6.4 + vec2(29.7, 13.4) + vec2(-1.4, 1.1) * h);
            contour += (wisp - 0.5) * wispAmp;
        }
    }
    float density = smoothstep(-filterWidth, 0.19 + filterWidth, contour - cutoff) * envelope;
    if (density <= 0.002) {
        return vec2(0.0);
    }

    float towardLight = -valueNoise2DSlope(massFraction, massCoefficients, lightDir);
    if (detail > 0.0) {
        towardLight -= valueNoise2DSlope(billowFraction, billowCoefficients, rotation * lightDir)
                     * (2.85 * billowStrength);
    }
    towardLight *= smoothstep(0.0, 0.22, density);
    float light = clamp(0.22 + 0.68 * h + 0.44 * towardLight - 0.30 * density, 0.06, 0.96);
    float powder = mix(0.82, 1.08, 1.0 - exp(-density * 4.5));
    return vec2(density, clamp(light * powder, 0.06, 0.98));
}

vec3 cloudRadiance(float light, float forwardScatter, float opacity, AtmosphereState atmo) {
    float neutralLift = mix(0.12, 0.34, atmo.dayFactor);
    vec3 ambient = atmo.ambientSkyColor * mix(0.82, 0.94, atmo.dayFactor)
                 + vec3(luminance(atmo.ambientSkyColor) * neutralLift);
    float coreAO = mix(1.0, mix(0.56, 0.78, atmo.dayFactor), opacity);
    return ambient * coreAO + atmo.directLightColor * (light * 0.90 + forwardScatter * (0.35 + 0.65 * light));
}

vec3 cloudRadiance(float light, float forwardScatter, AtmosphereState atmo) {
    return cloudRadiance(light, forwardScatter, 0.5, atmo);
}
#else
const float SIMPLE_CLOUD_FAR = 1280.0;

// Fast single-layer fallback clouds with 3-octave detail, analytical sun slope, and Mie scatter.
vec3 blendSimpleClouds(vec3 background, vec3 viewDir, vec3 origin, float maxDistance,
                       AtmosphereState atmo, float timeSec, float visibility) {
    const float SIMPLE_CLOUD_HEIGHT = 210.0;
    float height = SIMPLE_CLOUD_HEIGHT - origin.y;
    if (height * viewDir.y <= 0.0 || abs(viewDir.y) < 1e-4) return background;
    float distanceAlongRay = height / viewDir.y;
    if (distanceAlongRay >= min(maxDistance, SIMPLE_CLOUD_FAR)) return background;

    vec2 p = (origin.xz + viewDir.xz * distanceAlongRay) * (1.0 / 105.0) + cloudWind(timeSec);
    const mat2 rotation = mat2(0.80, -0.60, 0.60, 0.80);
    vec2 rp = rotation * p * vec2(0.85, 1.15);

    vec2 frac;
    vec3 coeff;
    float base = sampleValueNoise2D(rp, frac, coeff);
    float detail = 1.0 - smoothstep(260.0, 720.0, distanceAlongRay);
    float cutoff = mix(0.52, 0.34, atmo.rainStrength);
    if (base + 0.20 * detail <= cutoff) return background;
    float billow = 0.0;
    float wisp = 0.0;
    if (detail > 0.0) {
        billow = valueNoise2D(rp * 2.75 + vec2(5.3, 17.1));
        wisp = valueNoise2D(rp * 6.2 + vec2(29.7, 13.4));
    }
    float density = base + detail * ((billow - 0.5) * 0.28 + (wisp - 0.5) * 0.12);
    float opacity = smoothstep(cutoff, cutoff + 0.24, density);
    if (opacity <= 1e-4) return background;

    vec2 sunProj = rotation * (atmo.shadowLightDir.xz * vec2(0.85, 1.15));
    float sunSlope = -valueNoise2DSlope(frac, coeff, sunProj);
    float ridgeLit = clamp01(0.55 + sunSlope * 0.9 + (billow - 0.5) * 0.35 * detail);

    float coreAO = mix(1.0, mix(0.58, 0.80, atmo.dayFactor), opacity);
    float side = viewDir.y < 0.0 ? 1.0 : 0.68;

    float cosTheta = max(dot(viewDir, atmo.shadowLightDir), 0.0);
    float c2 = cosTheta * cosTheta;
    float c4 = c2 * c2;
    float c16 = c4 * c4 * c4 * c4;
    float mie = (c4 * 0.22 + c16 * 1.05) * (1.0 - 0.55 * atmo.rainStrength);

    float direct = (0.36 + 0.52 * ridgeLit) * side * coreAO + mie * (1.0 - 0.45 * opacity);
    vec3 skyFill = (atmo.ambientSkyColor + vec3(0.32 * luminance(atmo.ambientSkyColor)))
                 * mix(0.82, 1.08, ridgeLit * 0.5 + 0.5);
    vec3 cloudColor = skyFill + atmo.directLightColor * direct;

    float distFade = 1.0 - smoothstep(600.0, SIMPLE_CLOUD_FAR, distanceAlongRay);
    cloudColor = mix(atmo.horizonColor, cloudColor, distFade);
    float alpha = opacity * distFade * smoothstep(1.0, 7.0, abs(height)) * visibility;
    return mix(background, cloudColor, alpha);
}
#endif

vec4 evalProceduralClouds(vec3 viewDir, vec3 cameraPos, AtmosphereState atmo,
                          float timeSec, float pixelAngle, float jitter, vec2 interval, int steps) {
#ifndef CLOUDS_ENABLED
    return vec4(0.0);
#else
    const float DETAIL_FADE_START = 140.0;
    const float DISTANT_START = 400.0;
    float invSteps = 1.0 / float(steps);
    float pathLen = interval.y - interval.x;
    float inLayerHeight = smoothstep(CLOUD_BASE - 48.0, CLOUD_BASE - 4.0, cameraPos.y)
                        * (1.0 - smoothstep(CLOUD_TOP + 4.0, CLOUD_TOP + 48.0, cameraPos.y));
    float geomBlend = inLayerHeight * smoothstep(140.0, 320.0, pathLen);
    float cutoff = mix(0.55, 0.35, atmo.rainStrength);
    float extinction = mix(0.060, 0.095, atmo.rainStrength);
    float overhead = cloudViewFromAbove(cameraPos.y) * smoothstep(0.02, -0.18, viewDir.y);
    float elevation = abs(viewDir.y);
    float pixelSlope = pixelAngle / max(elevation, 0.10);
    float grazing = 1.0 - smoothstep(0.0, 0.22, elevation);
    vec2 wind = cloudWind(timeSec);
    float directLight = 0.0;
    float transmittance = 1.0;
    float geomOffset = 0.0;
    float stride = 12.0;
    float segmentStart = interval.x;
    for (int i = 0; i < steps && segmentStart < interval.y; ++i) {
        geomOffset += stride;
        stride *= 1.23;
        float endUniform = interval.x + pathLen * (float(i + 1) * invSteps);
        float endGeom = (i == steps - 1) ? interval.y : min(interval.x + geomOffset, interval.y);
        float segmentEnd = mix(endUniform, endGeom, geomBlend);
        float segmentLength = segmentEnd - segmentStart;
        if (segmentLength <= 1e-4) {
            break;
        }
        float jitterUniform = segmentLength * (1.0 - 0.35 * smoothstep(70.0, 180.0, segmentLength));
        float jitterGeom = min(segmentLength * 0.55, 36.0);
        float jitterSpan = mix(jitterUniform, jitterGeom, geomBlend);
        float distanceAlongRay = segmentStart + 0.5 * segmentLength + jitter * jitterSpan;
        segmentStart = segmentEnd;

        // Fade unresolved far structure into the atmospheric horizon.
        float grazingFade = 1.0 - grazing * smoothstep(420.0, 820.0, distanceAlongRay);
        float coverage = 1.0 - smoothstep(70.0, 200.0, segmentLength);
        if (coverage * grazingFade <= 0.001) {
            continue;
        }

        float footprint = max(segmentLength, distanceAlongRay * pixelSlope);
        float detail = (1.0 - smoothstep(14.0, 46.0, footprint))
                     * (1.0 - smoothstep(DETAIL_FADE_START, DISTANT_START, distanceAlongRay));

        vec3 samplePos = cameraPos + viewDir * distanceAlongRay;

        vec2 sampleData = sampleCloudVolume(
            samplePos, wind, cutoff,
            atmo.shadowLightDir.xz, detail, footprint
        );
        if (sampleData.x <= 0.002) {
            continue;
        }
        float distanceFade = 1.0 - smoothstep(550.0, CLOUD_FAR, distanceAlongRay);
        // Dense cores obscure the ground when looking down through the layer.
        float density = sampleData.x * (1.0 + 1.4 * overhead * smoothstep(0.30, 0.78, sampleData.x));
        float opacity = 1.0 - exp(-density * distanceFade * grazingFade * extinction * segmentLength * coverage);
        directLight += transmittance * opacity * sampleData.y;
        transmittance *= 1.0 - opacity;
        if (transmittance < 0.015) {
            break;
        }
    }

    float opacity = 1.0 - transmittance;
    if (opacity <= 0.001) {
        return vec4(0.0);
    }
    float visibility = 1.0 - smoothstep(720.0, CLOUD_FAR, interval.x);
    float c1 = clamp01(dot(viewDir, atmo.shadowLightDir));
    float c2 = c1 * c1;
    float c4 = c2 * c2;
    float c16 = c4 * c4 * c4 * c4;
    float forwardScatter = (c4 * 0.24 + c16 * 1.15) * mix(0.28, 1.35, 1.0 - opacity) * (1.0 - 0.70 * atmo.rainStrength);
    vec3 radiance = cloudRadiance(directLight / opacity, forwardScatter, opacity, atmo);
    vec3 color = mix(atmo.horizonColor, radiance, visibility);
    return vec4(color, opacity * visibility * mix(0.93, 1.0, max(overhead, atmo.rainStrength)));
#endif
}

vec4 evalProceduralClouds(vec3 viewDir, vec3 cameraPos, AtmosphereState atmo,
                          float timeSec, float pixelAngle, float jitter, vec2 interval) {
    return evalProceduralClouds(viewDir, cameraPos, atmo, timeSec, pixelAngle, jitter, interval, 16);
}

// Reduce HDR grain in the bright solar aureole, retaining dither in dim gradients.
float skyDitherWeight(vec3 viewDir, AtmosphereState atmo) {
    float halo = smoothstep(0.75, 0.98, dot(viewDir, atmo.sunDir));
    return 1.0 - 0.6 * halo * smoothstep(-0.04, 0.10, atmo.sunDir.y);
}

struct CelestialProjection {
    vec3 forward;
    float focalY;
    float edge;
};

// Angular radii on the image plane (matching the 70 deg FOV apparent size),
// scaled by projection.focalY so zooming (spyglass / FOV) magnifies the discs.
const float SUN_ANGULAR_RADIUS = 0.01141;
const float MOON_ANGULAR_RADIUS = 0.01120;

float lunarMare(vec2 pos, vec2 center, vec2 radius) {
    vec2 delta = (pos - center) / radius;
    return 1.0 - smoothstep(0.46, 1.30, dot(delta, delta));
}

float lunarAlbedo(vec2 pos) {
    float relief = valueNoise2D(pos * 6.0 + vec2(3.1, 5.7));
    vec2 surface = pos + vec2(0.14, -0.10) * (relief - 0.5);

    // Stylized near-side lunar maria and the bright southern highlands.
    float maria = lunarMare(surface, vec2(-0.47, 0.04), vec2(0.27, 0.39));
    maria = max(maria, lunarMare(surface, vec2(-0.30, 0.35), vec2(0.29, 0.26)));
    maria = max(maria, lunarMare(surface, vec2(0.18, 0.29), vec2(0.25, 0.21)));
    maria = max(maria, lunarMare(surface, vec2(0.35, 0.04), vec2(0.28, 0.20)));
    maria = max(maria, lunarMare(surface, vec2(0.61, 0.22), vec2(0.14, 0.15)));
    maria = max(maria, lunarMare(surface, vec2(-0.18, -0.32), vec2(0.23, 0.17)));
    float craterRays = lunarMare(pos, vec2(-0.12, -0.58), vec2(0.16, 0.12));
    float albedo = 0.70 - 0.36 * maria + 0.12 * relief + 0.14 * craterRays;
    float limb = 0.81 + 0.19 * sqrt(clamp01(1.0 - dot(pos, pos)));
    return albedo * limb;
}

vec3 evalCelestialDiscs(vec3 viewDir, AtmosphereState atmo, CelestialProjection projection,
                        float sunIntensity, float moonIntensity) {
    float sunDepth = dot(atmo.sunDir, projection.forward);
    bool sunInFront = sunDepth > 0.0;
    vec3 axis = sunInFront ? atmo.sunDir : atmo.moonDir;
    float axisDepth = abs(sunDepth);
    float rayDepth = dot(viewDir, projection.forward);
    if (min(rayDepth, axisDepth) <= 1e-4) return vec3(0.0);

    // Both rays intersect the same plane. Measure their separation in units
    // of half the viewport height so even off-center discs keep their size.
    vec3 offset = (viewDir / rayDepth - axis / axisDepth) * projection.focalY;
    float radius = (sunInFront ? SUN_ANGULAR_RADIUS : MOON_ANGULAR_RADIUS) * projection.focalY;
    float edge = min(projection.edge, 0.5 * radius);
    float disc = 1.0 - smoothstep(sq(radius - edge), sq(radius + edge), dot(offset, offset));
    if (disc <= 0.0) return vec3(0.0);

    if (sunInFront) {
        float visibility = smoothstep(-0.06, 0.04, axis.y) * (1.0 - 0.88 * atmo.rainStrength);
        vec3 color = mix(vec3(1.0, 0.45, 0.15), vec3(1.0, 0.96, 0.88), smoothstep(0.0, 0.25, axis.y));
        return color * (disc * visibility * sunIntensity);
    }

    float visibility = smoothstep(-0.04, 0.08, axis.y) * (1.0 - 0.85 * atmo.rainStrength);
    vec3 vertical = vec3(0.0, 1.0, 0.0);
    vec3 up = safeNormalize(vertical * axisDepth - axis * projection.forward.y, vec3(0.0, 1.0, 0.0));
    vec3 right = cross(projection.forward, up);
    vec2 pos = vec2(dot(offset, right), dot(offset, up)) / radius;
    return vec3(0.82, 0.88, 1.0) * (lunarAlbedo(pos) * disc * visibility * moonIntensity);
}

vec3 rainyNightSky(vec3 sky, vec3 dir, AtmosphereState atmo, float timeSec, float cover) {
    float nightCover = cover * atmo.nightFactor;
    if (nightCover > 0.0 && dir.y > 0.0) {
        vec2 p = dir.xz * (2.6 / (dir.y + 0.32)) + cloudWind(timeSec);
        float mass = valueNoise2D(p);
        float billow = valueNoise2D(p * 2.85 + vec2(5.3, 17.1));
        float shade = smoothstep(0.18, 0.86, mass * 0.72 + billow * 0.28);
        sky *= 1.0 + nightCover * smoothstep(0.0, 0.22, dir.y) * (0.10 - 0.46 * shade);
    }
    return sky;
}

// Overworld sky behind the cloud layer.
vec3 evalOverworldSky(vec3 viewDir, AtmosphereState atmo, float timeSec, CelestialProjection projection) {
    vec3 sky = evalSkyGradient(viewDir, atmo);

    // Procedural twinkling stars and rare meteors
    sky += evalProceduralStars(viewDir, atmo, timeSec);
    sky += evalProceduralMeteors(viewDir, atmo, timeSec);

    sky += evalCelestialDiscs(viewDir, atmo, projection, 14.0, 1.65);

    return rainyNightSky(sky, viewDir, atmo, timeSec, rainCover(atmo.rainStrength));
}

// Lightweight sky/sun/moon/cloud evaluation for rippled water reflections
vec3 evalWaterReflectionSky(
    vec3 viewDir,
    vec3 cameraPos,
    AtmosphereState atmo,
    float timeSec,
    CelestialProjection projection
) {
    vec3 sky = evalSkyGradient(viewDir, atmo);

    sky += evalCelestialDiscs(viewDir, atmo, projection, 12.0, 1.4);

#ifdef CLOUDS_ENABLED
    vec2 interval;
    if (intersectCloudLayer(viewDir, cameraPos.y, interval)) {
        float distanceAlongRay = mix(interval.x, interval.y, 0.42);
        vec2 sampleData = sampleCloudVolume(
            cameraPos + viewDir * distanceAlongRay, cloudWind(timeSec),
            mix(0.55, 0.35, atmo.rainStrength), atmo.shadowLightDir.xz, 1.0, 0.0
        );
        if (sampleData.x > 0.002) {
            float visibility = 1.0 - smoothstep(720.0, CLOUD_FAR, interval.x);
            float opticalDepth = sampleData.x * min(interval.y - interval.x, 130.0) * 0.037;
            float opacity = (1.0 - exp(-opticalDepth)) * visibility;
            vec3 cloudColor = mix(atmo.horizonColor, cloudRadiance(sampleData.y, 0.0, atmo), visibility);
            sky = mix(sky, cloudColor, opacity);
        }
    }
#else
    sky = blendSimpleClouds(sky, viewDir, cameraPos, SIMPLE_CLOUD_FAR, atmo, timeSec, 1.0);
#endif

    return sky;
}

// Local exposure controls scattering around surfaces. The camera's exposure
// is used separately for the distant transition into open sky.
vec2 overworldAirFogExposure(float surfaceSkyLight, int cameraSkyBrightness) {
    float localExposure = diffuseSkylightVisibility(surfaceSkyLight);
    float openAir = smoothstep(0.45, 0.90, float(cameraSkyBrightness) / 240.0);
    return vec2(localExposure, openAir);
}

vec3 applyOverworldFog(
    vec3 color,
    vec3 viewDir,
    vec3 feetPos,
    float viewDist,
    float farPlane,
    AtmosphereState atmo,
    float cameraY,
    vec2 airFogExposure
) {
    float density = FOG_DENSITY;
    if (density <= 0.001 || max(airFogExposure.x, airFogExposure.y) <= 0.0) {
        return color;
    }

    float distRatio = viewDist / max(farPlane, 32.0);
    if (airFogExposure.x == 0.0 && distRatio <= 0.74) return color;
    float fogStart = mix(28.0, 10.0, atmo.rainStrength);
    float fogDist = max(viewDist - fogStart, 0.0);
    float distCoeff = (0.0010 + 0.0009 * atmo.nightFactor + 0.0007 * atmo.sunsetFactor + 0.0036 * atmo.rainStrength) * density;
    float distFog = 1.0 - exp(-fogDist * distCoeff);

    float worldY = feetPos.y + cameraY;
    float heightFactor = exp(-max(worldY - 62.0, 0.0) * 0.072);
    float mistStrength = (0.50 + 0.28 * atmo.nightFactor + 0.24 * atmo.sunsetFactor + 0.45 * atmo.rainStrength) * airFogExposure.y;
    float mistDist = max(viewDist - mix(34.0, 12.0, atmo.rainStrength), 0.0);
    float heightFog = (1.0 - exp(-mistDist * 0.0078 * heightFactor * mistStrength * density))
                    * (0.58 + 0.16 * atmo.nightFactor);
    float fogAmount = (1.0 - (1.0 - distFog) * (1.0 - heightFog))
                    * smoothstep(fogStart, fogStart + 24.0, viewDist);

    float caveMask = smoothstep(0.0, 0.12, airFogExposure.x);
    float airScatter = max(
        airFogExposure.x,
        mix(smoothstep(36.0, 110.0, viewDist) * 0.45,
            smoothstep(10.0, 44.0, viewDist) * 0.90,
            caveMask) * airFogExposure.y
    );
    fogAmount *= airScatter * mix(0.35, 1.0, airFogExposure.y);

    vec3 nearFogColor = mix(atmo.ambientSkyColor, atmo.horizonColor, 0.62);
    float horizonBlend = smoothstep(0.15, 0.72, distRatio) * airFogExposure.y;
    if (horizonBlend == 0.0) {
        return mix(color, nearFogColor, clamp01(fogAmount));
    }
    vec3 skyColor = evalSkyGradient(viewDir, atmo);
    vec3 fogColor = mix(nearFogColor, skyColor, horizonBlend);
    color = mix(color, fogColor, clamp01(fogAmount));

    float borderFade = smoothstep(0.74, 0.99, distRatio) * airFogExposure.y;
    return mix(color, skyColor, borderFade);
}

// Base underwater tint, also used to tint the water surface from outside.
vec3 evalUnderwaterFogColor(vec3 viewDir, AtmosphereState atmo) {
    vec3 lightRef = atmo.ambientSkyColor * 0.62 + atmo.directLightColor * 0.095;
    vec3 baseUw = lightRef * vec3(0.24, 0.62, 0.82) + vec3(0.004, 0.012, 0.020);
    float vertShade = 1.0 + 0.32 * max(viewDir.y, 0.0) - 0.36 * max(-viewDir.y, 0.0);
    return baseUw * vertShade;
}

// Shared chromaticity for surface transmission and rain. Brightness comes
// from local light, including the block-light grid and held lights.
vec3 waterMediumTint(AtmosphereState atmo) {
    vec3 medium = evalUnderwaterFogColor(vec3(0.0), atmo);
    return medium / max(luminance(medium), 1e-4);
}

vec3 rainWaterTint(AtmosphereState atmo) {
    return mix(vec3(1.0), waterMediumTint(atmo), 0.42);
}

float underwaterDepthVisibility(float skyLight, float worldY) {
    float s = clamp01(skyLight);
    float caveCap = clamp01(s * 15.0);
    if (worldY > 62.0) {
        return pow(mix(0.50, 1.0, s), 2.2) * caveCap;
    }
    float deepOcean = clamp01((worldY - 32.0) / 30.0);
    float openMask = mix(1.0, caveCap, smoothstep(51.0, 55.0, worldY));
    return pow(deepOcean, 2.2) * openMask;
}

float underwaterSkyVisibility(int skyBrightness, float worldY) {
    return underwaterDepthVisibility(float(skyBrightness) / 240.0, worldY);
}

vec3 evalLitUnderwaterFogColor(vec3 viewDir, AtmosphereState atmo, ivec2 eyeLight, float nightVision, float cameraY) {
    float skyVisibility = max(underwaterSkyVisibility(eyeLight.y, cameraY), nightVision);
    float blockLight = float(eyeLight.x) / 240.0;
    vec3 blockScatter = vec3(0.055, 0.045, 0.032) * (blockLight * blockLight);
    return evalUnderwaterFogColor(viewDir, atmo) * skyVisibility + blockScatter;
}

// Unified medium / blindness fog shared across deferred, water, and forward passes
vec3 applyOverworldMediumAndFog(
    vec3 color,
    vec3 viewDir,
    vec3 feetPos,
    float viewDist,
    float farPlane,
    AtmosphereState atmo,
    float cameraY,
    vec2 airFogExposure,
    int eyeInWater,
    ivec2 eyeLight,
    float nightVision,
    float blindness,
    float darknessFactor
) {
    if (eyeInWater == 1) {
        float waterFog = 1.0 - exp(-viewDist * 0.042);
        float borderFade = smoothstep(0.70, 0.96, viewDist / max(farPlane, 32.0));
        waterFog = clamp01(max(waterFog, borderFade));
        vec3 uwFogColor = evalLitUnderwaterFogColor(viewDir, atmo, eyeLight, nightVision, cameraY);
        color = mix(color, uwFogColor, waterFog);
    } else if (eyeInWater == 2) {
        color = mix(color, vec3(1.10, 0.28, 0.04), clamp01(1.0 - exp(-viewDist * 0.45)));
    } else if (eyeInWater == 3) {
        color = mix(color, vec3(0.65, 0.78, 0.90), clamp01(1.0 - exp(-viewDist * 0.35)));
    } else {
        color = applyOverworldFog(color, viewDir, feetPos, viewDist, farPlane, atmo, cameraY, airFogExposure);
    }

    float blind = clamp01(max(blindness, darknessFactor));
    if (blind == 0.0) return color;
    return color * mix(1.0, exp(-viewDist * 0.18), blind);
}

float netherFogAmount(float viewDist, float renderDistance) {
    // Minecraft Java 1.21.1 thick fog uses spherical distance and caps visibility at 96 blocks.
    float fogStart = renderDistance * 0.05;
    float fogEnd = min(renderDistance * 0.5, 96.0);
    return smoothstep(fogStart, fogEnd, viewDist);
}

float endFogAmount(float viewDist) {
    return clamp01(1.0 - exp(-viewDist * 0.008 * FOG_DENSITY));
}

vec3 evalEndFogColor(vec3 viewDir) {
    float elevation = smoothstep(0.0, 0.85, abs(viewDir.y));
    return mix(vec3(0.055, 0.022, 0.095), vec3(0.012, 0.006, 0.028), elevation);
}

// Stars and nebula are visible only where no geometry occludes the sky.
vec3 evalEndSky(vec3 viewDir, float timeSec) {
    vec3 base = evalEndFogColor(viewDir);
    float neb = cloudFbm(viewDir.xz / (abs(viewDir.y) + 0.45) * 1.4 + vec2(timeSec * 0.003, 0.0));
    base += vec3(0.11, 0.04, 0.20) * smoothstep(0.45, 0.85, neb) * 0.65;

    vec3 cell = floor(viewDir * 200.0);
    float h = hash31(ivec3(cell));
    if (h > 0.990) {
        base += vec3(0.65, 0.45, 1.0) * ((h - 0.990) * 120.0);
    }
    return base;
}

#endif // LIB_ATMOSPHERE_GLSL
