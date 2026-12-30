"""EGL regression test for emissive pixels in the opaque entity pass."""
import unittest
from unittest.mock import patch

from bench import gpu, scenes
from bench.pipeline import Pack, Pipeline
from validate_shaders import SHADERS_DIR


class DroppedItems(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        gpu.context(True)
        cls.pack = Pack(SHADERS_DIR)

    def mask(self, item, entity=4900, settings=""):
        size = (160, 90)
        values = scenes.uniforms("drops", *size)
        values.update(entityId=entity, currentRenderedItemId=item)
        with patch.object(scenes, "uniforms", return_value=values):
            pipeline = Pipeline(self.pack, "drops", settings, size)
        try:
            timer = gpu.Timers()
            pipeline.frame(timer, 0)
            timer.resolve()
            alpha = pipeline.tex["colortex1"].pixels()[3::4]
            return {i for i, a in enumerate(alpha) if (a & 7) == 2}
        finally:
            pipeline.close()

    def test_palette(self):
        warm = self.mask(11200)
        cold = self.mask(11201)
        self.assertTrue(warm and cold)
        self.assertTrue(warm.isdisjoint(cold))
        self.assertEqual(warm, self.mask(11009))  # lava bucket
        self.assertEqual(warm, self.mask(10207))  # glowstone
        self.assertEqual(warm, self.mask(11200, settings="MASKED_EMISSION"))
        self.assertTrue(self.mask(10123))  # magma

    def test_no_emission(self):
        self.assertFalse(self.mask(0))
        self.assertFalse(self.mask(10209))  # furnace
        self.assertFalse(self.mask(11200, entity=50048))  # mob


if __name__ == "__main__":
    unittest.main()
