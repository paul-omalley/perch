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
  cursorWrap: ({ fg, hi, on }) => `
    <rect x="10" y="8" width="24" height="28" rx="5" ${on ? `fill="${fg}" fill-opacity="0.28" stroke="${fg}"` : `fill="none" stroke="${fg}"`} stroke-width="3"/>
    <path d="M27 22h14m-5-5 5 5-5 5" fill="none" stroke="${hi}" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>
    <path d="M3 22h14m-5-5 5 5-5 5" fill="none" stroke="${hi}" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>`,
  autoHideCursor: ({ fg, hi, on }) => `
    <path d="M12 6v29l7.5-7.5 5.5 12 5-2.3-5.5-11.6H33z" ${on ? `fill="${hi}" fill-opacity="0.22" stroke="${hi}" stroke-width="2.6" stroke-opacity="0.75"` : `fill="${hi}" stroke="${hi}" stroke-width="1.5"`} stroke-linejoin="round"/>
    ${on ? `<path d="M5 40L39 4" stroke="${fg}" stroke-width="4" stroke-linecap="round"/>` : ""}`,
  spotlight: ({ fg, hi, on }) => `
    ${on ? `<circle cx="22" cy="22" r="13" fill="${fg}" fill-opacity="0.3"/>` : ""}
    <path d="M22 3v7M22 34v7M3 22h7M34 22h7M8.6 8.6l5 5M30.4 30.4l5 5M35.4 8.6l-5 5M13.6 30.4l-5 5" fill="none" stroke="${fg}" stroke-width="3" stroke-linecap="round"/>
    <path d="M18 14v16l4-4 3 7 3-1.3-3-6.7h5z" fill="${hi}" stroke="${hi}" stroke-width="1" stroke-linejoin="round"/>`,
  alwaysOnTop: ({ fg, hi, on }) => `
    <rect x="3" y="14" width="26" height="24" rx="3.5" fill="none" stroke="${fg}" stroke-width="2.6" opacity="0.55"/>
    <rect x="12" y="6" width="28" height="24" rx="3.5" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3"`}/>
    <path d="M12 13h28" stroke="${on ? TEAL : fg}" stroke-width="2.6"/>
    <circle cx="35" cy="6" r="5" fill="${hi}" stroke="${on ? TEAL : DARK}" stroke-width="2"/>`,
  zoom: ({ fg, hi }) => `
    <circle cx="19" cy="19" r="14" fill="none" stroke="${fg}" stroke-width="3.2"/>
    <path d="M30 30l11 11" stroke="${hi}" stroke-width="4.6" stroke-linecap="round"/>
    <path d="M12.5 19h13M19 12.5v13" stroke="${hi}" stroke-width="3.2" stroke-linecap="round"/>`,
  draw: ({ fg, hi }) => `
    <path d="M30 4l10 10L16 38l-12 3 3-12z" fill="${hi}" stroke="${fg}" stroke-width="2.6" stroke-linejoin="round"/>
    <path d="M25 9l10 10" stroke="${fg}" stroke-width="2.6" stroke-linecap="round"/>
    <path d="M7 29l8 8" stroke="${fg}" stroke-width="2.6" stroke-linecap="round"/>`,
  mouseJump: ({ fg, hi }) => `
    <rect x="2" y="16" width="14" height="22" rx="3" fill="none" stroke="${fg}" stroke-width="3"/>
    <rect x="28" y="16" width="14" height="22" rx="3" fill="none" stroke="${fg}" stroke-width="3"/>
    <path d="M9 11Q22 -2 35 11" fill="none" stroke="${hi}" stroke-width="3" stroke-linecap="round" stroke-dasharray="1 5.5"/>
    <path d="M31 6l5 5-6 3" fill="none" stroke="${hi}" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>
    <path d="M32 24v10l2.8-2.5 2 4.3 1.9-.9-2-4.1H38z" fill="${hi}" stroke="${hi}" stroke-width="1" stroke-linejoin="round"/>`,
  breakTimer: ({ fg, hi, on }) => `
    <circle cx="22" cy="25" r="16" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3"`}/>
    <path d="M16 4h12M22 4v5" stroke="${fg}" stroke-width="3.2" stroke-linecap="round"/>
    <path d="M22 25V15M22 25l7 4" fill="none" stroke="${hi}" stroke-width="3.4" stroke-linecap="round" stroke-linejoin="round"/>`,
  workspace: ({ fg, hi }) => `
    <rect x="3" y="5" width="18" height="34" rx="3.5" fill="none" stroke="${fg}" stroke-width="3"/>
    <rect x="25" y="5" width="16" height="15" rx="3.5" fill="${hi}" stroke="${hi}" stroke-width="3" stroke-linejoin="round"/>
    <rect x="25" y="24" width="16" height="15" rx="3.5" fill="none" stroke="${fg}" stroke-width="3"/>`,
  scene: ({ fg, hi, on }) => `
    <rect x="4" y="16" width="36" height="24" rx="4" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3"`}/>
    <path d="M4 16l4-10 8 2-4 8M20 9l8 2-4 5M32 12l8 2" fill="none" stroke="${hi}" stroke-width="3" stroke-linejoin="round"/>`,
  teleprompter: ({ fg, hi }) => `
    <rect x="6" y="4" width="32" height="36" rx="4" fill="none" stroke="${fg}" stroke-width="3"/>
    <path d="M13 13h18M13 21h18M13 29h11" stroke="${hi}" stroke-width="3" stroke-linecap="round"/>`,
  audio: ({ fg, hi, on }) => `
    <rect x="16" y="4" width="12" height="22" rx="6" ${on ? `fill="${fg}"` : `fill="none" stroke="${fg}" stroke-width="3"`}/>
    <path d="M10 20a12 12 0 0 0 24 0M22 32v8M15 40h14" fill="none" stroke="${fg}" stroke-width="3" stroke-linecap="round"/>
    ${on ? `<path d="M7 38L37 6" stroke="${hi}" stroke-width="3.4" stroke-linecap="round"/>` : ""}`,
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
