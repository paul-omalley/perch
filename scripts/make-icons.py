#!/usr/bin/env python3
"""Draws Perch's artwork with Pillow (pip install pillow):

  Resources/AppIcon.icon/Assets/bag.png, stamp.png    the two layers of the app icon: a zip bag with the bird stamped on it (Icon Composer format)
  Resources/MenuBar/menubar-*.png                      menu bar icons: monochrome "template" silhouettes and a colour bird

Everything is drawn from shapes at twice the size and scaled down, so the edges are smooth. Run from the project folder:
  python3 scripts/make-icons.py
Colours and geometry are the constants below; the bird faces left, centred on (500, 455) in a 1024 square.
"""
import os
from PIL import Image, ImageDraw, ImageChops, ImageFilter

S = 2048; K = S / 1024
CORAL = (255, 138, 91, 255); CORAL_D = (226, 98, 62, 255); CORAL_M = (246, 120, 78, 255)
CREAM = (255, 236, 214, 255); AMBER = (255, 196, 64, 255); INK = (28, 36, 48, 255)
MOUSE_BODY = (238, 243, 248, 255); MOUSE_UNDER = (170, 184, 200, 255); MOUSE_SEAM = (176, 190, 206, 255); MOUSE_WHEEL = (66, 84, 104, 255)


def canvas(mode="RGBA"): return Image.new(mode, (S, S), (0, 0, 0, 0) if mode == "RGBA" else 0)
def sc(pts): return [(x * K, y * K) for x, y in pts]
def ell(d, cx, cy, rx, ry, fill): d.ellipse([(cx - rx) * K, (cy - ry) * K, (cx + rx) * K, (cy + ry) * K], fill=fill)


def rot_ell(layer, cx, cy, rx, ry, deg, fill):
    t = canvas(layer.mode); ell(ImageDraw.Draw(t), cx, cy, rx, ry, fill)
    t = t.rotate(deg, center=(cx * K, cy * K), resample=Image.BICUBIC)
    layer.alpha_composite(t) if layer.mode == "RGBA" else layer.paste(ImageChops.lighter(layer, t))


def bez(p0, p1, p2, p3, n=40):
    return [((1 - t) ** 3 * p0[0] + 3 * (1 - t) ** 2 * t * p1[0] + 3 * (1 - t) * t * t * p2[0] + t ** 3 * p3[0],
             (1 - t) ** 3 * p0[1] + 3 * (1 - t) ** 2 * t * p1[1] + 3 * (1 - t) * t * t * p2[1] + t ** 3 * p3[1]) for t in [i / n for i in range(n + 1)]]


def bird(cx=500, cy=455, r=150, colour=True, legs=True):
    """The bird. colour=False draws a one-colour mask (white) with the eye and wing line cut out, for template icons."""
    mode = "RGBA" if colour else "L"
    L = canvas(mode); d = ImageDraw.Draw(L); f = r / 165
    one = 255
    def P(x, y): return (cx + (x - 512) * f, cy + (y - 400) * f)
    def c(v): return v if colour else one
    for col, off in ((CORAL_D, 0), (CORAL_M, 34)):                 # tail: two curved feathers
        top = bez(P(610, 380 + off), P(720, 330 + off * .6), P(800, 290 + off * .3), P(860, 300 + off * .2))
        bot = bez(P(860, 300 + off * .2), P(850, 372 + off * .3), P(760, 430 + off * .6), P(640, 450 + off))
        d.polygon(sc(top + bot), fill=c(col))
    for x in (468, 548) if legs else ():                           # legs
        d.line(sc([P(x, 545), P(x, 598)]), fill=c(AMBER), width=int((15 if colour else 22) * f * K))
        d.line(sc([P(x, 598), P(x - 30, 606)]), fill=c(AMBER), width=int((13 if colour else 20) * f * K))
        d.line(sc([P(x, 598), P(x + 6, 612)]), fill=c(AMBER), width=int((11 if colour else 18) * f * K))
    ell(d, *P(512, 400), r, r, c(CORAL))
    if colour:
        ell(d, *P(450, 456), 120 * f, 96 * f, CREAM)
        rot_ell(L, *P(566, 424), 108 * f, 64 * f, -26, CORAL_D)
        d = ImageDraw.Draw(L)
    d.polygon(sc([P(468, 256), P(448, 186), P(506, 238)]), fill=c(CORAL_D))
    d.polygon(sc([P(505, 244), P(512, 166), P(552, 244)]), fill=c(CORAL_D))
    d.polygon(sc([P(352, 372), P(262, 398), P(350, 426)]), fill=c(AMBER))
    if colour:
        ell(d, *P(418, 350), 25 * f, 25 * f, INK); ell(d, *P(428, 341), 8.5 * f, 8.5 * f, (255, 255, 255, 255))
    else:
        ell(d, *P(418, 350), 30 * f, 30 * f, 0)                    # the eye, cut out
    return L


