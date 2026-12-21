#!/usr/bin/env python3
"""Makes the Windows app icon (src/Perch.Windows/Assets/Perch.ico: the exe, the shortcut and the window) from the Mac's app icon.

The Mac icon is an Icon Composer file (Resources/AppIcon.icon): four layers (beans, plastic, stamp, gloss, drawn by scripts/icon-art and
rendered by VectorCraft) at a scale of 1.18 on a warm off-white tile. This lays the same layers on the same tile, as a rounded square with a
soft shadow (Windows has no squircle mask of its own), and writes every size Windows asks for, each resampled from the 1024 pixel master.

  python3 windows/tools/make-app-icon.py        (needs Pillow)
"""
import json, os
from PIL import Image, ImageDraw, ImageFilter

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(os.path.dirname(here))
icon = os.path.join(root, "Resources", "AppIcon.icon")
out = os.path.join(root, "windows", "src", "Perch.Windows", "Assets", "Perch.ico")

PX = 1024
spec = json.load(open(os.path.join(icon, "icon.json")))
layers = spec["groups"][0]["layers"]          # listed top first
r, g, b, _ = (float(v) for v in spec["fill"]["automatic-gradient"].split(":")[1].split(","))
fill = tuple(round(v * 255) for v in (r, g, b))

# The tile: a rounded square inset a little, so the shadow fits, filled top to bottom from the Mac's colour to a slightly deeper one.
inset, radius = 44, 210
mask = Image.new("L", (PX, PX), 0)
ImageDraw.Draw(mask).rounded_rectangle((inset, inset, PX - inset, PX - inset), radius, fill=255)
top, bottom = fill, tuple(max(0, c - 14) for c in fill)
grad = Image.new("RGBA", (PX, PX))
gd = ImageDraw.Draw(grad)
for y in range(PX):
    t = y / (PX - 1)
    gd.line([(0, y), (PX, y)], fill=tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,))

art = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
for layer in reversed(layers):
    im = Image.open(os.path.join(icon, "Assets", layer["image-name"])).convert("RGBA")
    scale = layer.get("position", {}).get("scale", 1.0) * (PX - 2 * inset) / PX
    side = round(PX * scale)
    im = im.resize((side, side), Image.LANCZOS)
    placed = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
    placed.alpha_composite(im, ((PX - side) // 2, (PX - side) // 2)) if side <= PX else placed.alpha_composite(im.crop(((side - PX) // 2, (side - PX) // 2, (side - PX) // 2 + PX, (side - PX) // 2 + PX)))
    art.alpha_composite(placed)

tile = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
tile.paste(grad, (0, 0), mask)
tile.alpha_composite(art)
tile.putalpha(Image.composite(tile.getchannel("A"), Image.new("L", (PX, PX), 0), mask))
edge = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
ImageDraw.Draw(edge).rounded_rectangle((inset, inset, PX - inset, PX - inset), radius, outline=(0, 0, 0, 40), width=4)
tile.alpha_composite(edge)

shadow = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
ImageDraw.Draw(shadow).rounded_rectangle((inset, inset + 14, PX - inset, PX - inset + 14), radius, fill=(0, 0, 0, 90))
shadow = shadow.filter(ImageFilter.GaussianBlur(18))
final = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
final.alpha_composite(shadow)
final.alpha_composite(tile)

sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
final.resize((256, 256), Image.LANCZOS).save(out, format="ICO", sizes=[(s, s) for s in sizes])
final.resize((256, 256), Image.LANCZOS).save(os.path.join(os.environ.get("PREVIEW_DIR", "/tmp"), "perch-ico-preview.png"))
print("wrote", out)
