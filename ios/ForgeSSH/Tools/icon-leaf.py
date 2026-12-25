#!/usr/bin/env python3
"""ForgeSSH leaf icon redrawn from Wen's reference (colors unchanged)."""
from PIL import Image, ImageDraw, ImageFilter
import math

SS = 2048
img = Image.new("RGB", (SS, SS), (24, 24, 28))
d = ImageDraw.Draw(img)

# oak leaf silhouette: lobed outline via polar radius modulation, tilted
cx, cy = SS * 0.52, SS * 0.47
tilt = math.radians(18)
pts = []
for i in range(720):
    t = i / 720 * 2 * math.pi
    # leaf body: pointed top, narrower bottom
    base = math.sin(t)
    lobes = 1 + 0.30 * math.sin(9 * t + 0.6) * abs(math.cos(t))
    rx = SS * 0.30 * lobes
    ry = SS * 0.40
    x = math.cos(t) * rx * (0.55 + 0.45 * abs(math.sin(t)))
    y = -math.sin(t) * ry
    if y > 0:
        x *= 1 - 0.35 * (y / ry)
    xr = x * math.cos(tilt) - y * math.sin(tilt)
    yr = x * math.sin(tilt) + y * math.cos(tilt)
    pts.append((cx + xr, cy + yr))

mask = Image.new("L", (SS, SS), 0)
ImageDraw.Draw(mask).polygon(pts, fill=255)
mask = mask.filter(ImageFilter.GaussianBlur(3))

# vertical gradient: orange -> red -> purple (reference colors)
stops = [(0.0, (245, 166, 35)), (0.30, (242, 101, 34)), (0.55, (227, 38, 54)),
         (0.78, (160, 32, 120)), (1.0, (109, 40, 160))]
grad = Image.new("RGB", (SS, SS))
gd = ImageDraw.Draw(grad)
for y in range(SS):
    t = y / SS
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        if t0 <= t <= t1:
            k = (t - t0) / (t1 - t0)
            gd.line([(0, y), (SS, y)], fill=tuple(int(c0[i] + (c1[i]-c0[i]) * k) for i in range(3)))
            break
img.paste(grad, (0, 0), mask)

# dark stem / center vein, diagonal
d = ImageDraw.Draw(img)
top = (cx + SS * 0.13, cy - SS * 0.38)
bot = (cx - SS * 0.20, SS * 0.97)
d.line([top, bot], fill=(30, 20, 40), width=int(SS * 0.012))

out = img.resize((1024, 1024), Image.LANCZOS)
out.save("/home/hatch/workspace/imagine_media/forgessh-icon-leaf.png")
# rounded-corner transparent version
rgba = out.convert("RGBA")
m = Image.new("L", (1024, 1024), 0)
ImageDraw.Draw(m).rounded_rectangle([0, 0, 1024, 1024], radius=230, fill=255)
rgba.putalpha(m)
rgba.save("/home/hatch/workspace/imagine_media/forgessh-icon-leaf-rounded.png")
print("ok")
