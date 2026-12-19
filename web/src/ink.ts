/**
 * Text colours relative to the surface below them.
 *
 * Text on the page never has a colour of its own. The description names, for
 * each kind of text, a hue (a colour of the design system) and the contrast it
 * needs (a member of `Contrast`, 4.5 or 7). The colour that is drawn is
 * computed here from that hue and the surfaces the text can sit on, so a
 * combination below the contrast cannot be written down at all.
 *
 * Why it holds. Contrast is WCAG 2: (L1 + 0.05) / (L2 + 0.05) with L the
 * relative luminance. Mixing a colour with white or black in linear sRGB
 * changes its luminance linearly, so the mix that reaches a required luminance
 * has a closed form (`towards`). Against one surface of luminance s, a light
 * text reaches contrast k when s <= 1.05 / k - 0.05 and a dark one when
 * s >= 0.05 k - 0.05. For k = 4.5 these cover every s (0.1833 and 0.175), so
 * contrast 4.5 can always be reached; for k = 7 the surfaces between 0.1 and
 * 0.3 cannot carry it, and a description that asks for it there is refused.
 * Every computed colour is rounded to 8 bits and then measured again; only a
 * colour that measures at or above its contrast is returned.
 */

export interface Rgb { r: number; g: number; b: number }

/** `#rrggbb` as 8-bit channels, or null. */
export function parseHex(hex: string): Rgb | null {
  const m = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex);
  return m ? { r: parseInt(m[1], 16), g: parseInt(m[2], 16), b: parseInt(m[3], 16) } : null;
}

export function toHex({ r, g, b }: Rgb): string {
  return `#${[r, g, b].map(v => Math.round(v).toString(16).padStart(2, "0")).join("")}`;
}

const linear = (v: number) => {
  const c = v / 255;
  return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
};
const encoded = (c: number) => 255 * (c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055);

/** Relative luminance (WCAG 2). */
export function luminance(c: Rgb): number {
  return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
}

/** WCAG 2 contrast ratio of two colours, from 1 to 21. */
export function contrast(a: Rgb, b: Rgb): number {
  const x = luminance(a), y = luminance(b);
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
}

/**
 * `top` at `share` over `below`, mixed the way a browser composites
 * `color-mix(in srgb, top share, transparent)` on a ground: in encoded sRGB.
 */
export function over(below: Rgb, top: Rgb, share: number): Rgb {
  const mix = (a: number, b: number) => Math.round(a * (1 - share) + b * share);
  return { r: mix(below.r, top.r), g: mix(below.g, top.g), b: mix(below.b, top.b) };
}

/** `base` mixed in linear sRGB with white (up) or black (down) so that its luminance is `target`. */
function towards(base: Rgb, target: number, up: boolean): Rgb {
  const y = luminance(base);
  if (up ? y >= 1 : y <= 0) return base;
  const t = up ? (target - y) / (1 - y) : (y - target) / y;
  const end = up ? 1 : 0;
  const channel = (v: number) => encoded(linear(v) * (1 - t) + end * t);
  return { r: channel(base.r), g: channel(base.g), b: channel(base.b) };
}

/** The lowest contrast of `c` against any of `surfaces`. */
export function worst(c: Rgb, surfaces: Rgb[]): number {
  return Math.min(...surfaces.map(s => contrast(c, s)));
}

/**
 * The colour of a text of hue `base` that reaches `level` against every one
 * of `surfaces`: the base itself when it does, else the nearest mix with
 * white or black that does. Null when no colour can: the surfaces are too far
 * apart in luminance for one text colour, or `level` cannot be reached there.
 */
export function readable(base: Rgb, surfaces: Rgb[], level: number): Rgb | null {
  if (surfaces.length === 0 || worst(base, surfaces) >= level) return surfaces.length === 0 ? null : base;
  const ys = surfaces.map(luminance);
  const lightest = Math.max(...ys), darkest = Math.min(...ys);
  const up = level * (lightest + 0.05) - 0.05;      // a text lighter than all surfaces needs at least this
  const down = (darkest + 0.05) / level - 0.05;     // a text darker than all surfaces needs at most this
  const y = luminance(base);
  const ways: [number, boolean][] = [];
  if (up <= 1) ways.push([up, true]);
  if (down >= 0) ways.push([down, false]);
  // Keep the side of the surfaces the hue is on already, when that side can carry the text.
  ways.sort((a, b) => Number(b[1] === y >= lightest) - Number(a[1] === y >= lightest));
  for (const [target, isUp] of ways) {
    // Rounding to 8 bits can lose a little; step the target until the rounded colour measures.
    for (let step = 0; step < 64; step++) {
      const nudge = step * 0.0005;
      const goal = isUp ? Math.min(1, target + nudge) : Math.max(0, target - nudge);
      const c = towards(base, goal, isUp);
      const rounded = { r: Math.round(c.r), g: Math.round(c.g), b: Math.round(c.b) };
      if (worst(rounded, surfaces) >= level) return rounded;
    }
  }
  return null;
}

