"""Perch's bird as vector art: a round coral songbird facing left, full colour, with shading, a feathered wing and tail, a beak, legs and a bright eye.
`bird_defs()` is the gradients; `bird_shapes(mode)` the drawing in local coordinates (body centre at 0,0, body radius 100, beak at x=-150, tail tip at x=+250).
mode "colour" is the print; "mono" is a one-ink version with tones (alpha-like greys) for the menu bar."""

def bird_defs():
    return '''
<radialGradient id="bBody" cx="36%" cy="26%" r="85%"><stop offset="0" stop-color="#ffa57a"/><stop offset="0.45" stop-color="#f6764b"/><stop offset="1" stop-color="#cf4a22"/></radialGradient>
<radialGradient id="bBelly" cx="40%" cy="30%" r="85%"><stop offset="0" stop-color="#fffaf0"/><stop offset="0.6" stop-color="#ffe8cc"/><stop offset="1" stop-color="#f6c79c"/></radialGradient>
<linearGradient id="bWing" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#f0693c"/><stop offset="1" stop-color="#b93d18"/></linearGradient>
<linearGradient id="bTail1" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#e65a2f"/><stop offset="1" stop-color="#b73a16"/></linearGradient>
<linearGradient id="bTail2" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#f3703f"/><stop offset="1" stop-color="#cf4a22"/></linearGradient>
<linearGradient id="bBeak" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffe27a"/><stop offset="0.5" stop-color="#ffc13a"/><stop offset="1" stop-color="#e8921a"/></linearGradient>
<clipPath id="bBodyClip"><circle r="100"/></clipPath>
<filter id="bBlur" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="6"/></filter>
<filter id="bBlur2" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="2"/></filter>
<filter id="bWhite" color-interpolation-filters="sRGB"><feColorMatrix type="matrix" values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  0 0 0 1 0"/></filter>
'''


