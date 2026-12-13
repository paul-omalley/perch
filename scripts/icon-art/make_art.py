#!/usr/bin/env python3
"""Perch icon art: a translucent zip bag of coffee beans with the bird printed on it.

Writes four layered 1024x1024 SVGs (transparent background) into ./svg/. VectorCraft (vectorcraft-cli) renders them to PNG and keeps the
vector masters; the PNGs are the layers of Perch's AppIcon.icon.

  beans.svg    the heap of beans, lit from the upper left, each with a seam, a roast gradient, a highlight and a shadow
  plastic.svg  the bag: clear film (tinted at the edges), sealed margins, creases that catch the light, the blue and yellow zip rails and slider
  stamp.svg    the bird printed on the film in coral ink
  gloss.svg    the reflections: a soft box down the left, rim lights, a glint along the zip, sheen sweeps (on top of the ink)
"""
import math, os, random

W = 1024
L, R, T, B = 176, 848, 150, 906           # the bag's outer edges
BULGE = 16                                 # how far the sides bow out at the middle
SEAL = 42                                  # the sealed margin at the sides and the bottom
ZIP_T, ZIP_B = 222, 292                    # the zip track


def bag_path(inset=0, top=None, bulge=BULGE, rad=46):
    l, r, t, b = L + inset, R - inset, (T if top is None else top), B - inset
    m = (t + b) / 2
    return (f"M{l+4},{t} L{r-4},{t} Q{r},{t} {r},{t+4} Q{r+bulge},{m} {r},{b-rad} Q{r},{b} {r-rad},{b} "
            f"L{l+rad},{b} Q{l},{b} {l},{b-rad} Q{l-bulge},{m} {l},{t+4} Q{l},{t} {l+4},{t} Z")


def svg(body, defs=""):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{W}" height="{W}" viewBox="0 0 {W} {W}">'
            f"<defs>{defs}</defs>{body}</svg>")


# ---------------------------------------------------------------------------------------------------- beans
def bean(cx, cy, rot, scale, tone, flat, seed):
    """One roasted bean, drawn upright at the origin, then placed. `tone` 0..1 is how dark the roast is; `flat` squeezes it (a bean seen at an angle)."""
    rx, ry = 52 * scale, 37 * scale
    r = random.Random(seed)
    uid = f"b{seed}"
    hi = (204 - 50 * tone, 122 - 34 * tone, 58 - 20 * tone)
    mid = (96 - 28 * tone, 52 - 16 * tone, 24 - 8 * tone)
    lo = (26, 12, 5)
    c = lambda v: "#%02x%02x%02x" % tuple(int(max(0, min(255, x))) for x in v)
    # a seam: an S-curve along the long axis, with a dark groove and a lit lip on the lower side
    k = r.uniform(-0.25, 0.25)
    seam = f"M{-rx*0.86:.1f},{ry*0.04:.1f} C{-rx*0.45:.1f},{-ry*(0.42+k):.1f} {rx*0.2:.1f},{ry*(0.46+k):.1f} {rx*0.86:.1f},{-ry*0.06:.1f}"
    return f'''
<g transform="translate({cx:.1f},{cy:.1f}) rotate({rot:.1f}) scale(1,{flat:.2f})">
  <ellipse cx="5" cy="9" rx="{rx*1.02:.1f}" ry="{ry*1.02:.1f}" fill="#000" opacity="0.55" filter="url(#bshadow)"/>
  <ellipse rx="{rx:.1f}" ry="{ry:.1f}" fill="url(#{uid}g)"/>
  <ellipse rx="{rx:.1f}" ry="{ry:.1f}" fill="#000" filter="url(#roast)" opacity="0.30"/>
  <path d="{seam}" fill="none" stroke="#c98d5a" stroke-opacity="0.50" stroke-width="{4.2*scale:.1f}" stroke-linecap="round" transform="translate(1.2,3.2)" filter="url(#soft1)"/>
  <path d="{seam}" fill="none" stroke="#150803" stroke-width="{4.4*scale:.1f}" stroke-linecap="round"/>
  <path d="{seam}" fill="none" stroke="#000" stroke-opacity="0.55" stroke-width="{1.8*scale:.1f}" stroke-linecap="round"/>
  <ellipse cx="{-rx*0.34:.1f}" cy="{-ry*0.5:.1f}" rx="{rx*0.40:.1f}" ry="{ry*0.15:.1f}" fill="#fff" opacity="{0.34 - 0.12*tone:.2f}" filter="url(#soft3)" transform="rotate(-14 {-rx*0.34:.1f} {-ry*0.5:.1f})"/>
  <ellipse cx="{-rx*0.40:.1f}" cy="{-ry*0.52:.1f}" rx="{rx*0.13:.1f}" ry="{ry*0.055:.1f}" fill="#fff" opacity="0.55" filter="url(#soft1)" transform="rotate(-14 {-rx*0.40:.1f} {-ry*0.52:.1f})"/>
  <ellipse rx="{rx:.1f}" ry="{ry:.1f}" fill="none" stroke="#e8b98a" stroke-opacity="0.18" stroke-width="1.6" transform="translate(-0.8,-1.2)" clip-path="url(#upperHalf)"/>
</g>
<defs><radialGradient id="{uid}g" cx="34%" cy="26%" r="95%"><stop offset="0" stop-color="{c(hi)}"/><stop offset="0.45" stop-color="{c(mid)}"/><stop offset="1" stop-color="{c(lo)}"/></radialGradient></defs>'''


