"""Deterministic block fixtures in camera-relative Minecraft coordinates."""
import math
import random
import struct
from collections import defaultdict

IDENTITY = (1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
# Orthographic light looking down and slightly towards +Z.
LIGHT_VIEW = (1, 0, 0, 0, 0, .8, .6, 0, 0, .6, -.8, 0, 0, 0, 0, 1)
LIGHT_PROJ = (1/64, 0, 0, 0, 0, 1/64, 0, 0, 0, 0, -1/128, 0, 0, 0, 0, 1)
SKIES = {"sky", "night", "inside", "above"}
DIMS = {"nether": "world-1/", "end": "world1/"}
FLUIDS = {"underwater": 1, "submerged_lava": 2, "powder": 3}


def uniforms(scene, w, h):
    near, far = .05, 256.
    b = 1 / math.tan(math.radians(35))
    a = b*h/w
    z = -(far+near)/(far-near)
    t = -2*near*far/(far-near)
    projection = (a, 0, 0, 0, 0, b, 0, 0, 0, 0, z, -1, 0, 0, t, 0)
    inverse = (1/a, 0, 0, 0, 0, 1/b, 0, 0, 0, 0, 0, 1/t, 0, 0, -1, z/t)
    height = {"above": 245., "inside": 186., "cave": 24.}.get(scene, 72.)
    sun = (0., .6, -.8) if scene == "glass_shadow" else (.18, .39, -.90)
    camera = (-6., height, 0.)
    return dict(gbufferProjection=projection, gbufferProjectionInverse=inverse,
                gbufferPreviousProjection=projection, gbufferPreviousModelView=IDENTITY,
                gbufferModelView=IDENTITY, gbufferModelViewInverse=IDENTITY,
                shadowModelView=LIGHT_VIEW, shadowModelViewInverse=LIGHT_VIEW,
                shadowProjection=LIGHT_PROJ, textureMatrix=IDENTITY,
                normalMatrix=(1, 0, 0, 0, 1, 0, 0, 0, 1), frameTimeCounter=37.5,
                frameTime=1.0 / 60.0,
                sunPosition=tuple(-v for v in sun) if scene == "night" else sun,
                shadowLightPosition=sun, cameraPosition=camera, previousCameraPosition=camera,
                viewWidth=float(w), viewHeight=float(h), far=far, alphaTestRef=.1,
                rainStrength=float(scene in ("rain", "snow", "storm", "splash")),
                fogColor=(.48, .13, .06) if scene == "nether" else (.59, .73, .90),
                eyeBrightnessSmooth=(0, 0) if scene == "drops" else (180, 0 if scene == "cave" else 240),
                isEyeInWater=FLUIDS.get(scene, 0), atlasSize=(16, 16),
                entityId=4900 if scene == "drops" else 50048,
                currentRenderedItemId=11200 if scene == "drops" else 0,
                heldItemId=11001, heldBlockLightValue=13 if scene in ("cave", "hand") else 0)


def atlas(kind):
    data = bytearray()
    for y in range(16):
        for x in range(16):
            n = (x*29 + y*83 + x*y*17) % 97
            c = 105 + n
            color = (c, c-8, c-12, 255)
            if kind == "splash":
                color = (71, 106, 204, 255)
            elif kind == "weather":
                color = (188, 212, 245, 160 if n < 18 else 0)
            elif kind == "leaf":
                color = (65, c, 62, 255 if n > 24 else 0)
            elif kind == "transparent":
                color = (110, 178, 222, 164 if n < 80 else 205)
            elif kind == "lava":
                color = (255, 50+n, 15, 255)
            elif kind == "material":
                color = [(241, 53, 19, 255), (56, 233, 225, 255), (255, 201, 60, 255),
                         (191, 176, 171, 255), (34, 33, 39, 255)][n % 5]
            data.extend(color)
    return bytes(data)


def geometry(scene):
    meshes = defaultdict(bytearray)
    rng = random.Random(7381)
    lit = scene in ("cave", "lamps", "far_lamps", "hand", "materials", "nether")
    sky = 0 if scene in ("cave", "nether", "end", "night", "drops") else 240

    def quad(key, pos, u, v, block=0, normal=(0, 0, 1), light=None, snow=False, alpha=1.):
        center = [pos[k] + .5*(u[k]+v[k]-normal[k]) for k in range(3)]
        for i, j in ((0, 0), (1, 0), (1, 1), (0, 1)):
            xyz = [pos[k]+u[k]*i+v[k]*j for k in range(3)]
            mid = [(center[k]-xyz[k])*64 for k in range(3)]
            meshes[key].extend(struct.pack("=22f2i", *xyz, *normal, 1, 1, 1, alpha,
                i + (.33 if snow else 0), (1-j)*(3 if key == "weather" else 1),
                block, 0, 0, 0, .5, .5, *mid, 0,
                light if light is not None else (192 if lit else 0), sky))

    def face(key, x, y, z, block, **kw):
        quad(key, (x, y, z), (1, 0, 0), (0, 1, 0), block, **kw)

    def tile(key, x, y, z, block):
        quad(key, (x, y, z), (1, 0, 0), (0, 0, -1), block, (0, 1, 0))

    quad("screen", (-1, -1, 0), (2, 0, 0), (0, 2, 0))
    if scene in SKIES or scene in ("submerged_lava", "powder"):
        return meshes
    depths = {"drops": 7, "far_lamps": 33, "lamps": 19, "materials": 6, "cave": 8, "hand": 7,
              "nether": 12, "underwater": 20, "glass": 10, "ice": 10, "lake": 17}
    distance = depths.get(scene, 70)
    for d in range(1, distance+1):
        for x in range(-min(2*d+1, 48), min(2*d+1, 48)):
            tile("ground", x, -3, -d, 0)
    if scene in depths:
        for x in range(-distance*2, distance*2):
            for y in range(-3, distance+1):
                block = 0
                if scene == "materials":
                    block = (10103, 10109, 10112, 10117, 10130, 10123, 10301, 10209)[(x+y)%8]
                face("ground", x, y, -distance, block)
    if scene in ("lamps", "far_lamps", "cave", "flight"):
        if scene == "flight":
            distance = 20
        for x in range(-10, 10, 2):
            for y in range(-2, 8, 2):
                for z in (-distance+2, -distance+5):
                    face("lamp", x, y, z, 10200 + (x+y+12)%8, light=240)
        for x in range(-8, 9, 4):
            for y in range(-3, 5):
                face("ground", x, y, -distance+3, 0)
    if scene in ("forest", "storm", "snow", "rain", "flight", "valley"):
        for _ in range(650 if scene != "valley" else 90):
            d = rng.randrange(4, 63)
            x = rng.randrange(-d, d)
            y = rng.randrange(-3, 5)
            face("leaves", x, y, -d, 11002 if y == -3 else 11003)
            tile("leaves", x, y+1, -d, 11003)
            if y == 0:
                for k in range(-3, 1):
                    face("ground", x, k, -d, 0)
    if scene in ("water", "lake", "underwater"):
        for d in range(1, distance):
            for x in range(-min(48,2*d+1), min(48,2*d+1)):
                tile("water", x, 2 if scene == "underwater" else -1, -d, 10001)
    if scene in ("glass", "ice", "lake", "portal", "slime"):
        for x in range(-6, 6):
            for y in range(-2, 3):
                block = {"glass": 10010 if x<0 else 10011, "ice": 10008,
                         "lake": 10008 if x<0 else 10010, "portal": 10007,
                         "slime": 10012 if x<0 else 10013}[scene]
                face("glass", x, y, -5, block)
                quad("glass", (x, y, -7), (1, 0, 0), (0, 1, 0), block, (0, 0, -1))
    if scene == "glass_shadow":
        # A floating canopy casts onto the visible floor beyond the camera's near edge.
        for x in range(-9, 9):
            for d in range(10, 21, 2):
                tile("glass", x, 0, -d, 10006)
    if scene == "cracks":
        for x in range(-4, 4):
            for y in range(-2, 2):
                face("ground", x, y, -4, 0)
                face("damaged", x, y, -3.999, 0)
    if scene in ("rain", "snow", "storm"):
        for d in range(3, 11):
            for x in range(-d, d):
                quad("weather", (x, -4, -d), (1, 0, 0), (0, 12, 0),
                     snow=scene=="snow", alpha=.55)
    if scene in ("splash", "storm"):
        for _ in range(230):
            quad("particles", (rng.uniform(-5,5), rng.uniform(-2.8,0), -rng.uniform(2,9)),
                 (.25, 0, 0), (0, .25, 0))
    if scene in ("nether", "lava"):
        for x in range(-10, 10):
            for z in range(-10, 0):
                tile("lava", x, -1, z, 10009)
    if scene in ("mobs", "hand", "drops"):
        for x in range(-4, 4):
            face("entities", x, -1, -4, 0)
    if scene in ("mobs", "hand"):
        quad("hand", (.1, -.65, -1), (.6, 0, 0), (0, .65, 0))
    return meshes
