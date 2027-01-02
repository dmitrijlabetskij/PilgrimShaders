"""Each A/B pair changes one option or an explicitly named combination."""
from dataclasses import dataclass

@dataclass(frozen=True)
class Case:
    name: str
    scene: str
    base: str
    change: str
    group: str = "single"

    @property
    def variant(self):
        return f"{self.base} {self.change}".strip()


GRID = "COLORED_BLOCK_LIGHT"
VOXEL = GRID + " VOXEL_LIGHTING"
GLINTS = "ORE_GLINTS SOLID_GLINTS TERRAIN_GLINTS"
HAND = "DYNAMIC_HANDLIGHT"
CASES = []


def single(name, scene, change, base=""):
    CASES.append(Case(name, scene, base, change))


single("colored", "lamps", GRID)
single("direction", "far_lamps", "DIRECTIONAL_BLOCK_LIGHT", GRID)
single("cache", "lamps", "LIGHT_GRID_CACHE", GRID + " DIRECTIONAL_BLOCK_LIGHT")
single("voxel", "cave", "VOXEL_LIGHTING", GRID)
single("voxel_lod", "lamps", "VOXEL_SHADOW_LOD", VOXEL)
single("half_res", "cave", "VOXEL_HALF_RES", VOXEL)
single("voxel_temporal", "flight", "VOXEL_TEMPORAL", VOXEL + " VOXEL_HALF_RES")
single("hand", "hand", HAND)
single("hand_color", "hand", "COLORED_HANDLIGHT", HAND)
single("active_redstone", "materials", "ACTIVE_REDSTONE")
single("saturation", "materials", "SATURATED_EMISSION", "MASKED_EMISSION")
single("block_masks", "materials", "MASKED_EMISSION")
single("mob_masks", "mobs", "MASKED_EMISSION")
single("emissive_ore", "materials", "GLOWING_ORES")
single("normals", "materials", "AUTO_NORMALS")
single("labpbr_normals", "materials", "LABPBR_NORMALS")
single("labpbr_specular", "materials", "LABPBR_SPECULAR")
single("labpbr_pom", "materials", "POM_ENABLED")
single("labpbr_pom_shadow", "materials", "POM_SELF_SHADOW", "POM_ENABLED")
single("parallax", "materials", "SURFACE_PARALLAX", GLINTS)
single("ore", "materials", "ORE_GLINTS")
single("solid", "materials", "SOLID_GLINTS")
single("terrain", "materials", "TERRAIN_GLINTS")
single("grain", "materials", "GRAIN_GLINTS", GLINTS)
single("grid_range", "far_lamps", "COLOR_VIEW_DISTANCE=72", GRID + " COLOR_VIEW_DISTANCE=24")
single("shadow_distortion", "forest", "SHADOW_DISTORTION=0.50")
single("immersion", "inside", "CLOUDS_ENABLED")
single("underwater_rays", "underwater", "GOD_RAYS")
single("shadow_filter", "forest", "SHADOW_SAMPLES=3", "SHADOW_SAMPLES=1")
single("pcss", "forest", "SHADOW_PCSS=1")
single("contact", "forest", "SCREEN_SPACE_SHADOWS")
single("glass_shadow", "glass_shadow", "GLASS_SHADOWS")
single("weather_shadow", "snow", "WEATHER_SHADOWS")
single("wind", "forest", "WAVE_ANIMATION")
single("ripples", "water", "WAVE_ANIMATION")
single("clouds", "sky", "CLOUDS_ENABLED")
single("rays", "valley", "GOD_RAYS")
single("rain", "rain", "ROUNDED_RAIN")
single("snow", "snow", "FINE_SNOW")
single("splash", "splash", "RAIN_SPLASHES")
single("ice", "ice", "ICE_THICKNESS")
single("glass", "glass", "GLASS_THICKNESS")
single("fxaa", "forest", "FXAA")
single("cracks", "cracks", "SURFACE_PARALLAX")
single("ice_relief", "ice", "SURFACE_PARALLAX", "ICE_THICKNESS")
single("warmth", "valley", "LIGHT_WARMTH=0.75")
single("ambient", "forest", "AMBIENT_LIGHT=1.50")
single("exposure", "valley", "EXPOSURE=1.30")
single("contrast", "valley", "CONTRAST=1.30")
single("color_saturation", "valley", "SATURATION=1.30")
single("tonemap", "valley", "TONEMAP_MODE=1")
single("fog", "valley", "FOG_DENSITY=0.85", "FOG_DENSITY=0.00")


def combo(name, scene, change, base=""):
    CASES.append(Case(name, scene, base, change, "combo"))


combo("cave_lights", "cave", VOXEL + " VOXEL_SHADOW_LOD COLORED_HANDLIGHT DYNAMIC_HANDLIGHT")
combo("cache_motion", "flight", "LIGHT_GRID_CACHE", GRID + " DIRECTIONAL_BLOCK_LIGHT")
combo("hybrid", "lamps", "VOXEL_SHADOW_LOD DIRECTIONAL_BLOCK_LIGHT VOXEL_HALF_RES", VOXEL)
combo("crystals", "materials", GLINTS + " AUTO_NORMALS GRAIN_GLINTS SURFACE_PARALLAX MASKED_EMISSION")
combo("shadow_pair", "forest", "SHADOW_PCSS=1 SCREEN_SPACE_SHADOWS")
combo("canopy", "forest", "SHADOW_PCSS=1 SCREEN_SPACE_SHADOWS WAVE_ANIMATION FXAA")
combo("storm", "storm", "ROUNDED_RAIN RAIN_SPLASHES WEATHER_SHADOWS WAVE_ANIMATION CLOUDS_ENABLED")
combo("frozen_lake", "lake", "ICE_THICKNESS GLASS_THICKNESS GLASS_SHADOWS WAVE_ANIMATION SURFACE_PARALLAX")
combo("sun", "valley", "CLOUDS_ENABLED GOD_RAYS FXAA")
combo("underwater", "underwater", "GOD_RAYS WAVE_ANIMATION FXAA")

# Always-on paths (sky, lava, water, dimensions) have a fixed default-profile
# scene for comparisons across revisions. No artificial off switch is injected.
for scene in ("valley", "sky", "night", "inside", "above", "forest", "cave", "lamps",
              "flight", "materials", "storm", "snow", "water", "underwater", "lake",
              "lava", "submerged_lava", "powder", "portal", "slime", "nether", "end", "drops"):
    CASES.append(Case("scene_"+scene, scene, "", "default", "scene"))
