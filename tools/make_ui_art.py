"""Draws Knuckledust's cartoon interface art: frames for windows and buttons, and an icon sheet.

Everything is made from scratch here: each frame is a chunky slab (a chamfered face lit at its
top-left rim and shaded at its bottom-right one, a darker side showing below it, a thick navy
outline round both), and each icon is a vector glyph filled with a glossy two-tone colour inside
a thick navy outline with a hard shadow underneath. Nothing is traced or sampled. Everything is
drawn at 4x and averaged down, so every edge is antialiased.

    python3 tools/make_ui_art.py OUT_DIR [--upload] [--luau PATH]

writes OUT_DIR/<Frame>.png for every frame (Panel, PanelFrame, Button, ButtonDown, ButtonHot, Go,
GoHot, Bad, BadHot, Tile, TileHot, Card, Rarity, Burst, Round, Bar, Inset, Rivet, Header),
OUT_DIR/Icons.png (the icon sheet, 128 px cells) and OUT_DIR/preview.png (everything 9-sliced
the way Roblox draws it, for checking by eye).

--upload    uploads every PNG whose bytes changed since the last run as a Decal owned by the
            game's group (Open Cloud; key in the ROBLOX_API_KEY environment variable), waits for
            the image behind each decal to pass moderation, and records the image ids in
            OUT_DIR/manifest.json. Only ids that were seen downloading as a PNG are recorded.
--luau PATH writes the Luau module (src/client/UIAssets.luau) from OUT_DIR/manifest.json; a frame
            or icon whose upload never finished gets "" so the interface falls back to plain
            frames and text.

Same script, same pixels (nothing random). Needs numpy, scipy, Pillow.
"""

import gzip
import hashlib
import json
import os
import re
import sys
import textwrap
import time
import urllib.error
import urllib.request
import uuid

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage

SS = 4  # supersampling: everything is drawn at 4x and averaged down
GROUP_ID = "1104976471"
API = "https://apis.roblox.com"

NAVY = np.array([16, 24, 46]) / 255  # the thick outline round every frame and icon
WHITE = np.array([1.0, 1.0, 1.0])
LIGHT2 = np.array([-0.55, -0.83])  # (in the picture plane) rims facing up and left catch the light
LIGHT2 = LIGHT2 / np.linalg.norm(LIGHT2)


def rgb8(*c):
    return np.array(c, dtype=np.float64) / 255


# Geometry on the supersampled grid (all lengths in final pixels) ----------------------------

def grid(w, h):
    ys, xs = np.mgrid[0 : h * SS, 0 : w * SS].astype(np.float64)
    return (xs + 0.5) / SS, (ys + 0.5) / SS


def blur(a, sigma_px):
    return ndimage.gaussian_filter(a, sigma_px * SS, mode="nearest")


def chamfer_pts(x0, y0, x1, y1, tl, br, tr=0.0, bl=0.0):
    """A box with its top-left and bottom-right corners cut off at 45 degrees (the cartoon slab)."""
    return [(x0 + tl, y0), (x1 - tr, y0), (x1, y0 + tr), (x1, y1 - br), (x1 - br, y1), (x0 + bl, y1),
            (x0, y1 - bl), (x0, y0 + tl)]


def poly_mask(w, h, pts, soften=0.6):
    """Coverage of a polygon (in final px) on the 4x grid, its corners eased a little."""
    img = Image.new("L", (w * SS, h * SS), 0)
    ImageDraw.Draw(img).polygon([(x * SS, y * SS) for x, y in pts], fill=255)
    a = np.asarray(img).astype(np.float64) / 255
    if soften:
        a = ndimage.gaussian_filter(a, soften * SS)
    return a > 0.5


def ellipse_mask(w, h, box):
    img = Image.new("L", (w * SS, h * SS), 0)
    ImageDraw.Draw(img).ellipse([v * SS for v in box], fill=255)
    return np.asarray(img) > 127


def dist_in(mask):
    return ndimage.distance_transform_edt(mask) / SS


def dist_out(mask):
    return ndimage.distance_transform_edt(~mask) / SS


def edge_facing(mask):
    """For each pixel, how much the nearest edge of `mask` faces the light (-1..1)."""
    d = blur(dist_in(mask) - dist_out(mask), 1.2)
    gy, gx = np.gradient(d)
    n = np.hypot(gx, gy) + 1e-9
    # (the gradient points inwards: the outward normal is its opposite)
    return (-gx / n) * LIGHT2[0] + (-gy / n) * LIGHT2[1]


def mix(a, b, t):
    t = np.asarray(t)[..., None] if np.ndim(t) else t
    return a * (1 - t) + b * t