def bird_shapes():
    return '''
<g id="birdBack">
  <path d="M60,34 C122,46 182,64 236,98 C196,108 130,90 82,66 Z" fill="url(#bTail1)"/>
  <path d="M62,-10 C124,-30 196,-38 252,-24 C248,10 184,24 108,24 Z" fill="url(#bTail2)"/>
  <path d="M66,12 C132,8 204,18 258,40 C234,66 164,64 96,50 Z" fill="url(#bTail1)"/>
  <path d="M74,-2 C140,-12 200,-14 244,-8" fill="none" stroke="#8f2c0e" stroke-opacity="0.35" stroke-width="2.5" stroke-linecap="round"/>
  <path d="M86,30 C146,28 204,34 246,42" fill="none" stroke="#8f2c0e" stroke-opacity="0.3" stroke-width="2.5" stroke-linecap="round"/>
  <g stroke="#e89a1c" stroke-width="7.5" stroke-linecap="round" fill="none">
    <path d="M-26,92 L-28,140"/><path d="M30,96 L28,142"/>
    <path d="M-28,140 L-52,148" stroke-width="5.5"/><path d="M-28,140 L-34,152" stroke-width="5.5"/><path d="M-28,140 L-12,150" stroke-width="5.5"/>
    <path d="M28,142 L4,150" stroke-width="5.5"/><path d="M28,142 L22,154" stroke-width="5.5"/><path d="M28,142 L44,152" stroke-width="5.5"/>
  </g>
</g>
<g id="birdFront">
  <circle r="100" fill="url(#bBody)"/>
  <g clip-path="url(#bBodyClip)">
    <ellipse cx="-34" cy="46" rx="76" ry="62" fill="url(#bBelly)"/>
    <ellipse cx="38" cy="78" rx="110" ry="60" fill="#7a2208" opacity="0.22" filter="url(#bBlur)"/>
    <ellipse cx="-30" cy="-72" rx="46" ry="16" fill="#fff" opacity="0.28" filter="url(#bBlur)" transform="rotate(-18 -30 -72)"/>
    <ellipse cx="-62" cy="-2" rx="24" ry="14" fill="#ff5a5a" opacity="0.30" filter="url(#bBlur)"/>
  </g>
  <path d="M-34,-24 C14,-54 86,-36 104,18 C112,60 62,88 8,72 C-34,58 -56,10 -34,-24 Z" fill="url(#bWing)"/>
  <path d="M-34,-24 C14,-54 86,-36 104,18" fill="none" stroke="#ffb08a" stroke-opacity="0.55" stroke-width="3" stroke-linecap="round"/>
  <path d="M-8,4 C26,-8 62,0 84,26" fill="none" stroke="#7a2208" stroke-opacity="0.38" stroke-width="3.2" stroke-linecap="round"/>
  <path d="M-12,28 C20,16 54,24 76,48" fill="none" stroke="#7a2208" stroke-opacity="0.38" stroke-width="3.2" stroke-linecap="round"/>
  <path d="M-8,50 C18,42 42,48 58,64" fill="none" stroke="#7a2208" stroke-opacity="0.34" stroke-width="3" stroke-linecap="round"/>
  <path d="M-30,-95 C-40,-128 -20,-152 6,-158 C2,-132 -2,-112 -4,-97 Z" fill="#d94f26"/>
  <path d="M-8,-99 C-6,-134 18,-152 46,-150 C34,-128 26,-110 20,-96 Z" fill="#c9431c"/>
  <path d="M-22,-100 C-26,-124 -14,-140 -2,-146" fill="none" stroke="#ff9d78" stroke-opacity="0.5" stroke-width="2.4" stroke-linecap="round"/>
  <path d="M-92,-16 L-152,8 L-94,22 Z" fill="url(#bBeak)"/>
  <path d="M-94,6 L-148,8" stroke="#a85f06" stroke-width="2.6" stroke-linecap="round"/>
  <path d="M-96,-12 L-140,4" stroke="#fff6c8" stroke-opacity="0.8" stroke-width="2.4" stroke-linecap="round"/>
  <circle cx="-54" cy="-28" r="17" fill="#fff6ea" opacity="0.9"/>
  <circle cx="-54" cy="-28" r="14" fill="#1c2430"/>
  <circle cx="-60" cy="-35" r="5.6" fill="#fff"/><circle cx="-48" cy="-22" r="2.6" fill="#fff" opacity="0.85"/>
</g>
'''


def bird_mono_shapes():
    """The one-ink version for the menu bar (black on white; greys become partial transparency)."""
    return '''
<g fill="#000">
  <path d="M60,34 C122,46 182,64 236,98 C196,108 130,90 82,66 Z" fill="#222"/>
  <path d="M62,-10 C124,-30 196,-38 252,-24 C248,10 184,24 108,24 Z" fill="#111"/>
  <path d="M66,12 C132,8 204,18 258,40 C234,66 164,64 96,50 Z" fill="#111"/>
  <circle r="100"/>
  <ellipse cx="-34" cy="46" rx="76" ry="62" fill="#9a9a9a" clip-path="url(#bBodyClip)"/>
  <path d="M-30,-95 C-40,-128 -20,-152 6,-158 C2,-132 -2,-112 -4,-97 Z"/>
  <path d="M-8,-99 C-6,-134 18,-152 46,-150 C34,-128 26,-110 20,-96 Z"/>
  <path d="M-92,-16 L-152,8 L-94,22 Z"/>
  <path d="M-34,-24 C14,-54 86,-36 104,18 C112,60 62,88 8,72 C-34,58 -56,10 -34,-24 Z" fill="#000" stroke="#fff" stroke-width="9"/>
  <path d="M-8,6 C26,-6 60,2 82,26 M-12,32 C20,20 52,28 74,50" fill="none" stroke="#fff" stroke-width="7" stroke-linecap="round"/>
  <circle cx="-54" cy="-28" r="19" fill="#fff"/><circle cx="-54" cy="-28" r="9" fill="#000"/>
</g>
'''
