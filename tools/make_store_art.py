"""Draws Knuckledust's store art: game pass icons, the experience icon and its thumbnails.

All of it is drawn from scratch in the riveted-steel look of the interface (tools/make_ui_art.py
supplies the lit steel frames and the glyph shapes); nothing is traced, sampled or photographed.

    python3 tools/make_store_art.py OUT_DIR [FILE ...]

writes
    OUT_DIR/pass_SkipSpin.png    512 x 512, the Skip Spin game pass (round: the store crops passes
                                 to a circle, so everything sits inside the ring)
    OUT_DIR/icon.png             512 x 512, the experience icon
    OUT_DIR/thumb_1.png ...      1920 x 1080, the experience thumbnails
    OUT_DIR/preview.png          all of them on one sheet, for checking by eye

Naming FILEs redraws only those (the others are read back from OUT_DIR for the preview).
The random seed is fixed, so the same script draws the same pixels. Needs numpy, scipy, Pillow.
"""

import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont
from scipy import ndimage

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_ui_art as A  # noqa: E402

SS = A.SS
AMBER = (255, 178, 56)
FONT = A.FONT_BOLD


# Stamped steel at any size -------------------------------------------------------------------

class BigGlyph(A.Glyph):
    """A Glyph (0..100 box, y down) drawn into a size x size cell with margin m on each side."""

    def __init__(self, size, margin):
        self.size, self.margin = size, margin
        self.k = (size - 2 * margin) / 100
        self.n = size * SS
        self.img = Image.new("L", (self.n, self.n), 0)
        self.d = ImageDraw.Draw(self.img)
        self.place()

    def px(self, u):
        return (self.margin + self.k * (u * self.s + self.dx)) * SS

    def py(self, u):
        return (self.margin + self.k * (u * self.s + self.dy)) * SS

    def w(self, u):
        return self.k * u * self.s * SS


STEEL_TONES = ((244, 246, 249), (122, 127, 134))
AMBER_TONES = ((255, 226, 150), (222, 122, 22))


def stamp(draw, size, margin=0, tones=STEEL_TONES, holes=True, outline=4.0, shadow=4.0):
    """draw's shape as stamped metal (bevelled, lit from the top left, dark outline, drop shadow);
    the colour runs from tones[0] at the top of the glyph box to tones[1] at the bottom."""
    g = BigGlyph(size, margin)
    draw(g)
    raw = np.asarray(g.img).astype(np.float64) / 255
    m = ndimage.gaussian_filter(raw, 0.7 * SS) > 0.5
    sil = ndimage.binary_fill_holes(m) if holes else m
    out = np.clip(outline * SS + 0.5 - ndimage.distance_transform_edt(~sil), 0, 1)
    in_d = ndimage.distance_transform_edt(m) / SS
    bevel = 3.2 * max(1.0, size / 256)
    height = np.clip(in_d / bevel, 0, 1) * bevel * 0.9
    gy, gx = np.gradient(height, 1.0 / SS)
    nz = 1.0 / np.sqrt(gx * gx + gy * gy + 1.0)
    L = A.LIGHT
    ndl = (-gx * nz) * L[0] + (-gy * nz) * L[1] + nz * L[2]
    diffuse = np.clip(ndl, 0, None) / L[2]
    n = g.n
    rows = np.arange(n)[:, None] / SS
    t = np.clip((rows - margin) / max(1, size - 2 * margin), 0, 1)
    top, bottom = np.array(tones[0]) / 255, np.array(tones[1]) / 255
    base = np.broadcast_to(top * (1 - t[..., None]) + bottom * t[..., None], (n, n, 3))
    grain = 1 + 0.035 * A.brushed((n, n), "x")
    lit = (0.38 + 0.62 * diffuse) * grain
    H = A.HALF
    ndh = np.clip((-gx * nz) * H[0] + (-gy * nz) * H[1] + nz * H[2], 0, 1)
    spec = np.clip(ndh ** 30 - H[2] ** 30, 0, None) * 1.4
    fill_rgb = np.clip(base * lit[..., None] + spec[..., None], 0, 1)
    fill_a = m.astype(float)
    sh = ndimage.shift(np.maximum(out, fill_a), (shadow * SS, shadow * 0.75 * SS), order=1, mode="constant")
    sh = ndimage.gaussian_filter(sh, shadow * 0.5 * SS) * 0.7
    rgb = np.zeros((n, n, 3))
    a = sh.copy()
    for col, al in ((np.broadcast_to(A.OUTLINE, (n, n, 3)), out), (fill_rgb, fill_a)):
        na = al + a * (1 - al)
        rgb = (col * al[..., None] + rgb * (a * (1 - al))[..., None]) / np.maximum(na, 1e-6)[..., None]
        a = na
    return A.downsample(rgb, a)