def downsample(rgb, alpha, f=SS):
    """Averages f x f blocks with premultiplied alpha (no dark fringes) into an 8-bit RGBA image."""
    h, w = alpha.shape
    pm = rgb * alpha[..., None]
    pm = pm.reshape(h // f, f, w // f, f, 3).mean(axis=(1, 3))
    a = alpha.reshape(h // f, f, w // f, f).mean(axis=(1, 3))
    out = np.where(a[..., None] > 1e-6, pm / np.maximum(a[..., None], 1e-6), 0)
    img = np.dstack([out, a[..., None]])
    return Image.fromarray(np.round(np.clip(img, 0, 1) * 255).astype(np.uint8), "RGBA")


def over(layers, shape):
    """Composites (rgb, alpha) layers bottom to top (straight alpha)."""
    rgb = np.zeros(shape + (3,))
    a = np.zeros(shape)
    for col, al in layers:
        col = np.broadcast_to(col, shape + (3,))
        na = al + a * (1 - al)
        rgb = (col * al[..., None] + rgb * (a * (1 - al))[..., None]) / np.maximum(na, 1e-6)[..., None]
        a = na
    return rgb, a


# Frames -----------------------------------------------------------------------------------------

def slab(w, h, top, bottom, side, outline=7.0, depth=8.0, tl=14.0, br=14.0, margin=1.0, rim=3.5,
         pressed=False, gloss=0.14, sheen=True, shadow=0.0):
    """A chunky cartoon slab: a chamfered face (lighter at the top, with a lit rim up and left and a
    shaded one down and right), a darker side showing below it, a thick navy outline round both."""
    x, y = grid(w, h)
    m, o = margin, outline
    x0, y0, x1, y1 = m + o, m + o, w - m - o, h - m - o - depth
    if pressed:
        # (pushed in: the face sinks onto its side, which barely shows)
        y0 += depth * 0.75
        y1 += depth * 0.75
    face = poly_mask(w, h, chamfer_pts(x0, y0, x1, y1, tl, br))
    body = face.copy()
    reach = depth * (0.25 if pressed else 1.0)
    for k in np.arange(0.5, reach + 0.01, 0.5):
        body |= poly_mask(w, h, chamfer_pts(x0, y0 + k, x1, y1 + k, tl, br))
    sil_out = dist_out(body)
    outline_a = np.clip(o + 0.5 - sil_out, 0, 1) * (~body)
    # the face: a vertical gradient, a glossy upper half, the lit and shaded rims, a diagonal sheen
    t = np.clip((y - y0) / max(1.0, y1 - y0), 0, 1)
    col = mix(top, bottom, t)
    col = mix(col, WHITE, gloss * np.clip((0.5 - t) / 0.12, 0, 1))
    d = dist_in(face)
    facing = edge_facing(face)
    band = np.clip(rim + 0.5 - d, 0, 1)
    col = mix(col, WHITE, 0.42 * band * np.clip(facing * 1.6, 0, 1))
    col = mix(col, side, 0.55 * band * np.clip(-facing * 1.6, 0, 1))
    if sheen:
        u = (x - x0) + (y - y0) * 1.05
        stripe = np.clip(1 - np.abs(u - 22) / 7, 0, 1) * (u < 60)
        col = mix(col, WHITE, 0.16 * stripe)
    # the side: darker towards the bottom
    ts = np.clip((y - y1) / max(1.0, depth), 0, 1)
    side_col = mix(side, side * 0.78, ts)
    layers = []
    if shadow > 0:
        sh = ndimage.shift(body.astype(float), (3 * SS, 2 * SS), order=0)
        layers.append((NAVY, blur(sh, 1.5) * shadow))
    layers += [(NAVY, outline_a), (side_col, (body & ~face).astype(float)), (col, face.astype(float))]
    rgb, a = over(layers, body.shape)
    return downsample(rgb, a)


def draw_panel(w=256, h=256, frame_only=False):
    """The window: a bright teal slab with a thick navy outline and cut corners."""
    img = slab(w, h, rgb8(86, 196, 232), rgb8(54, 162, 210), rgb8(30, 104, 150), outline=7, depth=0,
               tl=30, br=30, rim=4.5, gloss=0.0, sheen=False)
    if frame_only:
        a = np.asarray(img).copy()
        x, y = np.mgrid[0:h, 0:w][::-1]
        inner = (x > 20) & (x < w - 20) & (y > 20) & (y < h - 20)
        a[inner, 3] = 0
        img = Image.fromarray(a, "RGBA")
    return img


BUTTONS = {
    # name: (face top, face bottom, side)
    "Button": (rgb8(120, 140, 196), rgb8(84, 104, 158), rgb8(42, 52, 94)),  # slate blue (tabs, plain)
    "ButtonHot": (rgb8(160, 238, 252), rgb8(78, 198, 236), rgb8(28, 118, 162)),  # light cyan: hover, chosen
    "Go": (rgb8(156, 236, 98), rgb8(86, 196, 58), rgb8(36, 122, 38)),  # green: buy, play, confirm
    "GoHot": (rgb8(188, 248, 132), rgb8(112, 218, 80), rgb8(44, 140, 46)),
    "Bad": (rgb8(255, 118, 100), rgb8(228, 62, 52), rgb8(130, 26, 34)),  # red: close, give up
    "BadHot": (rgb8(255, 150, 132), rgb8(244, 86, 70), rgb8(150, 34, 40)),
    "Tile": (rgb8(168, 138, 252), rgb8(116, 88, 218), rgb8(60, 40, 134)),  # purple: the HUD's rail
    "TileHot": (rgb8(198, 176, 255), rgb8(142, 114, 240), rgb8(72, 50, 150)),
}


def draw_button(name="Button", pressed=False):
    top, bottom, side = BUTTONS[name]
    return slab(128, 128, top, bottom, side, outline=7, depth=9, tl=16, br=16, pressed=pressed)


def draw_card():
    """A raised slate card for rows and tiles inside a window's well."""
    return slab(128, 128, rgb8(88, 108, 160), rgb8(66, 84, 130), rgb8(34, 42, 76), outline=6, depth=5,
                tl=14, br=14, rim=3.0, gloss=0.08)


def draw_rarity():
    """A white slab to be tinted (ImageColor3) with a rarity's colour: move cards. The navy outline
    stays dark under any tint."""
    return slab(128, 128, rgb8(255, 255, 255), rgb8(206, 206, 206), rgb8(120, 120, 120), outline=7, depth=8,
                tl=16, br=16, gloss=0.0)


def draw_burst(size=128):
    """A sunburst for the picture on a card: light rays turning about the middle, darker towards the
    corners, in a navy rim. White, to be tinted like the card. 9-sliced so the rim stays thin."""
    x, y = grid(size, size)
    o = 3.0
    face = poly_mask(size, size, chamfer_pts(o, o, size - o, size - o, 10, 10))
    outline_a = np.clip(o + 0.5 - dist_out(face), 0, 1) * (~face)
    cx, cy = size / 2, size * 0.46
    ang = np.arctan2(y - cy, x - cx)
    rays = 0.5 + 0.5 * np.cos(ang * 14)
    ray = np.clip((rays - 0.45) * 6, 0, 1)
    r = np.hypot(x - cx, y - cy) / (size * 0.7)
    base = 0.80 + 0.2 * ray
    shade = np.clip(1.06 - 0.38 * r ** 1.6, 0.55, 1)
    glow = np.clip(1 - r / 0.32, 0, 1) ** 2 * 0.25
    v = np.clip(base * shade + glow, 0, 1)
    col = np.dstack([v, v, v])
    rgb, a = over([(NAVY, outline_a), (col, face.astype(float))], face.shape)
    return downsample(rgb, a)


def draw_round(size=256):
    """A round cartoon button: a slate disc on a dark side, ringed in navy. Not sliced."""
    x, y = grid(size, size)
    o, depth, m = 12.0, 12.0, 2.0
    face = ellipse_mask(size, size, (m + o, m + o, size - m - o, size - m - o - depth))
    body = face.copy()
    for k in np.arange(0.5, depth + 0.01, 0.5):
        body |= ellipse_mask(size, size, (m + o, m + o + k, size - m - o, size - m - o - depth + k))
    outline_a = np.clip(o + 0.5 - dist_out(body), 0, 1) * (~body)
    t = np.clip((y - m - o) / (size - 2 * m - 2 * o - depth), 0, 1)
    col = mix(rgb8(126, 148, 204), rgb8(80, 100, 156), t)
    col = mix(col, WHITE, 0.14 * np.clip((0.48 - t) / 0.1, 0, 1))
    d = dist_in(face)
    facing = edge_facing(face)
    band = np.clip(7 + 0.5 - d, 0, 1)
    col = mix(col, WHITE, 0.42 * band * np.clip(facing * 1.6, 0, 1))
    col = mix(col, rgb8(42, 52, 94), 0.55 * band * np.clip(-facing * 1.6, 0, 1))
    rgb, a = over([(NAVY, outline_a), (rgb8(42, 52, 94), (body & ~face).astype(float)),
                   (col, face.astype(float))], body.shape)
    return downsample(rgb, a)


def draw_bar(w=512, h=128):
    """A long green bar button (play, big confirm)."""
    top, bottom, side = BUTTONS["Go"]
    return slab(w, h, top, bottom, side, outline=8, depth=12, tl=26, br=26, rim=4)


def draw_inset(w=64, h=64):
    """A dark navy well, shaded at the top as if cut in: slots, text boxes, tracks, lists."""
    x, y = grid(w, h)
    o, m = 2.5, 0.5
    x0, y0, x1, y1 = m + o, m + o, w - m - o, h - m - o
    face = poly_mask(w, h, chamfer_pts(x0, y0, x1, y1, 7, 7))
    outline_a = np.clip(o + 0.5 - dist_out(face), 0, 1) * (~face)
    t = np.clip((y - y0) / (y1 - y0), 0, 1)
    col = mix(rgb8(16, 28, 50), rgb8(24, 40, 66), t)
    d = dist_in(face)
    facing = edge_facing(face)
    # (in a hollow the light falls the other way: the far rim is lit, the near one shaded)
    col = mix(col, rgb8(6, 10, 22), 0.7 * np.clip(4.5 - d, 0, 1) / 4 * np.clip(facing * 1.6, 0, 1))
    col = mix(col, rgb8(70, 116, 160), 0.55 * np.clip(2.0 - d, 0, 1) * np.clip(-facing * 1.6, 0, 1))
    rgb, a = over([(rgb8(8, 12, 26), outline_a), (col, face.astype(float))], face.shape)
    return downsample(rgb, a)


def draw_rivet(size=32):
    """A small round knob (slider handles): white, navy ring. Not sliced."""
    x, y = grid(size, size)
    o, m = 3.0, 1.0
    face = ellipse_mask(size, size, (m + o, m + o, size - m - o, size - m - o - 2))
    body = face | ellipse_mask(size, size, (m + o, m + o + 2, size - m - o, size - m - o))
    outline_a = np.clip(o + 0.5 - dist_out(body), 0, 1) * (~body)
    t = np.clip((y - m - o) / (size - 2 * m - 2 * o), 0, 1)
    col = mix(rgb8(255, 255, 255), rgb8(206, 216, 236), t)
    rgb, a = over([(NAVY, outline_a), (rgb8(120, 134, 170), (body & ~face).astype(float)),
                   (col, face.astype(float))], body.shape)
    return downsample(rgb, a)


def draw_header(w=512, h=96):
    """A title banner: deep teal, navy outline, cut ends."""
    return slab(w, h, rgb8(44, 140, 186), rgb8(30, 108, 152), rgb8(18, 70, 108), outline=6, depth=6,
                tl=20, br=20, rim=3.5, gloss=0.06, sheen=False)


# How each frame is cut for 9-slicing (Rect: left, top, right, bottom of the stretchy middle)
FRAMES = {
    "Panel": (lambda: draw_panel(), (72, 72, 184, 184)),
    "PanelFrame": (lambda: draw_panel(frame_only=True), (72, 72, 184, 184)),
    "Button": (lambda: draw_button("Button"), (32, 32, 96, 96)),
    "ButtonDown": (lambda: draw_button("Button", pressed=True), (32, 32, 96, 96)),
    "ButtonHot": (lambda: draw_button("ButtonHot"), (32, 32, 96, 96)),
    "Go": (lambda: draw_button("Go"), (32, 32, 96, 96)),
    "GoHot": (lambda: draw_button("GoHot"), (32, 32, 96, 96)),
    "Bad": (lambda: draw_button("Bad"), (32, 32, 96, 96)),
    "BadHot": (lambda: draw_button("BadHot"), (32, 32, 96, 96)),
    "Tile": (lambda: draw_button("Tile"), (32, 32, 96, 96)),
    "TileHot": (lambda: draw_button("TileHot"), (32, 32, 96, 96)),
    "Card": (lambda: draw_card(), (32, 32, 96, 96)),
    "Rarity": (lambda: draw_rarity(), (32, 32, 96, 96)),
    "Burst": (lambda: draw_burst(), (16, 16, 112, 112)),
    "Round": (lambda: draw_round(), (0, 0, 0, 0)),
    "Bar": (lambda: draw_bar(), (112, 48, 400, 80)),
    "Inset": (lambda: draw_inset(), (16, 16, 48, 48)),
    "Rivet": (lambda: draw_rivet(), (0, 0, 0, 0)),
    "Header": (lambda: draw_header(), (96, 40, 416, 56)),
}

# What each frame is for, written into the Luau module
FRAME_NOTES = {
    "Panel": "Window body: bright teal with a 7 px navy outline and the top-left and bottom-right "
    "corners cut. Corners are 72 px: SliceScale 0.8-1 for windows, 0.4-0.6 for smaller panels.",
    "PanelFrame": "The Panel with a see-through middle, to lay over an existing frame.",
    "Button": "Slate-blue slab with a dark side below: plain buttons and tabs. Corners are 32 px: "
    "SliceScale 0.5 under ~72 px, 0.3 under ~40.",
    "ButtonDown": "Button pressed in (same size and slice as Button: swap Image on press).",
    "ButtonHot": "Light cyan Button: hover, gamepad selection and the chosen tab.",
    "Go": "Green Button: buying, playing, confirming (GoHot under the mouse).",
    "GoHot": "Go, lit.",
    "Bad": "Red Button: closing and giving up (BadHot under the mouse).",
    "BadHot": "Bad, lit.",
    "Tile": "Purple Button: the HUD's icon rail (TileHot under the mouse).",
    "TileHot": "Tile, lit.",
    "Card": "Raised slate card for rows and tiles in a window's well. Corners are 32 px.",
    "Rarity": "White Button to tint (ImageColor3) with a rarity's colour: move cards.",
    "Burst": "White sunburst picture well in a thin navy rim, tinted like its card. Corners are 16 px.",
    "Round": "Round slate button ringed in navy. Not sliced: ScaleType Fit.",
    "Bar": "Long green bar button; only the middle stretches. SliceScale 0.5 at 64 px tall.",
    "Inset": "Dark navy well, shaded as if cut in: slots, text boxes, progress tracks, lists. "
    "SliceScale 0.5 under ~32 px.",
    "Rivet": "A small round white knob with a navy ring (slider handles). Not sliced.",
    "Header": "Deep teal title banner with cut ends; only the middle stretches. SliceScale 0.5 at "
    "48 px tall.",
}

# Icons ------------------------------------------------------------------------------------------

CELL = 128
COLS = 8
FONT_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"


class Glyph:
    """Draws a glyph in a 0..100 box (y down) on a 4x canvas; fills add metal, cut_* remove it.

    place(scale, dx, dy) moves and shrinks what is drawn next (for icons built from others)."""

    def __init__(self):
        self.n = CELL * SS
        self.img = Image.new("L", (self.n, self.n), 0)
        self.d = ImageDraw.Draw(self.img)
        self.place()

    def place(self, scale=1.0, dx=0.0, dy=0.0):
        self.s, self.dx, self.dy = scale, dx, dy

    def px(self, u):
        return (12 + 0.94 * (u * self.s + self.dx)) * SS

    def py(self, u):
        return (12 + 0.94 * (u * self.s + self.dy)) * SS

    def pt(self, x, y):
        return (self.px(x), self.py(y))

    def w(self, u):
        return 0.94 * u * self.s * SS

    def rect(self, x0, y0, x1, y1, r=0, v=255):
        box = [self.px(x0), self.py(y0), self.px(x1), self.py(y1)]
        if r > 0:
            self.d.rounded_rectangle(box, radius=self.w(r), fill=v)
        else:
            self.d.rectangle(box, fill=v)

    def ell(self, cx, cy, rx, ry=None, v=255):
        ry = rx if ry is None else ry
        self.d.ellipse([self.px(cx - rx), self.py(cy - ry), self.px(cx + rx), self.py(cy + ry)], fill=v)

    def poly(self, pts, v=255):
        self.d.polygon([self.pt(*q) for q in pts], fill=v)

    def line(self, pts, width, v=255, caps=True):
        P = [self.pt(*q) for q in pts]
        self.d.line(P, fill=v, width=int(round(self.w(width))), joint="curve")
        if caps:
            r = self.w(width) / 2
            for qx, qy in P:
                self.d.ellipse([qx - r, qy - r, qx + r, qy + r], fill=v)

    def arc(self, cx, cy, r, a0, a1, width, v=255):
        """A thick arc (degrees clockwise from 3 o'clock) whose outer edge has radius r."""
        box = [self.px(cx - r), self.py(cy - r), self.px(cx + r), self.py(cy + r)]
        self.d.arc(box, a0, a1, fill=v, width=int(round(self.w(width))))

    def text(self, s, cx, cy, size, v=255):
        f = ImageFont.truetype(FONT_BOLD, int(self.w(size)))
        self.d.text(self.pt(cx, cy), s, font=f, fill=v, anchor="mm")

    def cut_rect(self, *a, **k):
        self.rect(*a, v=0, **k)

    def cut_ell(self, *a, **k):
        self.ell(*a, v=0, **k)

    def cut_line(self, *a, **k):
        self.line(*a, v=0, **k)

    def cut_poly(self, *a, **k):
        self.poly(*a, v=0, **k)

    def rotated(self, angle, fn):
        """Draws fn on its own layer, turned angle degrees anticlockwise about the box's middle."""
        sub = Glyph()
        sub.place(self.s, self.dx, self.dy)
        fn(sub)
        turned = sub.img.rotate(angle, resample=Image.BICUBIC, center=self.pt(50, 50))
        self.img = Image.fromarray(np.maximum(np.asarray(self.img), np.asarray(turned)))
        self.d = ImageDraw.Draw(self.img)


def fist(g):
    """A clenched fist from the front: four knuckles, the thumb across them, a wrist cuff."""
    for i in range(4):
        x0 = 16 + 17 * i
        g.rect(x0, 14 if i in (1, 2) else 18, x0 + 17, 56, r=8)
    g.rect(18, 40, 84, 84, r=13)
    for i in range(1, 4):
        g.cut_rect(16 + 17 * i - 1.4, 26, 16 + 17 * i + 1.4, 48)
    g.cut_rect(10, 46, 66, 68, r=11)
    g.rect(13, 49, 63, 65, r=8)
    g.rect(28, 84, 74, 98, r=4)
    g.cut_rect(26, 81.5, 76, 84.5)


def g_menu(g):
    for y in (18, 43, 68):
        g.rect(10, y, 90, y + 15, r=7)


def g_moves(g):
    fist(g)


def g_training(g):
    g.rect(30, 44, 70, 56, r=3)
    for x0, x1, y0, y1 in ((19, 31, 16, 84), (69, 81, 16, 84), (5, 17, 27, 73), (83, 95, 27, 73)):
        g.rect(x0, y0, x1, y1, r=4)


def g_arena(g):
    """A boxing ring seen from above a corner: four posts, two ropes a side, the canvas."""
    top, right, bottom, left = (50, 40), (96, 62), (50, 84), (4, 62)
    up = 34
    # the back post and ropes first: the front ones are cut free of them as they're drawn
    g.rect(top[0] - 3.5, top[1] - up, top[0] + 3.5, top[1], r=2)
    for a, b in ((left, top), (top, right)):
        for k in (up - 4, up - 18):
            g.line([(a[0], a[1] - k), (b[0], b[1] - k)], 4.5)
    g.cut_poly([(50, 37), (100, 62), (100, 74), (50, 98), (0, 74), (0, 62)])
    g.poly([top, right, (96, 71), (50, 93), (4, 71), left])
    g.cut_line([left, bottom, right], 3, caps=False)
    for x, y in (left, right, bottom):
        g.cut_rect(x - 6.5, y - up - 4, x + 6.5, y + 2, r=3)
        g.rect(x - 4, y - up, x + 4, y, r=2)
        g.ell(x, y - up, 5.5)
    for a, b in ((left, bottom), (bottom, right)):
        for k in (up - 4, up - 18):
            g.cut_line([(a[0] + 5, a[1] - k), (b[0] - 5, b[1] - k)], 9, caps=False)
            g.line([(a[0] + 3, a[1] - k), (b[0] - 3, b[1] - k)], 5)


def g_controls(g):
    g.rect(8, 26, 92, 62, r=18)
    g.ell(25, 62, 17, 20)
    g.ell(75, 62, 17, 20)
    g.cut_ell(50, 82, 20, 16)
    g.cut_rect(18, 41, 38, 49, r=1.5)
    g.cut_rect(24, 35, 32, 55, r=1.5)
    g.cut_ell(68, 49, 5.2)
    g.cut_ell(80, 39, 5.2)
    g.cut_rect(44, 36, 56, 41, r=2)


def g_admin(g):
    def wrench(s):
        s.rect(34, 43, 98, 57, r=7)
        s.ell(24, 50, 22)
        s.cut_rect(-6, 42, 22, 58, r=2)
        s.cut_ell(90, 50, 3.5)

    g.rotated(-40, wrench)


def g_build(g):
    def die(s):
        s.rect(12, 12, 88, 88, r=15)
        for qx, qy in ((31, 31), (69, 31), (50, 50), (31, 69), (69, 69)):
            s.cut_ell(qx, qy, 8)

    g.rotated(14, die)


def g_shop(g):
    g.line([(2, 14), (16, 14), (28, 70), (86, 70)], 7)
    g.poly([(20, 24), (96, 24), (85, 60), (27, 60)])
    for x0, x1 in ((27, 44), (48, 65), (69, 86)):
        g.cut_poly([(x0, 30), (x1 + 2, 30), (x1, 40), (x0 + 1, 40)])
        g.cut_poly([(x0 + 1.5, 45), (x1, 45), (x1 - 1, 54), (x0 + 3, 54)])
    g.ell(36, 84, 9)
    g.ell(78, 84, 9)


def g_codes(g):
    g.rect(16, 48, 84, 96, r=4)
    g.rect(10, 34, 90, 50, r=4)
    g.cut_rect(10, 49, 90, 52)
    for x in (42, 58):
        g.cut_rect(x - 1.5, 34, x + 1.5, 96)
    for sx in (-1, 1):
        g.ell(50 + sx * 17, 22, 15, 10)
        g.cut_ell(50 + sx * 17, 22, 7, 4)
    g.ell(50, 29, 8)


def g_close(g):
    g.line([(16, 16), (84, 84)], 21)
    g.line([(84, 16), (16, 84)], 21)


def arrow(g, flip):
    pts = [(4, 50), (46, 10), (46, 33), (94, 33), (94, 67), (46, 67), (46, 90)]
    if flip:
        pts = [(100 - qx, qy) for qx, qy in pts]
    g.poly(pts)


def g_back(g):
    arrow(g, False)


def g_next(g):
    arrow(g, True)


def g_punch(g):
    # the fist, a little smaller and pushed right, with speed lines trailing behind it
    g.place(0.8, 22, 8)
    fist(g)
    g.place()
    for y, x0, x1 in ((24, 0, 22), (46, -4, 24), (68, 0, 22)):
        g.line([(x0 + 4, y), (x1, y)], 8)


def g_kick(g):
    g.rect(28, 4, 58, 64, r=5)
    g.poly([(28, 52), (58, 50), (80, 58), (92, 70), (92, 86), (28, 86)])
    g.ell(82, 74, 12)
    g.rect(28, 76, 94, 92, r=4)
    g.cut_rect(26, 74, 96, 77)
    g.cut_rect(26, 16, 60, 19)
    for yy in (28, 38, 48):
        g.cut_line([(46, yy), (58, yy - 3)], 3, caps=False)
    for y, x0 in ((30, 4), (46, 0), (62, 4)):
        g.line([(x0 + 4, y), (x0 + 16, y)], 6)


def g_grab(g):
    g.rect(22, 46, 78, 96, r=16)
    for x0, y0 in ((22, 16), (36, 6), (50, 8), (64, 18)):
        g.rect(x0, y0, x0 + 12.5, 60, r=6)
    g.line([(28, 74), (6, 44)], 13)
    for x in (35.2, 49.2, 63.2):
        g.cut_rect(x - 1, 20, x + 1, 48)


def g_jump(g):
    g.line([(14, 50), (50, 16), (86, 50)], 16)
    g.line([(14, 84), (50, 50), (86, 84)], 16)


def g_lock(g):
    g.arc(50, 50, 38, 0, 360, 10)
    for a, b in (((50, 2), (50, 26)), ((50, 74), (50, 98)), ((2, 50), (26, 50)), ((74, 50), (98, 50))):
        g.line([a, b], 9)
    g.ell(50, 50, 7)


def g_run(g):
    g.line([(14, 16), (46, 50), (14, 84)], 16)
    g.line([(50, 16), (82, 50), (50, 84)], 16)


def g_crouch(g):
    g.line([(14, 20), (50, 54), (86, 20)], 16)
    g.rect(8, 72, 92, 90, r=8)


def g_respawn(g):
    r, wid, cy = 38, 15, 52
    a0, a1 = -48, 210
    g.arc(50, cy, r, a0, a1, wid)
    rc = r - wid / 2
    b = np.radians(a1)
    g.ell(50 + rc * np.cos(b), cy + rc * np.sin(b), wid / 2)
    # the arrowhead carries on round the circle (anticlockwise on screen) from the a0 end
    a = np.radians(a0)
    ex, ey = 50 + rc * np.cos(a), cy + rc * np.sin(a)
    tx, ty = np.sin(a), -np.cos(a)
    nx, ny = np.cos(a), np.sin(a)
    g.poly([(ex + nx * 17, ey + ny * 17), (ex - nx * 17, ey - ny * 17), (ex + tx * 18, ey + ty * 18)])


def g_giveup(g):
    g.rect(12, 10, 21, 98, r=3)
    g.ell(16.5, 8, 7.5)
    xs = np.linspace(21, 94, 24)
    top = [(qx, 14 + 6 * np.sin((qx - 21) / 73 * 2 * np.pi)) for qx in xs]
    bot = [(qx, 60 + 6 * np.sin((qx - 21) / 73 * 2 * np.pi)) for qx in xs[::-1]]
    g.poly(top + bot)


def g_taunt(g):
    g.ell(52, 42, 45, 35)
    g.poly([(26, 62), (8, 96), (50, 72)])
    g.cut_rect(46, 17, 58, 50, r=5.5)
    g.cut_ell(52, 62, 6.5)


def g_spin(g):
    g.rect(6, 22, 78, 96, r=9)
    g.rect(14, 8, 70, 24, r=5)
    g.cut_rect(10, 21.5, 74, 24.5)
    for x0 in (13, 35, 57):
        g.cut_rect(x0, 38, x0 + 15, 76, r=3)
        g.rect(x0 + 3, 52, x0 + 12, 62, r=2)
    g.line([(78, 64), (93, 64), (93, 30)], 7)
    g.ell(93, 24, 8)


def g_help(g):
    g.text("?", 50, 53, 110)


def g_coin(g):
    g.ell(50, 50, 46)
    g.arc(50, 50, 37, 0, 360, 3.4, v=0)
    g.text("$", 50, 52, 58, v=0)


def star_pts(cx, cy, ro, ri, n=5, rot=-90):
    pts = []
    for i in range(n * 2):
        r = ro if i % 2 == 0 else ri
        a = np.radians(rot + i * 180 / n)
        pts.append((cx + r * np.cos(a), cy + r * np.sin(a)))
    return pts


def g_star(g):
    g.poly(star_pts(50, 55, 52, 23))


def g_daily(g):
    """A calendar page with its two rings and a star on today: the daily reward."""
    g.rect(8, 20, 92, 96, r=10)
    g.cut_rect(14, 37, 86, 41.5, r=2)
    for x in (31, 69):
        g.cut_rect(x - 9, 14, x + 9, 33, r=6)
        g.rect(x - 5.5, 5, x + 5.5, 29, r=5)
    g.cut_poly(star_pts(50, 70, 22, 9.5))


def g_settings(g):
    for i in range(8):
        def tooth(s):
            s.rect(41, 0, 59, 22, r=3)

        g.rotated(i * 45, tooth)
    g.ell(50, 50, 37)
    g.cut_ell(50, 50, 14)


def speaker(g):
    g.rect(4, 35, 28, 65, r=3)
    g.poly([(24, 35), (52, 10), (52, 90), (24, 65)])


def g_sound(g):
    speaker(g)
    g.arc(52, 50, 22, -50, 50, 8)
    g.arc(52, 50, 42, -50, 50, 8)


def g_mute(g):
    speaker(g)
    g.line([(64, 34), (94, 66)], 10)
    g.line([(94, 34), (64, 66)], 10)


def g_check(g):
    g.line([(10, 52), (38, 80), (92, 20)], 18)


def g_plus(g):
    g.rect(40, 6, 60, 94, r=6)
    g.rect(6, 40, 94, 60, r=6)


def g_minus(g):
    g.rect(6, 40, 94, 60, r=6)


def g_padlock(g):
    g.arc(50, 40, 27, 180, 360, 11)
    g.rect(23, 40, 34, 52)
    g.rect(66, 40, 77, 52)
    g.rect(12, 44, 88, 98, r=9)
    g.cut_ell(50, 64, 8)
    g.cut_rect(46, 64, 54, 84, r=2)


def g_trophy(g):
    g.arc(22, 30, 15, 90, 270, 7)
    g.arc(78, 30, 15, -90, 90, 7)
    g.d.chord([g.px(23), g.py(-28), g.px(77), g.py(66)], 0, 180, fill=255)
    g.rect(23, 4, 77, 20)
    g.rect(44, 60, 56, 78)
    g.rect(28, 76, 72, 87, r=3)
    g.rect(20, 87, 80, 98, r=3)


def g_play(g):
    g.poly([(20, 6), (92, 50), (20, 94)])


def g_info(g):
    g.ell(50, 50, 47)
    g.cut_ell(50, 26, 8.5)
    g.cut_rect(42.5, 40, 57.5, 80, r=4)


def g_shield(g):
    pts = [(50, 2), (92, 15), (90, 54), (73, 81), (50, 98), (27, 81), (10, 54), (8, 15)]
    g.poly(pts)
    inner = [(50, 14), (81, 24), (79.5, 52), (66.5, 73), (50, 85.5), (33.5, 73), (20.5, 52), (19, 24)]
    g.line(inner + [inner[0]], 3.2, v=0, caps=False)


def g_person(g):
    g.ell(50, 27, 21)
    g.d.chord([g.px(10), g.py(54), g.px(90), g.py(134)], 180, 360, fill=255)
    g.cut_rect(0, 94, 100, 140)


def g_bolt(g):
    g.poly([(62, 0), (14, 58), (46, 58), (34, 100), (86, 38), (54, 38), (68, 0)])


def g_eye(g):
    xs = np.linspace(0, 100, 40)
    top = [(qx, 50 - 34 * np.sin(np.pi * qx / 100) ** 0.9) for qx in xs]
    bot = [(qx, 50 + 34 * np.sin(np.pi * qx / 100) ** 0.9) for qx in xs[::-1]]
    g.poly(top + bot)
    g.cut_ell(50, 50, 22)
    g.ell(50, 50, 13.5)


# (name, draw, fill enclosed holes with the outline colour)
ICONS = [
    ("Menu", g_menu, True),
    ("Moves", g_moves, True),
    ("Training", g_training, True),
    ("Arena", g_arena, True),
    ("Controls", g_controls, True),
    ("Admin", g_admin, True),
    ("Build", g_build, True),
    ("Shop", g_shop, True),
    ("Codes", g_codes, True),
    ("Close", g_close, True),
    ("Back", g_back, True),
    ("Next", g_next, True),
    ("Punch", g_punch, True),
    ("Kick", g_kick, True),
    ("Grab", g_grab, True),
    ("Jump", g_jump, True),
    ("Lock", g_lock, False),
    ("Run", g_run, True),
    ("Crouch", g_crouch, True),
    ("Respawn", g_respawn, True),
    ("GiveUp", g_giveup, True),
    ("Taunt", g_taunt, True),
    ("Spin", g_spin, True),
    ("Help", g_help, True),
    ("Coin", g_coin, True),
    ("Star", g_star, True),
    ("Daily", g_daily, True),
    ("Settings", g_settings, True),
    ("Sound", g_sound, True),
    ("Mute", g_mute, True),
    ("Check", g_check, True),
    ("Plus", g_plus, True),
    ("Minus", g_minus, True),
    ("Padlock", g_padlock, True),
    ("Trophy", g_trophy, True),
    ("Play", g_play, True),
    ("Info", g_info, True),
    ("Shield", g_shield, True),
    ("Person", g_person, True),
    ("Bolt", g_bolt, True),
    ("Eye", g_eye, True),
]


# Each icon's colour, top to bottom of the glyph (cut-outs and details show the navy outline)
WHITE_ICON = (rgb8(255, 255, 255), rgb8(196, 212, 236))
GOLD = (rgb8(255, 232, 92), rgb8(246, 160, 28))
ORANGE = (rgb8(255, 196, 104), rgb8(240, 126, 44))
SKIN = (rgb8(255, 214, 160), rgb8(236, 152, 92))
CYAN = (rgb8(150, 238, 255), rgb8(40, 172, 232))
GREEN = (rgb8(170, 244, 110), rgb8(66, 186, 56))
RED = (rgb8(255, 132, 112), rgb8(226, 56, 50))
PINK = (rgb8(255, 150, 232), rgb8(196, 70, 206))
PURPLE = (rgb8(196, 170, 255), rgb8(128, 92, 232))
BLUE = (rgb8(140, 196, 255), rgb8(56, 116, 236))
STEELY = (rgb8(226, 234, 246), rgb8(140, 158, 190))
ICON_COLORS = {
    "Menu": WHITE_ICON, "Moves": ORANGE, "Training": RED, "Arena": GOLD, "Controls": WHITE_ICON,
    "Admin": STEELY, "Build": WHITE_ICON, "Shop": GREEN, "Codes": PINK, "Close": WHITE_ICON,
    "Back": WHITE_ICON, "Next": WHITE_ICON, "Punch": ORANGE, "Kick": ORANGE, "Grab": SKIN,
    "Jump": CYAN, "Lock": RED, "Run": CYAN, "Crouch": CYAN, "Respawn": GREEN, "GiveUp": WHITE_ICON,
    "Taunt": GOLD, "Spin": PINK, "Help": WHITE_ICON, "Coin": GOLD, "Star": GOLD, "Daily": GOLD,
    "Settings": STEELY,
    "Sound": WHITE_ICON, "Mute": WHITE_ICON, "Check": GREEN, "Plus": GREEN, "Minus": RED,
    "Padlock": GOLD, "Trophy": GOLD, "Play": GREEN, "Info": CYAN, "Shield": BLUE, "Person": WHITE_ICON,
    "Bolt": GOLD, "Eye": WHITE_ICON,
}
ICON_OUTLINE = 6.0  # px of navy round each glyph


def stamp(draw, fill_holes, colors=WHITE_ICON):
    """Turns a glyph's shape into a cartoon icon: a glossy two-tone fill, a lit rim up and left, a
    thick navy outline (filling small enclosed holes, so cut-outs read as navy detail) and a hard
    navy shadow underneath."""
    g = Glyph()
    draw(g)
    raw = np.asarray(g.img).astype(np.float64) / 255
    # round off sharp corners a touch (the cuts are wide enough to survive it)
    m = ndimage.gaussian_filter(raw, 0.7 * SS) > 0.5
    sil = ndimage.binary_fill_holes(m) if fill_holes else m
    outline = np.clip(ICON_OUTLINE * SS + 0.5 - ndimage.distance_transform_edt(~sil), 0, 1)
    n = g.n
    rows = np.where(m.any(axis=1))[0]
    y0, y1 = (rows[0], rows[-1]) if len(rows) else (0, n)
    yy = np.arange(n)[:, None].astype(np.float64)
    t = np.clip((yy - y0) / max(1, y1 - y0), 0, 1)
    top, bottom = colors
    col = mix(top, bottom, np.broadcast_to(t, (n, n)))
    col = mix(col, WHITE, 0.16 * np.broadcast_to(np.clip((0.45 - t) / 0.1, 0, 1), (n, n)))
    d = ndimage.distance_transform_edt(m) / SS
    facing = edge_facing(m)
    band = np.clip(3.2 + 0.5 - d, 0, 1)
    col = mix(col, WHITE, 0.5 * band * np.clip(facing * 1.6, 0, 1))
    col = mix(col, bottom * 0.7, 0.45 * band * np.clip(-facing * 1.6, 0, 1))
    fill_a = m.astype(float)
    shape = np.maximum(outline, fill_a)
    sh = ndimage.shift(shape, (4.0 * SS, 1.5 * SS), order=0, mode="constant") * 0.55
    rgb, a = over([(NAVY, sh), (NAVY, outline), (col, fill_a)], (n, n))
    return downsample(rgb, a)


def draw_icons():
    rows = (len(ICONS) + COLS - 1) // COLS
    sheet = Image.new("RGBA", (COLS * CELL, rows * CELL), (0, 0, 0, 0))
    cells = {}
    for i, (name, fn, holes) in enumerate(ICONS):
        cx, cy = (i % COLS) * CELL, (i // COLS) * CELL
        sheet.paste(stamp(fn, holes, ICON_COLORS.get(name, WHITE_ICON)), (cx, cy))
        cells[name] = (cx, cy)
    return sheet, cells


# Preview: everything 9-sliced the way Roblox draws it ----------------------------------------

def nine(img, rect, size, scale=1.0):
    l, t, r, b = rect
    W, H = img.size
    tw, th = size
    if (l, t, r, b) == (0, 0, 0, 0):
        return img.resize((tw, th), Image.LANCZOS)
    xs = [0, l, r, W]
    ys = [0, t, b, H]
    dx = [0, round(l * scale), tw - round((W - r) * scale), tw]
    dy = [0, round(t * scale), th - round((H - b) * scale), th]
    out = Image.new("RGBA", (tw, th), (0, 0, 0, 0))
    for i in range(3):
        for j in range(3):
            src = img.crop((xs[i], ys[j], xs[i + 1], ys[j + 1]))
            w, h = dx[i + 1] - dx[i], dy[j + 1] - dy[j]
            if w > 0 and h > 0 and src.size[0] > 0 and src.size[1] > 0:
                out.paste(src.resize((w, h), Image.LANCZOS), (dx[i], dy[j]))
    return out


def preview(frames, sheet, cells, path):
    W, H = 1500, 1180
    bg = np.zeros((H, W, 4), np.uint8)
    yy = np.linspace(0, 1, H)[:, None]
    bg[..., 0] = (92 - 30 * yy).astype(np.uint8)
    bg[..., 1] = (104 - 34 * yy).astype(np.uint8)
    bg[..., 2] = (132 - 40 * yy).astype(np.uint8)
    bg[..., 3] = 255
    canvas = Image.fromarray(bg, "RGBA")

    def put(img, x, y):
        canvas.alpha_composite(img, (x, y))

    def icon(name, px):
        cx, cy = cells[name]
        return sheet.crop((cx, cy, cx + CELL, cy + CELL)).resize((px, px), Image.LANCZOS)

    f = {k: v[0] for k, v in frames.items()}
    r = {k: v[1] for k, v in frames.items()}
    font = ImageFont.truetype(FONT_BOLD, 22)
    small = ImageFont.truetype(FONT_BOLD, 15)
    d = ImageDraw.Draw(canvas)

    def label(x, y, s, fnt=font):
        d.text((x, y), s, font=fnt, fill=(255, 255, 255), anchor="mm", stroke_width=3, stroke_fill=(16, 24, 46))

    # a window: panel, header, a well with a progress bar, buttons in every state
    put(nine(f["Panel"], r["Panel"], (600, 400), 0.8), 20, 20)
    put(nine(f["Header"], r["Header"], (420, 48), 0.5), 110, 36)
    label(320, 58, "KNUCKLEDUST")
    put(nine(f["Inset"], r["Inset"], (520, 40), 0.5), 60, 104)
    put(nine(f["Inset"], r["Inset"], (300, 22), 0.35), 60, 160)
    fillbar = Image.new("RGBA", (180, 12), (255, 196, 40, 255))
    put(fillbar, 64, 165)
    x = 60
    for name in ("Button", "ButtonDown", "ButtonHot"):
        put(nine(f[name], r[name], (88, 88), 0.75), x, 200)
        put(icon("Punch", 56), x + 16, 212)
        x += 100
    for name in ("Tile", "TileHot", "Card"):
        put(nine(f[name], r[name], (56, 56), 0.45), x, 216)
        put(icon("Moves", 36), x + 10, 222)
        x += 66
    put(nine(f["Bar"], r["Bar"], (300, 64), 0.5), 60, 310)
    label(210, 336, "PLAY")
    x = 380
    for name in ("Go", "Bad"):
        put(nine(f[name], r[name], (100, 48), 0.4), x, 316)
        label(x + 50, 336, "BUY" if name == "Go" else "QUIT", small)
        x += 112

    # loose parts on the right
    put(f["Round"].resize((150, 150), Image.LANCZOS), 650, 30)
    put(icon("Respawn", 80), 685, 58)
    put(f["Round"].resize((84, 84), Image.LANCZOS), 820, 40)
    put(icon("Punch", 52), 836, 52)
    put(f["Rivet"], 930, 50)
    put(nine(f["PanelFrame"], r["PanelFrame"], (220, 150), 0.6), 1000, 30)
    for i, name in enumerate(("Button", "ButtonHot", "Go", "GoHot", "Bad", "BadHot", "Tile", "TileHot")):
        bx, by = 650 + (i % 4) * 160, 200 + (i // 4) * 70
        put(nine(f[name], r[name], (150, 56), 0.5), bx, by)
        label(bx + 75, by + 26, name.upper(), small)
    put(nine(f["Card"], r["Card"], (300, 80), 0.5), 650, 350)
    def tinted(img, tint):
        a = np.asarray(img).astype(float)
        a[..., :3] *= np.array(tint) / 255
        return Image.fromarray(a.astype(np.uint8))

    for i, tint in enumerate(((190, 190, 196), (80, 160, 255), (190, 90, 255), (255, 186, 48))):
        bx, by = 1000 + i * 96, 330
        put(tinted(nine(f["Rarity"], r["Rarity"], (84, 100), 0.45), tint), bx, by)
        put(tinted(nine(f["Burst"], r["Burst"], (66, 62), 0.5), tint), bx + 9, by + 9)
        put(icon("Punch", 44), bx + 20, by + 18)
        label(bx + 42, by + 82, "Jab", small)
    put(nine(f["Inset"], r["Inset"], (200, 120)), 1250, 30)

    # every icon at 48 px on a 64 px button, then at 32 px on the panel floor
    put(nine(f["Panel"], r["Panel"], (1460, 700), 0.75), 20, 460)
    for i, (name, _, _) in enumerate(ICONS):
        col, row = i % 14, i // 14
        bx, by = 60 + col * 100, 500 + row * 118
        put(nine(f["Tile"], r["Tile"], (64, 64), 0.45), bx, by)
        put(icon(name, 48), bx + 8, by + 6)
        label(bx + 32, by + 82, name, small)
    for i, (name, _, _) in enumerate(ICONS):
        col, row = i % 20, i // 20
        put(icon(name, 32), 60 + col * 70, 1060 + row * 44)
    canvas.convert("RGB").save(path)

# Upload (Open Cloud) ------------------------------------------------------------------------

def _req(method, url, data=None, headers=None, timeout=60):
    h = {"x-api-key": os.environ.get("ROBLOX_API_KEY", "dummy")}
    h.update(headers or {})
    req = urllib.request.Request(url, data=data, headers=h, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.status, r.read()


def _fetch(url):
    # a CDN link: no API key goes with it
    with urllib.request.urlopen(url, timeout=60) as r:
        body = r.read()
    if body[:2] == b"\x1f\x8b":
        body = gzip.decompress(body)
    return body


def asset_content(asset_id):
    """The bytes an asset delivers (None while it can't be fetched, e.g. still in moderation)."""
    try:
        _, body = _req("GET", f"{API}/asset-delivery-api/v1/assetId/{asset_id}")
        loc = json.loads(body).get("location")
        return _fetch(loc) if loc else None
    except (urllib.error.HTTPError, urllib.error.URLError, ValueError):
        return None


def upload_decal(name, path):
    boundary = uuid.uuid4().hex
    meta = {
        "assetType": "Decal",
        "displayName": f"KD UI {name}",
        "description": "Knuckledust interface art",
        "creationContext": {"creator": {"groupId": GROUP_ID}},
    }
    parts = [
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"request\"\r\n\r\n".encode()
        + json.dumps(meta).encode()
        + b"\r\n",
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"fileContent\"; "
        f"filename=\"{name}.png\"\r\nContent-Type: image/png\r\n\r\n".encode()
        + open(path, "rb").read()
        + b"\r\n",
        f"--{boundary}--\r\n".encode(),
    ]
    _, body = _req("POST", f"{API}/assets/v1/assets", b"".join(parts),
                   {"Content-Type": f"multipart/form-data; boundary={boundary}"})
    op = json.loads(body)["path"]
    for _ in range(60):
        _, body = _req("GET", f"{API}/assets/v1/{op}")
        res = json.loads(body)
        if res.get("done"):
            return res["response"]["assetId"]
        time.sleep(2)
    raise RuntimeError(f"upload of {name} never finished")


PNG = b"\x89PNG\r\n\x1a\n"


def image_behind(decal_id):
    """The Image id a decal shows, once that image downloads as a PNG (None until then).

    A decal delivers either the PNG itself or a tiny model whose Decal names the image."""
    body = asset_content(decal_id)
    if not body:
        return None
    if body[:8] == PNG:
        return str(decal_id)
    m = re.search(rb"(?:asset/?\?id=|rbxassetid://)(\d+)", body)
    if not m:
        return None
    img = m.group(1).decode()
    png = asset_content(img)
    return img if png and png[:8] == PNG else None


def upload_all(out_dir, names):
    path = os.path.join(out_dir, "manifest.json")
    manifest = json.load(open(path)) if os.path.exists(path) else {}

    def save():
        with open(path, "w") as fh:
            json.dump(manifest, fh, indent=1)

    for name in names:
        png = os.path.join(out_dir, f"{name}.png")
        digest = hashlib.sha256(open(png, "rb").read()).hexdigest()
        entry = manifest.get(name, {})
        if entry.get("sha256") == digest and (entry.get("image") or entry.get("decal")):
            continue
        decal = upload_decal(name, png)
        print(f"{name}: decal {decal}")
        manifest[name] = {"sha256": digest, "decal": str(decal), "image": ""}
        save()
    # moderation can take minutes: keep asking for every image still missing, backing off
    deadline = time.time() + 8 * 60
    wait = 5.0
    while True:
        missing = [n for n in names if not manifest[n].get("image")]
        for name in missing:
            img = image_behind(manifest[name]["decal"])
            if img:
                manifest[name]["image"] = img
                print(f"{name}: image {img}")
                save()
        missing = [n for n in names if not manifest[n].get("image")]
        if not missing or time.time() > deadline:
            break
        time.sleep(wait)
        wait = min(wait * 1.5, 45)
    for name in missing:
        print(f"{name}: image NOT VERIFIED (decal {manifest[name]['decal']})")
    return manifest


# The Luau module ------------------------------------------------------------------------------

def write_luau(path, manifest, frames, cells):
    def rid(name):
        img = manifest.get(name, {}).get("image", "")
        return f"rbxassetid://{img}" if img else ""

    lines = [
        "--!strict",
        "-- The cartoon interface's images: chunky outlined frames for windows, buttons and banners,",
        "-- and one sheet of icons. Drawn and uploaded by tools/make_ui_art.py, which also",
        "-- writes this file from its upload manifest (change the script, not this file). An image",
        '-- that never finished uploading is "", and SetFrame/SetIcon return false so callers can',
        "-- fall back to plain frames and text.",
        "--",
        "-- Frames are 9-sliced: ScaleType Slice, SliceCenter = slice, and SliceScale shrinks the",
        "-- corners on small elements (keep each corner under half the element's size). Every frame",
        "-- is lit from the top left and outlined in the same navy, so they all sit together.",
        "",
        "export type Slice = { image: string, slice: Rect, size: Vector2 }",
        "export type Icon = { image: string, offset: Vector2, size: Vector2 }",
        "",
        "local UIAssets = {}",
        "",
        "UIAssets.Frames = {",
    ]
    for name, (img, rect) in frames.items():
        w, h = img.size
        lines += [f"\t-- {note}" for note in textwrap.wrap(FRAME_NOTES[name], 100)]
        lines += [
            f"\t{name} = {{",
            f'\t\timage = "{rid(name)}",',
            f"\t\tslice = Rect.new({rect[0]}, {rect[1]}, {rect[2]}, {rect[3]}),",
            f"\t\tsize = Vector2.new({w}, {h}),",
            "\t},",
        ]
    lines += [
        "} :: { [string]: Slice }",
        "",
        "-- Icons share one sheet of 128 px cells: glossy coloured glyphs in a thick navy outline",
        "-- with a shadow below, on a see-through background. Drawn to read at 28-48 px.",
        "UIAssets.Icons = {",
    ]
    sheet = rid("Icons")
    for name, (cx, cy) in cells.items():
        lines.append(
            f'\t{name} = {{ image = "{sheet}", offset = Vector2.new({cx}, {cy}), '
            f"size = Vector2.new({CELL}, {CELL}) }},"
        )
    lines += [
        "} :: { [string]: Icon }",
        "",
        "-- Every image above, for ContentProvider:PreloadAsync.",
        "UIAssets.Preload = {",
    ]
    seen = set()
    for name in list(frames) + ["Icons"]:
        r = rid(name)
        if r and r not in seen:
            seen.add(r)
            lines.append(f'\t"{r}",')
    lines += [
        "} :: { string }",
        "",
        "-- Put a named icon on an image; false (and nothing changes) if there is no such icon or",
        "-- its sheet isn't uploaded.",
        "function UIAssets.SetIcon(target: ImageLabel | ImageButton, name: string): boolean",
        "\tlocal icon = UIAssets.Icons[name]",
        '\tif not icon or icon.image == "" then',
        "\t\treturn false",
        "\tend",
        "\tlocal img = target :: any",
        "\timg.Image = icon.image",
        "\timg.ImageRectOffset = icon.offset",
        "\timg.ImageRectSize = icon.size",
        "\treturn true",
        "end",
        "",
        "-- Dress an image in a named frame (9-sliced, or fitted for the unsliced Round and Rivet);",
        "-- false (and nothing changes) if there is no such frame or it isn't uploaded.",
        "function UIAssets.SetFrame(target: ImageLabel | ImageButton, name: string, sliceScale: number?)"
        + ": boolean",
        "\tlocal frame = UIAssets.Frames[name]",
        '\tif not frame or frame.image == "" then',
        "\t\treturn false",
        "\tend",
        "\tlocal img = target :: any",
        "\timg.Image = frame.image",
        "\timg.ImageRectOffset = Vector2.zero",
        "\timg.ImageRectSize = Vector2.zero",
        "\tif frame.slice.Width > 0 then",
        "\t\timg.ScaleType = Enum.ScaleType.Slice",
        "\t\timg.SliceCenter = frame.slice",
        "\t\timg.SliceScale = sliceScale or 1",
        "\telse",
        "\t\timg.ScaleType = Enum.ScaleType.Fit",
        "\tend",
        "\treturn true",
        "end",
        "",
        "return UIAssets",
        "",
    ]
    with open(path, "w") as fh:
        fh.write("\n".join(lines))


def main():
    args = sys.argv[1:]
    out_dir = args[0] if args and not args[0].startswith("--") else "ui_out"
    os.makedirs(out_dir, exist_ok=True)
    frames = {}
    for name, (fn, rect) in FRAMES.items():
        img = fn()
        img.save(os.path.join(out_dir, f"{name}.png"), optimize=True)
        frames[name] = (img, rect)
        print(f"{name}: {img.size[0]}x{img.size[1]} slice {rect}")
    sheet, cells = draw_icons()
    sheet.save(os.path.join(out_dir, "Icons.png"), optimize=True)
    print(f"Icons: {sheet.size[0]}x{sheet.size[1]}, {len(cells)} icons")
    preview(frames, sheet, cells, os.path.join(out_dir, "preview.png"))
    manifest_path = os.path.join(out_dir, "manifest.json")
    if "--upload" in args:
        upload_all(out_dir, list(FRAMES) + ["Icons"])
    if "--luau" in args:
        target = args[args.index("--luau") + 1]
        manifest = json.load(open(manifest_path)) if os.path.exists(manifest_path) else {}
        write_luau(target, manifest, frames, cells)
        print(f"wrote {target}")


if __name__ == "__main__":
    main()