def beans_svg():
    rnd = random.Random(7)
    items = []
    inner_l, inner_r = L + SEAL + 6, R - SEAL - 6
    row_h = 42
    y = B - SEAL - 34
    ri = 0
    while y > 330:
        # the heap's surface: a gentle mound, slumped at the sides
        n = 0
        x = inner_l + 24 + (rnd.random() * 30) + (40 if ri % 2 else 0)
        while x < inner_r - 20:
            top = 392 + 46 * ((x - 512) / 250) ** 2 + rnd.uniform(-16, 16)
            if y > top:
                items.append((x + rnd.uniform(-9, 9), y + rnd.uniform(-8, 8), rnd.uniform(-78, 78), rnd.uniform(0.9, 1.08),
                              rnd.random(), rnd.uniform(0.80, 1.0), len(items)))
            x += rnd.uniform(70, 82)
        y -= row_h
        ri += 1
    items.sort(key=lambda t: t[1])               # back to front
    body = "".join(bean(*it) for it in items)
    defs = f'''
<clipPath id="inner"><path d="{bag_path(SEAL, top=ZIP_B + 8, bulge=8, rad=22)}"/></clipPath>
<clipPath id="upperHalf"><rect x="-80" y="-60" width="160" height="62"/></clipPath>
<filter id="bshadow" x="-30%" y="-30%" width="160%" height="170%"><feGaussianBlur stdDeviation="7"/></filter>
<filter id="soft1" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="1.1"/></filter>
<filter id="soft3" x="-30%" y="-60%" width="160%" height="220%"><feGaussianBlur stdDeviation="4"/></filter>
<filter id="roast" x="0" y="0" width="1" height="1"><feTurbulence type="fractalNoise" baseFrequency="0.09 0.05" numOctaves="3" seed="3" result="n"/>
  <feColorMatrix in="n" type="matrix" values="0.9 0 0 0 0.25  0.6 0 0 0 0.12  0.3 0 0 0 0.05  0 0 0 0 1" result="c"/><feComposite in="c" in2="SourceAlpha" operator="in"/></filter>
<radialGradient id="vignette" cx="50%" cy="38%" r="75%"><stop offset="0.5" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity="0.45"/></radialGradient>
<linearGradient id="deep" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity="0.35"/></linearGradient>
'''
    out = f'<g clip-path="url(#inner)">{body}<rect x="0" y="400" width="{W}" height="520" fill="url(#deep)"/></g>'
    return svg(out, defs)


