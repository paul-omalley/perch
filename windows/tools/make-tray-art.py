#!/usr/bin/env python3
"""Makes the Windows app icon (src/Perch.Windows/Assets/Perch.ico) and tray art (src/Perch.Windows/Assets/TrayArt/*.png).

Reuses the Mac's rendered artwork from Resources/AppIcon.icon/Assets/ and Resources/MenuBar/, keeping the existing
monochrome Bird and Bird-on-mouse silhouettes from scripts/make-icons.py.

  python3 windows/tools/make-tray-art.py        (needs Pillow)
"""
import importlib.util, io, os, struct
from PIL import Image, ImageChops, ImageDraw, ImageFilter

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(os.path.dirname(here))
spec = importlib.util.spec_from_file_location("make_icons", os.path.join(root, "scripts", "make-icons.py"))
mi = importlib.util.module_from_spec(spec); spec.loader.exec_module(mi)

PX = 256
PAD = 0.03
out = os.path.join(root, "windows", "src", "Perch.Windows", "Assets", "TrayArt")
ico_path = os.path.join(root, "windows", "src", "Perch.Windows", "Assets", "Perch.ico")
os.makedirs(out, exist_ok=True)


def template(mask, name):
    img = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
    img.putalpha(mi.fit(mask, PX, PAD))
    img.save(os.path.join(out, name))


def fit_rgba(src_path, dst_name, pad=PAD):
    im = Image.open(src_path).convert("RGBA")
    bbox = im.getbbox()
    if bbox:
        im = im.crop(bbox)
    side = max(im.size)
    sq = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    sq.paste(im, ((side - im.width) // 2, (side - im.height) // 2))
    inner = round(PX * (1 - 2 * pad))
    sq = sq.resize((inner, inner), Image.LANCZOS)
    final = Image.new("RGBA", (PX, PX), (0, 0, 0, 0))
    final.paste(sq, ((PX - inner) // 2, (PX - inner) // 2))
    final.save(os.path.join(out, dst_name))


def make_app_icon():
    assets = os.path.join(root, "Resources", "AppIcon.icon", "Assets")
    base = 1024
    # Rounded square backdrop matching Resources/AppIcon.icon/icon.json (warm cream #F7F5F0).
    canvas = Image.new("RGBA", (base, base), (0, 0, 0, 0))
    mask = Image.new("L", (base, base), 0)
    draw = ImageDraw.Draw(mask)
    draw.rounded_rectangle((32, 32, base - 32, base - 32), radius=210, fill=255)
    bg = Image.new("RGBA", (base, base), (247, 245, 240, 255))
    canvas.paste(bg, (0, 0), mask)

    scale = 1.18
    art = Image.new("RGBA", (base, base), (0, 0, 0, 0))
    for name in ("beans.png", "plastic.png", "stamp.png", "gloss.png"):
        layer = Image.open(os.path.join(assets, name)).convert("RGBA")
        art.alpha_composite(layer)
    sw = round(base * scale)
    scaled = art.resize((sw, sw), Image.LANCZOS)
    ox = (sw - base) // 2
    oy = (sw - base) // 2
    cropped = scaled.crop((ox, oy, ox + base, oy + base))
    # Mask art neatly inside the rounded square.
    masked_art = Image.new("RGBA", (base, base), (0, 0, 0, 0))
    masked_art.paste(cropped, (0, 0), mask)
    canvas.alpha_composite(masked_art)

    sizes = [16, 24, 32, 48, 64, 128, 256]
    pngs = []
    for s in sizes:
        buf = io.BytesIO()
        canvas.resize((s, s), Image.LANCZOS).save(buf, format="PNG")
        pngs.append((s, buf.getvalue()))

    # Write PNG-in-ICO container.
    header = struct.pack("<HHH", 0, 1, len(pngs))
    offset = 6 + 16 * len(pngs)
    entries = []
    for s, data in pngs:
        b = 0 if s >= 256 else s
        entries.append(struct.pack("<BBBBHHII", b, b, 0, 0, 1, 32, len(data), offset))
        offset += len(data)
    with open(ico_path, "wb") as f:
        f.write(header)
        for e in entries:
            f.write(e)
        for _, data in pngs:
            f.write(data)
    print("wrote", ico_path)


template(mi.bird(512, 480, 190, colour=False), "tray-bird.png")
pair = mi.mouse(colour=False)
gap = mi.bird(500, 440, 150, colour=False, legs=False).filter(ImageFilter.MaxFilter(25))
pair = ImageChops.subtract(pair, gap)
pair = ImageChops.lighter(pair, mi.bird(500, 440, 150, colour=False, legs=False))
template(pair, "tray-bird-on-mouse.png")

mb = os.path.join(root, "Resources", "MenuBar")
fit_rgba(os.path.join(mb, "menubar-bird-colour.png"), "tray-bird-colour.png")
fit_rgba(os.path.join(mb, "menubar-bag.png"), "tray-bag.png")
fit_rgba(os.path.join(mb, "menubar-bag-beans.png"), "tray-bag-beans.png")
fit_rgba(os.path.join(mb, "menubar-bag-colour.png"), "tray-bag-colour.png")
fit_rgba(os.path.join(mb, "menubar-bag-beans-colour.png"), "tray-bag-beans-colour.png")
make_app_icon()
print("wrote", out)
