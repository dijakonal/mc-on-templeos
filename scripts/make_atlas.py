#!/usr/bin/env python3
"""Generate the HolyGL true-color texture atlas (atlas_fallback.bin).

128x128 RGBA, 8x8 tiles of 16x16.  Tile index = blk*3 + variant
(variant 0=top, 1=side, 2=bottom), plus a cloud tile at index 42.
Pixels are stored B,G,R,A so the little-endian U32 reads as
GpuRgb-layout color with alpha in the top byte.  The file contains ONE
full-bright atlas; the game builds 16 light-level copies at load.
MC-style procedural textures -- original approximations, not Mojang
assets.  Drop in your own atlas.bin (same layout) for other textures.
"""
import os
import random
import struct

ATLAS_W = 128
TILE = 16
TILES = 42
CLOUD_TILE = 39


def lerp(c1, c2, t):
    return tuple(int(a + (b - a) * t) for a, b in zip(c1, c2))


def jitter(c, rng, amt):
    return tuple(max(0, min(255, v + rng.randint(-amt, amt))) for v in c)


def tile_grass_top(rng):
    px = []
    for y in range(16):
        for x in range(16):
            c = jitter((110, 190, 90), rng, 18)
            if rng.random() < 0.10:
                c = jitter((70, 150, 60), rng, 10)
            px.append(c + (255,))
    return px


def tile_dirt(rng):
    px = []
    for y in range(16):
        for x in range(16):
            c = jitter((134, 96, 67), rng, 16)
            if rng.random() < 0.12:
                c = jitter((100, 70, 48), rng, 8)
            if rng.random() < 0.06:
                c = jitter((160, 120, 85), rng, 8)
            px.append(c + (255,))
    return px


def tile_grass_side(rng):
    dirt = tile_dirt(rng)
    px = list(dirt)
    for x in range(16):
        rim = 3 + (1 if rng.random() < 0.5 else 0) + (1 if rng.random() < 0.25 else 0)
        for y in range(rim):
            px[y * 16 + x] = jitter((110, 190, 90), rng, 14) + (255,)
    return px


def tile_stone(rng):
    px = []
    for y in range(16):
        for x in range(16):
            px.append(jitter((127, 127, 127), rng, 10) + (255,))
    for _ in range(6):
        bx, by = rng.randrange(14), rng.randrange(14)
        for dy in range(2):
            for dx in range(3):
                px[(by + dy) * 16 + (bx + dx) % 16] = jitter((100, 100, 100), rng, 6) + (255,)
    return px


def tile_cobble(rng):
    px = []
    for y in range(16):
        for x in range(16):
            gx, gy = x // 4, y // 4
            mx, my = x % 4, y % 4
            base = 120 + ((gx * 3 + gy * 5 + ((gx * gy) & 3)) & 3) * 8
            if mx == 0 or my == 0:
                base -= 38
            px.append(jitter((base, base, base + 2), rng, 8) + (255,))
    return px


def tile_sand(rng):
    px = []
    for y in range(16):
        for x in range(16):
            c = jitter((219, 207, 163), rng, 12)
            if rng.random() < 0.08:
                c = jitter((196, 180, 130), rng, 8)
            px.append(c + (255,))
    return px


def tile_water(rng):
    px = []
    for y in range(16):
        for x in range(16):
            c = jitter((52, 110, 220), rng, 12)
            if (y + (x >> 2)) % 4 == 0:
                c = jitter((90, 150, 235), rng, 10)
            px.append(c + (170,))                     # translucent
    return px


def tile_wood_side(rng):
    px = []
    for x in range(16):
        stripe = (x % 4 == 0) or (x % 7 == 3)
        for y in range(16):
            if stripe:
                px.append(jitter((96, 72, 40), rng, 8) + (255,))
            else:
                px.append(jitter((124, 96, 60), rng, 10) + (255,))
    return px


def tile_wood_top(rng):
    px = []
    for y in range(16):
        for x in range(16):
            d = max(abs(x - 7.5), abs(y - 7.5))
            ring = int(d) % 2
            if ring == 0:
                px.append(jitter((150, 120, 75), rng, 8) + (255,))
            else:
                px.append(jitter((110, 85, 50), rng, 8) + (255,))
    return px


def tile_leaves(rng):
    px = []
    for y in range(16):
        for x in range(16):
            r = rng.random()
            if r < 0.14:
                px.append((0, 0, 0, 0))               # hole (alpha-test)
            elif r < 0.30:
                px.append((20, 80, 25, 255))
            else:
                px.append(jitter((60, 143, 50), rng, 16) + (255,))
    return px


def tile_snow(rng):
    px = []
    for y in range(16):
        for x in range(16):
            px.append(jitter((245, 250, 252), rng, 6) + (255,))
    return px