# ---------------------------------------------------------------------------------------------------- plastic

FOLDS = [  # (p0, c1, c2, p3, width)
    ((196, 380), (290, 430), (372, 392), (486, 486), 7),
    ((850, 452), (770, 486), (706, 548), (628, 528), 6),
    ((190, 650), (300, 604), (414, 706), (540, 662), 8),
    ((846, 716), (748, 736), (700, 800), (596, 780), 6),
    ((236, 520), (284, 540), (330, 566), (372, 560), 4),
    ((690, 360), (730, 392), (768, 380), (828, 404), 4),
    ((330, 820), (402, 846), (470, 830), (540, 850), 5),
    ((700, 640), (752, 626), (790, 650), (840, 636), 4),
    ((420, 340), (472, 360), (520, 346), (580, 372), 3),
]


def lens(p0, c1, c2, p3, w, dx=0, dy=0):
    def off(c, s):
        # a control point pushed sideways (perpendicular to the chord) to give the lens its thickness
        vx, vy = p3[0] - p0[0], p3[1] - p0[1]; n = math.hypot(vx, vy) or 1
        return (c[0] - vy / n * w * s + dx, c[1] + vx / n * w * s + dy)
    a1, a2, b1, b2 = off(c1, 1), off(c2, 1), off(c1, -1), off(c2, -1)
    P0, P3 = (p0[0] + dx, p0[1] + dy), (p3[0] + dx, p3[1] + dy)
    return (f"M{P0[0]},{P0[1]} C{a1[0]:.1f},{a1[1]:.1f} {a2[0]:.1f},{a2[1]:.1f} {P3[0]},{P3[1]} "
            f"C{b2[0]:.1f},{b2[1]:.1f} {b1[0]:.1f},{b1[1]:.1f} {P0[0]},{P0[1]} Z")


def folds():
    out = []
    for (p0, c1, c2, p3, w) in FOLDS:
        out.append(f'<path d="{lens(p0, c1, c2, p3, w * 5)}" fill="#fff" fill-opacity="0.10" filter="url(#blur6)"/>')               # the broad ridge
        out.append(f'<path d="{lens(p0, c1, c2, p3, w * 0.9, 3, 5)}" fill="#22384d" fill-opacity="0.32" filter="url(#blur2)"/>')    # the shaded lee
        out.append(f'<path d="{lens(p0, c1, c2, p3, w * 0.7, -1, -1)}" fill="#fff" fill-opacity="0.75" filter="url(#blur1)"/>')     # the lit crest
    return "".join(out)

