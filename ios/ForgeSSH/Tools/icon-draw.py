#!/usr/bin/env python3
"""ForgeSSH icon candidates drawn in code, ArgoSSH liquid-glass form."""
from PIL import Image, ImageDraw, ImageFilter
import math, os

S = 1024
OUT = os.path.expanduser("~/workspace/imagine_media")
os.makedirs(OUT, exist_ok=True)

def aurora():
    img = Image.new("RGB", (S, S), (38, 28, 92))
    blobs = Image.new("RGB", (S, S), (38, 28, 92))
    d = ImageDraw.Draw(blobs)
    for (x, y, r, c) in [
        (150, 120, 520, (37, 99, 235)),    # blue top-left
        (900, 160, 520, (147, 51, 234)),   # purple top-right
        (180, 920, 480, (219, 39, 119)),   # pink bottom-left
        (900, 900, 480, (14, 116, 233)),   # blue bottom-right
        (520, 520, 420, (76, 29, 149)),    # deep center
    ]:
        d.ellipse([x-r, y-r, x+r, y+r], fill=c)
    return blobs.filter(ImageFilter.GaussianBlur(180))

def glass_tile(base):
    img = base.convert("RGBA")
    tile = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(tile)
    box = [150, 190, 874, 834]
    d.rounded_rectangle(box, radius=190, fill=(255, 255, 255, 72),
                        outline=(255, 255, 255, 190), width=4)
    # top gloss
    gloss = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(gloss)
    gd.ellipse([80, 40, 944, 560], fill=(255, 255, 255, 46))
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=190, fill=255)
    gloss.putalpha(Image.composite(gloss.split()[3], Image.new("L", (S, S), 0), mask))
    img.alpha_composite(tile)
    img.alpha_composite(gloss.filter(ImageFilter.GaussianBlur(30)))
    return img

def bolt(d, cx, cy, h, color=(250, 204, 21, 255)):
    w = h * 0.52
    pts = [(cx + w*0.18, cy - h/2), (cx - w/2, cy + h*0.08),
           (cx - w*0.02, cy + h*0.08), (cx - w*0.22, cy + h/2),
           (cx + w/2, cy - h*0.10), (cx + w*0.04, cy - h*0.10)]
    d.polygon(pts, fill=color)

def chevron(d, cx, cy, size, width=64, color=(255, 255, 255, 255)):
    d.line([(cx - size/2, cy - size/2), (cx + size/2, cy), (cx - size/2, cy + size/2)],
           fill=color, width=width, joint="curve")
    for (x, y) in [(cx - size/2, cy - size/2), (cx - size/2, cy + size/2)]:
        d.ellipse([x-width/2, y-width/2, x+width/2, y+width/2], fill=color)

def flame(d, cx, cy, h):
    # teardrop flame: outer orange, inner yellow
    for scale, color in [(1.0, (249, 115, 22, 255)), (0.58, (250, 204, 21, 255))]:
        hh, ww = h*scale, h*0.62*scale
        pts = []
        for i in range(61):
            t = i/60 * 2*math.pi
            x = math.sin(t) * ww/2 * (1 - 0.35*math.cos(t))
            y = -math.cos(t) * hh/2
            pts.append((cx + x, cy + hh*0.08 + y))
        d.polygon(pts, fill=color)

def make(name, draw_fn):
    img = glass_tile(aurora())
    d = ImageDraw.Draw(img)
    draw_fn(d)
    p = os.path.join(OUT, name)
    img.convert("RGB").save(p)
    print(p)

# 1: > + flame
make("forgessh-code-1-flame.png", lambda d: (chevron(d, 400, 512, 300), flame(d, 660, 512, 380)))
# 2: tunnel rings
def rings(d):
    for i, r in enumerate([250, 185, 122, 62]):
        a = 255 - i*28
        d.ellipse([512-r, 512-r, 512+r, 512+r], outline=(255, 255, 255, a), width=34)
    d.ellipse([512-26, 512-26, 512+26, 512+26], fill=(94, 234, 212, 255))
make("forgessh-code-2-rings.png", rings)
# 3: F + bolt
def f_bolt(d):
    d.rounded_rectangle([330, 330, 400, 694], radius=18, fill=(255, 255, 255, 255))
    d.rounded_rectangle([330, 330, 560, 400], radius=18, fill=(255, 255, 255, 255))
    d.rounded_rectangle([330, 477, 520, 540], radius=18, fill=(255, 255, 255, 255))
    bolt(d, 660, 512, 400)
make("forgessh-code-3-f.png", f_bolt)
# 4: anvil + sparks
def anvil(d):
    d.polygon([(300, 430), (724, 430), (640, 510), (560, 510), (560, 590),
               (640, 590), (640, 660), (384, 660), (384, 590), (464, 590),
               (464, 510), (384, 510)], fill=(255, 255, 255, 255))
    for (x, y, r) in [(420, 350, 16), (512, 300, 20), (604, 350, 16), (466, 262, 12), (558, 262, 12)]:
        d.ellipse([x-r, y-r, x+r, y+r], fill=(249, 115, 22, 255))
make("forgessh-code-4-anvil.png", anvil)