def glow(size, mask_img, colour, radius, strength=1.0):
    """A soft coloured glow from an image's alpha (for light spilling round stamped shapes)."""
    a = np.asarray(mask_img.split()[-1]).astype(float) / 255
    a = ndimage.gaussian_filter(a, radius) * strength
    out = np.zeros((size, size, 4))
    out[..., :3] = np.array(colour) / 255
    out[..., 3] = np.clip(a, 0, 1)
    return Image.fromarray((out * 255).astype(np.uint8), "RGBA")


def radial(w, h, cx, cy, r, inner, outer, power=1.6):
    """A radial gradient from inner (centre) to outer (at r and beyond), as RGB."""
    y, x = np.mgrid[0:h, 0:w]
    t = np.clip(np.hypot(x - cx, y - cy) / r, 0, 1) ** power
    c = np.array(inner) * (1 - t[..., None]) + np.array(outer) * t[..., None]
    return Image.fromarray(c.astype(np.uint8), "RGB")


def noise_dots(draw, rng, n, box, rmin, rmax, colour, alpha=(60, 200)):
    x0, y0, x1, y1 = box
    for _ in range(n):
        x, y = rng.uniform(x0, x1), rng.uniform(y0, y1)
        r = rng.uniform(rmin, rmax)
        a = int(rng.uniform(*alpha))
        draw.ellipse([x - r, y - r, x + r, y + r], fill=colour + (a,))


# Glyphs ----------------------------------------------------------------------------------------

def g_skip(g):
    """Fast forward to the end: two arrowheads running into a bar."""
    g.poly([(4, 16), (44, 50), (4, 84)])
    g.poly([(40, 16), (80, 50), (40, 84)])
    g.rect(82, 16, 98, 84, r=3)


def g_reel(g):
    """Three reel windows in a row (the spin), as one plate."""
    g.rect(0, 0, 100, 100, r=12)
    for x0 in (8, 37, 66):
        g.cut_rect(x0, 18, x0 + 26, 82, r=5)
        g.rect(x0 + 7, 40, x0 + 19, 60, r=3)


def g_word(word, size):
    def f(g):
        g.text(word, 50, 50, size)

    return f


# The Skip Spin game pass --------------------------------------------------------------------

def pass_skip_spin(size=512):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ring = A.draw_round(size)
    img.alpha_composite(ring)
    # a warm light from behind the face, so the steel glyph stands off it
    c = size / 2
    face_r = c * 0.74
    bg = radial(size, size, c, c * 0.92, face_r, (92, 64, 30), (30, 32, 36), 1.3).convert("RGBA")
    y, x = np.mgrid[0:size, 0:size]
    inside = (np.hypot(x - c, y - c) < face_r - 1.5).astype(np.uint8) * 255
    bg.putalpha(Image.fromarray(inside, "L").filter(ImageFilter.GaussianBlur(0.8)))
    img.alpha_composite(bg)
    # the reel behind, small and dim, so the pass reads as "the spin"
    reel = stamp(g_reel, size, margin=int(size * 0.33))
    reel = Image.fromarray((np.asarray(reel).astype(float) * [0.55, 0.55, 0.58, 0.55]).astype(np.uint8), "RGBA")
    img.alpha_composite(reel, (0, -int(size * 0.13)))
    skip = stamp(g_skip, size, margin=int(size * 0.27), tones=AMBER_TONES, outline=5.0, shadow=6.0)
    img.alpha_composite(glow(size, skip, AMBER, size * 0.03, 0.9))
    img.alpha_composite(skip, (int(size * 0.01), int(size * 0.02)))
    word = stamp(g_word("SKIP", 30), size, margin=int(size * 0.3), outline=4.0, shadow=4.0)
    img.alpha_composite(word, (0, int(size * 0.23)))
    return img