def plastic_svg():
    defs = f'''
<clipPath id="bag"><path d="{bag_path()}"/></clipPath>
<clipPath id="film"><path d="{bag_path(0, top=ZIP_B)}"/></clipPath>
<linearGradient id="edge" x1="0" y1="0" x2="1" y2="0">
  <stop offset="0" stop-color="#e8f3ff" stop-opacity="0.50"/><stop offset="0.045" stop-color="#dcecff" stop-opacity="0.20"/><stop offset="0.14" stop-color="#cfe3f7" stop-opacity="0.02"/>
  <stop offset="0.86" stop-color="#cfe3f7" stop-opacity="0.02"/><stop offset="0.955" stop-color="#dcecff" stop-opacity="0.18"/><stop offset="1" stop-color="#e8f3ff" stop-opacity="0.48"/></linearGradient>
<linearGradient id="vfade" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.16"/><stop offset="0.35" stop-color="#fff" stop-opacity="0"/><stop offset="0.85" stop-color="#bcd6ee" stop-opacity="0.06"/><stop offset="1" stop-color="#fff" stop-opacity="0.28"/></linearGradient>
<linearGradient id="rimline" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.95"/><stop offset="0.5" stop-color="#cfe6ff" stop-opacity="0.35"/><stop offset="1" stop-color="#fff" stop-opacity="0.8"/></linearGradient>
<linearGradient id="railBlue" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#9fd0ff"/><stop offset="0.28" stop-color="#2f84dd"/><stop offset="0.7" stop-color="#1b55a8"/><stop offset="1" stop-color="#123a78"/></linearGradient>
<linearGradient id="railYellow" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff2a0"/><stop offset="0.3" stop-color="#f6c92b"/><stop offset="0.72" stop-color="#d9981a"/><stop offset="1" stop-color="#a56a0c"/></linearGradient>
<linearGradient id="slider" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.85"/><stop offset="0.4" stop-color="#bfe0ff" stop-opacity="0.5"/><stop offset="1" stop-color="#6fa6d8" stop-opacity="0.65"/></linearGradient>
<filter id="blur1" x="-10%" y="-30%" width="120%" height="160%"><feGaussianBlur stdDeviation="1.1"/></filter><filter id="blur2" x="-10%" y="-30%" width="120%" height="160%"><feGaussianBlur stdDeviation="2.2"/></filter>
<filter id="blur6" x="-20%" y="-60%" width="140%" height="220%"><feGaussianBlur stdDeviation="6"/></filter>
<filter id="blur14" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="14"/></filter>
<filter id="creaseSpec" x="0" y="0" width="1" height="1" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency="0.0065 0.021" numOctaves="4" seed="11" result="n"/>
  <feColorMatrix in="n" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  1.4 0 0 0 -0.12" result="h"/>
  <feSpecularLighting in="h" surfaceScale="40" specularConstant="1.4" specularExponent="20" lighting-color="#ffffff" result="s"><feDistantLight azimuth="228" elevation="34"/></feSpecularLighting>
  <feColorMatrix in="s" type="matrix" values="1 0 0 0 0  0 1 0 0 0  0 0 1 0 0  2.4 0 0 0 -1.05"/></filter>
<filter id="creaseShade" x="0" y="0" width="1" height="1" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency="0.0065 0.021" numOctaves="4" seed="11" result="n"/>
  <feColorMatrix in="n" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  1.4 0 0 0 -0.12" result="h"/>
  <feDiffuseLighting in="h" surfaceScale="40" diffuseConstant="1" lighting-color="#ffffff" result="d"><feDistantLight azimuth="48" elevation="30"/></feDiffuseLighting>
  <feColorMatrix in="d" type="matrix" values="0 0 0 0 0.05  0 0 0 0 0.12  0 0 0 0 0.2  -2.6 0 0 0 1.32"/></filter>
<filter id="fine" x="0" y="0" width="1" height="1" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency="0.05 0.012" numOctaves="3" seed="4" result="n"/>
  <feColorMatrix in="n" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  1.3 0 0 0 -0.1" result="h"/>
  <feSpecularLighting in="h" surfaceScale="10" specularConstant="1" specularExponent="18" lighting-color="#fff" result="s"><feDistantLight azimuth="240" elevation="30"/></feSpecularLighting>
  <feColorMatrix in="s" type="matrix" values="1 0 0 0 0  0 1 0 0 0  0 0 1 0 0  2.0 0 0 0 -0.95"/></filter>
'''
    sealed = f'<path d="{bag_path()}" fill="#fff" fill-opacity="0.2" fill-rule="evenodd"/>'
    inner_cut = bag_path(SEAL, top=ZIP_B + 4, bulge=8, rad=22)
    out = []
    # ambient contact shadow, so the clear bag reads on a light plate
    out.append(f'<path d="{bag_path()}" fill="#1c2733" opacity="0.30" filter="url(#blur14)" transform="translate(0,16)"/>')
    # the film itself: a clear tint, brighter where it curls away at the sides and the bottom
    out.append(f'<path d="{bag_path()}" fill="url(#edge)"/>')
    out.append(f'<path d="{bag_path()}" fill="url(#vfade)"/>')
    # the sealed margins (the film is pressed flat there, a little milky), then a crisp seam line round the inside
    out.append(f'<path d="{bag_path()} {inner_cut}" fill="#f2f8ff" fill-opacity="0.15" fill-rule="evenodd"/>')
    out.append(f'<path d="{inner_cut}" fill="none" stroke="#fff" stroke-opacity="0.55" stroke-width="2.2"/>')
    out.append(f'<path d="{inner_cut}" fill="none" stroke="#3b5368" stroke-opacity="0.35" stroke-width="2" transform="translate(1.5,2)"/>')
    # folds in the film: each is a tapered lens with a lit side and a shaded side, so it reads as a real crease
    out.append('<g clip-path="url(#film)">' + folds() + '</g>')
    # the top lip above the zip: two heat-seal lines
    for dy, op in ((T + 22, 0.4), (T + 34, 0.25)):
        out.append(f'<line x1="{L+8}" y1="{dy}" x2="{R-8}" y2="{dy}" stroke="#fff" stroke-opacity="{op}" stroke-width="2.4"/>')
        out.append(f'<line x1="{L+8}" y1="{dy+2.5}" x2="{R-8}" y2="{dy+2.5}" stroke="#2c4358" stroke-opacity="{op*0.6}" stroke-width="1.6"/>')
    # the zip: a blue and a yellow rail that mesh, with the little ribs across them
    zt, zb = ZIP_T, ZIP_B
    out.append(f'<rect x="{L+2}" y="{zt-6}" width="{R-L-4}" height="{zb-zt+14}" rx="10" fill="#fff" fill-opacity="0.22"/>')
    out.append(f'<rect x="{L+4}" y="{zt+2}" width="{R-L-8}" height="{(zb-zt)/2-1}" rx="12" fill="url(#railBlue)"/>')
    out.append(f'<rect x="{L+4}" y="{zt+(zb-zt)/2}" width="{R-L-8}" height="{(zb-zt)/2-3}" rx="12" fill="url(#railYellow)"/>')
    ribs = "".join(f'<line x1="{x}" y1="{zt+4}" x2="{x}" y2="{zb-8}" stroke="#0a1f40" stroke-opacity="0.25" stroke-width="1.6"/>' for x in range(L + 16, R - 14, 10))
    out.append(ribs)
    out.append(f'<rect x="{L+8}" y="{zt+5}" width="{R-L-16}" height="5" rx="2.5" fill="#fff" fill-opacity="0.55"/>')
    out.append(f'<rect x="{L+8}" y="{zb-12}" width="{R-L-16}" height="3" rx="1.5" fill="#000" fill-opacity="0.28"/>')
    # the slider: a clear moulded tab straddling the rails, near the right-hand end
    sx, sw = 668, 92
    out.append(f'<rect x="{sx+4}" y="{zt-30}" width="{sw}" height="{zb-zt+68}" rx="20" fill="#0b1a2b" opacity="0.35" filter="url(#blur6)"/>')
    out.append(f'<rect x="{sx}" y="{zt-36}" width="{sw}" height="{zb-zt+70}" rx="20" fill="url(#slider)" stroke="#fff" stroke-opacity="0.8" stroke-width="2"/>')
    out.append(f'<rect x="{sx+12}" y="{zt-24}" width="{sw-24}" height="{zb-zt+46}" rx="12" fill="#fff" fill-opacity="0.16" stroke="#26496e" stroke-opacity="0.45" stroke-width="2"/>')
    out.append(f'<rect x="{sx+10}" y="{zt-30}" width="{sw*0.4}" height="9" rx="4.5" fill="#fff" fill-opacity="0.8"/>')
    # the outline: a bright rim where the film curls, with a darker hairline outside so it holds on a light plate
    out.append(f'<path d="{bag_path()}" fill="none" stroke="#2a3f55" stroke-opacity="0.38" stroke-width="3" transform="translate(0.8,1.4)"/>')
    out.append(f'<path d="{bag_path()}" fill="none" stroke="url(#rimline)" stroke-width="4"/>')
    return svg("".join(out), defs)