def mouse(colour=True):
    """A mouse seen from the side: a rounded wedge, higher at the back (right), with a button seam and a wheel."""
    mode = "RGBA" if colour else "L"
    outline = (bez((190, 860), (170, 700), (300, 610), (470, 600)) + bez((470, 600), (640, 590), (800, 650), (838, 790)) +
               bez((838, 790), (850, 860), (800, 905), (730, 905)) + bez((730, 905), (250, 905), (250, 905), (250, 905), 2) +
               bez((250, 905), (210, 905), (192, 890), (190, 860)))
    L = canvas(mode); d = ImageDraw.Draw(L)
    d.polygon(sc(outline), fill=MOUSE_BODY if colour else 255)
    if colour:
        m = canvas("L"); ImageDraw.Draw(m).polygon(sc(outline), fill=255)
        band = canvas(); ImageDraw.Draw(band).rectangle([0, 842 * K, S, S], fill=MOUSE_UNDER)
        clipped = canvas(); clipped.paste(band, (0, 0), ImageChops.multiply(m, band.split()[3])); L.alpha_composite(clipped)
        d = ImageDraw.Draw(L)
    d.line(sc(bez((262, 680), (360, 690), (404, 760), (410, 842))), fill=MOUSE_SEAM if colour else 0, width=int((11 if colour else 22) * K))
    d.rounded_rectangle([300 * K, 604 * K, 372 * K, 654 * K], radius=22 * K, fill=MOUSE_WHEEL if colour else 0)
    return L


# ---- The zip bag (app icon and the "Zip bag" menu bar picture) --------------------------------------------------------------------------------------
BAG = dict(l=190, r=834, t=160, b=905)                      # the bag's outer edge in the 1024 square
BAG_STAMP = (232, 104, 66, 255)                             # the bird's ink: the coral's deeper shade, as a rubber stamp would print it
ZIP = (46, 164, 142, 255); ZIP_D = (30, 120, 104, 255); ZIP_L = (150, 224, 206, 255)


def rrect(d, x0, y0, x1, y1, r, fill=None, outline=None, width=0):
    d.rounded_rectangle([x0 * K, y0 * K, x1 * K, y1 * K], radius=r * K, fill=fill, outline=outline, width=int(width * K))


def bag_shape(inset=0):
    """The bag's outline as an L mask: square-ish top corners, rounder bottom ones. `inset` shrinks it all round."""
    m = canvas("L"); d = ImageDraw.Draw(m)
    rrect(d, BAG["l"] + inset, BAG["t"] + inset, BAG["r"] - inset, BAG["b"] - inset, 44, fill=255)
    top = canvas("L"); ImageDraw.Draw(top).rectangle([0, 0, S, (BAG["t"] + 90) * K], fill=255)
    sq = canvas("L"); rrect(ImageDraw.Draw(sq), BAG["l"] + inset, BAG["t"] + inset, BAG["r"] - inset, BAG["t"] + 160, 14, fill=255)
    return ImageChops.lighter(ImageChops.multiply(m, ImageChops.invert(top)), ImageChops.lighter(ImageChops.multiply(m, top), sq).point(lambda v: v))