# The experience icon ------------------------------------------------------------------------

def experience_icon(size=512):
    rng = np.random.default_rng(7)
    img = radial(size, size, size * 0.5, size * 0.46, size * 0.62, (150, 92, 34), (24, 25, 28), 1.1).convert("RGBA")
    # an impact burst behind the fist
    burst = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(burst)
    c = size / 2
    pts = []
    for i in range(32):
        a = np.radians(i * 360 / 32 - 90)
        r = size * (0.44 if i % 2 == 0 else 0.27) * rng.uniform(0.9, 1.08)
        pts.append((c + r * np.cos(a), c * 0.96 + r * np.sin(a)))
    d.polygon(pts, fill=AMBER + (150,))
    burst = burst.filter(ImageFilter.GaussianBlur(size * 0.012))
    img.alpha_composite(burst)
    # dust: sandy grains and puffs thrown off the knuckles
    dust = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    dd = ImageDraw.Draw(dust)
    for _ in range(26):
        a = rng.uniform(0, 2 * np.pi)
        r = size * rng.uniform(0.25, 0.46)
        x, y = c + r * np.cos(a), c * 0.96 + r * np.sin(a)
        rr = size * rng.uniform(0.03, 0.075)
        dd.ellipse([x - rr, y - rr, x + rr, y + rr], fill=(214, 184, 140, int(rng.uniform(70, 140))))
    dust = dust.filter(ImageFilter.GaussianBlur(size * 0.014))
    img.alpha_composite(dust)
    grains = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    noise_dots(ImageDraw.Draw(grains), rng, 160, (size * 0.08, size * 0.08, size * 0.92, size * 0.9),
               size * 0.003, size * 0.009, (236, 214, 176))
    img.alpha_composite(grains)
    fist = stamp(A.fist, size, margin=int(size * 0.17), outline=6.0, shadow=8.0)
    img.alpha_composite(glow(size, fist, AMBER, size * 0.035, 0.8))
    img.alpha_composite(fist, (0, -int(size * 0.02)))
    frame = A.draw_panel(size, size, border=int(size * 0.07), frame_only=True)
    img.alpha_composite(frame)
    # square corners: the store rounds them itself
    return img.convert("RGB")


# Thumbnails ---------------------------------------------------------------------------------

W, H = 1920, 1080
K = 2  # thumbnails are drawn at 2x and scaled down


def capsule(d, p, q, r, fill):
    d.line([p, q], fill=fill, width=int(2 * r))
    for x, y in (p, q):
        d.ellipse([x - r, y - r, x + r, y + r], fill=fill)


def fighter(size, joints, colour, rim_dir):
    """A ragdoll fighter's silhouette from its joint positions (2x canvas), with a rim of light on
    the side facing rim_dir (unit vector) and a darker shade on the other."""
    layer = Image.new("L", size, 0)
    d = ImageDraw.Draw(layer)
    J = joints
    s = K
    # torso, pelvis, head
    d.polygon([J["sl"], J["sr"], J["hr"], J["hl"]], fill=255)
    capsule(d, J["sl"], J["sr"], 22 * s, 255)
    capsule(d, J["hl"], J["hr"], 26 * s, 255)
    d.ellipse([J["head"][0] - 46 * s, J["head"][1] - 50 * s, J["head"][0] + 46 * s, J["head"][1] + 50 * s], fill=255)
    capsule(d, J["neck"], J["head"], 18 * s, 255)
    for a, b, c, r in (("sl", "el", "wl", 20), ("sr", "er", "wr", 20), ("hl", "kl", "al", 25), ("hr", "kr", "ar", 25)):
        capsule(d, J[a], J[b], r * s, 255)
        capsule(d, J[b], J[c], (r - 2) * s, 255)
    for w in ("wl", "wr"):
        x, y = J[w]
        d.ellipse([x - 30 * s, y - 30 * s, x + 30 * s, y + 30 * s], fill=255)
    for f in ("al", "ar"):
        x, y = J[f]
        d.rounded_rectangle([x - 34 * s, y - 18 * s, x + 34 * s, y + 18 * s], radius=12 * s, fill=255)
    m = np.asarray(layer).astype(float) / 255
    m = ndimage.gaussian_filter(m, 1.2) > 0.5
    inside = ndimage.distance_transform_edt(m)
    # rim light: pixels near the edge whose outward direction faces rim_dir
    gy, gx = np.gradient(ndimage.gaussian_filter(m.astype(float), 6 * s))
    nlen = np.hypot(gx, gy) + 1e-6
    facing = np.clip((-gx * rim_dir[0] - gy * rim_dir[1]) / nlen, 0, 1)
    rim = np.clip(1 - inside / (9 * s), 0, 1) * facing * m
    shade = np.clip(1 - inside / (28 * s), 0, 1) * np.clip((gx * rim_dir[0] + gy * rim_dir[1]) / nlen, 0, 1) * m
    base = np.array(colour, float)
    rgb = np.broadcast_to(base, m.shape + (3,)).copy()
    rgb = rgb * (1 - 0.35 * shade[..., None]) + np.array(AMBER, float) * rim[..., None] * 0.9
    out = np.dstack([np.clip(rgb, 0, 255), m * 255]).astype(np.uint8)
    return Image.fromarray(out, "RGBA")


