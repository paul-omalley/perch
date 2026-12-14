#!/usr/bin/env python3
"""Menu bar glyphs for Perch: a zip bag (empty, with the bird printed on it) and the same bag full of coffee beans, plus the colour bird.
Drawn black on white with tones, rendered by VectorCraft at 144 px (an 18-point icon at 8x), then each grey becomes partial transparency so macOS can tint it
as a template image. Writes menubar-bag.png, menubar-bag-beans.png and menubar-bird-colour.png into ./menubar/."""
import os, random, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from PIL import Image, ImageOps
from make_art import bag_path, L, R, T, B, ZIP_T, ZIP_B
from bird import bird_defs, bird_shapes, bird_mono_shapes

VB = "112 128 800 800"
VC = os.path.expanduser("~/Applications/VectorCraft.app/Contents/MacOS/vectorcraft-cli")
PX = 144


def wrap(body, defs="", vb=VB, bg='<rect x="-1000" y="-1000" width="3000" height="3000" fill="#fff"/>'):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{PX}" height="{PX}" viewBox="{vb}"><defs>{defs}'
            f'<clipPath id="bBodyClip"><circle r="100"/></clipPath>'
            f'<clipPath id="inside"><path d="{bag_path(34, top=ZIP_B + 6, bulge=6, rad=24)}"/></clipPath>'
            f'<filter id="halo" x="-10%" y="-10%" width="120%" height="120%"><feMorphology operator="dilate" radius="15"/><feColorMatrix type="matrix" values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  0 0 0 1 0"/></filter>'
            f'<linearGradient id="bean" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#5a5a5a"/><stop offset="0.45" stop-color="#202020"/><stop offset="1" stop-color="#000"/></linearGradient>'
            f'</defs>{bg}{body}</svg>')


def frame():
    """The bag itself: tinted film, a heavy outline, the two zip rails and the slider, and a couple of cut highlights."""
    p = bag_path(19)
    return (f'<path d="{bag_path()}" fill="#e4e4e4"/>'
            f'<path d="{p}" fill="none" stroke="#000" stroke-width="38" stroke-linejoin="round"/>'
            f'<rect x="{L+14}" y="{ZIP_T-2}" width="{R-L-28}" height="32" rx="12" fill="#000"/>'
            f'<rect x="{L+14}" y="{ZIP_T+38}" width="{R-L-28}" height="28" rx="12" fill="#6a6a6a"/>'
            f'<rect x="676" y="{ZIP_T-34}" width="84" height="{ZIP_B-ZIP_T+64}" rx="22" fill="#fff" stroke="#000" stroke-width="20"/>'
            f'<path d="M262,420 L262,620" stroke="#fff" stroke-width="16" stroke-linecap="round" opacity="0.9"/>')


def bag_empty():
    bird = f'<g transform="translate(486,650) rotate(-6) scale(1.12)">{bird_mono_shapes()}</g>'
    return wrap(frame() + bird, bird_defs())


def bag_beans():
    rnd = random.Random(21)
    beans = []
    y = 846
    row = 0
    while y > 380:
        x = 262 + (0 if row % 2 == 0 else 62) + rnd.uniform(-8, 8)
        while x < 780:
            top = 410 + 34 * ((x - 512) / 250) ** 2
            if y > top:
                beans.append((x + rnd.uniform(-8, 8), y + rnd.uniform(-8, 8), rnd.uniform(-60, 60), rnd.uniform(0.92, 1.05)))
            x += 124
        y -= 72
        row += 1
    beans.sort(key=lambda b: b[1])
    parts = []
    for (x, y, rot, s) in beans:
        rx, ry = 62 * s, 44 * s
        parts.append(f'<g transform="translate({x:.0f},{y:.0f}) rotate({rot:.0f})"><ellipse rx="{rx:.0f}" ry="{ry:.0f}" fill="url(#bean)" stroke="#fff" stroke-width="10"/>'
                     f'<ellipse cx="{-rx*0.3:.0f}" cy="{-ry*0.42:.0f}" rx="{rx*0.34:.0f}" ry="{ry*0.14:.0f}" fill="#fff" opacity="0.5"/>'
                     f'<path d="M{-rx*0.8:.0f},2 C{-rx*0.4:.0f},{-ry*0.5:.0f} {rx*0.3:.0f},{ry*0.5:.0f} {rx*0.8:.0f},-4" fill="none" stroke="#fff" stroke-width="9" stroke-linecap="round"/></g>')
    inside = f'<g clip-path="url(#inside)">{"".join(parts)}</g>'
    t = "translate(486,650) rotate(-6) scale(1.1)"
    bird = f'<g transform="{t}"><g filter="url(#halo)">{bird_mono_shapes()}</g></g><g transform="{t}">{bird_mono_shapes()}</g>'
    return wrap(frame() + inside + bird, bird_defs())


def bird_colour():
    body = bird_shapes()
    return wrap(f'<g>{body}</g>', bird_defs(), vb="-190 -240 480 480", bg="")


