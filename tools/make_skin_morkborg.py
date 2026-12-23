#!/usr/bin/env python3
"""Makes the pictures of client/skins/morkborg/ from the Horror Texture Pack
(Screaming Brain Studios, CC0): cut to size, tinted yellow or black, with worn
edges taken from the textures themselves. Needs Pillow. Run it from the project
folder after changing a number here."""
from math import hypot
from PIL import Image

SRC = "client/assets/textures/sbs-horror-texture-pack-512x512/Horror_%s-512x512.png"
OUT = "client/skins/morkborg/%s.png"
S = 256  # the textures repeat after this many pixels


class Tex:
    def __init__(self, name):
        self.p = Image.open(SRC % name).convert("RGBA").resize((S, S), Image.LANCZOS).load()
        self.g = [[sum(c * k for c, k in zip(self.p[x, y], (0.3, 0.59, 0.11))) / 255 for x in range(S)] for y in range(S)]
        flat = [v for row in self.g for v in row]
        self.lo, self.hi, self.mean = min(flat), max(flat), sum(flat) / len(flat)

    def rgb(self, x, y, k=1.0):
        return [c / 255 * k for c in self.p[x % S, y % S][:3]]

    def alpha(self, x, y):
        return self.p[x % S, y % S][3] / 255

    def tint(self, x, y, color, contrast=1.0):
        g = 1 + (self.g[y % S][x % S] / self.mean - 1) * contrast
        return [g * c for c in color]

    def bump(self, x, y):
        return (self.g[y % S][x % S] - self.lo) / (self.hi - self.lo)


SOOT, SULPHUR, RUST, GRIME, WORN = (Tex(n) for n in ("Misc_02", "Wall_06", "Metal_04", "Stain_14", "Metal_14"))
YELLOW, BLACK, DARK = (0.93, 0.79, 0.07), (0.085, 0.078, 0.05), (0.17, 0.15, 0.08)
clamp = lambda v: max(0.0, min(1.0, v))


def soot(color, off=0, contrast=0.8):
    return lambda x, y: SOOT.tint(x + off, y + off, color, contrast)


def sulphur(off=0, dirt=0.4, contrast=1.0):
    def at(x, y):
        a = 1 - GRIME.alpha(x + off, y + off) * dirt
        return [c * a for c in SULPHUR.tint(x + off, y + off, YELLOW, contrast)]
    return at


def rust(k=1.15, off=0):
    return lambda x, y: RUST.rgb(x + off, y + off, k)


def plate(name, w, h, fill, edge=None, width=3.0, rough=5.0, opacity=1.0, round_=False, hollow=False):
    """A sheet of `fill` with an edge of `edge`; the texture's own bumps eat into both."""
    im = Image.new("RGBA", (w, h))
    px = im.load()
    for y in range(h):
        for x in range(w):
            if round_:
                d = min(w, h) / 2 - hypot(x + 0.5 - w / 2, y + 0.5 - h / 2)
            else:
                d = min(x + 0.5, w - x - 0.5, y + 0.5, h - y - 0.5)
            d -= WORN.bump(x + 31, y + 31) * rough
            k = 1 - clamp(d - width) if edge else 0.0
            rgb = [(f * (1 - k) + e * k) for f, e in zip(fill(x, y), edge(x, y) if edge else (0, 0, 0))]
            a = clamp(d) * (k if hollow else max(opacity, k))
            px[x, y] = tuple(int(clamp(v) * 255 + 0.5) for v in rgb + [a])
    im.save(OUT % name, optimize=True)


# Windows: the middle repeats without a seam (256 + two margins of 16).
plate("window", S + 32, S + 32, soot(BLACK, -16, 0.55), sulphur(0, 0.6), 2.0, 6.0, 0.97)
plate("button", 128, 64, soot(DARK, 40, 0.7), lambda x, y: RUST.tint(x, y, (0.45, 0.38, 0.1)), 1.5, 3.0)
plate("button_off", 128, 64, soot(BLACK, 40, 0.7), lambda x, y: RUST.tint(x, y, (0.2, 0.18, 0.1)), 1.5, 3.0, 0.6)
plate("button_on", 128, 64, sulphur(60, 0.35), None, 0, 4.0)
plate("slot", 128, 96, soot(BLACK, 90), rust(), 3.0, 5.0, 0.9)
plate("slot_empty", 128, 96, soot(BLACK, 90), rust(0.7), 1.5, 5.0, 0.35)
plate("slot_on", 128, 96, sulphur(20, 0.5), None, 0, 6.0)
# Your health: a rust ring, soot inside, sulphur rising in it.
plate("health_empty", 160, 160, soot(BLACK, 10), None, 0, 6.0, 0.92, True)
plate("health_full", 160, 160, sulphur(90, 0.7, 1.4), None, 0, 6.0, 1, True)
plate("health_ring", 160, 160, rust(1.2, 70), rust(1.2, 70), 9.0, 6.0, 1, True, True)
plate("dot_on", 48, 48, sulphur(60, 0.3), rust(0.5), 4.0, 6.0, 1, True)
plate("dot_off", 48, 48, soot(BLACK), rust(0.8), 4.0, 6.0, 0.7, True)