def skyline(d, rng, w, h, base_y, colour, hmin, hmax, wmin, wmax, lit=None):
    x = -rng.uniform(0, wmax)
    while x < w:
        bw = rng.uniform(wmin, wmax)
        bh = rng.uniform(hmin, hmax)
        d.rectangle([x, base_y - bh, x + bw, h], fill=colour)
        if lit:
            for wy in np.arange(base_y - bh + 14 * K, base_y - 10 * K, 22 * K):
                for wx in np.arange(x + 10 * K, x + bw - 14 * K, 20 * K):
                    if rng.random() < 0.28:
                        d.rectangle([wx, wy, wx + 8 * K, wy + 11 * K], fill=lit + (int(rng.uniform(90, 220)),))
        x += bw + rng.uniform(4, 22) * K


def sky_and_city(rng):
    w, h = W * K, H * K
    img = Image.new("RGBA", (w, h))
    y = np.linspace(0, 1, h)[:, None]
    top, mid, low = np.array([22, 24, 40]), np.array([118, 64, 52]), np.array([238, 142, 62])
    c = np.where(y < 0.6, top + (mid - top) * (y / 0.6), mid + (low - mid) * ((y - 0.6) / 0.4))
    img.paste(Image.fromarray(np.broadcast_to(c[:, None, :], (h, w, 3)).astype(np.uint8), "RGB"))
    city = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(city)
    skyline(d, rng, w, h, h * 0.70, (58, 40, 52, 255), 120 * K, 380 * K, 60 * K, 150 * K)
    skyline(d, rng, w, h, h * 0.74, (34, 28, 38, 255), 80 * K, 300 * K, 90 * K, 200 * K, lit=(255, 196, 110))
    img.alpha_composite(city.filter(ImageFilter.GaussianBlur(1.5 * K)))
    return img


def rooftop(img):
    w, h = img.size
    d = ImageDraw.Draw(img)
    top = int(h * 0.80)
    d.rectangle([0, top, w, h], fill=(44, 44, 50, 255))
    d.rectangle([0, top, w, top + 10 * K], fill=(96, 92, 92, 255))  # the parapet's lit edge
    rng = np.random.default_rng(3)
    for _ in range(900):
        x, y = rng.uniform(0, w), rng.uniform(top + 12 * K, h)
        v = int(rng.uniform(36, 60))
        r = rng.uniform(1, 3) * K
        d.ellipse([x - r, y - r, x + r, y + r], fill=(v, v, v + 4, 255))


def big_text(text, px_size, tones, outline=6, shadow=7):
    """Stamped metal text of a given cap height (final pixels), returned trimmed."""
    f = ImageFont.truetype(FONT, px_size * SS)
    probe = ImageDraw.Draw(Image.new("L", (8, 8)))
    x0, y0, x1, y1 = probe.textbbox((0, 0), text, font=f)
    tw, th = (x1 - x0) / SS, (y1 - y0) / SS
    size = int(max(tw, th) + 4 * (outline + shadow) + 20)

    def draw(g):
        g.d.text((g.n / 2, g.n / 2), text, font=f, fill=255, anchor="mm")

    img = stamp(draw, size, margin=int((size - th) / 2), tones=tones, outline=outline, shadow=shadow)
    return img.crop(img.getbbox())