COLOUR_DEFS = '''
<linearGradient id="film" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.62"/><stop offset="0.5" stop-color="#dfe9f4" stop-opacity="0.38"/><stop offset="1" stop-color="#fff" stop-opacity="0.5"/></linearGradient>
<linearGradient id="railBlue" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#5b9cf0"/><stop offset="1" stop-color="#1f58b8"/></linearGradient>
<linearGradient id="railYellow" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffe46a"/><stop offset="1" stop-color="#f0b21a"/></linearGradient>
<radialGradient id="cbean" cx="34%" cy="28%" r="80%"><stop offset="0" stop-color="#a97248"/><stop offset="0.45" stop-color="#6a3f22"/><stop offset="1" stop-color="#2c170b"/></radialGradient>
<filter id="whiteCoat" x="-10%" y="-10%" width="120%" height="120%" color-interpolation-filters="sRGB"><feMorphology operator="dilate" radius="9"/><feColorMatrix type="matrix" values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  0 0 0 1 0"/></filter>
'''


def colour_frame(beans=""):
    """The coloured bag: clear film that reads on a light or a dark menu bar (a dark outline under a light one), blue and yellow zip rails and a slider."""
    p = bag_path(19)
    return (f'<path d="{bag_path()}" fill="url(#film)"/>' + beans +
            f'<path d="{p}" fill="none" stroke="#10141c" stroke-opacity="0.78" stroke-width="44" stroke-linejoin="round"/>'
            f'<path d="{p}" fill="none" stroke="#f4f7fb" stroke-opacity="0.95" stroke-width="20" stroke-linejoin="round"/>'
            f'<rect x="{L+14}" y="{ZIP_T-2}" width="{R-L-28}" height="32" rx="12" fill="url(#railBlue)" stroke="#10141c" stroke-opacity="0.6" stroke-width="6"/>'
            f'<rect x="{L+14}" y="{ZIP_T+38}" width="{R-L-28}" height="28" rx="12" fill="url(#railYellow)" stroke="#10141c" stroke-opacity="0.6" stroke-width="6"/>'
            f'<rect x="676" y="{ZIP_T-34}" width="84" height="{ZIP_B-ZIP_T+64}" rx="22" fill="#fff" fill-opacity="0.85" stroke="#10141c" stroke-opacity="0.8" stroke-width="16"/>'
            f'<path d="M262,420 L262,620" stroke="#fff" stroke-width="16" stroke-linecap="round" opacity="0.8"/>')


def colour_bird(scale):
    t = f"translate(486,650) rotate(-6) scale({scale})"
    return f'<g transform="{t}"><g filter="url(#whiteCoat)">{bird_shapes()}</g></g><g transform="{t}">{bird_shapes()}</g>'


def bag_empty_colour():
    return wrap(colour_frame() + colour_bird(1.12), bird_defs() + COLOUR_DEFS, bg="")


def bag_beans_colour():
    rnd = random.Random(21)
    beans = []
    y = 846
    row = 0
    while y > 380:
        x = 262 + (0 if row % 2 == 0 else 62) + rnd.uniform(-8, 8)
        while x < 780:
            top = 410 + 34 * ((x - 512) / 250) ** 2
            if y > top:
                beans.append((x + rnd.uniform(-8, 8), y + rnd.uniform(-8, 8), rnd.uniform(-60, 60), rnd.uniform(0.92, 1.05)))
            x += 124
        y -= 72
        row += 1
    beans.sort(key=lambda b: b[1])
    parts = []
    for (x, y, rot, sc) in beans:
        rx, ry = 62 * sc, 44 * sc
        parts.append(f'<g transform="translate({x:.0f},{y:.0f}) rotate({rot:.0f})"><ellipse rx="{rx:.0f}" ry="{ry:.0f}" fill="url(#cbean)" stroke="#1c0e06" stroke-width="7"/>'
                     f'<ellipse cx="{-rx*0.3:.0f}" cy="{-ry*0.42:.0f}" rx="{rx*0.34:.0f}" ry="{ry*0.14:.0f}" fill="#fff" opacity="0.45"/>'
                     f'<path d="M{-rx*0.8:.0f},2 C{-rx*0.4:.0f},{-ry*0.5:.0f} {rx*0.3:.0f},{ry*0.5:.0f} {rx*0.8:.0f},-4" fill="none" stroke="#150a04" stroke-width="9" stroke-linecap="round"/></g>')
    inside = f'<g clip-path="url(#inside)">{"".join(parts)}</g>'
    return wrap(colour_frame(inside) + colour_bird(1.1), bird_defs() + COLOUR_DEFS, bg="")


def render(name, svg_text, template):
    os.makedirs("menubar/svg", exist_ok=True)
    sp, out = f"menubar/svg/{name}.svg", f"menubar/{name}.png"
    open(sp, "w").write(svg_text)
    subprocess.run([VC, "run", "--in", sp, "--export", out, "--width", str(PX), "--height", str(PX)], check=True, capture_output=True, timeout=300)
    im = Image.open(out).convert("RGBA")
    if template:   # grey -> partial transparency, ink stays black
        g = ImageOps.invert(im.convert("RGB").convert("L"))
        im = Image.new("RGBA", im.size, (0, 0, 0, 0)); im.putalpha(g)
    im.save(out)
    print("wrote", out, im.size)


if __name__ == "__main__":
    render("menubar-bag", bag_empty(), True)
    render("menubar-bag-beans", bag_beans(), True)
    render("menubar-bird-colour", bird_colour(), False)
    render("menubar-bag-colour", bag_empty_colour(), False)
    render("menubar-bag-beans-colour", bag_beans_colour(), False)
