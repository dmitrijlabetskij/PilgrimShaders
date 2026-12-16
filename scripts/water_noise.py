"""Generate periodic water cell corners, matching noise.glsl's unsigned PCG."""
import struct
from pathlib import Path

TARGET = Path(__file__).resolve().parents[1] / "shaders/textures/water.bin"


def hash21(x: int, y: int) -> float:
    state = ((x * 374761393 + y * 668265263) * 747796405 + 2891336453) & 0xffffffff
    word = (((state >> ((state >> 28) + 4)) ^ state) * 277803737) & 0xffffffff
    return (((word >> 22) ^ word) & 0xffffff) / 16777216


def water_table() -> bytes:
    data = bytearray()
    for period, sx, sy in [(16, 11, 29), (32, 73, 137), (32, 191, 59)]:
        for y in range(period):
            for x in range(32):
                corners = [hash21((x + dx) % period + sx, (y + dy) % period + sy)
                           for dy in (0, 1) for dx in (0, 1)]
                data.extend(struct.pack("<4f", *corners))
    return bytes(data)


if __name__ == "__main__":
    TARGET.write_bytes(water_table())