# ---------------------------------------------------------------------------------------------------- stamp
def bird_group(cx, cy, r):
    f = r / 165

    def P(x, y): return (cx + (x - 512) * f, cy + (y - 400) * f)
    def pts(lst): return " ".join("%.1f,%.1f" % P(*p) for p in lst)

    def bez(p0, p1, p2, p3, n=24):
        out = []
        for i in range(n + 1):
            t = i / n
            out.append(((1-t)**3*p0[0]+3*(1-t)**2*t*p1[0]+3*(1-t)*t*t*p2[0]+t**3*p3[0], (1-t)**3*p0[1]+3*(1-t)**2*t*p1[1]+3*(1-t)*t*t*p2[1]+t**3*p3[1]))
        return out
    tail = bez((610, 380), (720, 330), (800, 290), (860, 300)) + bez((860, 300), (850, 372), (760, 430), (640, 450))
    ex, ey = P(566, 424)
    x0, y0 = P(418, 350)
    return f'''
<mask id="inkmask" maskUnits="userSpaceOnUse" x="0" y="0" width="{W}" height="{W}">
  <rect width="{W}" height="{W}" fill="#000"/>
  <g fill="#fff">
    <polygon points="{pts(tail)}"/>
    <circle cx="{P(512,400)[0]:.1f}" cy="{P(512,400)[1]:.1f}" r="{r}"/>
    <polygon points="{pts([(468,256),(448,186),(506,238)])}"/>
    <polygon points="{pts([(505,244),(512,166),(552,244)])}"/>
    <polygon points="{pts([(352,372),(262,398),(350,426)])}"/>
  </g>
  <g fill="none" stroke="#7a7a7a"><ellipse cx="{ex:.1f}" cy="{ey:.1f}" rx="{108*f:.1f}" ry="{64*f:.1f}" transform="rotate(-26 {ex:.1f} {ey:.1f})" stroke-width="{max(9*f,5):.1f}"/></g>
  <circle cx="{x0:.1f}" cy="{y0:.1f}" r="{30*f:.1f}" fill="#000"/>
</mask>
<g mask="url(#inkmask)"><rect width="{W}" height="{W}" fill="url(#ink)"/></g>'''


