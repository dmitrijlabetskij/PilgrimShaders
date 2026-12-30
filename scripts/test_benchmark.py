"""Contract checks for the benchmark catalog and generated inputs, without a GPU context."""
import re
import struct
import unittest

from bench.cases import CASES
from bench.pipeline import Pack, TOGGLES, config, flight_offset
from bench.scenes import geometry, uniforms
from benchmark import stats
from validate_shaders import SHADERS_DIR


class BenchmarkTests(unittest.TestCase):
    def test_isolation(self):
        self.assertEqual(len(CASES), len({case.name for case in CASES}))
        covered = set()
        for case in CASES:
            a = config(case.base)
            b = config(case.variant)
            changed = {key for key in b if a[key] != b[key]}
            if case.group == "single":
                self.assertEqual(len(changed), 1, case.name)
                covered.update(changed)
            for opts in (a, b):
                if opts["VOXEL_HALF_RES"] or opts["VOXEL_TEMPORAL"] or opts["VOXEL_SHADOW_LOD"]:
                    self.assertTrue(opts["VOXEL_LIGHTING"])
                if opts["LIGHT_GRID_CACHE"] or opts["DIRECTIONAL_BLOCK_LIGHT"]:
                    self.assertTrue(opts["COLORED_BLOCK_LIGHT"])
        self.assertFalse(TOGGLES - covered)

    def test_menu_coverage(self):
        props = (SHADERS_DIR / "shaders.properties").read_text()
        menu = {word for row in props.splitlines() if row.startswith("screen.")
                for word in row.split() if word.isupper() and word.isidentifier()}
        # Iris numeric options may also be buttons rather than sliders.
        switches = set()
        for path in SHADERS_DIR.rglob("*"):
            if path.suffix in {".glsl", ".vsh", ".fsh", ".csh"}:
                switches.update(re.findall(r"^[ \t]*(?://)?#define[ \t]+(\w+)[ \t]*$",
                                           path.read_text(), re.M))
        self.assertEqual(menu & switches, TOGGLES)

    def test_inputs(self):
        for scene in {case.scene for case in CASES}:
            meshes = geometry(scene)
            self.assertIn("screen", meshes)
            for key, data in meshes.items():
                self.assertTrue(data)
                self.assertEqual(len(data) % (4 * struct.calcsize("=22f2i")), 0, (scene, key))
        self.assertEqual(geometry("forest"), geometry("forest"))
        self.assertLessEqual(max(abs(flight_offset(i)) for i in range(1000)), 10)

    def test_depth_projection(self):
        values = uniforms("valley", 1280, 720)
        p, inv = values["gbufferProjection"], values["gbufferProjectionInverse"]
        for z in (.1, 1, 12, 24, 72, 256):
            ndc = -p[10] + p[14] / z
            self.assertAlmostEqual(1 / (ndc * inv[11] + inv[15]), z)

    def test_expanded_shader(self):
        pack = Pack(SHADERS_DIR)
        code = pack.source("deferred2.fsh")
        self.assertTrue(code.startswith("#version"))
        self.assertNotIn("#include", code)
        self.assertIn("#define IRIS_FEATURE_CUSTOM_IMAGES", code)

    def test_statistics(self):
        self.assertEqual(stats([10, 20, 15, 25, 1000]),
                         {"median_ms": 20, "mad_ms": 5, "p95_ms": 1000})


if __name__ == "__main__":
    unittest.main()
