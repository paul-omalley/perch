#!/usr/bin/env python3
"""Makes the bird and zip bag art for the Windows tray icon (src/Perch.Windows/Assets/TrayArt/*.png).

The bird and the bird on a mouse reuse the Mac's drawing code (scripts/make-icons.py: the same bird, the same bird on a mouse) at 256 pixels, because the
Windows tray is drawn at 16, 20, 24, 32 pixels and more (100% to 300% scaling) and each size is averaged down from this one master.
The monochrome pictures are black with the shape as their alpha; the program re-inks them white or near-black for the taskbar.

The colour bird and the four zip bags (empty and full of beans, one-colour and colour) are the Mac's own menu bar pictures
(Resources/MenuBar/menubar-bird-colour.png and menubar-bag*.png, 144 pixels, drawn by scripts/icon-art/make_menubar.py and rendered by
VectorCraft, which only runs on a Mac). They are trimmed to their picture and given the tray's clear space, at their own resolution.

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

bar = os.path.join(root, "Resources", "MenuBar")


def from_mac(name, out_name):
    """A Mac menu bar picture, trimmed to what is drawn, centred in a square with the tray's clear space round it."""
    im = Image.open(os.path.join(bar, name)).convert("RGBA")
    im = im.crop(im.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox())
    side = max(im.size)
    full = round(side / (1 - 2 * PAD))
    sq = Image.new("RGBA", (full, full), (0, 0, 0, 0))
    sq.paste(im, ((full - im.width) // 2, (full - im.height) // 2))
    sq.save(os.path.join(out, out_name))


from_mac("menubar-bird-colour.png", "tray-bird-colour.png")
from_mac("menubar-bag.png", "tray-bag.png")
from_mac("menubar-bag-beans.png", "tray-bag-beans.png")
from_mac("menubar-bag-colour.png", "tray-bag-colour.png")
from_mac("menubar-bag-beans-colour.png", "tray-bag-beans-colour.png")
print("wrote", out)