def stamp_svg():
    defs = '''
<linearGradient id="ink" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#f26a3f"/><stop offset="1" stop-color="#d94a24"/></linearGradient>
<filter id="inkRough" x="-5%" y="-5%" width="110%" height="110%" color-interpolation-filters="sRGB">
  <feTurbulence type="fractalNoise" baseFrequency="0.9" numOctaves="2" seed="9" result="g"/>
  <feDisplacementMap in="SourceGraphic" in2="g" scale="1.6" xChannelSelector="R" yChannelSelector="G" result="d"/>
  <feTurbulence type="fractalNoise" baseFrequency="0.05" numOctaves="3" seed="2" result="m"/>
  <feColorMatrix in="m" type="matrix" values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  1.3 0 0 0 -0.36" result="speck"/>
  <feComposite in="d" in2="speck" operator="arithmetic" k1="0.25" k2="0.8" k3="0" k4="0"/></filter>
'''
    body = f'<g filter="url(#inkRough)" opacity="0.97">{bird_group(506, 648, 124)}</g>'
    return svg(body, defs)


# ---------------------------------------------------------------------------------------------------- gloss
def gloss_svg():
    defs = f'''
<clipPath id="bag"><path d="{bag_path()}"/></clipPath>
<linearGradient id="box" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset="0.25" stop-color="#fff" stop-opacity="0.55"/><stop offset="0.55" stop-color="#fff" stop-opacity="0.75"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>
<linearGradient id="boxfade" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.2"/><stop offset="0.12" stop-color="#fff" stop-opacity="1"/><stop offset="0.7" stop-color="#fff" stop-opacity="0.85"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>
<mask id="boxmask" maskUnits="userSpaceOnUse" x="0" y="0" width="{W}" height="{W}"><rect width="{W}" height="{W}" fill="#000"/>
  <path d="M248,{ZIP_B+22} Q222,500 236,{B-70} L300,{B-70} Q290,520 306,{ZIP_B+22} Z" fill="url(#boxfade)"/></mask>
<linearGradient id="sheen" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff" stop-opacity="0.22"/><stop offset="0.5" stop-color="#fff" stop-opacity="0.04"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>
<linearGradient id="glint" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset="0.12" stop-color="#fff" stop-opacity="0.95"/><stop offset="0.5" stop-color="#fff" stop-opacity="0.35"/><stop offset="0.88" stop-color="#fff" stop-opacity="0.9"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></linearGradient>
<filter id="b3"><feGaussianBlur stdDeviation="3"/></filter>
<filter id="b9"><feGaussianBlur stdDeviation="9"/></filter>
<filter id="b16"><feGaussianBlur stdDeviation="16"/></filter>
'''
    out = ['<g clip-path="url(#bag)">']
    # the soft box reflecting down the left of the bag: a tall bright panel, softened, with a hard thin edge on one side
    out.append('<g mask="url(#boxmask)" filter="url(#b9)"><rect x="200" y="260" width="140" height="660" fill="url(#box)" opacity="1"/><rect x="200" y="260" width="140" height="660" fill="url(#box)" opacity="0.6"/></g>')
    out.append(f'<g mask="url(#boxmask)"><rect x="262" y="{ZIP_B+30}" width="5" height="560" fill="#fff" opacity="0.7" filter="url(#b3)"/></g>')
    # a narrower echo on the right, fainter
    out.append(f'<path d="M742,{ZIP_B+60} Q756,520 748,{B-110} L764,{B-110} Q774,520 758,{ZIP_B+60} Z" fill="#fff" opacity="0.38" filter="url(#b3)"/>')
    # a broad diagonal sheen across the upper half of the film
    out.append(f'<path d="M{L},{ZIP_B+10} L{R},{ZIP_B+10} L{R},{ZIP_B+210} Q{(L+R)/2},{ZIP_B+120} {L},{ZIP_B+330} Z" fill="url(#sheen)" filter="url(#b16)"/>')
    # a glint along the zip and the sealed top lip, and on the heat seal at the bottom
    out.append(f'<rect x="{L+14}" y="{ZIP_T-4}" width="{R-L-28}" height="9" rx="4.5" fill="url(#glint)" filter="url(#b3)"/>')
    out.append(f'<rect x="{L+30}" y="{B-26}" width="{R-L-60}" height="7" rx="3.5" fill="url(#glint)" opacity="0.7" filter="url(#b3)"/>')
    # rim lights hugging the left and right edges, brightest near the top
    out.append(f'<path d="{bag_path(5)}" fill="none" stroke="#fff" stroke-opacity="0.7" stroke-width="5" filter="url(#b3)"/>')
    # a few small speculars on the bulging film
    for (x, y, rx, ry, a) in ((330, 470, 18, 62, 0.35), (652, 408, 9, 30, 0.3), (560, 760, 24, 8, 0.22), (396, 800, 30, 7, 0.28)):
        out.append(f'<ellipse cx="{x}" cy="{y}" rx="{rx}" ry="{ry}" fill="#fff" opacity="{a}" filter="url(#b3)"/>')
    out.append("</g>")
    return svg("".join(out), defs)


def main():
    os.makedirs("svg", exist_ok=True)
    for name, fn in (("beans", beans_svg), ("plastic", plastic_svg), ("stamp", stamp_svg), ("gloss", gloss_svg)):
        open(f"svg/{name}.svg", "w").write(fn())
        print("wrote svg/%s.svg" % name)
    # one flat composite to look at: the layers over a plate
    comp = svg('<rect width="1024" height="1024" fill="#f4f1ec"/>' + "".join(
        f'<image href="{n}.png" width="1024" height="1024"/>' for n in ("beans", "plastic", "stamp", "gloss")))
    open("svg/preview-light.svg", "w").write(comp)
    open("svg/preview-dark.svg", "w").write(comp.replace("#f4f1ec", "#1b1f24"))


if __name__ == "__main__":
    main()
