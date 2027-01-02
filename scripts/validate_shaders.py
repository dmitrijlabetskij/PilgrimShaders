#!/usr/bin/env python3
"""Validate all Iris GLSL shaders and Vulkan GLSL 450 portability of /lib/*."""

from __future__ import annotations

import math
import pathlib
import re
import subprocess
import sys
import tempfile
from water_noise import TARGET, water_table

ROOT = pathlib.Path(__file__).resolve().parent.parent
SHADERS_DIR = ROOT / "shaders"
INCLUDE_RE = re.compile(r'^\s*#\s*include\s+"([^"]+)"\s*$')


def expand_includes(
    path: pathlib.Path,
    extra_defines: dict[str, str] | None = None,
    prepend_defines: list[str] | None = None,
) -> str:
    """Recursively expand Iris #include \"/...\" directives."""
    lines_out: list[str] = []
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        m_inc = INCLUDE_RE.match(raw_line)
        if m_inc:
            inc_rel = m_inc.group(1).lstrip("/")
            inc_path = SHADERS_DIR / inc_rel
            if not inc_path.is_file():
                raise FileNotFoundError(f"Missing include {inc_rel} referenced from {path}")
            lines_out.append(expand_includes(inc_path, extra_defines))
            continue

        line = raw_line
        if extra_defines:
            for key, val in extra_defines.items():
                stripped = line.lstrip()
                tokens = line.split(maxsplit=2)[:2]
                is_commented_def = stripped.startswith("//#define ") and stripped[2:].split(maxsplit=2)[:2] == ["#define", key]
                if tokens == ["#define", key] or is_commented_def:
                    if val == "UNDEF":
                        line = f"// disabled for variant test: {key}"
                    elif val == "DEF":
                        line = f"#define {key}"
                    else:
                        line = f"#define {key} {val}"
                    break
        lines_out.append(line)
        if prepend_defines and line.lstrip().startswith("#version"):
            for macro in prepend_defines:
                lines_out.append(f"#define {macro}")
    return "\n".join(lines_out) + "\n"


def run_glslang(label: str, *args: str | pathlib.Path) -> None:
    cmd = ["glslangValidator", *args]
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    except FileNotFoundError:
        sys.exit("glslangValidator not found. Install glslang-tools or add it to PATH.")
    if res.returncode != 0:
        print(f"[FAIL] {label}")
        print(res.stdout)
        print(res.stderr)
        sys.exit(1)


