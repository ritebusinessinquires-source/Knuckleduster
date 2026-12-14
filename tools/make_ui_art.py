"""Draws Knuckledust's riveted-steel interface art: frames for windows and buttons, and an icon sheet.

Everything is made from scratch here: each frame is a height map (bevels, plate seams, rivet
domes) lit from the top left over brushed-metal noise, and each icon is a vector glyph stamped
out of steel (light-to-mid gradient, dark outline, drop shadow). Nothing is traced or sampled.
Frames are drawn at 4x and averaged down, so every edge is antialiased.

    python3 tools/make_ui_art.py OUT_DIR [--upload] [--luau PATH]

writes OUT_DIR/<Frame>.png for every frame (Panel, PanelFrame, Button, ButtonDown, ButtonHot,
Round, Bar, Inset, Rivet, Header), OUT_DIR/Icons.png (the icon sheet, 128 px cells) and
OUT_DIR/preview.png (everything 9-sliced the way Roblox draws it, for checking by eye).

--upload    uploads every PNG whose bytes changed since the last run as a Decal owned by the
            game's group (Open Cloud; key in the ROBLOX_API_KEY environment variable), waits for
            the image behind each decal to pass moderation, and records the image ids in
            OUT_DIR/manifest.json. Only ids that were seen downloading as a PNG are recorded.
--luau PATH writes the Luau module (src/client/UIAssets.luau) from OUT_DIR/manifest.json; a frame
            or icon whose upload never finished gets "" so the interface falls back to plain
            frames and text.

The random seed is fixed, so the same script draws the same pixels. Needs numpy, scipy, Pillow.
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

# a low light from the top left, so bevels facing it shine and those facing away go dark
LIGHT = np.array([-0.5, -0.68, 0.6])
LIGHT = LIGHT / np.linalg.norm(LIGHT)
HALF = LIGHT + np.array([0.0, 0.0, 1.0])
HALF = HALF / np.linalg.norm(HALF)

STEEL = np.array([0.52, 0.54, 0.57])  # albedo of bare steel plate
FILL_TOP = np.array([46, 48, 52]) / 255  # window fill, lit from above...
FILL_BOTTOM = np.array([35, 37, 40]) / 255  # ...to a touch darker at the bottom
OUTLINE = np.array([14, 15, 17]) / 255
AMBER = np.array([255, 178, 56]) / 255


# Geometry on the supersampled grid (all lengths in final pixels) ----------------------------

def grid(w, h):
    ys, xs = np.mgrid[0 : h * SS, 0 : w * SS].astype(np.float64)
    return (xs + 0.5) / SS, (ys + 0.5) / SS


def sd_box(x, y, x0, y0, x1, y1, r):
    """Signed distance to a rounded rectangle (negative inside)."""
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    qx = np.abs(x - cx) - ((x1 - x0) / 2 - r)
    qy = np.abs(y - cy) - ((y1 - y0) / 2 - r)
    outside = np.hypot(np.maximum(qx, 0), np.maximum(qy, 0))
    return outside + np.minimum(np.maximum(qx, qy), 0) - r


def ramp(d, w):
    """0 at d <= 0 rising to 1 at d >= w: a chamfer, eased a little at both ends."""
    t = np.clip(d / w, 0, 1)
    return 0.75 * t + 0.25 * t * t * (3 - 2 * t)


def blur(a, sigma_px):
    return ndimage.gaussian_filter(a, sigma_px * SS, mode="nearest")


# Brushed metal --------------------------------------------------------------------------------

rng = np.random.default_rng(1977)


def _unit(a):
    a = a - a.mean()
    return a / (a.std() + 1e-9)


def brushed(shape, along):
    """Brushing streaks running along 'x' or 'y': fine scratches plus a slow sheen."""
    long_, fine = 45 * SS, 0.45 * SS
    sig = (fine, long_) if along == "x" else (long_, fine)
    a = _unit(ndimage.gaussian_filter(rng.standard_normal(shape), sig, mode="wrap"))
    sig2 = (fine * 3, long_ / 3) if along == "x" else (long_ / 3, fine * 3)
    b = _unit(ndimage.gaussian_filter(rng.standard_normal(shape), sig2, mode="wrap"))
    sheen = _unit(ndimage.gaussian_filter(rng.standard_normal(shape), 18 * SS, mode="wrap"))
    return _unit(0.7 * a + 0.35 * b + 0.18 * sheen)


def spun(x, y, cx, cy):
    """Concentric brushing (a spun finish) around a point, for corner brackets and round faces."""
    r = np.hypot(x - cx, y - cy) * SS
    rings = _unit(ndimage.gaussian_filter1d(rng.standard_normal(int(r.max()) + 4), 0.8))
    return np.interp(r, np.arange(len(rings)), rings)


# A scene: height map, albedo, coverage and how shiny each pixel is ----------------------------

class Scene:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.x, self.y = grid(w, h)
        shape = self.x.shape
        self.height = np.zeros(shape)
        self.albedo = np.zeros(shape + (3,))
        self.alpha = np.zeros(shape)
        self.spec = np.zeros(shape)  # specular strength
        self.gloss = np.full(shape, 18.0)  # specular exponent
        self.overlay = []  # (rgb, alpha) layers painted over the lit result

    def paint(self, mask, rgb):
        m = mask[..., None]
        self.albedo = np.where(m, rgb, self.albedo)

    def rivet(self, cx, cy, r, base, dome=None, shade=1.0):
        """A round-headed rivet: a dome with a crisp highlight, seated in a dark ring."""
        dome = r * 0.62 if dome is None else dome
        d = np.hypot(self.x - cx, self.y - cy)
        inside = d < r
        t = np.clip(1 - (d / r) ** 2, 0, 1)
        top = base + dome * np.sqrt(t)
        self.height = np.where(inside, np.maximum(self.height, top), self.height)
        col = STEEL * 1.08 * shade
        self.albedo = np.where(inside[..., None], col, self.albedo)
        self.spec = np.where(inside, 1.1, self.spec)
        self.gloss = np.where(inside, 55.0, self.gloss)
        # the seat: a hairline of shadow where the head meets the plate
        ring = np.clip(1 - np.abs(d - r) / 0.9, 0, 1) * 0.55
        self.overlay.append((np.zeros(3), ring))


def shadows(height, length=10.0):
    """How much of the light each pixel loses to raised things between it and the light."""
    dxy = -LIGHT[:2] / np.linalg.norm(LIGHT[:2])  # towards the light, in the image plane
    rise = LIGHT[2] / np.linalg.norm(LIGHT[:2])  # height a light ray gains per pixel
    pad = int(length * SS) + 2
    hp = np.pad(height, pad, mode="edge")
    h, w = height.shape
    best = np.full(height.shape, -1e9)
    steps = int(length * 2)
    for i in range(1, steps + 1):
        t = i * 0.5
        ox, oy = int(round(dxy[0] * t * SS)), int(round(dxy[1] * t * SS))
        sample = hp[pad + oy : pad + oy + h, pad + ox : pad + ox + w]
        best = np.maximum(best, sample - height - t * rise)
    occl = np.clip(best / 1.2, 0, 1)
    return ndimage.gaussian_filter(occl, 0.7 * SS)


def light(scene, ambient=0.28, shadow=0.55, ao=0.07):
    """Lights the height map from the top left; returns straight RGB and alpha (supersampled)."""
    h = scene.height
    gy, gx = np.gradient(h, 1.0 / SS)
    nz = 1.0 / np.sqrt(gx * gx + gy * gy + 1.0)
    nx, ny = -gx * nz, -gy * nz
    ndl = nx * LIGHT[0] + ny * LIGHT[1] + nz * LIGHT[2]
    # a flat surface is lit at exactly 1; the power makes lit bevels shine like polished edges
    diffuse = (np.clip(ndl, 0, None) / LIGHT[2]) ** 1.25
    ndh = np.clip(nx * HALF[0] + ny * HALF[1] + nz * HALF[2], 0, 1)
    # specular measured against a flat surface's, so flat plates stay matte and domes and slopes
    # facing the light catch it
    spec = scene.spec * np.clip(ndh**scene.gloss - HALF[2] ** scene.gloss, 0, None)
    occl = shadows(h)
    cavity = np.clip(blur(h, 1.5) - h, 0, None)
    lit = (ambient + (1 - ambient) * diffuse) * (1 - shadow * occl) * (1 - np.clip(ao * cavity, 0, 0.5))
    rgb = scene.albedo * lit[..., None] + spec[..., None] * np.array([1.0, 0.98, 0.95])
    for col, a in scene.overlay:
        a = np.clip(a, 0, 1)[..., None]
        rgb = rgb * (1 - a) + np.asarray(col) * a
    return np.clip(rgb, 0, 1), np.clip(scene.alpha, 0, 1)


def downsample(rgb, alpha, f=SS):
    """Averages f x f blocks with premultiplied alpha (no dark fringes) into an 8-bit RGBA image."""
    h, w = alpha.shape
    pm = rgb * alpha[..., None]
    pm = pm.reshape(h // f, f, w // f, f, 3).mean(axis=(1, 3))
    a = alpha.reshape(h // f, f, w // f, f).mean(axis=(1, 3))
    out = np.where(a[..., None] > 1e-6, pm / np.maximum(a[..., None], 1e-6), 0)
    img = np.dstack([out, a[..., None]])
    return Image.fromarray(np.round(np.clip(img, 0, 1) * 255).astype(np.uint8), "RGBA")


# Frames -----------------------------------------------------------------------------------------

def outline_and_cover(s, sd, width=1.6):
    """Coverage of a shape (antialiased by the 4x grid) and a thin dark rim just inside it."""
    s.alpha = np.maximum(s.alpha, (sd < 0).astype(float))
    rim = np.clip((sd + width) / 0.6, 0, 1) * (sd < 0)
    s.overlay.append((OUTLINE, rim))


def draw_panel(w=256, h=256, border=26, frame_only=False):
    """The window: a riveted steel frame of four brushed plates with corner brackets."""
    s = Scene(w, h)
    x, y = s.x, s.y
    outer = sd_box(x, y, 0, 0, w, h, 11)
    inner = sd_box(x, y, border, border, w - border, h - border, 6)
    d_out, d_in = -outer, inner  # distance in from the outside edge / out from the window's hole
    plate_h = 5.5
    frame = np.minimum(ramp(d_out - 1.5, 6.5), ramp(d_in, 4.5)) * plate_h
    on_frame = d_in > 0
    s.height = np.where(on_frame, frame, 0.0)

    # brushed plates: top and bottom brushed sideways, left and right up and down (so stretching
    # a plate along its length never smears its grain)
    xm, ym = np.minimum(x, w - x), np.minimum(y, h - y)
    across = ym < xm
    grain = np.where(across, brushed(x.shape, "x"), brushed(x.shape, "y"))
    sheen = 1.08 - 0.16 * (y / h) - 0.06 * (x / w)  # the top left of the frame a little brighter
    steel = STEEL * (sheen * (1 + 0.075 * grain))[..., None]
    s.albedo = np.where(on_frame[..., None], steel, s.albedo)
    s.spec = np.where(on_frame, 0.3, 0.0)

    # corner brackets: L-shaped plates bolted over the frame's corners; their ends are the seams
    # where the frame's plates meet (all inside the 9-slice corners so nothing stretches)
    arm = 58
    cut = np.minimum(arm - xm, arm - ym)
    bracket = (cut > 0) & on_frame
    bh = 2.0
    s.height = np.where(bracket, s.height + ramp(cut, 1.5) * bh, s.height)
    for cx, cy in ((0, 0), (w, 0), (0, h), (w, h)):
        near = (np.abs(x - cx) < arm) & (np.abs(y - cy) < arm)
        hub = (cx + (border / 2 if cx == 0 else -border / 2), cy + (border / 2 if cy == 0 else -border / 2))
        g = spun(x, y, *hub)
        col = STEEL * 0.88 * (sheen * (1 + 0.06 * g))[..., None]
        s.albedo = np.where((bracket & near)[..., None], col, s.albedo)
    # a hairline seam at the end of each bracket arm
    seam = np.clip(1 - np.abs(cut) / 0.55, 0, 1) * on_frame * (np.minimum(xm, ym) < border)
    s.overlay.append((OUTLINE, seam * 0.7))

    # rivets: one in each bracket's corner and one on each arm
    top = plate_h + bh
    c = border / 2 + 1.0
    for px, py in ((c, c), (arm - 13, c), (c, arm - 13)):
        for fx, fy in ((False, False), (True, False), (False, True), (True, True)):
            s.rivet(w - px if fx else px, h - py if fy else py, 5.2, top)

    # the window's floor: dark, faintly lit from above, with a hairline lip where the frame drops
    fill = ~on_frame & (outer < 0)
    t = np.clip(y / h, 0, 1)[..., None]
    floor = FILL_TOP * (1 - t) + FILL_BOTTOM * t
    floor = floor * (1 + 0.012 * brushed(x.shape, "x"))[..., None]
    s.albedo = np.where(fill[..., None], floor, s.albedo)
    lip = np.clip(1 - np.abs(d_in - 0.3) / 0.8, 0, 1)
    s.overlay.append((OUTLINE, lip * 0.8))
    outline_and_cover(s, outer)
    if frame_only:
        # the hole is see-through, with a soft shadow just inside the frame so whatever shows
        # through still looks set into it
        rgb, a = light(s)
        shade = np.clip(1 - (-inner) / 9.0, 0, 1) ** 2 * 0.55
        rgb = np.where(fill[..., None], 0.0, rgb)
        a = np.where(fill, shade, a)
        return downsample(rgb, a)
    return downsample(*light(s))


def plate_tone(x, y, h, base, along="x"):
    """Brushed steel albedo for a button face: lighter at the top, grain along the plate."""
    t = np.clip(y / h, 0, 1)
    tone = base * (1.14 - 0.3 * t) * (1 + 0.07 * brushed(x.shape, along))
    return (STEEL / STEEL.mean())[None, None, :] * tone[..., None]


def draw_button(w=128, h=128, state="up"):
    """A raised steel plate with four small corner rivets; 'down' is pressed in, 'hot' glows."""
    s = Scene(w, h)
    x, y = s.x, s.y
    sd = sd_box(x, y, 0, 0, w, h, 14)
    d = -sd
    plate = 6.0
    if state == "down":
        # the rim stays up and the face sinks: the bevel faces the other way
        s.height = plate - ramp(d - 2.5, 6.5) * plate * 0.8 - (1 - ramp(d - 1.2, 1.3)) * plate
        s.albedo = plate_tone(x, y, h, 0.42)
    else:
        s.height = ramp(d - 1.2, 7.5) * plate
        s.albedo = plate_tone(x, y, h, 0.5)
    s.spec = np.full(x.shape, 0.3)
    base = plate if state != "down" else plate * 0.2
    for cx in (15.5, w - 15.5):
        for cy in (15.5, h - 15.5):
            s.rivet(cx, cy, 4.4, base, shade=1.05)
    outline_and_cover(s, sd, 1.8)
    if state == "hot":
        # warm amber light along the edges (inside the image, so swapping images never shifts)
        glow = np.exp(-np.clip(d - 2.0, 0, None) / 5.0) * (d > 1.8)
        s.overlay.append((AMBER, np.clip(glow * 0.75, 0, 1)))
        s.overlay.append((AMBER, np.clip((d - 0.1) / 0.6, 0, 1) * (d < 2.4)))
    return downsample(*light(s))


def draw_round(size=256):
    """A round button: a riveted steel ring around a dark, sunken face."""
    s = Scene(size, size)
    x, y = s.x, s.y
    c = size / 2
    r_out, r_in = c - 1, c * 0.74
    d = np.hypot(x - c, y - c)
    sd = d - r_out
    ring_h = 7.0
    outer = ramp(-sd - 1.6, 9.0)
    inner = ramp(d - r_in, 6.0)
    on_ring = d > r_in
    s.height = np.where(on_ring, np.minimum(outer, inner) * ring_h, 0.0)
    g = spun(x, y, c, c)
    t = np.clip(y / size, 0, 1)
    s.albedo = STEEL * ((1.1 - 0.22 * t) * (1 + 0.07 * g))[..., None]
    s.spec = np.where(on_ring, 0.35, 0.1)
    face = ~on_ring
    ft = FILL_TOP * 1.05 * (1 - t[..., None]) + FILL_BOTTOM * t[..., None]
    s.albedo = np.where(face[..., None], ft * (1 + 0.012 * g)[..., None], s.albedo)
    rr = (r_out + r_in) / 2 + 1
    for i in range(8):
        a = (i + 0.5) * np.pi / 4
        s.rivet(c + rr * np.cos(a), c + rr * np.sin(a), 6.5, ring_h)
    lip = np.clip(1 - np.abs(d - r_in + 0.4) / 1.0, 0, 1)
    s.overlay.append((OUTLINE, lip * 0.8))
    outline_and_cover(s, sd, 2.0)
    return downsample(*light(s))


def draw_bar(w=512, h=128):
    """A long steel bar button with bolted end caps; only the plain middle stretches."""
    s = Scene(w, h)
    x, y = s.x, s.y
    sd = sd_box(x, y, 0, 0, w, h, 22)
    d = -sd
    plate = 6.0
    s.height = ramp(d - 1.4, 8.0) * plate
    s.albedo = plate_tone(x, y, h, 0.5)
    s.spec = np.full(x.shape, 0.3)
    # end caps: thicker plates over each end, brushed up and down, seamed where they stop
    cap = 84
    cut = cap - np.minimum(x, w - x)
    on_cap = (cut > 0) & (d > 0)
    s.height = np.where(on_cap, s.height + ramp(cut, 1.8) * 2.0, s.height)
    s.albedo = np.where(on_cap[..., None], plate_tone(x, y, h, 0.44, "y"), s.albedo)
    seam = np.clip(1 - np.abs(cut) / 0.55, 0, 1) * (d > 6)
    s.overlay.append((OUTLINE, seam * 0.75))
    for cx in (34, w - 34):
        for cy in (34, h - 34):
            s.rivet(cx, cy, 7.0, plate + 2.0)
    outline_and_cover(s, sd, 2.0)
    return downsample(*light(s))


def draw_inset(w=64, h=64):
    """A sunken dark well (slots, text boxes, progress tracks): shadowed at the top left, its
    lower right wall catching the light."""
    s = Scene(w, h)
    x, y = s.x, s.y
    sd = sd_box(x, y, 0, 0, w, h, 10)
    d = -sd
    depth = 5.0
    s.height = (1 - ramp(d - 1.0, 5.5)) * depth
    t = np.clip(y / h, 0, 1)
    wall = d < 6.5
    well = np.array([20, 21, 24]) / 255 * (0.92 + 0.12 * t)[..., None]
    s.albedo = np.where(wall[..., None], np.array([0.22, 0.23, 0.25]), well)
    s.spec = np.where(wall, 0.25, 0.04)
    outline_and_cover(s, sd, 1.2)
    rgb, a = light(s, ambient=0.4, shadow=0.7)
    return downsample(rgb, a)


def draw_rivet(size=32):
    """One rivet with its shadow, to dot along long edges that 9-slicing would stretch."""
    s = Scene(size, size)
    c = size / 2 - 1.2
    r = 9.0
    s.rivet(c, c, r, 0.0, dome=5.6)
    d = np.hypot(s.x - c, s.y - c)
    s.alpha = np.clip(r + 0.3 - d, 0, 1)
    rgb, a = light(s)
    # a soft cast shadow down-right, under the rivet
    sh = blur((np.hypot(s.x - c - 2.2, s.y - c - 2.8) < r).astype(float), 1.2) * 0.6
    a2 = a + sh * (1 - a)
    rgb = rgb * (a / np.maximum(a2, 1e-6))[..., None]
    return downsample(rgb, a2)


def draw_header(w=512, h=96):
    """A dark riveted title plate for window headers; only the middle stretches."""
    s = Scene(w, h)
    x, y = s.x, s.y
    sd = sd_box(x, y, 0, 0, w, h, 12)
    d = -sd
    s.height = ramp(d - 1.3, 5.0) * 4.0
    s.albedo = plate_tone(x, y, h, 0.32)
    s.spec = np.full(x.shape, 0.25)
    cut = 74 - np.minimum(x, w - x)
    on_cap = (cut > 0) & (d > 0)
    s.height = np.where(on_cap, s.height + ramp(cut, 1.5) * 1.5, s.height)
    s.albedo = np.where(on_cap[..., None], plate_tone(x, y, h, 0.36, "y"), s.albedo)
    seam = np.clip(1 - np.abs(cut) / 0.55, 0, 1) * (d > 4)
    s.overlay.append((OUTLINE, seam * 0.8))
    for cx in (26, w - 26):
        for cy in (26, h - 26):
            s.rivet(cx, cy, 6.0, 5.5)
    outline_and_cover(s, sd, 1.8)
    return downsample(*light(s))


# How each frame is cut for 9-slicing (Rect: left, top, right, bottom of the stretchy middle)
FRAMES = {
    "Panel": (lambda: draw_panel(), (72, 72, 184, 184)),
    "PanelFrame": (lambda: draw_panel(frame_only=True), (72, 72, 184, 184)),
    "Button": (lambda: draw_button(state="up"), (32, 32, 96, 96)),
    "ButtonDown": (lambda: draw_button(state="down"), (32, 32, 96, 96)),
    "ButtonHot": (lambda: draw_button(state="hot"), (32, 32, 96, 96)),
    "Round": (lambda: draw_round(), (0, 0, 0, 0)),
    "Bar": (lambda: draw_bar(), (112, 48, 400, 80)),
    "Inset": (lambda: draw_inset(), (16, 16, 48, 48)),
    "Rivet": (lambda: draw_rivet(), (0, 0, 0, 0)),
    "Header": (lambda: draw_header(), (96, 40, 416, 56)),
}

# What each frame is for, written into the Luau module
FRAME_NOTES = {
    "Panel": "Window body: a 26 px riveted frame around a dark floor. Corners are 72 px: SliceScale 1 "
    "for windows over ~150 px each way, 0.5-0.75 for smaller ones.",
    "PanelFrame": "The Panel's frame with a see-through middle, to lay over an existing frame.",
    "Button": "Raised steel button. Corners are 32 px: SliceScale 0.5 under ~72 px, 0.35 under ~48.",
    "ButtonDown": "Button pressed in (same size and slice as Button: swap Image on press).",
    "ButtonHot": "Button with an amber edge glow: hover and gamepad selection.",
    "Round": "Round button with a riveted rim and dark face. Not sliced: ScaleType Fit.",
    "Bar": "Long bar button, bolted caps at both ends; only the middle stretches. SliceScale 0.5 "
    "at 64 px tall.",
    "Inset": "Sunken dark well: slots, text boxes, progress tracks. SliceScale 0.5 under ~32 px.",
    "Rivet": "One rivet with its shadow (32 px, rivet centred 1 px up-left of the middle): dot "
    "along long edges. Not sliced.",
    "Header": "Dark riveted title plate for window headers; only the middle stretches. SliceScale "
    "0.5 at 48 px tall.",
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


def stamp(draw, fill_holes):
    """Turns a glyph's shape into stamped steel: bevelled gradient fill, dark outline, shadow."""
    g = Glyph()
    draw(g)
    raw = np.asarray(g.img).astype(np.float64) / 255
    # round off sharp corners a touch (the cuts are wide enough to survive it)
    m = ndimage.gaussian_filter(raw, 0.7 * SS) > 0.5
    sil = ndimage.binary_fill_holes(m) if fill_holes else m
    # the outline: 4 px round the silhouette (filling small enclosed holes, so cut-outs read dark)
    outline = np.clip(4.0 * SS + 0.5 - ndimage.distance_transform_edt(~sil), 0, 1)
    in_d = ndimage.distance_transform_edt(m) / SS
    bevel = 3.2
    height = np.clip(in_d / bevel, 0, 1) * bevel * 0.9
    gy, gx = np.gradient(height, 1.0 / SS)
    nz = 1.0 / np.sqrt(gx * gx + gy * gy + 1.0)
    ndl = (-gx * nz) * LIGHT[0] + (-gy * nz) * LIGHT[1] + nz * LIGHT[2]
    diffuse = np.clip(ndl, 0, None) / LIGHT[2]
    n = g.n
    yy = (np.arange(n)[:, None] / SS - 10) / 100  # 0 at the top of the glyph box, 1 at the bottom
    t = np.clip(yy, 0, 1)
    top, bottom = np.array([244, 246, 249]) / 255, np.array([122, 127, 134]) / 255
    base = top * (1 - t[..., None]) + bottom * t[..., None]
    base = np.broadcast_to(base, (n, n, 3))
    grain = 1 + 0.035 * brushed((n, n), "x")
    lit = (0.38 + 0.62 * diffuse) * grain
    ndh = np.clip((-gx * nz) * HALF[0] + (-gy * nz) * HALF[1] + nz * HALF[2], 0, 1)
    spec = np.clip(ndh ** 30 - HALF[2] ** 30, 0, None) * 1.4
    fill_rgb = np.clip(base * lit[..., None] + spec[..., None], 0, 1)
    fill_a = m.astype(float)
    # drop shadow: the outlined shape pushed down-right and softened
    sh = ndimage.shift(np.maximum(outline, fill_a), (4.0 * SS, 3.0 * SS), order=1, mode="constant")
    sh = ndimage.gaussian_filter(sh, 2.0 * SS) * 0.7
    # composite fill over outline over shadow (straight alpha)
    rgb = np.zeros((n, n, 3))
    a = sh.copy()
    for col, al in ((np.broadcast_to(OUTLINE, (n, n, 3)), outline), (fill_rgb, fill_a)):
        na = al + a * (1 - al)
        rgb = (col * al[..., None] + rgb * (a * (1 - al))[..., None]) / np.maximum(na, 1e-6)[..., None]
        a = na
    return downsample(rgb, a)


