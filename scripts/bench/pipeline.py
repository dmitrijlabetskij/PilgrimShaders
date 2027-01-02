"""Run production Iris shader pairs and compute passes against synthetic inputs."""
from functools import lru_cache
import re
import zipfile
from hashlib import sha256
from . import gpu as gl, scenes
from .gpu import lib
from validate_shaders import INCLUDE_RE

FEATURES = ["IRIS_FEATURE_CUSTOM_IMAGES", "IRIS_FEATURE_COMPUTE_SHADERS"]
TOGGLES = set("""
COLORED_BLOCK_LIGHT DIRECTIONAL_BLOCK_LIGHT LIGHT_GRID_CACHE VOXEL_LIGHTING
VOXEL_HALF_RES VOXEL_TEMPORAL VOXEL_SHADOW_LOD COLORED_HANDLIGHT SATURATED_EMISSION ACTIVE_REDSTONE
SURFACE_PARALLAX AUTO_NORMALS MASKED_EMISSION GLOWING_ORES ORE_GLINTS SOLID_GLINTS
TERRAIN_GLINTS GRAIN_GLINTS WEATHER_SHADOWS GLASS_SHADOWS SCREEN_SPACE_SHADOWS
CLOUDS_ENABLED ROUNDED_RAIN RAIN_SPLASHES FINE_SNOW WAVE_ANIMATION DYNAMIC_HANDLIGHT
GOD_RAYS ICE_THICKNESS GLASS_THICKNESS FXAA
LABPBR_NORMALS LABPBR_SPECULAR POM_ENABLED POM_SELF_SHADOW
""".split())
DEFAULTS = TOGGLES - {"LIGHT_GRID_CACHE", "VOXEL_HALF_RES", "VOXEL_TEMPORAL", "GLOWING_ORES"}
# All scenarios use fixed Iris slider values, including the 24-block voxel grid.
SLIDERS = {"COLOR_VIEW_DISTANCE": "72", "VOXEL_LIGHT_DISTANCE": "24", "SHADOW_SAMPLES": "3",
           "SHADOW_PCSS": "0", "SHADOW_DISTORTION": "0.78", "LIGHT_WARMTH": "0.00", "AMBIENT_LIGHT": "1.00",
           "EXPOSURE": "1.00", "SATURATION": "1.12", "CONTRAST": "1.08", "FOG_DENSITY": "0.85", "TONEMAP_MODE": "0",
           "POM_MODE": "0", "POM_DEPTH": "0.12", "POM_DISTANCE": "24", "POM_SAMPLES": "16"}
DEFINE = re.compile(r"^[ \t]*(?://)?#define\s+(\w+)\b[^\n]*", re.M)


class Pack:
    """Immutable sources for one run. Never extract a reference ZIP to disk."""
    def __init__(self, path):
        if path.is_file():
            with zipfile.ZipFile(path) as archive:
                files = [info for info in archive.infolist()
                         if info.filename.startswith("shaders/") and not info.is_dir()]
                if sum(info.file_size for info in files) > 64*1024*1024:
                    raise ValueError("Reference exceeds the 64 MiB shader pack limit")
                self.files = {info.filename[8:]:archive.read(info) for info in files}
        else:
            root = path/"shaders" if (path/"shaders").is_dir() else path
            self.files = {f.relative_to(root).as_posix():f.read_bytes()
                          for f in root.rglob("*") if f.is_file()}
        for name in ("deferred2.fsh", "prepare1.csh", "textures/water.bin", "lib/light_options.glsl"):
            if name not in self.files:
                raise ValueError(f"{path}: missing {name}, need a compatible PilgrimShaders pack")
        if len(self.files["textures/water.bin"]) != 32*80*16:
            raise ValueError("Unexpected water noise texture size")
        self.directional = b"DIRECTIONAL_BLOCK_LIGHT" in self.files["lib/light_options.glsl"]
        h = sha256()
        for name,data in sorted(self.files.items()):
            h.update(name.encode())
            h.update(data)
        self.digest = h.hexdigest()

    @lru_cache(None)
    def source(self, path):
        lines = []
        for line in self.files[path].decode("utf-8").splitlines():
            include = INCLUDE_RE.match(line)
            if include:
                lines.append(self.source(include[1].lstrip("/")))
            else:
                lines.append(line)
                if line.lstrip().startswith("#version"):
                    lines.extend("#define " + flag for flag in FEATURES)
        return "\n".join(lines)+"\n"