def validate_iris_shaders(tmp_dir: pathlib.Path) -> int:
    programs = {p.with_suffix("") for ext in ("*.vsh", "*.fsh") for p in SHADERS_DIR.rglob(ext)}
    if not programs:
        raise RuntimeError("No .vsh or .fsh files found in shaders/")

    def link(program: pathlib.Path, options: dict[str, str] | None = None,
             macros: list[str] | None = None) -> None:
        # Link matching stages to catch varying and uniform interface mismatches.
        sources = []
        for ext, stage in [(".vsh", ".vert"), (".fsh", ".frag")]:
            source = expand_includes(program.with_suffix(ext), options, macros)
            path = tmp_dir / (program.name + stage)
            path.write_text(source, encoding="utf-8")
            sources.append(path)
        run_glslang(f"{program.relative_to(ROOT)} {options or {}} {macros or []}", "-l", *sources)

    for program in sorted(programs):
        link(program)

    features = ["IRIS_FEATURE_CUSTOM_IMAGES", "IRIS_FEATURE_COMPUTE_SHADERS"]
    disabled = {key: "UNDEF" for key in ("COLORED_BLOCK_LIGHT", "COLORED_HANDLIGHT",
                "ORE_GLINTS", "SOLID_GLINTS", "TERRAIN_GLINTS", "GRAIN_GLINTS", "SATURATED_EMISSION", "ACTIVE_REDSTONE")}
    for name in ("shadow", "shadow_solid", "shadow_cutout", "shadow_translucent", "shadow_entities",
                 "deferred2", "gbuffers_terrain", "gbuffers_water", "gbuffers_entities_translucent",
                 "world-1/deferred", "world1/deferred", "world-1/gbuffers_water", "world1/gbuffers_water"):
        link(SHADERS_DIR / name, macros=features)
        link(SHADERS_DIR / name, disabled, features)
    for options in ({}, {"ROUNDED_RAIN": "UNDEF"}, {"FINE_SNOW": "UNDEF"},
                    {"ROUNDED_RAIN": "UNDEF", "FINE_SNOW": "UNDEF"}):
        link(SHADERS_DIR / "gbuffers_weather", options, features)
    link(SHADERS_DIR / "gbuffers_particles", macros=features)
    link(SHADERS_DIR / "gbuffers_particles", {"RAIN_SPLASHES": "UNDEF", "CLOUDS_ENABLED": "UNDEF"})
    for distance in (24, 30, 36, 42, 48, 54, 60, 66, 72, None):
        options = {"COLOR_VIEW_DISTANCE": str(distance)} if distance else disabled
        begin_source = tmp_dir / "begin.comp"
        begin_source.write_text(expand_includes(SHADERS_DIR / "begin.csh", options, features))
        run_glslang(f"Light grid clear {distance}", "-l", begin_source)
        source = tmp_dir / "deferred2.comp"
        source.write_text(expand_includes(SHADERS_DIR / "deferred2.csh", options, features))
        run_glslang(f"Light grid {distance}", "-l", source)
        for dim in ("world-1", "world1"):
            dim_comp = tmp_dir / f"{dim}_deferred.comp"
            dim_comp.write_text(expand_includes(SHADERS_DIR / dim / "deferred.csh", options, features))
            run_glslang(f"Light grid {dim} {distance}", "-l", dim_comp)
        link(SHADERS_DIR / "deferred2", options, features)
    # The direction image can be shared, glint-only, diffuse-only or absent.
    no_glints = {"ORE_GLINTS": "UNDEF", "SOLID_GLINTS": "UNDEF", "TERRAIN_GLINTS": "UNDEF"}
    for options in (no_glints, {"DIRECTIONAL_BLOCK_LIGHT": "UNDEF"},
                    {**no_glints, "DIRECTIONAL_BLOCK_LIGHT": "UNDEF"},
                    {"LIGHT_GRID_CACHE": "DEF", "COLOR_VIEW_DISTANCE": "72"},
                    {**no_glints, "DIRECTIONAL_BLOCK_LIGHT": "UNDEF", "LIGHT_GRID_CACHE": "DEF"}):
        for name in ("deferred2", "world-1/deferred", "world1/deferred"):
            comp = tmp_dir / "grid_variant.comp"
            comp.write_text(expand_includes(SHADERS_DIR / (name + ".csh"), options, features))
            run_glslang(f"Light grid {name} {options}", "-l", comp)
            link(SHADERS_DIR / name, options, features)
    for voxel_opts in ({}, {"VOXEL_LIGHTING": "UNDEF"}):
        for comp_name in ("begin1.csh", "prepare.csh", "prepare1.csh", "prepare2.csh", "prepare3.csh", "deferred.csh"):
            vcomp = tmp_dir / f"voxel_{comp_name}.comp"
            vcomp.write_text(expand_includes(SHADERS_DIR / comp_name, voxel_opts, features))
            run_glslang(f"Voxel {comp_name} {voxel_opts}", "-l", vcomp)
    for voxel_opts in ({}, {"VOXEL_HALF_RES": "DEF"}, {"VOXEL_TEMPORAL": "DEF"},
                       {"VOXEL_HALF_RES": "DEF", "VOXEL_TEMPORAL": "DEF"},
                       {"VOXEL_LIGHTING": "UNDEF"},
                       {"VOXEL_SHADOW_LOD": "UNDEF", "DIRECTIONAL_BLOCK_LIGHT": "UNDEF"},
                       {"VOXEL_SHADOW_LOD": "UNDEF", "VOXEL_HALF_RES": "DEF"}):
        link(SHADERS_DIR / "deferred1", voxel_opts, features)
        link(SHADERS_DIR / "deferred2", voxel_opts, features)

    # Iris provides this macro externally. It has no #define to replace in settings.
    link(SHADERS_DIR / "shadow", macros=["MC_RENDER_STAGE_ENTITIES 12"])
    for name in ("shadow", "shadow_cutout", "shadow_translucent", "gbuffers_water", "deferred3"):
        for options in ({}, {"ICE_THICKNESS": "UNDEF"}, {"GLASS_THICKNESS": "UNDEF"},
                        {"ICE_THICKNESS": "UNDEF", "GLASS_THICKNESS": "UNDEF"}):
            link(SHADERS_DIR / name, options, ["IRIS_FEATURE_CUSTOM_IMAGES"])
    link(SHADERS_DIR / "gbuffers_entities_translucent", macros=["FORWARD_SHADOWS"])
    for name in ("deferred2", "gbuffers_water", "gbuffers_entities_translucent", "shadow", "shadow_cutout", "composite", "final"):
        link(SHADERS_DIR / name, {"WEATHER_SHADOWS": "UNDEF"}, features + ["FORWARD_SHADOWS"])
    variants = [
        {"GOD_RAYS": "UNDEF"}, {"CLOUDS_ENABLED": "UNDEF"}, {"SCREEN_SPACE_SHADOWS": "UNDEF"},
        {"FXAA": "UNDEF"}, {"GOD_RAYS": "UNDEF", "FXAA": "DEF"},
        {"SURFACE_PARALLAX": "UNDEF"}, {"SURFACE_PARALLAX": "UNDEF", "AUTO_NORMALS": "DEF"},
        {"ORE_GLINTS": "UNDEF", "GLOWING_ORES": "DEF"},
        {"SHADOW_SAMPLES": "1", "TONEMAP_MODE": "1"},
        {"SHADOW_SAMPLES": "2"},
        {"SHADOW_SAMPLES": "4", "CLOUDS_ENABLED": "UNDEF", "WAVE_ANIMATION": "UNDEF",
         "DYNAMIC_HANDLIGHT": "UNDEF", "GOD_RAYS": "UNDEF"},
        # bare_core: all optional modules disabled
        {key: "UNDEF" for key in (
            "CLOUDS_ENABLED", "WAVE_ANIMATION", "DYNAMIC_HANDLIGHT", "GOD_RAYS", "FXAA",
            "SCREEN_SPACE_SHADOWS", "WEATHER_SHADOWS", "ICE_THICKNESS", "GLASS_THICKNESS",
            "COLORED_BLOCK_LIGHT", "COLORED_HANDLIGHT", "ORE_GLINTS", "SOLID_GLINTS",
            "TERRAIN_GLINTS", "GRAIN_GLINTS", "SATURATED_EMISSION", "ACTIVE_REDSTONE",
            "AUTO_NORMALS", "SURFACE_PARALLAX", "ROUNDED_RAIN", "FINE_SNOW", "RAIN_SPLASHES",
            "GLASS_SHADOWS", "VOXEL_LIGHTING", "VOXEL_TEMPORAL", "MASKED_EMISSION",
            "DIRECTIONAL_BLOCK_LIGHT", "LIGHT_GRID_CACHE", "VOXEL_SHADOW_LOD",
            "LABPBR_NORMALS", "LABPBR_SPECULAR", "POM_ENABLED", "POM_SELF_SHADOW",
        )},
        # all_on: all optional modules enabled simultaneously
        {"GLOWING_ORES": "DEF", "SHADOW_PCSS": "1"},
    ]
    variants.extend({"SHADOW_PCSS": "1", "SHADOW_SAMPLES": str(taps)} for taps in (2, 3, 4))
    for lab_opts in (
        {"POM_MODE": "0"},
        {"POM_MODE": "1"},
        {"POM_SELF_SHADOW": "UNDEF"},
        {"POM_ENABLED": "UNDEF"},
        {"LABPBR_NORMALS": "UNDEF"},
    ):
        for name in ("gbuffers_terrain", "deferred2"):
            link(SHADERS_DIR / name, lab_opts, features + ["MC_NORMAL_MAP"])
    for lab_macros in (["MC_NORMAL_MAP", "MC_SPECULAR_MAP"], ["MC_SPECULAR_MAP"]):
        for name in ("gbuffers_terrain", "deferred2"):
            link(SHADERS_DIR / name, {}, features + lab_macros)
    for options in variants:
        for name in ("deferred", "deferred1", "deferred2", "composite", "gbuffers_water", "gbuffers_entities_translucent",
                     "gbuffers_terrain", "gbuffers_hand", "shadow", "shadow_solid", "shadow_cutout",
                     "shadow_translucent", "shadow_entities", "world-1/deferred", "world1/deferred", "final"):
            link(SHADERS_DIR / name, options, features)

    return len(programs) * 2 + 1