def draw_icons():
    rows = (len(ICONS) + COLS - 1) // COLS
    sheet = Image.new("RGBA", (COLS * CELL, rows * CELL), (0, 0, 0, 0))
    cells = {}
    for i, (name, fn, holes) in enumerate(ICONS):
        cx, cy = (i % COLS) * CELL, (i // COLS) * CELL
        sheet.paste(stamp(fn, holes), (cx, cy))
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
    bg[..., 0] = (58 - 30 * yy).astype(np.uint8)
    bg[..., 1] = (66 - 34 * yy).astype(np.uint8)
    bg[..., 2] = (80 - 40 * yy).astype(np.uint8)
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

    # a window: panel, header, an inset well with a progress bar, buttons
    put(nine(f["Panel"], r["Panel"], (600, 400)), 20, 20)
    put(nine(f["Header"], r["Header"], (420, 48), 0.5), 110, 40)
    d = ImageDraw.Draw(canvas)
    d.text((320, 64), "KNUCKLEDUST", font=font, fill=(240, 236, 228), anchor="mm", stroke_width=2,
           stroke_fill=(10, 10, 12))
    put(nine(f["Inset"], r["Inset"], (520, 40), 0.5), 60, 110)
    put(nine(f["Inset"], r["Inset"], (300, 22), 0.35), 60, 166)
    fillbar = Image.new("RGBA", (180, 14), (232, 170, 60, 255))
    put(fillbar, 64, 170)
    x = 60
    for name in ("Button", "ButtonDown", "ButtonHot"):
        put(nine(f[name], r[name], (96, 96)), x, 210)
        put(icon("Punch", 64), x + 16, 226)
        x += 108
    for name in ("Button", "ButtonDown", "ButtonHot"):
        put(nine(f[name], r[name], (56, 56), 0.5), x, 230)
        put(icon("Moves", 40), x + 8, 238)
        x += 66
    put(nine(f["Bar"], r["Bar"], (400, 64), 0.5), 60, 324)
    d.text((260, 356), "PLAY", font=font, fill=(245, 240, 230), anchor="mm", stroke_width=2,
           stroke_fill=(10, 10, 12))
    for i in range(5):
        put(f["Rivet"].resize((20, 20), Image.LANCZOS), 480 + i * 24, 340)

    # loose parts on the right
    put(f["Round"].resize((150, 150), Image.LANCZOS), 650, 30)
    put(icon("Respawn", 80), 685, 65)
    put(f["Round"].resize((84, 84), Image.LANCZOS), 820, 40)
    put(icon("Punch", 52), 836, 56)
    put(f["Rivet"], 930, 50)
    put(nine(f["Bar"], r["Bar"], (300, 96), 0.75), 650, 200)
    put(nine(f["PanelFrame"], r["PanelFrame"], (220, 150), 0.6), 1000, 30)
    put(nine(f["Button"], r["Button"], (220, 56), 0.5), 650, 320)
    d.text((760, 348), "BACK TO ARENA", font=small, fill=(245, 240, 230), anchor="mm", stroke_width=2,
           stroke_fill=(10, 10, 12))
    put(nine(f["ButtonHot"], r["ButtonHot"], (220, 56), 0.5), 880, 320)
    d.text((990, 348), "SHOP", font=small, fill=(255, 236, 200), anchor="mm", stroke_width=2,
           stroke_fill=(10, 10, 12))
    put(nine(f["Inset"], r["Inset"], (200, 120)), 1000, 190)

    # every icon at 48 px on a 64 px button, then at 32 px on the panel floor
    put(nine(f["Panel"], r["Panel"], (1460, 700), 0.75), 20, 450)
    for i, (name, _, _) in enumerate(ICONS):
        col, row = i % 14, i // 14
        bx, by = 60 + col * 100, 490 + row * 118
        put(nine(f["Button"], r["Button"], (64, 64), 0.5), bx, by)
        put(icon(name, 48), bx + 8, by + 7)
        d.text((bx + 32, by + 78), name, font=small, fill=(200, 204, 210), anchor="mm")
    for i, (name, _, _) in enumerate(ICONS):
        col, row = i % 20, i // 20
        put(icon(name, 32), 60 + col * 70, 1050 + row * 44)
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
        "-- The steel interface's images: riveted frames for windows, buttons and bars, and one",
        "-- sheet of stamped-steel icons. Drawn and uploaded by tools/make_ui_art.py, which also",
        "-- writes this file from its upload manifest (change the script, not this file). An image",
        '-- that never finished uploading is "", and SetFrame/SetIcon return false so callers can',
        "-- fall back to plain frames and text.",
        "--",
        "-- Frames are 9-sliced: ScaleType Slice, SliceCenter = slice, and SliceScale shrinks the",
        "-- corners on small elements (keep each corner under half the element's size). Every frame",
        "-- is lit from the top left, so they all sit together.",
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
        "-- Icons share one sheet of 128 px cells: light steel glyphs with a dark outline and a",
        "-- shadow down-right, on a see-through background. Drawn to read at 32-48 px.",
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
