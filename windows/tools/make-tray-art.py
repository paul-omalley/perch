#!/usr/bin/env python3
"""Makes the bird art for the Windows tray icon (src/Perch.Windows/Assets/TrayArt/*.png).

It reuses the Mac's drawing code (scripts/make-icons.py: the same bird, the same bird on a mouse) but at 256 pixels, because the
Windows tray is drawn at 16, 20, 24, 32 pixels and more (100% to 300% scaling) and each size is averaged down from this one master.
The monochrome pictures are black with the shape as their alpha; the program re-inks them white or near-black for the taskbar.

  python3 windows/tools/make-tray-art.py        (needs Pillow)
"""
import importlib.util, os
from PIL import Image, ImageChops, ImageFilter

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(os.path.dirname(here))
spec = importlib.util.spec_from_file_location("make_icons", os.path.join(root, "scripts", "make-icons.py"))
mi = importlib.util.module_from_spec(spec); spec.loader.exec_module(mi)

PX = 256
PAD = 0.03          # clear space round the picture (the Mac uses 0.06; a tray icon has no menu bar padding of its own)
out = os.path.join(root, "windows", "src", "Perch.Windows", "Assets", "TrayArt")
os.makedirs(out, exist_ok=True)


def template(mask, name):
    img = Image.new("RGBA", (PX, PX), (0, 0, 0, 0)); img.putalpha(mi.fit(mask, PX, PAD)); img.save(os.path.join(out, name))


template(mi.bird(512, 480, 190, colour=False), "tray-bird.png")
pair = mi.mouse(colour=False)
gap = mi.bird(500, 440, 150, colour=False, legs=False).filter(ImageFilter.MaxFilter(25))
pair = ImageChops.subtract(pair, gap); pair = ImageChops.lighter(pair, mi.bird(500, 440, 150, colour=False, legs=False))
template(pair, "tray-bird-on-mouse.png")

cb = mi.bird(512, 480, 190, colour=True); cb = cb.crop(cb.getbbox())
side = max(cb.size); sq = Image.new("RGBA", (side, side), (0, 0, 0, 0)); sq.paste(cb, ((side - cb.width) // 2, (side - cb.height) // 2))
inner = round(PX * (1 - 2 * PAD)); sq = sq.resize((inner, inner), Image.LANCZOS)
final = Image.new("RGBA", (PX, PX), (0, 0, 0, 0)); final.paste(sq, ((PX - inner) // 2, (PX - inner) // 2)); final.save(os.path.join(out, "tray-bird-colour.png"))
print("wrote", out)