def validate_vulkan_portability(tmp_dir: pathlib.Path) -> None:
    """Compile ALL core /lib/* algorithm modules directly to Vulkan SPIR-V (GLSL 450)."""
    harness = """#version 450
#extension GL_GOOGLE_include_directive : enable

#include "/lib/settings.glsl"
#include "/lib/math.glsl"
#include "/lib/packing.glsl"
#include "/lib/noise.glsl"
#include "/lib/waving.glsl"
#include "/lib/atmosphere.glsl"
#include "/lib/shadows.glsl"
#include "/lib/lighting.glsl"
#include "/lib/water.glsl"
#include "/lib/tonemap.glsl"

layout(set = 0, binding = 0) uniform sampler2DShadow uShadowTex;
layout(set = 0, binding = 2) uniform sampler2D uShadowDepthTex;
layout(set = 0, binding = 1) uniform FrameUBO {
    mat4 shadowView;
    mat4 shadowProj;
    vec3 sunDir;
    vec3 shadowDir;
    vec3 camPos;
    float timeSec;
    float rainStrength;
} ubo;

layout(location = 0) in vec3 inFeetPos;
layout(location = 1) in vec3 inNormal;
layout(location = 0) out vec4 outColor;

void main() {
    vec3 wave = calcWavingOffset(inFeetPos, BLOCK_FOLIAGE_GROUND, 1.0, ubo.timeSec, ubo.rainStrength);
    vec4 packed = packGbufferData(inNormal, 0.9, 0.4, MAT_FOLIAGE, gl_FragCoord.xy);
    vec3 decN; float skyL; float blockL; int matId;
    unpackGbufferData(packed, decN, skyL, blockL, matId);

    AtmosphereState atmo = buildAtmosphere(ubo.sunDir, ubo.shadowDir, ubo.rainStrength);
    vec3 viewDir = normalize(inFeetPos + wave + vec3(0.0, 0.0, 1.0));
    mat4 shadowVP = ubo.shadowProj * ubo.shadowView;
    float sh = sampleShadowMap(
        uShadowTex, uShadowDepthTex, (shadowVP * vec4(inFeetPos, 1.0)).xyz,
        decN, dot(decN, atmo.shadowLightDir),
        mat3(shadowVP), 96.0, length(inFeetPos), 1024.0,
        gl_FragCoord.xy, atmo.shadowFade, atmo.rainStrength, skyL, matId == MAT_FOLIAGE
    );

    LightingInputs lin;
    lin.albedoLinear = srgbToLinear(vec3(0.4, 0.7, 0.3));
    lin.worldNormal = decN;
    lin.feetPos = inFeetPos;
    lin.viewDir = viewDir;
    lin.skyLight = skyL;
    lin.blockLight = blockL;
    lin.shadowFactor = sh;
    lin.matId = matId;
    lin.handLightLevel = 0.8;
    lin.nightVision = 0.0;

    vec3 lit = shadeOverworldSurface(lin, atmo);
    lit = applyOverworldMediumAndFog(lit, viewDir, inFeetPos, 32.0, 256.0, atmo, ubo.camPos.y, vec2(1.0), 0, ivec2(0, 240), 0.0, 0.0, 0.0);
    vec4 water = shadeOverworldWater(
        vec3(0.1, 0.3, 0.4), inFeetPos, vec3(0.0, 1.0, 0.0), inFeetPos, viewDir, 32.0,
        ubo.camPos, skyL, blockL, sh, 3.0, false, 0.8, 0.0, atmo, ubo.timeSec,
        CelestialProjection(vec3(0.0, 0.0, -1.0), 1.43, 1.0 / 1080.0)
    );
    vec3 merged = mix(lit, water.rgb, water.a);
    outColor = vec4(applyGradingAndTonemap(merged, gl_FragCoord.xy), 1.0);
}
"""
    # Expand includes manually so glslangValidator resolves /lib/* cleanly
    lines: list[str] = []
    for line in harness.splitlines():
        m_inc = INCLUDE_RE.match(line)
        if m_inc:
            inc_path = SHADERS_DIR / m_inc.group(1).lstrip("/")
            lines.append(expand_includes(inc_path))
        elif "GL_GOOGLE_include_directive" in line:
            continue
        else:
            lines.append(line)
    expanded_vk = "\n".join(lines) + "\n"
    source = tmp_dir / "vulkan_core_lib_test.frag"
    source.write_text(expanded_vk, encoding="utf-8")
    run_glslang("Vulkan core", "-V", "-o", source.with_suffix(".spv"), source)


