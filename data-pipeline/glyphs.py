"""Build MapLibre glyph PBFs (SDF fonts) bundled with the app, so labels work offline and we can
use our own typeface for peak names.

- Alegreya Italic (OFL, variable): "Alegreya-BoldItalic" (wght 700) for peak names,
  "Alegreya-Italic" (wght 400) for elevations / saddles
- Noto Sans Regular / Bold / Italic: copied from OpenFreeMap's glyph server (same SDF format)

Usage: .venv/bin/python -I glyphs.py
Output: ../ios/Tatry/Resources/glyphs/{fontstack}/{start}-{end}.pbf
"""
import os
import subprocess
import sys

import freetype
import numpy as np
from scipy.ndimage import distance_transform_edt

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import HERE, OUT_DIR, USER_AGENT, log  # noqa: E402

OUT = os.path.join(OUT_DIR, "glyphs")
RANGES = [0, 256, 512, 768, 7680, 8192]       # Latin, Latin Ext-A/B, combining, Latin Ext Additional, punctuation
SIZE, BUFFER, RADIUS, CUTOFF, SS = 24, 3, 8, 0.25, 4


def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def field(num, wire, payload):
    key = varint((num << 3) | wire)
    if wire == 0:
        return key + varint(payload)
    return key + varint(len(payload)) + payload


def zigzag(n):
    return (n << 1) ^ (n >> 31)


def sdf_glyph(face, code):
    """Returns (bitmap bytes, width, height, left, top, advance) at SIZE px."""
    face.set_pixel_sizes(0, SIZE * SS)
    face.load_char(chr(code), freetype.FT_LOAD_RENDER | freetype.FT_LOAD_NO_HINTING)
    g = face.glyph
    bm = g.bitmap
    asc = round(face.size.ascender / 64 / SS)
    advance = round(g.advance.x / 64 / SS)
    if bm.width == 0 or bm.rows == 0:
        return b"", 0, 0, 0, -asc, advance
    hi = np.array(bm.buffer, dtype=np.uint8).reshape(bm.rows, bm.pitch)[:, :bm.width] > 127
    w, h = int(np.ceil(bm.width / SS)), int(np.ceil(bm.rows / SS))
    pad = BUFFER * SS + SS
    canvas = np.zeros((h * SS + 2 * pad, w * SS + 2 * pad), dtype=bool)
    canvas[pad:pad + bm.rows, pad:pad + bm.width] = hi
    outside = distance_transform_edt(~canvas)
    inside = distance_transform_edt(canvas)
    dist = (outside - inside) / SS                    # signed distance in SIZE-px units, + outside
    ow, oh = w + 2 * BUFFER, h + 2 * BUFFER
    ys = ((np.arange(oh) - BUFFER + 0.5) * SS + pad).astype(int)
    xs = ((np.arange(ow) - BUFFER + 0.5) * SS + pad).astype(int)
    d = dist[np.clip(ys, 0, dist.shape[0] - 1)][:, np.clip(xs, 0, dist.shape[1] - 1)]
    val = np.clip(255 - 255 * (d / RADIUS + CUTOFF), 0, 255).astype(np.uint8)
    left = round(g.bitmap_left / SS)
    top = round(g.bitmap_top / SS) - asc
    return val.tobytes(), w, h, left, top, advance


def build_stack(name, path, wght):
    face = freetype.Face(path)
    try:
        face.set_var_design_coords((wght,))
    except Exception as e:  # noqa
        log("  variation not set:", e)
    charmap = {c for c, _ in face.get_chars()}
    for start in RANGES:
        end = start + 255
        glyphs = b""
        for code in range(start, end + 1):
            if code not in charmap:
                continue
            bmp, w, h, left, top, adv = sdf_glyph(face, code)
            msg = field(1, 0, code)
            if bmp:
                msg += field(2, 2, bmp)
            msg += field(3, 0, w) + field(4, 0, h) + field(5, 0, zigzag(left)) + field(6, 0, zigzag(top)) + field(7, 0, adv)
            glyphs += field(3, 2, msg)
        stack = field(1, 2, name.encode()) + field(2, 2, ("%d-%d" % (start, end)).encode()) + glyphs
        os.makedirs(os.path.join(OUT, name), exist_ok=True)
        with open(os.path.join(OUT, name, "%d-%d.pbf" % (start, end)), "wb") as f:
            f.write(field(1, 2, stack))
    log("built", name)


def copy_noto(local, remote):
    os.makedirs(os.path.join(OUT, local), exist_ok=True)
    for start in RANGES:
        rng = "%d-%d" % (start, start + 255)
        url = "https://tiles.openfreemap.org/fonts/%s/%s.pbf" % (remote.replace(" ", "%20"), rng)
        subprocess.run(["curl", "-sS", "--fail", "-A", USER_AGENT, "-o", os.path.join(OUT, local, rng + ".pbf"), url], check=True)
    log("copied", local)


if __name__ == "__main__":
    font = os.path.join(HERE, "fonts", "Alegreya-Italic[wght].ttf")
    build_stack("Alegreya-BoldItalic", font, 700)
    build_stack("Alegreya-Italic", font, 450)
    for local, remote in (("NotoSans-Regular", "Noto Sans Regular"), ("NotoSans-Bold", "Noto Sans Bold"), ("NotoSans-Italic", "Noto Sans Italic")):
        copy_noto(local, remote)
    total = sum(os.path.getsize(os.path.join(dp, f)) for dp, _, fs in os.walk(OUT) for f in fs)
    log("glyphs: %.2f MB" % (total / 1e6))