@lru_cache(None)
def program(pack, name, compute, options):
    opts = dict(options)

    def replace(match):
        key = match[1]
        if key in TOGGLES:
            return f"#define {key}" if opts[key] else ""
        if key in SLIDERS:
            return f"#define {key} {opts[key]}"
        return match[0]

    stages = [(0x91B9, ".csh")] if compute else [(0x8B31, ".vsh"), (0x8B30, ".fsh")]
    sources = [(stage, DEFINE.sub(replace, pack.source(name + ext))) for stage, ext in stages]
    return gl.compile_program(name, sources)


def config(settings):
    opts = {**{k: False for k in TOGGLES}, **SLIDERS}
    for entry in settings.split():
        name, sep, value = entry.partition("=")
        if name == "default":
            opts.update(dict.fromkeys(DEFAULTS, True))
        elif name in SLIDERS and sep:
            if name == "VOXEL_LIGHT_DISTANCE" and value != "24":
                raise ValueError("This fixture allocates the 24-block voxel grid")
            opts[name] = value
        elif name.lstrip("-") in TOGGLES and not sep:
            opts[name.lstrip("-")] = not name.startswith("-")
        else:
            raise ValueError(f"Unknown option {entry}")
    return opts


def flight_offset(frame):
    # Stay within the populated scene even during long runs.
    return (8 - abs((frame + 8) % 32 - 16)) * 1.25