def tile_bedrock(rng):
    px = []
    for y in range(16):
        for x in range(16):
            r = rng.random()
            c = (40, 40, 40) if r < 0.4 else ((110, 110, 110) if r < 0.7 else (70, 70, 70))
            px.append(jitter(c, rng, 8) + (255,))
    return px


def tile_gravel(rng):
    px = []
    for y in range(16):
        for x in range(16):
            r = rng.random()
            c = jitter((131, 124, 126), rng, 14)
            if r < 0.15:
                c = jitter((100, 92, 94), rng, 8)
            elif r < 0.25:
                c = jitter((160, 152, 154), rng, 8)
            px.append(c + (255,))
    return px


def tile_ore(rng, blob, blob_a):
    px = list(tile_stone(rng))
    for _ in range(4):
        bx, by = rng.randrange(1, 12), rng.randrange(1, 12)
        for dy in range(2):
            for dx in range(3):
                if rng.random() < 0.8:
                    px[(by + dy) * 16 + (bx + dx) % 16] = jitter(blob, rng, blob_a) + (255,)
    return px


def tile_cloud(rng):
    px = []
    for y in range(16):
        for x in range(16):
            px.append((250, 250, 252, max(120, 185 - rng.randrange(30))))
    return px


def tile_generic(rng, base, shade):
    px = []
    for y in range(16):
        for x in range(16):
            c = lerp(base, shade, rng.random() * 0.6)
            px.append(jitter(c, rng, 10) + (255,))
    return px


def make_atlas():
    rng = random.Random(0xC0FFEE)
    atlas = bytearray(ATLAS_W * ATLAS_W * 4)
    buf = [[(0, 0, 0, 255)] * 256 for _ in range(TILES)]

    def put(idx, px):
        for y in range(16):
            for x in range(16):
                c = px[y * 16 + x]
                if len(c) == 3:
                    c = c + (255,)
                # store B,G,R,A: LE U32 = GpuRgb color + alpha in the top byte
                buf[idx][y * 16 + x] = (c[2], c[1], c[0], c[3])

    top = {1: tile_grass_top(rng), 5: tile_water(rng), 6: tile_wood_top(rng), 8: tile_snow(rng)}
    for blk, (name, base, shade) in BLOCKS.items():
        put((blk - 1) * 3 + 0, top.get(blk, tile_generic(rng, base, shade)))
        side = {1: tile_grass_side(rng), 4: tile_sand(rng), 5: tile_water(rng),
                6: tile_wood_side(rng), 7: tile_leaves(rng), 10: tile_gravel(rng),
                11: tile_ore(rng, (30, 30, 30), 20), 12: tile_ore(rng, (216, 175, 147), 25),
                13: tile_cobble(rng)}
        put((blk - 1) * 3 + 1, side.get(blk, tile_dirt(rng) if blk == 2 else
                                  tile_stone(rng) if blk == 3 else
                                  tile_generic(rng, base, shade)))
        bot = {1: tile_dirt(rng), 5: tile_water(rng), 6: tile_wood_top(rng)}
        put((blk - 1) * 3 + 2, bot.get(blk, tile_generic(rng, base, shade)))
    put(CLOUD_TILE, tile_cloud(rng))

    for t in range(TILES):
        ty, tx = (t >> 3) * 16, (t & 7) * 16
        for y in range(16):
            for x in range(16):
                c = buf[t][y * 16 + x]
                o = ((ty + y) * ATLAS_W + (tx + x)) * 4
                atlas[o:o + 4] = struct.pack("4B", c[0], c[1], c[2], c[3])
    return atlas


BLOCKS = {
    1:  ("grass", (110, 190, 90), (60, 130, 55)),
    2:  ("dirt", (134, 96, 67), (88, 60, 41)),
    3:  ("stone", (127, 127, 127), (90, 90, 90)),
    4:  ("sand", (219, 207, 163), (186, 170, 120)),
    5:  ("water", (52, 110, 220), (30, 70, 160)),
    6:  ("wood", (124, 96, 60), (74, 56, 30)),
    7:  ("leaves", (60, 143, 50), (30, 90, 35)),
    8:  ("snow", (245, 250, 252), (205, 220, 230)),
    9:  ("bedrock", (85, 85, 85), (40, 40, 40)),
    10: ("gravel", (131, 124, 126), (90, 84, 86)),
    11: ("coal", (110, 110, 110), (60, 60, 60)),
    12: ("iron", (140, 120, 105), (95, 80, 70)),
    13: ("cobble", (140, 140, 142), (85, 85, 90)),
}

if __name__ == "__main__":
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "atlas_fallback.bin")
    atlas = make_atlas()
    open(os.path.abspath(out), "wb").write(atlas)
    print("wrote atlas_fallback.bin: %d bytes (%d tiles)" % (len(atlas), TILES))
