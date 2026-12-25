#!/usr/bin/env python3
"""ForgeSSH icons inspired by App Store SSH apps, redrawn with changes."""
from PIL import Image, ImageDraw, ImageFilter
import os

S = 1024
OUT = os.path.expanduser("~/workspace/imagine_media")

def save(img, name):
    p = os.path.join(OUT, name)
    img.convert("RGB").save(p)
    print(p)

def vgrad(top, bottom):
    img = Image.new("RGB", (S, S))
    d = ImageDraw.Draw(img)
    for y in range(S):
        t = y / S
        d.line([(0, y), (S, y)], fill=tuple(int(top[i] + (bottom[i]-top[i])*t) for i in range(3)))
    return img

def chevron(d, cx, cy, size, width, color):
    d.line([(cx-size/2, cy-size/2), (cx+size/2, cy), (cx-size/2, cy+size/2)],
           fill=color, width=width, joint="curve")
    for (x, y) in [(cx-size/2, cy-size/2), (cx-size/2, cy+size/2), (cx+size/2, cy)]:
        d.ellipse([x-width/2, y-width/2, x+width/2, y+width/2], fill=color)

def bolt(d, cx, cy, h, color=(250, 204, 21)):
    w = h * 0.52
    d.polygon([(cx+w*0.18, cy-h/2), (cx-w/2, cy+h*0.08), (cx-w*0.02, cy+h*0.08),
               (cx-w*0.22, cy+h/2), (cx+w/2, cy-h*0.10), (cx+w*0.04, cy-h*0.10)], fill=color)

# 1: Prompt-style white glass tile, violet chevron + small bolt (changed: bolt added, violet deeper)
img = vgrad((248, 249, 252), (226, 232, 240)).convert("RGBA")
d = ImageDraw.Draw(img)
d.rounded_rectangle([120, 120, 904, 904], radius=210, outline=(180, 188, 200, 255), width=26)
chev = Image.new("RGBA", (S, S), (0, 0, 0, 0))
chevron(ImageDraw.Draw(chev), 470, 512, 460, 120, (124, 58, 237, 255))
img.alpha_composite(chev)
d = ImageDraw.Draw(img)
bolt(d, 745, 690, 260)
save(img, "forgessh-ref-1-prompt.png")

# 2: WebSSH-style white, violet chevron + orange underscore bar (changed colors + bar position)
img = Image.new("RGB", (S, S), (255, 255, 255)).convert("RGBA")
d = ImageDraw.Draw(img)
chevron(d, 400, 430, 380, 130, (124, 58, 237, 255))
d.rounded_rectangle([560, 660, 830, 745], radius=42, fill=(249, 115, 22, 255))
save(img, "forgessh-ref-2-webssh.png")

# 3: Termius-style dark navy, silver tunnel arch outline with >_ inside (changed: arch not cloud)
img = vgrad((30, 41, 82), (10, 14, 38)).convert("RGBA")
d = ImageDraw.Draw(img)
d.rounded_rectangle([212, 212, 812, 812], radius=300, outline=(203, 213, 225, 255), width=34)
d.rounded_rectangle([300, 300, 724, 724], radius=212, outline=(100, 116, 139, 255), width=16)
chevron(d, 450, 512, 200, 52, (226, 232, 240, 255))
d.rounded_rectangle([560, 565, 660, 605], radius=20, fill=(226, 232, 240, 255))
save(img, "forgessh-ref-3-termius.png")

# 4: Blink-style circle slash, violet gradient bg, white ring, bolt-slash (changed colors + symbol)
img = vgrad((124, 58, 237), (76, 29, 149)).convert("RGBA")
d = ImageDraw.Draw(img)
d.ellipse([162, 162, 862, 862], outline=(255, 255, 255, 255), width=52)
bolt(d, 512, 512, 460, (255, 255, 255))
save(img, "forgessh-ref-4-blink.png")