class Pipeline:
    def __init__(self, pack, scene, settings, size):
        self.pack = pack
        self.scene = scene
        self.options = opt = config(settings)
        if not pack.directional:
            opt.update(DIRECTIONAL_BLOCK_LIGHT=False, LIGHT_GRID_CACHE=False, VOXEL_SHADOW_LOD=False)
        self.dim = scenes.DIMS.get(scene, "")
        self.voxel = opt["VOXEL_LIGHTING"] and not self.dim
        self.grid = opt["COLORED_BLOCK_LIGHT"]
        self.size = size
        self.values = scenes.uniforms(scene, *size)
        self.meshes = {k: gl.mesh(data) for k, data in scenes.geometry(scene).items()}
        self.tex, self.targets, self.ops = {}, {}, []
        self.allocate()
        self.plan()

    def allocate(self):
        opt, tex = self.options, self.tex
        half = tuple(n // 2 for n in self.size)
        for key in ("albedo", "lit", "colortex4", "colortex1", "result", "depthtex0", "depthtex1"):
            fmt = "depth" if key.startswith("depth") else "rgba" if key in ("colortex1", "result") else "hdr"
            tex[key] = gl.Texture(fmt, self.size, linear=key=="lit")
        for key, fmt in (("colortex5", "half"), ("colortex6", "hdr")):
            tex[key] = gl.Texture(fmt, half, linear=True)
        voxel_size = half if opt["VOXEL_HALF_RES"] else self.size
        tex["colortex7"] = gl.Texture("half", voxel_size, linear=True)
        if opt["VOXEL_TEMPORAL"]:
            tex["colortex7_prev"] = gl.Texture("half", voxel_size, linear=True)
            tex["colortex3"] = gl.Texture("half", voxel_size, linear=False)
            tex["colortex3_prev"] = gl.Texture("half", voxel_size, linear=False)
        for i in (0, 1):
            tex[f"shadowtex{i}"] = gl.Texture("depth", (1024, 1024), linear=i==0, compare=i==0)
        tex["waterNoiseTable"] = gl.Texture("noise", (32,80), self.pack.files["textures/water.bin"])
        for key in ("stone", "material", "lava", "leaf", "transparent", "weather", "splash"):
            tex[key] = gl.Texture("rgba", (16,16), scenes.atlas(key))
        if self.grid:
            n = (int(opt["COLOR_VIEW_DISTANCE"])//6+1)*4
            self.groups = (n//4,)*3
            tex["pilgrimSources"] = gl.Texture("uint", (n,)*3)
            tex["pilgrimLight"] = gl.Texture("rgba", (n,)*3, linear=True)
            tex["pilgrimDirection"] = gl.Texture("half" if opt["DIRECTIONAL_BLOCK_LIGHT"] else "rgba",
                                                 (n,)*3, linear=True)
            if opt["LIGHT_GRID_CACHE"]:
                tex["pilgrimHistory"] = gl.Texture("uint", (3*n//2,)*3)
        if self.voxel:
            tex["pilgrimVoxelBlocks"] = gl.Texture("uint", (64,32,64))
            tex["pilgrimVoxelLightList"] = gl.Texture("half", (256,2))
            tex["pilgrimVoxelLightCount"] = gl.Texture("uint", (1,1))
            tex["pilgrimVoxelClusters"] = gl.Texture("uvec2", (12,8,12))
            tex["pilgrimVoxelGI0"] = gl.Texture("half", (64,32,64))
            tex["pilgrimVoxelGI1"] = gl.Texture("half", (64,32,64))
        tex["boundaryImage"] = gl.Texture("uint", (5,20,21))
        for target, colors, depth in (
            ("shadow", [], "shadowtex0"), ("opaque", ["albedo","colortex1"], "depthtex0"),
            ("cracks", ["albedo"], "depthtex0"),
            ("light", ["lit"], None), ("blend", ["lit"], "depthtex0"), ("final", ["result"], None),
            *((key,[key],None) for key in ("colortex4","colortex5","colortex6","colortex7"))
        ):
            fbo = gl.framebuffer([tex[k] for k in colors], tex.get(depth))
            self.targets[target] = fbo, tex[(colors or [depth])[0]].size
        if opt["VOXEL_TEMPORAL"]:
            fbo = gl.framebuffer([tex["colortex7"], tex["colortex3"]], None)
            self.targets["voxel_temporal"] = fbo, tex["colortex7"].size

    def add(self, name, target=None, mesh="screen", atlas="stone", groups=None):
        if mesh not in self.meshes:
            return
        compute = groups is not None
        path = self.dim + name
        prog = program(self.pack, path, compute, tuple(sorted(self.options.items())))
        values = self.values.copy()
        if target == "shadow":
            values.update(modelViewMatrix=scenes.LIGHT_VIEW, projectionMatrix=scenes.LIGHT_PROJ)
        elif mesh == "screen":
            values.update(modelViewMatrix=scenes.IDENTITY, projectionMatrix=scenes.IDENTITY)
        else:
            values.update(modelViewMatrix=scenes.IDENTITY, projectionMatrix=values["gbufferProjection"])
        values = {k:v for k,v in values.items() if gl.location(prog,k)>=0}
        samplers, images = [], []
        for key, tex in self.tex.items():
            if key.startswith("pilgrim") or key == "boundaryImage":
                if gl.location(prog, key)>=0:
                    images.append((key,tex))
                key += "Sampler"
            if gl.location(prog,key)>=0:
                samplers.append((key,tex))
        for key, value in (("gtexture",atlas), ("colortex0","albedo" if target=="light" else "lit")):
            if gl.location(prog,key)>=0:
                samplers.append((key,self.tex[value]))
        if target == "voxel_temporal":
            samplers = [(k, self.tex[k + "_prev"] if k in ("colortex7", "colortex3") else t) for k, t in samplers]
        label = path + (".csh" if compute else "/" + mesh)

        def run(timer, frame):
            lib.glUseProgram(prog)
            for key, value in values.items():
                gl.uniform(prog, key, value)
            gl.uniform(prog, "frameCounter", frame)
            if self.scene == "flight":
                for key, step in (("cameraPosition",frame), ("previousCameraPosition",max(0,frame-1))):
                    gl.uniform(prog, key, (-6.+flight_offset(step), 72., 0.))
                if mesh != "screen":
                    gl.uniform(prog, "chunkOffset", (-flight_offset(frame), 0., 0.))
            for unit, (key,tex) in enumerate(samplers):
                gl.uniform(prog,key,unit)
                lib.glActiveTexture(0x84C0+unit)
                lib.glBindTexture(tex.target,tex.id)
            for unit, (key,tex) in enumerate(images):
                gl.uniform(prog,key,unit)
                tex.bind_image(unit)
            if compute:
                timer.measure(label, lib.glDispatchCompute, *groups)
            else:
                fbo, size = self.targets[target]
                lib.glBindFramebuffer(0x8D40, fbo)
                lib.glViewport(0, 0, *size)
                (lib.glEnable if target in ("shadow","opaque","blend","cracks") else lib.glDisable)(0x0B71)
                (lib.glEnable if target in ("blend","cracks") else lib.glDisable)(0x0BE2)
                if target == "cracks":
                    lib.glBlendFunc(0x306, 0)
                else:
                    lib.glBlendFunc(0x302, 0x303)
                vao, _, count = self.meshes[mesh]
                lib.glBindVertexArray(vao)
                timer.measure(label, lib.glDrawElements, 4, count, 0x1405, None)
            if images:
                lib.glMemoryBarrier(0x20 | 0x08 | 0x100)
            if frame == 0:
                gl.check(label)
        self.ops.append(run)

    def copy(self, src, dst):
        self.ops.append(lambda timer, frame: timer.measure("copy/"+dst, self.tex[src].copy_to, self.tex[dst]))

    def plan(self):
        opt = self.options
        if self.grid:
            self.add("begin", groups=self.groups)
        if self.voxel:
            self.add("begin1", groups=(12,8,12))
        ground = "material" if self.scene=="materials" else "stone"
        if not self.dim:
            for mesh in ("ground","lamp","lava"):
                self.add("shadow_solid", "shadow", mesh)
            self.add("shadow_cutout","shadow","leaves","leaf")
            self.add("shadow_entities","shadow","entities","material")
            self.copy("shadowtex0","shadowtex1")
            self.add("shadow_translucent","shadow","glass","transparent")
        if self.voxel:
            self.add("prepare", groups=(12,8,12))
            self.add("prepare1", groups=(3,4,3))
            self.add("prepare2", groups=(16,8,16))
            self.add("prepare3", groups=(16,8,16))
        for mesh, atlas in (("ground",ground),("lamp","material"),("lava","lava")):
            self.add("gbuffers_terrain_solid","opaque",mesh,atlas)
        self.add("gbuffers_terrain","opaque","leaves","leaf")
        for mesh, atlas in (("entities","material"),("hand","material"),("particles","splash")):
            self.add("gbuffers_"+mesh,"opaque",mesh,atlas)
        self.add("gbuffers_damagedblock","cracks","damaged","material")
        if not self.dim and opt["CLOUDS_ENABLED"]:
            self.add("deferred","colortex5")
        if self.voxel and opt["VOXEL_TEMPORAL"]:
            self.add("deferred1","voxel_temporal")
            self.copy("colortex7", "colortex7_prev")
            self.copy("colortex3", "colortex3_prev")
        elif self.voxel and opt["VOXEL_HALF_RES"]:
            self.add("deferred1","colortex7")
        light = "deferred" if self.dim else "deferred2"
        if self.grid:
            self.add(light,groups=self.groups)
        self.add(light,"light")
        if not self.dim:
            self.add("deferred3","colortex4")
        self.copy("depthtex0","depthtex1")
        for mesh in ("water","glass"):
            self.add("gbuffers_water","blend",mesh,"transparent")
        self.add("gbuffers_weather","blend","weather","weather")
        if not self.dim and opt["GOD_RAYS"]:
            self.add("composite","colortex6")
        self.add("final","final")

    def frame(self, timer, frame):
        clear = ["albedo","colortex1","depthtex0","shadowtex0","boundaryImage"]
        if self.voxel:
            clear.append("pilgrimVoxelLightCount")
        if self.grid and not self.options["LIGHT_GRID_CACHE"]:
            clear.extend(["pilgrimLight","pilgrimDirection"])
        for key in clear:
            timer.measure("clear/"+key, self.tex[key].clear)
        for op in self.ops:
            op(timer, frame)

    def close(self):
        self.ops.clear()
        lib.glBindFramebuffer(0x8D40, 0)
        gl.delete("Framebuffers",[f for f,_ in self.targets.values()])
        gl.delete("Textures",[t.id for t in self.tex.values()])
        gl.delete("VertexArrays",[v for v,_,_ in self.meshes.values()])
        gl.delete("Buffers",[b for _,buffers,_ in self.meshes.values() for b in buffers])
