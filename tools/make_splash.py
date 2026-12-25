#!/usr/bin/env python3
"""Makes Mörk Borg's picture behind the log-in screens, rules-bot/systems/morkborg/splash.jpg, out of
textures of the Horror Texture Pack (Screaming Brain Studios, CC0). Our own, client/splash/default.jpg,
is the owner's picture and isn't made here. Needs Pillow. Run it from the project folder."""
from PIL import Image, ImageChops, ImageEnhance, ImageOps

LIB = "client/assets/textures/"
HORROR = LIB + "sbs-horror-texture-pack-512x512/Horror_%s-512x512.png"
W, H = 1920, 1080


def tiled(name, size=512, mode="RGB"):
    t = Image.open(HORROR % name).convert(mode).resize((size, size), Image.LANCZOS)
    out = Image.new(mode, (W, H))
    for y in range(0, H, size):
        for x in range(0, W, size):
            out.paste(t, (x, y))
    return out


def lay(under, name, size, at, strength=1.0, color=(14, 12, 6), repeat=False):
    """A stain in one colour: its own see-through places say where it is. repeat: side by side across the picture."""
    a = Image.open(HORROR % name).convert("RGBA").resize(size, Image.LANCZOS).getchannel("A").point(lambda v: int(v * strength))
    for x in range(at[0], W if repeat else at[0] + 1, size[0]):
        under.paste(Image.new("RGB", size, color), (x, at[1]), a)


# Sulphur yellow plaster, black running down it, soot below, and one stain.
wall = ImageOps.colorize(ImageOps.autocontrast(ImageOps.grayscale(tiled("Wall_06", 960))), (120, 92, 0), (250, 214, 24))
wall = ImageChops.multiply(wall, ImageEnhance.Brightness(tiled("Wall_13", 640)).enhance(1.5))
lay(wall, "Stain_12", (960, 620), (-200, -8), 0.75, repeat=True)
lay(wall, "Stain_10", (640, 430), (0, -8), 0.9, repeat=True)
lay(wall, "Stain_01", (620, 620), (1240, 330), 0.9, (110, 6, 4))
soot = tiled("Misc_02", 512)
shade = Image.linear_gradient("L").resize((W, H)).point(lambda v: min(255, max(0, (v - 110) * 2)))
wall.paste(ImageEnhance.Brightness(soot).enhance(0.45), (0, 0), shade)
wall.save("rules-bot/systems/morkborg/splash.jpg", quality=86, optimize=True)