def thumb_fight():
    rng = np.random.default_rng(11)
    img = sky_and_city(rng)
    rooftop(img)
    w, h = img.size
    s = K
    gy = h * 0.80
    # two fighters: one throwing a straight right, the other folding back off it
    a = {
        "head": (700 * s, gy - 520 * s), "neck": (712 * s, gy - 460 * s),
        "sl": (650 * s, gy - 430 * s), "sr": (770 * s, gy - 420 * s),
        "hl": (660 * s, gy - 250 * s), "hr": (750 * s, gy - 250 * s),
        "el": (590 * s, gy - 330 * s), "wl": (650 * s, gy - 390 * s),
        "er": (900 * s, gy - 430 * s), "wr": (1020 * s, gy - 440 * s),
        "kl": (590 * s, gy - 130 * s), "al": (520 * s, gy - 18 * s),
        "kr": (820 * s, gy - 140 * s), "ar": (860 * s, gy - 18 * s),
    }
    b = {
        "head": (1190 * s, gy - 470 * s), "neck": (1170 * s, gy - 420 * s),
        "sl": (1120 * s, gy - 400 * s), "sr": (1240 * s, gy - 380 * s),
        "hl": (1190 * s, gy - 225 * s), "hr": (1280 * s, gy - 215 * s),
        "el": (1060 * s, gy - 300 * s), "wl": (1020 * s, gy - 250 * s),
        "er": (1330 * s, gy - 300 * s), "wr": (1390 * s, gy - 380 * s),
        "kl": (1170 * s, gy - 110 * s), "al": (1110 * s, gy - 18 * s),
        "kr": (1360 * s, gy - 120 * s), "ar": (1420 * s, gy - 18 * s),
    }
    hit = (1080 * s, gy - 455 * s)
    # the impact: a flash and a burst of sandy dust off the jaw
    fx = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(fx)
    for _ in range(60):
        ang = rng.normal(0.25, 0.9)
        r = rng.uniform(40, 330) * s
        x, y = hit[0] + r * np.cos(ang), hit[1] + r * np.sin(ang) * 0.75
        rr = rng.uniform(14, 52) * s * (1 - r / (400 * s))
        d.ellipse([x - rr, y - rr, x + rr, y + rr], fill=(214, 182, 136, int(rng.uniform(50, 130))))
    fx = fx.filter(ImageFilter.GaussianBlur(9 * s))
    flash = Image.new("RGBA", img.size, (0, 0, 0, 0))
    fd = ImageDraw.Draw(flash)
    pts = []
    for i in range(24):
        ang = np.radians(i * 15)
        r = (150 if i % 2 == 0 else 60) * s * rng.uniform(0.8, 1.2)
        pts.append((hit[0] + r * np.cos(ang), hit[1] + r * np.sin(ang)))
    fd.polygon(pts, fill=(255, 214, 130, 230))
    flash = flash.filter(ImageFilter.GaussianBlur(5 * s))
    grains = Image.new("RGBA", img.size, (0, 0, 0, 0))
    noise_dots(ImageDraw.Draw(grains), rng, 320, (hit[0] - 120 * s, hit[1] - 260 * s, hit[0] + 520 * s, hit[1] + 300 * s),
               2 * s, 6 * s, (240, 220, 180))
    # dust falling off the one taking the punch
    for _ in range(120):
        x = rng.uniform(1100, 1330) * s
        y = rng.uniform(gy - 450 * s, gy - 40 * s)
        r = rng.uniform(1.5, 4.5) * s
        ImageDraw.Draw(grains).ellipse([x - r, y - r, x + r, y + r], fill=(226, 200, 156, int(rng.uniform(60, 190))))
    img.alpha_composite(fighter(img.size, b, (30, 32, 40), (-0.9, -0.3)))
    img.alpha_composite(fighter(img.size, a, (24, 26, 34), (0.6, -0.8)))
    img.alpha_composite(fx)
    img.alpha_composite(flash)
    img.alpha_composite(grains)
    img = img.resize((W, H), Image.LANCZOS)
    title = big_text("KNUCKLEDUST", 150, STEEL_TONES, outline=7, shadow=8)
    img.alpha_composite(title, ((W - title.width) // 2, 40))
    sub = big_text("PHYSICS RAGDOLL BRAWLER", 54, AMBER_TONES, outline=5, shadow=5)
    img.alpha_composite(sub, ((W - sub.width) // 2, 40 + title.height + 6))
    return img.convert("RGB")


def thumb_spin():
    rng = np.random.default_rng(5)
    img = radial(W, H, W * 0.5, H * 0.56, W * 0.62, (120, 74, 30), (20, 21, 24), 1.2).convert("RGBA")
    grains = Image.new("RGBA", img.size, (0, 0, 0, 0))
    noise_dots(ImageDraw.Draw(grains), rng, 500, (0, 0, W, H), 1.5, 4.5, (236, 210, 170), (30, 120))
    img.alpha_composite(grains.filter(ImageFilter.GaussianBlur(0.6)))
    # the reel: a steel window with five move cards, the middle one picked out in amber
    panel = A.draw_panel(1500, 520, border=40)
    img.alpha_composite(panel, ((W - 1500) // 2, 330))
    names = ["UPPERCUT", "DROPKICK", "HAYMAKER", "LEG SWEEP", "HEADBUTT"]  # all in the pool
    cw, ch, gap = 250, 360, 26
    x0 = (W - (5 * cw + 4 * gap)) // 2
    for i, name in enumerate(names):
        mid = i == 2
        card = A.draw_button(cw, ch, "hot" if mid else "up")
        img.alpha_composite(card, (x0 + i * (cw + gap), 410))
        glyph = [A.g_punch, A.g_kick, A.fist, A.g_kick, A.g_grab][i]
        ic = stamp(glyph, 170, margin=10, tones=AMBER_TONES if mid else STEEL_TONES, outline=4, shadow=4)
        img.alpha_composite(ic, (x0 + i * (cw + gap) + (cw - 170) // 2, 440))
        f = ImageFont.truetype(FONT, 30)
        d = ImageDraw.Draw(img)
        d.text((x0 + i * (cw + gap) + cw / 2, 700), name, font=f, anchor="mm",
               fill=(255, 214, 140) if mid else (220, 222, 226), stroke_width=3, stroke_fill=(14, 15, 17))
    # a pointer over the winner
    d = ImageDraw.Draw(img)
    px = W / 2
    d.polygon([(px - 34, 352), (px + 34, 352), (px, 404)], fill=AMBER + (255,), outline=(14, 15, 17), width=4)
    title = big_text("SPIN FOR MOVES", 120, STEEL_TONES, outline=7, shadow=8)
    img.alpha_composite(title, ((W - title.width) // 2, 70))
    sub = big_text("50 MOVES  ·  EQUIP FOUR  ·  KNOCK THEM OUT", 46, AMBER_TONES, outline=5, shadow=5)
    img.alpha_composite(sub, ((W - sub.width) // 2, 900))
    return img.convert("RGB")


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    makers = {
        "pass_SkipSpin.png": pass_skip_spin,
        "icon.png": experience_icon,
        "thumb_1.png": thumb_fight,
        "thumb_2.png": thumb_spin,
    }
    only = sys.argv[2:]  # optional: just these files (the rest are read back from OUT_DIR)
    made = {}
    for name, fn in makers.items():
        path = os.path.join(out, name)
        if only and name not in only and os.path.exists(path):
            made[name] = Image.open(path).convert("RGBA" if name.startswith("pass") else "RGB")
            continue
        made[name] = fn()
        made[name].save(path)
        print("wrote", path, made[name].size)
    sheet = Image.new("RGB", (1920 + 40, 512 + 1080 * 2 + 80), (60, 62, 66))
    sheet.paste(made["pass_SkipSpin.png"], (20, 20), made["pass_SkipSpin.png"])
    sheet.paste(made["icon.png"], (560, 20))
    sheet.paste(made["thumb_1.png"], (20, 552))
    sheet.paste(made["thumb_2.png"], (20, 552 + 1080 + 20))
    sheet.save(os.path.join(out, "preview.png"))


if __name__ == "__main__":
    main()
