// The pictures, drawn in code as SVG so there are no image files to keep in step. Key pictures are 72x72 with the drawing in the upper part
// (Stream Deck puts the title along the bottom). On is teal with a white drawing, off is dark with a grey outline, offline is darker still.

const TEAL = "#1E88A8", AMBER = "#EE8C24", DARK = "#23272B", DARKER = "#1B1D20", GREY = "#9AA3AB", DIM = "#5A6168", WHITE = "#FFFFFF";

/** Each drawing sits in a 44x44 box. `fg` is the main colour, `hi` the accent; `on` lets a drawing change when the feature is on. */
const GLYPHS = {
  keepAwake: ({ fg, hi, on }) => `
    <path d="M8 18h24v8a10 10 0 0 1-10 10h-4a10 10 0 0 1-10-10z" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3" stroke-linejoin="round"`}/>
    <path d="M32 21h3a5 5 0 0 1 0 10h-4" fill="none" stroke="${fg}" stroke-width="3" stroke-linecap="round"/>
    <path d="M14 13q-3-3 0-6t0-5M22 13q-3-3 0-6t0-5" fill="none" stroke="${hi}" stroke-width="2.6" stroke-linecap="round"/>`,
  focusDim: ({ fg, hi, on }) => `
    <rect x="3" y="5" width="38" height="34" rx="6" fill="none" stroke="${fg}" stroke-width="2.4" stroke-dasharray="3 4" opacity="${on ? 0.55 : 1}"/>
    <rect x="12" y="13" width="20" height="18" rx="3" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3"`}/>`,
  hideDesktop: ({ fg, hi, on }) => `
    <rect x="4" y="5" width="36" height="25" rx="3" fill="none" stroke="${fg}" stroke-width="3"/>
    <path d="M16 38h12M22 30v8" stroke="${fg}" stroke-width="3" stroke-linecap="round"/>
    <rect x="9" y="10" width="6" height="6" rx="1.5" fill="${on ? "none" : hi}" stroke="${hi}" stroke-width="1.6"/>
    <rect x="9" y="19" width="6" height="6" rx="1.5" fill="${on ? "none" : hi}" stroke="${hi}" stroke-width="1.6"/>
    ${on ? `<path d="M7 28L37 7" stroke="${hi}" stroke-width="3" stroke-linecap="round"/>` : ""}`,
  mirror: ({ fg, hi, on }) => `
    <circle cx="22" cy="21" r="16" fill="none" stroke="${fg}" stroke-width="3"/>
    <circle cx="22" cy="17" r="5" ${on ? `fill="${hi}"` : `fill="none" stroke="${hi}" stroke-width="2.4"`}/>
    <path d="M12 31a10 8 0 0 1 20 0" fill="none" stroke="${hi}" stroke-width="2.6" stroke-linecap="round"/>`,
  keystrokes: ({ fg, hi, on }) => `
    <rect x="5" y="6" width="34" height="32" rx="7" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3"`}/>
    <path d="M16 14v16M16 22l11-8M16 22l11 8" fill="none" stroke="${on ? TEAL : hi}" stroke-width="3.4" stroke-linecap="round" stroke-linejoin="round"/>`,
  cursorRing: ({ fg, hi, on }) => `
    <circle cx="22" cy="22" r="17" fill="none" stroke="${fg}" stroke-width="3" ${on ? "" : `stroke-dasharray="4 4"`}/>
    <path d="M17 12v21l5.5-5.5 4 9 3.6-1.6-4-8.6H30z" fill="${hi}" stroke="${hi}" stroke-width="1" stroke-linejoin="round"/>`,
  pause: ({ fg, on }) => `
    <rect x="9" y="6" width="10" height="32" rx="3.5" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3"`}/>
    <rect x="25" y="6" width="10" height="32" rx="3.5" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3"`}/>`,
  scrollDirection: ({ fg, hi }) => `
    <path d="M22 2l-9 10h18z" fill="${hi}"/><path d="M22 42l-9-10h18z" fill="${hi}"/>
    <rect x="16" y="14" width="12" height="16" rx="6" fill="none" stroke="${fg}" stroke-width="3"/>
    <path d="M22 18v5" stroke="${fg}" stroke-width="3" stroke-linecap="round"/>`,
  smoothScroll: ({ fg, hi }) => `
    <path d="M4 13q9-9 18 0t18 0" fill="none" stroke="${fg}" stroke-width="3" stroke-linecap="round"/>
    <path d="M4 23q9-9 18 0t18 0" fill="none" stroke="${hi}" stroke-width="3" stroke-linecap="round"/>
    <path d="M4 33q9-9 18 0t18 0" fill="none" stroke="${fg}" stroke-width="3" stroke-linecap="round"/>`,
  runAction: ({ fg, hi }) => `<path d="M25 3L10 25h11l-3 16L34 18H23z" fill="${hi}" stroke="${fg}" stroke-width="2" stroke-linejoin="round"/>`,
  command: ({ fg, hi }) => `
    <rect x="3" y="7" width="38" height="30" rx="5" fill="none" stroke="${fg}" stroke-width="3"/>
    <path d="M11 16l8 6-8 6" fill="none" stroke="${hi}" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/>
    <path d="M24 29h9" stroke="${fg}" stroke-width="3.2" stroke-linecap="round"/>`,
};

export const GLYPH_NAMES = Object.keys(GLYPHS);

const MODES = {
  on:      { bg: TEAL,   fg: WHITE, hi: AMBER },
  off:     { bg: DARK,   fg: GREY,  hi: "#7C858D" },
  offline: { bg: DARKER, fg: DIM,   hi: DIM },
};

/** A 72x72 key picture. `mode` is "on", "off" or "offline". Actions with no on and off use "on" for their normal look. */
export function keySvg(glyph, mode = "off") {
  const m = MODES[mode] || MODES.off;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="72" height="72" viewBox="0 0 72 72">
  <rect width="72" height="72" rx="14" fill="${m.bg}"/>
  <g transform="translate(14 5) scale(0.9)">${GLYPHS[glyph]({ fg: m.fg, hi: m.hi, on: mode === "on" })}</g>
</svg>
`;
}

/** The small white-on-clear picture for the actions list (20x20, shown at 28x28 for the category). */
export function listSvg(glyph, size = 20) {
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 44 44">${GLYPHS[glyph]({ fg: WHITE, hi: WHITE, on: false })}</svg>
`;
}

/** A key picture as a data URL, for setImage (used to grey a button out while Perch is not running). */
export function dataUrl(svg) { return "data:image/svg+xml;charset=utf8," + encodeURIComponent(svg); }

export const COLOURS = { TEAL, AMBER, DARK, WHITE };