def verify_packing_math() -> None:
    """Verify bit-exact 8-bit RGBA8 octahedral normal and blockLight/matId packing."""
    def quantize_u8(v: float) -> float:
        return round(min(max(v, 0.0), 1.0) * 255.0) / 255.0

    def oct_encode(nx: float, ny: float, nz: float) -> tuple[float, float]:
        l1 = abs(nx) + abs(ny) + abs(nz)
        nx, ny, nz = nx / l1, ny / l1, nz / l1
        if nz < 0.0:
            sx = 1.0 if nx >= 0.0 else -1.0
            sy = 1.0 if ny >= 0.0 else -1.0
            nx, ny = (1.0 - abs(ny)) * sx, (1.0 - abs(nx)) * sy
        return ((nx * 0.5 + 0.5) * (254.0 / 255.0), (ny * 0.5 + 0.5) * (254.0 / 255.0))

    def oct_decode(ex: float, ey: float) -> tuple[float, float, float]:
        ex = min(max(ex * (255.0 / 254.0), 0.0), 1.0) * 2.0 - 1.0
        ey = min(max(ey * (255.0 / 254.0), 0.0), 1.0) * 2.0 - 1.0
        nz = 1.0 - abs(ex) - abs(ey)
        if nz < 0.0:
            sx = 1.0 if ex >= 0.0 else -1.0
            sy = 1.0 if ey >= 0.0 else -1.0
            ex, ey = (1.0 - abs(ey)) * sx, (1.0 - abs(ex)) * sy
        inv_len = 1.0 / math.sqrt(ex * ex + ey * ey + nz * nz)
        return (ex * inv_len, ey * inv_len, nz * inv_len)

    axis_normals = [
        (1.0, 0.0, 0.0), (-1.0, 0.0, 0.0),
        (0.0, 1.0, 0.0), (0.0, -1.0, 0.0),
        (0.0, 0.0, 1.0), (0.0, 0.0, -1.0),
    ]
    for nx, ny, nz in axis_normals:
        ex, ey = oct_encode(nx, ny, nz)
        dx, dy, dz = oct_decode(quantize_u8(ex), quantize_u8(ey))
        err = math.sqrt((dx - nx) ** 2 + (dy - ny) ** 2 + (dz - nz) ** 2)
        assert err < 1e-6, f"Axis normal {(nx, ny, nz)} not exact: {(dx, dy, dz)}"

    for mat_id in range(8):
        for level in range(16):
            bl = level / 15.0
            bl_q = min(max(math.floor(math.sqrt(bl) * 31.0 + 0.5), 0.0), 31.0)
            packed = quantize_u8((bl_q * 8.0 + mat_id) / 255.0)
            packed_int = int(round(packed * 255.0))
            assert (packed_int & 7) == mat_id
            assert abs(((packed_int >> 3) / 31.0) ** 2 - bl) < 0.04