/** The part of a page description that holds its colours (web/editor.axiom, `config look`). */
export interface Look {
  light: Record<string, string>;
  dark: Record<string, string>;
  tints: Record<string, number>;
  ink: Record<string, { hue: string; contrast: number }>;
  code: Record<string, string | number> & { contrast: number };
  findings: Record<string, string | number> & { contrast: number };
}

export type Theme = "light" | "dark";

/** The kinds of finding that mark text in the views. */
const MARKED = ["error", "warning", "info"];

/**
 * Every colour the page draws in one theme, as custom properties without
 * their `--`, or the reason there is none. Surfaces and tints come from the
 * description; every text colour is computed by `readable` against all
 * surfaces a text can sit on, and measured again before it is returned.
 */
export function palette(look: Look, colours: Record<string, string>, theme: Theme): { values: Record<string, string> } | { error: string } {
  const named = (name: string): Rgb => {
    const c = parseHex(colours[name] ?? "");
    if (!c) throw new Error(`the colour ${name} has no text of the form #rrggbb`);
    return c;
  };
  try {
    const place = look[theme];
    const card = named(place.card), control = named(place.control), accent = named(place.accent);
    const share = (name: string) => (look.tints[name] ?? 0) / 100;
    const textHue = theme==="light" && look.ink.text.hue==="white" ? named("black") : named(look.ink.text.hue);
    const accentHue = theme==="light" && look.ink.accent.hue==="white" ? named("orange") : named(look.ink.accent.hue);
    const findingKinds = Object.keys(look.findings).filter(k => k !== "contrast");
    const codeKinds = Object.keys(look.code).filter(k => k !== "contrast");
    const findingHue = (kind: string) => named(String(look.findings[kind]));

    // The surfaces text can sit on: cards, controls and every tint over them.
    const surfaces: Record<string, Rgb> = {
      card, control,
      hover: over(card, textHue, share("hover")),
      "control-hover": over(control, textHue, share("hover")),
      chosen: over(card, accentHue, share("chosen")),
    };
    for (const kind of findingKinds) surfaces[`tint-${kind}`] = over(card, findingHue(kind), share("badge"));
    for (const kind of MARKED.filter(k => findingKinds.includes(k))) surfaces[`mark-${kind}`] = over(card, findingHue(kind), share("mark"));
    const below = Object.values(surfaces);

    const values: Record<string, string> = {
      ground: toHex(named(place.ground)), accent: toHex(accent),
      line: toHex(over(card, textHue, share("line"))),
      selection: `color-mix(in srgb, ${toHex(accentHue)} ${look.tints.selection ?? 0}%, transparent)`,
    };
    for (const [name, c] of Object.entries(surfaces)) values[name] = toHex(c);

    const ink = (property: string, hue: Rgb, level: number, on: Rgb[], what: string) => {
      const c = (theme === "light" && on !== onAccent ? readable(hue, on, level + 2) : undefined) ?? readable(hue, on, level);
      if (!c) throw new Error(`${what} cannot reach contrast ${level} on the surfaces of the ${theme} theme`);
      // Selected text lies under the accent at its share; it has to stay readable there too.
      const ground = over(card, accentHue, share("selection"));
      if (on !== onAccent && contrast(over(c, accentHue, share("selection")), ground) < level) {
        throw new Error(`${what} cannot reach contrast ${level} under the selection in the ${theme} theme`);
      }
      values[property] = toHex(c);
    };
    const onAccent = [accent];
    ink("fg", textHue, look.ink.text.contrast, below, "the text");
    ink("muted", named(look.ink.muted.hue), look.ink.muted.contrast, below, "the muted text");
    if (look.ink.faint) ink("faint", named(look.ink.faint.hue), look.ink.faint.contrast, below, "the faint text");
    ink("accent-ink", accentHue, look.ink.accent.contrast, below, "the accent text");
    ink("on-accent", named(look.ink.onAccent.hue), look.ink.onAccent.contrast, onAccent, "the text on the accent");
    for (const kind of codeKinds) ink(`c-${kind}`, named(String(look.code[kind])), look.code.contrast, below, `the code colour ${kind}`);
    for (const kind of findingKinds) ink(kind, findingHue(kind), look.findings.contrast, below, `the finding colour ${kind}`);
    return { values };
  } catch (error) {
    return { error: (error as Error).message };
  }
}
