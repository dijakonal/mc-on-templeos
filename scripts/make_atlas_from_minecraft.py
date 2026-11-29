#!/usr/bin/env python3
"""Build ATLAS.BIN from real Minecraft block textures in a version jar.

Reads 16x16 block textures from a Minecraft client jar (PrismLauncher
keeps them under libraries/com/mojang/minecraft/<ver>/) and packs them
into the HolyCraft atlas layout: 128x128 RGBA, 8x8 tiles of 16x16,
tile = (blk-1)*3 + variant (0 top, 1 side, 2 bottom), bytes B,G,R,A.

Grayscale biome-tint textures (grass top, leaves) are multiplied by
their plains-biome colors; water comes from frame 0 of the animation
strip with uniform translucency.

The output atlas.bin is LOCAL and gitignored - do not commit it, it
contains Mojang's assets from your own installation.  The procedural
atlas_fallback.bin (make_atlas.py) is the shipped default.
"""
import argparse, glob, io, os, struct, sys, zipfile

from PIL import Image

try:
    HOME = os.path.expanduser("~")
    DEFAULT_JAR = sorted(glob.glob(
        HOME + "/.local/share/PrismLauncher/libraries/com/mojang/"
        "minecraft/*/minecraft-*-client.jar"))[-1]
except IndexError:
    DEFAULT_JAR = None

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "atlas.bin")
PREVIEW = os.path.join(ROOT, "atlas_preview.png")

# grass/leaf tints: modern default plains-biome colors
GRASS_TINT = (0x91, 0xBD, 0x59)
LEAF_TINT = (0x77, 0xAB, 0x2F)
WATER_TINT = (0x3F, 0x76, 0xE4)
WATER_ALPHA = 180

# tile = (blk-1)*3 + variant: (top, side, bottom) -> (file, tint)
BLOCKS = {
    1:  # B_GRASS
        (("grass_block_top", GRASS_TINT), ("grass_block_side", None),
         ("dirt", None)),
    2:  # B_DIRT
        (("dirt", None), ("dirt", None), ("dirt", None)),
    3:  # B_STONE
        (("stone", None),) * 3,
    4:  # B_SAND
        (("sand", None),) * 3,
    5:  # B_WATER (translucent, animation strip -> frame 0)
        (("water_still", WATER_TINT),) * 3,
    6:  # B_WOOD
        (("oak_log_top", None), ("oak_log", None), ("oak_log_top", None)),
    7:  # B_LEAVES (tinted, keeps alpha holes)
        (("oak_leaves", LEAF_TINT),) * 3,
    8:  # B_SNOW
        (("snow", None),) * 3,
    9:  # B_BEDROCK
        (("bedrock", None),) * 3,
    10:  # B_GRAVEL
        (("gravel", None),) * 3,
    11:  # B_COAL_ORE
        (("coal_ore", None),) * 3,
    12:  # B_IRON_ORE
        (("iron_ore", None),) * 3,
    13:  # B_COBBLE
        (("cobblestone", None),) * 3,
}


def tile_bytes(z, base, tint):
    """Return 256 RGBA pixels (bytes B,G,R,A) for one named texture."""
    name = "assets/minecraft/textures/block/" + base + ".png"
    img = Image.open(io.BytesIO(z.read(name))).convert("RGBA")
    w, h = img.size
    if w != 16 or h != 16:
        # animation strips are 16 x 16*frames: take frame 0.  Any other
        # size gets cropped to the top-left 16x16.
        img = img.crop((0, 0, min(16, w), min(16, h)))
        if img.size != (16, 16):
            img = img.resize((16, 16), Image.NEAREST)
    px = img.load()
    out = bytearray()
    for y in range(16):
        for x in range(16):
            r, g, b, a = px[x, y]
            if tint:
                r = r * tint[0] // 255
                g = g * tint[1] // 255
                b = b * tint[2] // 255
            if base == "water_still":
                a = WATER_ALPHA
            out += bytes((b, g, r, a))       # atlas byte order: B,G,R,A
    return bytes(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("jar", nargs="?", default=DEFAULT_JAR,
                    help="client jar (default: newest PrismLauncher one)")
    args = ap.parse_args()
    if not args.jar or not os.path.exists(args.jar):
        sys.exit("no client jar found; pass one: make_atlas_from_minecraft.py "
                 "/path/to/minecraft-VER-client.jar")
    ver = os.path.basename(args.jar).replace("minecraft-", "").replace(
        "-client.jar", "")
    z = zipfile.ZipFile(args.jar)
    atlas = bytearray(65536)             # tiles 0..2 (air) stay black
    used = []
    for blk, faces in sorted(BLOCKS.items()):
        for variant, (base, tint) in enumerate(faces):
            tile = (blk - 1) * 3 + variant   # dense: air has no tiles
            tx0 = (tile & 7) * 16
            ty0 = (tile >> 3) * 16
            data = tile_bytes(z, base, tint)
            for y in range(16):
                o = ((ty0 + y) * 128 + tx0) * 4
                atlas[o:o + 64] = data[y * 64:(y + 1) * 64]
            used.append((tile, base, "+".join("%02X%02X%02X" % t for t in [tint]) if tint else "-"))
    with open(OUT, "wb") as f:
        f.write(atlas)
    print(f"built {OUT} from {ver} ({len(used)} tiles)")
    for tile, base, tint in used:
        print(f"  tile {tile:2d}: {base} tint={tint}")
    # 8x nearest-neighbor preview for eyeballing
    img = Image.new("RGBA", (128, 128))
    p = img.load()
    for y in range(128):
        for x in range(128):
            o = (y * 128 + x) * 4
            b, g, r, a = atlas[o:o + 4]
            p[x, y] = (r, g, b, a)
    img.resize((1024, 1024), Image.NEAREST).save(PREVIEW)
    print(f"preview: {PREVIEW}")


if __name__ == "__main__":
    main()