def bag_layer():
    """The app icon's bag: a clear zip bag with sealed edges, a zip track and a slider, lit from the top left."""
    L = canvas(); mask = bag_shape()
    body = canvas(); bd = ImageDraw.Draw(body)
    for y in range(int(BAG["t"] * K), int(BAG["b"] * K) + 1):   # a soft top to bottom gradient, whiter at the top
        t = (y / K - BAG["t"]) / (BAG["b"] - BAG["t"]); bd.line([(0, y), (S, y)], fill=(int(255 - 22 * t), int(255 - 12 * t), int(255 - 6 * t), int(246 - 30 * t)))
    L.paste(body, (0, 0), mask)
    d = ImageDraw.Draw(L)
    edge = (186, 200, 214, 255)
    seal = (206, 217, 228, 255)
    for x in (BAG["l"] + 42, BAG["r"] - 42):                      # the sealed side margins
        d.line([(x * K, (BAG["t"] + 16) * K), (x * K, (BAG["b"] - 38) * K)], fill=seal, width=int(5 * K))
    d.line([((BAG["l"] + 42) * K, (BAG["b"] - 42) * K), ((BAG["r"] - 42) * K, (BAG["b"] - 42) * K)], fill=seal, width=int(5 * K))
    # the zip track: one closed band with a light top edge, a dark lower edge and a slider at the right
    zt, zb = 236, 292
    rrect(d, BAG["l"] + 4, zt, BAG["r"] - 4, zb, 14, fill=ZIP)
    d.line([((BAG["l"] + 22) * K, (zt + 10) * K), ((BAG["r"] - 22) * K, (zt + 10) * K)], fill=ZIP_L, width=int(7 * K))
    d.line([((BAG["l"] + 22) * K, (zb - 9) * K), ((BAG["r"] - 22) * K, (zb - 9) * K)], fill=ZIP_D, width=int(7 * K))
    rrect(d, 690, zt - 22, 770, zb + 22, 18, fill=ZIP_D); rrect(d, 700, zt - 12, 760, zb + 12, 12, fill=ZIP)
    # a sheen down the left and a fainter crease, both kept inside the bag
    sheen = canvas(); sd = ImageDraw.Draw(sheen)
    sd.polygon(sc([(250, 330), (330, 330), (470, 880), (390, 880)]), fill=(255, 255, 255, 120))
    sd.polygon(sc([(350, 330), (372, 330), (512, 880), (490, 880)]), fill=(255, 255, 255, 70))
    sheen = Image.composite(sheen, canvas(), mask); L.alpha_composite(sheen)
    d = ImageDraw.Draw(L)
    d.line(sc(bez((190, 880), (230, 850), (260, 860), (300, 905))), fill=(214, 224, 234, 255), width=int(4 * K))  # a crimp at the bottom corner
    outline = canvas("L"); ImageDraw.Draw(outline).bitmap((0, 0), mask, fill=255)
    ring = ImageChops.subtract(mask, mask.filter(ImageFilter.MinFilter(int(12 * K) | 1)))
    edgeimg = canvas(); edgeimg.paste(Image.new("RGBA", (S, S), edge), (0, 0), ring); L.alpha_composite(edgeimg)
    return L


def stamp_mask(cx, cy, r, wing_line=True):
    """The bird as a one-ink stamp (white on black): the silhouette with the eye and a wing outline cut out."""
    m = bird(cx, cy, r, colour=False, legs=False); f = r / 165
    def P(x, y): return (cx + (x - 512) * f, cy + (y - 400) * f)
    wing = canvas("L"); wd = ImageDraw.Draw(wing)
    x, y = P(566, 424); rx, ry = 108 * f, 64 * f
    wd.ellipse([(x - rx) * K, (y - ry) * K, (x + rx) * K, (y + ry) * K], outline=255, width=int(max(9 * f, 5) * K))
    wing = wing.rotate(-26, center=(x * K, y * K), resample=Image.BICUBIC)
    inside = canvas("L"); ImageDraw.Draw(inside).ellipse([(x - rx) * K, (y - ry) * K, (x + rx) * K, (y + ry) * K], fill=255)
    return ImageChops.subtract(m, wing) if wing_line else m


def stamp_layer():
    """The bird printed on the bag in one ink, a touch lighter than solid so the bag shows through it."""
    mask = stamp_mask(495, 650, 132)
    L = canvas(); L.paste(Image.new("RGBA", (S, S), BAG_STAMP[:3] + (232,)), (0, 0), mask)
    return L