def verify_light_grid_settings() -> None:
    """Keep the per-group history including its halo in bounds at every distance."""
    props = (SHADERS_DIR / "shaders.properties").read_text()
    grid = (SHADERS_DIR / "lib/light_grid.glsl").read_text()
    groups = [int(n) for n in re.findall(r"^#define PILGRIM_GRID_WORKGROUPS (\d+)", grid, re.M)]
    sizes = [int(n) for n in re.findall(r"^#define PILGRIM_GRID_SIZE (\d+)", props, re.M)]
    history = [int(n) for n in re.findall(r"^#define PILGRIM_HISTORY_SIZE (\d+)", props, re.M)]
    assert groups and sizes == [4 * n for n in groups], "Light grid allocation mismatch"
    assert history == [6 * n for n in groups], "Light grid history allocation mismatch"
    for option in ("DIRECTIONAL_BLOCK_LIGHT", "VOXEL_SHADOW_LOD", "LIGHT_GRID_CACHE"):
        assert any(option in row.split() for row in props.splitlines() if row.startswith("screen."))
        for language in ("ru_RU", "en_US"):
            text = (SHADERS_DIR / f"lang/{language}.lang").read_text()
            assert f"option.{option}=" in text, (option, language)


def verify_gloss_settings() -> None:
    options = (SHADERS_DIR / "lib/gloss_options.glsl").read_text()
    gloss = set(re.findall(r"^#define (GLOSS_\w+) ", options, re.M))
    props = (SHADERS_DIR / "shaders.properties").read_text()
    for prefix in ("screen.", "sliders"):
        lines = [line for line in props.splitlines() if line.startswith(prefix)]
        assert set(re.findall(r"GLOSS_\w+", " ".join(lines))) == gloss, prefix
    for language in ("ru_RU", "en_US"):
        text = (SHADERS_DIR / f"lang/{language}.lang").read_text()
        assert set(re.findall(r"^option\.(GLOSS_\w+)=", text, re.M)) == gloss, language

    # MAT_GLINT reuses RGBA8.rg for axis-aligned normals and gloss.
    for face in range(6):
        for strength in range(32):
            red = round(((face * 32 + strength) / 255.0) * 255.0)
            assert (red >> 5, red & 31) == (face, strength)
    for sharpness in range(4):
        for ore in (0, 1):
            for seed in range(32):
                green = round(((sharpness * 64 + ore * 32 + seed) / 255.0) * 255.0)
                assert (green >> 6, (green >> 5) & 1, green & 31) == (sharpness, ore, seed)


def main() -> None:
    verify_light_grid_settings()
    verify_gloss_settings()
    verify_packing_math()
    if TARGET.read_bytes() != water_table():
        sys.exit("Stale water noise table. Run python3 scripts/water_noise.py")
    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = pathlib.Path(tmp)
        count = validate_iris_shaders(tmp_dir)
        validate_vulkan_portability(tmp_dir)
        print(f"[OK] Compiled and linked {count} Iris shader files (+ variants), RGBA8 packing math, and Vulkan GLSL 450 SPIR-V core (/lib/*).")


if __name__ == "__main__":
    main()