def bean_mask(inner_top, inset):
    """Coffee beans heaped inside the bag from the bottom up to a mound, as one mask (beans are separated by a thin gap)."""
    inner = bag_shape(inset); m = canvas("L"); d = ImageDraw.Draw(m)
    rows = [(BAG["b"] - 84 - i * 92) for i in range(6)]
    for ri, y in enumerate(rows):
        off = 0 if ri % 2 == 0 else 75
        for k in range(-1, 7):
            x = BAG["l"] + 40 + k * 150 + off
            top = inner_top + 70 * (1 - ((x - 512) / 322) ** 2) * -1 + 70      # a mound: higher in the middle
            if y < top: continue
            ang = (-24, 18, -8, 30, -34, 12)[(ri * 3 + k) % 6]
            t = canvas("L"); td = ImageDraw.Draw(t)
            td.ellipse([(x - 66) * K, (y - 48) * K, (x + 66) * K, (y + 48) * K], fill=255)
            td.line(sc(bez((x - 52, y + 4), (x - 18, y - 28), (x + 18, y + 28), (x + 52, y - 4), 16)), fill=0, width=int(26 * K))   # the bean's seam
            m.paste(ImageChops.lighter(m, t.rotate(ang, center=(x * K, y * K), resample=Image.BICUBIC)))
    return ImageChops.multiply(m, inner)


def bar_bag(full):
    """The menu bar bag (a template mask): its outline, a zip bar and the bird stamped on it; with `full`, beans fill it and the bird sits clear of them."""
    outer = bag_shape(0); inner = bag_shape(34)
    m = ImageChops.subtract(outer, inner)                                   # the outline
    d = ImageDraw.Draw(m); rrect(d, BAG["l"], 232, BAG["r"], 288, 8, fill=255)   # the zip
    stamp = stamp_mask(500, 640, 150, False) if not full else stamp_mask(500, 640, 128, False)
    if full:
        beans = bean_mask(330, 34)
        gap = stamp.filter(ImageFilter.MaxFilter(int(44 * K) | 1))
        m = ImageChops.lighter(m, ImageChops.subtract(beans, gap))
    return ImageChops.lighter(m, stamp)


def fit(mask, size, pad=0.06):
    """Crop a mask to its content and centre it in a square, `pad` of the size clear all round."""
    box = mask.getbbox(); m = mask.crop(box)
    inner = size * (1 - 2 * pad); s = min(inner / m.width, inner / m.height)
    m = m.resize((max(1, round(m.width * s)), max(1, round(m.height * s))), Image.LANCZOS)
    out = Image.new("L", (size, size), 0); out.paste(m, ((size - m.width) // 2, (size - m.height) // 2)); return out


def template(mask, size):
    """Black with the mask as its alpha: macOS tints a template image to suit the menu bar."""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0)); img.putalpha(fit(mask, size)); return img


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    assets = f"{root}/Resources/AppIcon.icon/Assets"; bar = f"{root}/Resources/MenuBar"
    os.makedirs(assets, exist_ok=True); os.makedirs(bar, exist_ok=True)
    bag_layer().resize((1024, 1024), Image.LANCZOS).save(f"{assets}/bag.png")
    stamp_layer().resize((1024, 1024), Image.LANCZOS).save(f"{assets}/stamp.png")

    px = 72   # drawn for an 18-point icon at up to 4x
    # the bird alone, and the bird on a mouse (a gap is cut round the bird so the two stay readable at 18 points)
    solo = bird(512, 480, 190, colour=False)
    template(solo, px).save(f"{bar}/menubar-bird.png")
    pair = mouse(colour=False); gap = bird(500, 440, 150, colour=False, legs=False).filter(ImageFilter.MaxFilter(25))
    pair = ImageChops.subtract(pair, gap); pair = ImageChops.lighter(pair, bird(500, 440, 150, colour=False, legs=False))
    template(pair, px).save(f"{bar}/menubar-bird-on-mouse.png")
    # the colour bird is not a template: it keeps its own colours
    cb = bird(512, 480, 190, colour=True); cb = cb.crop(cb.getbbox())
    side = max(cb.size); sq = Image.new("RGBA", (side, side), (0, 0, 0, 0)); sq.paste(cb, ((side - cb.width) // 2, (side - cb.height) // 2))
    sq.resize((px, px), Image.LANCZOS).save(f"{bar}/menubar-bird-colour.png")
    template(bar_bag(False), px).save(f"{bar}/menubar-bag.png")
    template(bar_bag(True), px).save(f"{bar}/menubar-bag-beans.png")
    print("wrote", assets, "and", bar)


if __name__ == "__main__":
    main()
