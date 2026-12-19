/**
 * Embeds: the value of a name, shown while the pointer rests on it
 * (docs/sketch/37-embeds.axiom, docs/sketch/56-hover.axiom).
 *
 * The core says what the name at a place stands for and what draws it
 * (crates/axiom-core/src/embed.rs, `value_at`); nothing in the text asks for
 * it, and the `show` lines that asked before are retired (2026-12-10). What is shown is only the value of a variable. How it
 * is drawn is written for its type:
 *
 * - by its shape, when nothing is written for the type: a type whose values
 *   can be listed is a row of them, a colour a swatch with its tones (a name
 *   too, when the type is `Color` or `Colour`), an address a link, a number
 *   the control its set gives it (a slider, or a field with steps), and
 *   anything else the value as it is written.
 * - by a destination with a text for the type, or a function on the type
 *   whose result a destination writes: what it writes is a document of its
 *   own in a frame. The frame has no origin and no network (web/embed.html
 *   and its policy in crates/axiom-cli/src/serve.rs), and all it can do to
 *   the editor is say a new value for its own variable.
 * - by a component of a `.jsx` file a function on the type names as its
 *   result (`dial: Angle -> Dial ! {}`): the component (web/src/jsx.ts) is
 *   drawn with Preact in the same kind of frame. It is given the value and
 *   `change`, and what it changes is written only if the type holds it.
 *
 * A change made in an embed is one patch of the text: the value, written where
 * it stands. The first half of this file is plain functions, tested in
 * test/embeds.test.mjs; the second half is the frames.
 */
import { controlOf, nearest, said, within, type Bounds } from "./solid.js";
import { renderMath } from "./math.js";
export { controlOf, nearest, within, type Bounds, type Control } from "./solid.js";
export interface Span { start: number; end: number }

/** One declaration that asks to be shown, as the core gives it. */
export interface Embed {
  name: string;
  path: string;
  /** The decorator line. */
  at: Span;
  start: number;
  end: number;
  type: string;
  /** What it holds, when that is one text, number or name; `value_at` is where. */
  value: string | null;
  /** The fields of an instance that nothing else shows, one embed each. */
  fields?: Embed[];
  /** The value was worked out from `expression`: shown, never written. */
  worked_out?: boolean;
  value_at: Span | null;
  quoted: boolean;
  /** Every value the type allows, as it is written, when they can be listed. */
  choices: string[];
  /** Where the numbers of the type lie, when it is a set of numbers that are not listed. */
  bounds?: Bounds | null;
  /** The destination the decorator names, and what it writes for the declaration. */
  through: string | null;
  shown: string | null;
  /** The `.jsx` file the decorator names through its import, as the import writes it. */
  renderer?: string | null;
  /** The file whose import names the renderer, when it is not the file of the request (the face of a box of a diagram). */
  renderer_from?: string | null;
  /** Raw LaTeX source for the built-in MathML preview. */
  math?: string | null;
  /** A source preview, not an evaluated value or an editable control. */
  expression?: string | null;
  notes: string[];
}

/**
 * The file an import names, as a path below the folder: `file` as it is
 * written (`./ui/dial.jsx`), read from the place of the file `from` that
 * imports it. Null when it would leave the folder.
 */
export function beside(from: string, file: string): string | null {
  const parts = from.split("/").slice(0, -1);
  for (const part of file.split("/")) {
    if (part === ".") continue;
    if (part === "") return null;
    if (part !== "..") parts.push(part);
    else if (parts.pop() === undefined) return null;
  }
  return parts.join("/");
}

const HEX = /^#(?:[0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$/i;
const FUNCTIONAL = /^(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch|color)\([0-9a-z\s.,%/+-]+\)$/i;

/** A text that says a colour by its shape: `#86d9ea`, `rgb(0 0 0)`, `oklch(70% 0.1 200)`. A name like `red` is a word, not a shape. */
export function colourOf(value: string): string | null {
  const text = value.trim();
  return HEX.test(text) || FUNCTIONAL.test(text) ? text : null;
}

const pair = (n: number) => Math.round(Math.min(255, Math.max(0, n))).toString(16).padStart(2, "0");

/** The parts of `#rgb` or `#rrggbb`; a colour with an alpha or in another notation has none here. */
function parts(hex: string): [number, number, number] | null {
  const text = hex.trim().slice(1);
  if (!HEX.test(hex.trim()) || (text.length !== 3 && text.length !== 6)) return null;
  const full = text.length === 3 ? [...text].map(c => c + c).join("") : text;
  return [0, 2, 4].map(i => parseInt(full.slice(i, i + 2), 16)) as [number, number, number];
}

/** Seven tones of a colour, dark to light, with the colour itself in the middle. */
export function tones(hex: string): string[] {
  const rgb = parts(hex);
  if (!rgb) return [];
  const mix = (to: number, share: number) => `#${rgb.map(c => pair(c + (to - c) * share)).join("")}`;
  return [mix(0, 0.6), mix(0, 0.4), mix(0, 0.2), mix(0, 0), mix(255, 0.2), mix(255, 0.4), mix(255, 0.6)];
}

export interface Link { href: string; kind: string; title: string; detail: string }

/**
 * A text that is an address on the web. Nothing is fetched: what is shown is
 * read from the address alone, so an issue or a pull request on a forge is
 * named by its repository and number, not by its title or state.
 */
export function linkOf(value: string): Link | null {
  const text = value.trim();
  if (!/^https?:\/\/[^\s]+$/i.test(text)) return null;
  let url: URL;
  try { url = new URL(text); } catch { return null; }
  if (url.protocol !== "http:" && url.protocol !== "https:") return null;
  const host = url.hostname.replace(/^www\./, "");
  const forge = /^\/([^/]+)\/([^/]+)\/(issues|pull)\/(\d+)\/?$/.exec(url.pathname);
  if (host === "github.com" && forge) {
    return { href: url.href, kind: forge[3] === "pull" ? "pull request" : "issue", title: `${forge[1]}/${forge[2]}#${forge[4]}`, detail: host };
  }
  const rest = `${url.pathname === "/" ? "" : url.pathname}${url.search}${url.hash}`;
  return { href: url.href, kind: "link", title: host, detail: rest };
}

const NUMBER = /^-?\d+(?:\.\d+)?$/;
const NAME = /^[A-Za-z_][A-Za-z0-9_]*$/;

/** What the bounds allow, in words a person reads beside the control. */
export function allowed(bounds: Bounds): string {
  const { low, high, step } = bounds;
  const span = low !== null && high !== null ? `${low} to ${high}` : low !== null ? `${low} or more` : high !== null ? `${high} or less` : "";
  const grid = step === null ? "" : step === 1 ? "whole" : `in steps of ${step}`;
  const text = span && grid === "whole" ? `${span}, whole` : [span, grid === "whole" ? "whole numbers" : grid].filter(Boolean).join(", ");
  return (text || "any number") + (bounds.gaps ? ", not all of them" : "");
}

/** The value a control shows, one or more steps on, as it is written; null where the set ends. */
export function moved(bounds: Bounds | null | undefined, value: string, steps: number): string | null {
  if (!NUMBER.test(value)) return null;
  if (!bounds) return stepped(value, steps);
  const control = controlOf(bounds, value), now = Number(value);
  const next = nearest(bounds, (within(bounds, now) ? now : nearest(bounds, now)) + steps * control.step);
  return next === now ? null : said(next, control.places);
}

/** A number one step on: by 1, or by one of its last decimal place. */
export function stepped(value: string, steps: number): string | null {
  if (!NUMBER.test(value)) return null;
  const places = value.includes(".") ? value.length - value.indexOf(".") - 1 : 0;
  const next = Number(value) + steps / 10 ** places;
  return Number.isFinite(next) ? next.toFixed(places) : null;
}

/**
 * The text that is written for a new value of an embed, or null when that
 * value cannot stand there: one of the values of the type when they are
 * listed, a text in quotes where a text stood, a number where a number stood,
 * a name where a name stood.
 * An embed can write nothing but a value.
 */
export function written(embed: Embed, value: unknown): string | null {
  if (typeof value !== "string" && typeof value !== "number") return null;
  const text = String(value);
  if (text.length > 4000 || !embed.value_at) return null;
  if (embed.choices.length) {
    return embed.choices.find(choice => choice === text) ?? embed.choices.find(choice => choice === JSON.stringify(text)) ?? null;
  }
  if (embed.quoted) return JSON.stringify(text);
  // Where a number stands a number is written, where a name stands a name.
  if (!NUMBER.test(embed.value ?? "")) return NAME.test(text) ? text : null;
  if (!NUMBER.test(text)) return null;
  // A number of a set of numbers is written only when the set holds it.
  if (!embed.bounds) return text;
  return within(embed.bounds, Number(text)) ? said(Number(text), Math.max(controlOf(embed.bounds, text).places, 0)) : null;
}

/** How one embed is shown. */
export type Shape =
  /** What a destination wrote, as a document of its own. */
  | { kind: "frame"; html: string }
  /** What a destination wrote that is no document: shown as text. */
  | { kind: "text"; text: string }
  /** A component of a file draws it, in a frame. */
  | { kind: "render"; file: string }
  | { kind: "choice"; choices: string[]; current: string }
  | { kind: "colour"; colour: string; tones: string[] }
  | { kind: "link"; link: Link }
  | { kind: "number"; value: string; bounds: Bounds | null }
  | { kind: "math"; source: string }
  /** An instance that nothing else shows: one control for each of its fields. */
  | { kind: "fields"; fields: Embed[] }
  | { kind: "plain"; value: string | null };

/** A type that holds colours: `Color` of axiom:values, or one a file writes itself (`Colour`). */
const COLOUR_TYPE = /(?:^|\.)Colou?r$/;
const WORD = /^[A-Za-z][A-Za-z0-9]*$/;

/** A colour by its name, `red`, when the type says it holds colours; a name of another type is a word. */
export function namedColourOf(embed: Pick<Embed, "type" | "value">): string | null {
  const value = embed.value?.trim() ?? "";
  return COLOUR_TYPE.test(embed.type) && WORD.test(value) ? value : null;
}

/** More values than this are not a row of buttons. */
const LISTED = 12;

export function shapeOf(embed: Embed): Shape {
  if (embed.renderer) return { kind: "render", file: embed.renderer };
  // What a destination has no text for is shown as if none was named; the row says what is missing.
  if (embed.through !== null && embed.shown !== null) {
    return embed.shown.trimStart().startsWith("<") ? { kind: "frame", html: embed.shown } : { kind: "text", text: embed.shown };
  }
  if (embed.through === null && typeof embed.math === "string") return { kind: "math", source: embed.math };
  if (embed.fields?.length) return { kind: "fields", fields: embed.fields };
  const value = embed.value;
  if (value === null) return { kind: "plain", value };
  const named = namedColourOf(embed);
  if (named) return { kind: "colour", colour: named, tones: [] };
  if (embed.choices.length > 1 && embed.choices.length <= LISTED) {
    return { kind: "choice", choices: embed.choices, current: embed.quoted ? JSON.stringify(value) : value };
  }
  if (embed.quoted) {
    const colour = colourOf(value), link = linkOf(value);
    if (colour) return { kind: "colour", colour, tones: tones(colour) };
    if (link) return { kind: "link", link };
  } else if (NUMBER.test(value)) {
    return { kind: "number", value, bounds: embed.bounds ?? null };
  }
  return { kind: "plain", value };
}

const escape = (text: string) => text.replace(/[&<>"]/g, c => (c === "&" ? "&amp;" : c === "<" ? "&lt;" : c === ">" ? "&gt;" : "&quot;"));
const plain = (choice: string) => (choice.startsWith("\"") ? (() => { try { return String(JSON.parse(choice)); } catch { return choice; } })() : choice);

/**
 * The row of an embed as HTML. A colour is named in `data-colour` and painted
 * by the page afterwards, because its policy allows no style in a text; a
 * control that writes a value names it in `data-set`. With `locked` nothing
 * can be written and the controls are plain. A frame is no part of the row:
 * the row keeps `height` free for it (`data-height`, which the view applies).
 */
export function rowHtml(embed: Embed, key: string, locked: boolean, height = 0): string {
  const shape = shapeOf(embed);
  const set = (value: string, label: string, cls: string, extra = "") =>
    locked ? `<span class="${cls}"${extra}>${label}</span>` : `<button type="button" class="${cls}" data-set="${escape(value)}"${extra}>${label}</button>`;
  // Each field is a row of its own kind, named and keyed by its name; only a
  // field the instance writes itself can be changed from here.
  const members = (fields: Embed[]) => fields.map(field => {
    const at = `${key}/${field.name}`;
    return `<span class="embed-member" data-embed="${escape(at)}"><span class="embed-name">${escape(field.name)}</span>${rowHtml(field, at, locked || !field.value_at)}</span>`;
  }).join("");
  let html = "";
  if (shape.kind === "frame" || shape.kind === "render") {
    html = `<span class="embed-slot" data-frame="${escape(key)}" data-height="${Math.round(height)}"></span>`;
  } else if (shape.kind === "text") {
    html = `<span class="embed-text">${escape(shape.text)}</span>`;
  } else if (shape.kind === "fields") {
    html = members(shape.fields);
  } else if (shape.kind === "math") {
    const math = renderMath(shape.source);
    html = math.error === undefined ? `<span class="embed-math">${math.markup}</span>`
      : `<span class="embed-note">LaTeX: ${escape(math.error)}</span>`;
  } else if (shape.kind === "choice") {
    html = shape.choices.map(choice => set(plain(choice), escape(plain(choice)), "embed-choice", ` aria-pressed="${choice === shape.current}"`)).join("");
  } else if (shape.kind === "colour") {
    html = `<span class="embed-swatch" data-colour="${escape(shape.colour)}"></span><span class="embed-value">${escape(shape.colour)}</span>`;
    html += shape.tones.map(tone => set(tone, "", `embed-tone${tone.toLowerCase() === shape.colour.toLowerCase() ? " here" : ""}`, ` data-colour="${tone}" title="${tone}"`)).join("");
  } else if (shape.kind === "link") {
    const { link } = shape;
    html = `<a class="embed-link" href="${escape(link.href)}" target="_blank" rel="noopener noreferrer"><span class="embed-kind">${escape(link.kind)}</span><span class="embed-title">${escape(link.title)}</span>${link.detail ? `<span class="embed-detail">${escape(link.detail)}</span>` : ""}</a>`;
  } else if (shape.kind === "number") {
    // The set of the number says what its control is: a slider between two
    // ends, a field with a step on either side otherwise. Both only show a
    // value until it is chosen (`data-number`, read by the page on `change`).
    const { bounds } = shape, control = controlOf(bounds, shape.value);
    const down = moved(bounds, shape.value, -1), up = moved(bounds, shape.value, 1);
    const limits = `${control.min === null ? "" : ` min="${control.min}"`}${control.max === null ? "" : ` max="${control.max}"`} step="${control.step}"`;
    const about = bounds ? allowed(bounds) : "";
    const field = locked
      ? `<span class="embed-value">${escape(shape.value)}</span>`
      : `<input class="embed-number embed-field" type="number" data-number${limits} value="${escape(shape.value)}" aria-label="${escape(embed.name)}"${about ? ` title="${escape(about)}"` : ""}>`;
    const step = (to: string | null, label: string) => (to === null ? (locked ? "" : `<span class="embed-step" aria-disabled="true">${label}</span>`) : set(to, label, "embed-step", ` title="${to}"`));
    if (embed.worked_out) {
      // Worked out, not written: the value alone, without a control.
      html = `<span class="embed-value">${escape(shape.value)}</span>`;
    } else if (control.kind === "slider") {
      html = `<input class="embed-number embed-slider" type="range" data-number${limits} value="${escape(shape.value)}" aria-label="${escape(embed.name)}"${locked ? " disabled" : ""}>${field}`;
    } else {
      html = `${step(down, "&minus;")}${field}${step(up, "+")}`;
    }
    if (about) html += `<span class="embed-kind">${escape(about)}</span>`;
  } else {
    html = shape.value === null ? "" : `<span class="embed-value">${escape(shape.value)}</span>`;
    if (embed.type) html += `<span class="embed-kind">${escape(embed.type)}</span>`;
    if (shape.value === null && embed.expression != null) {
      html += `<code class="embed-expression">${escape(embed.expression)}</code>`;
      html += '<span class="embed-kind">Not evaluated</span>';
    } else if (shape.value === null && !embed.notes.length) {
      html += '<span class="embed-note">No preview value</span>';
    }
  }
  // A written `show` offers the fields its structure names as they are, on a
  // line of their own under what it draws, which may take the whole width;
  // each writes to its own place in the text.
  if ((shape.kind === "frame" || shape.kind === "text") && embed.fields?.length) {
    html = `<span class="embed-stack">${html}<span class="embed-offered">${members(embed.fields)}</span></span>`;
  }
  // A value worked out from arithmetic says what it was worked out from.
  if (embed.worked_out && embed.expression != null) {
    html += `<code class="embed-expression">${escape(embed.expression)}</code><span class="embed-kind">Worked out</span>`;
  }
  for (const note of embed.notes) html += `<span class="embed-note">${escape(note)}</span>`;
  return html;
}

/** What a visualiser finds in its frame: the value, and the two things it can say. */
const HELPER = `const axiom = Object.assign(__DATA__, {
  set(value) { parent.postMessage({ axiom: "set", value }, "*"); },
  size(height) { parent.postMessage({ axiom: "size", height }, "*"); },
});
(() => {
  let started = false;
  const start = () => {
    if (started || !document.documentElement) return;
    started = true;
    const fit = () => axiom.size(Math.ceil(document.documentElement.getBoundingClientRect().height));
    fit();
    new ResizeObserver(fit).observe(document.documentElement);
  };
  addEventListener("load", start);
  addEventListener("DOMContentLoaded", () => setTimeout(start, 0));
})();`;

/**
 * The document a frame becomes: the colours of the page as variables, the
 * helper `axiom` (`name`, `type`, `value`, `choices`, `set(value)`,
 * `size(height)`), then what the destination wrote. `theme` is a list of
 * variables with their values; a value that is more than a colour or a word
 * is left out, so the page cannot be made to write a rule.
 */
export function frameDocument(embed: Embed, html: string, theme: [string, string][]): string {
  const data = JSON.stringify({ name: embed.name, type: embed.type, value: embed.value, quoted: embed.quoted, choices: embed.choices.map(plain), bounds: embed.bounds ?? null }).replace(/</g, "\\u003c");
  const safe = theme.filter(([name, value]) => /^[a-z-]+$/.test(name) && /^[#(),.%\w\s-]*$/.test(value) && value.trim() !== "");
  const variables = safe.map(([name, value]) => `${name}:${value.trim()}`).join(";");
  const style = `:root{${variables}}html,body{margin:0;padding:0;background:transparent;color:var(--fg);font:13px/1.5 ui-monospace,Menlo,Consolas,monospace}.markdown>:first-child{margin-top:0}.markdown pre{overflow:auto}.markdown a{color:inherit}`;
  return `<!doctype html><meta charset="utf-8"><style>${style}</style><script>${HELPER.replace("__DATA__", () => data)}</script>${html}`;
}

/**
 * What draws a renderer in its frame. The component is given the value (a
 * number where a number is written, a text otherwise), what the declaration
 * is (`name`, `type`, `choices`, `bounds`) and `change`. A change is drawn at
 * once and said to the editor; the editor answers whether the text took it,
 * and a value the type does not hold goes back to the one that is written.
 * What fails in the component is shown in its place, as it is said.
 */
const STAGE = `(() => {
  const root = document.getElementById("shown");
  const fail = message => {
    const said = document.createElement("pre");
    said.textContent = String(message);
    said.style.cssText = "margin:4px 0;white-space:pre-wrap;color:var(--error)";
    root.replaceChildren(said);
  };
  addEventListener("error", event => fail(event.message));
  addEventListener("unhandledrejection", event => fail(event.reason));
  // Writing a value takes the keys to the text of the editor for a moment, and
  // the frame forgets which of its parts had them. It is given them back.
  let keyed = null;
  addEventListener("focusin", event => { keyed = event.target; });
  addEventListener("focusout", () => setTimeout(() => { if (document.hasFocus() && document.activeElement === document.body) keyed = null; }, 0));
  addEventListener("focus", () => { if (keyed && keyed.isConnected && document.activeElement !== keyed) keyed.focus({ preventScroll: true }); });
  axiom.draw = make => {
    const Shown = make(preact.h, preact.Fragment);
    if (typeof Shown !== "function") return fail("The file gives no component: its default export is no function.");
    const number = !axiom.quoted && axiom.value !== null && axiom.value.trim() !== "" && Number.isFinite(Number(axiom.value));
    let written = number ? Number(axiom.value) : axiom.value, value = written;
    const change = next => { value = next; draw(); axiom.set(next); };
    const draw = () => preact.render(preact.h(Shown, { value, name: axiom.name, type: axiom.type, choices: axiom.choices, bounds: axiom.bounds, change }), root);
    addEventListener("message", event => {
      const data = event.data;
      if (event.source !== parent || !data || data.axiom !== "said") return;
      if (data.kept) written = data.value;
      else if (value === data.value) { value = written; draw(); }
    });
    draw();
  };
})();`;

/** A script as it can stand in a document: nothing in it ends the script or starts a comment of the document. */
const inline = (script: string) => script.replace(/<\/(script)/gi, "<\\/$1").replace(/<!--/g, "<\\!--");

/**
 * The document of a renderer: what every frame gets (`frameDocument`), then
 * Preact (`held`, the text of preact.js), then the component: `script` is
 * what web/src/jsx.ts made of its file.
 */
export function renderDocument(embed: Embed, script: string, held: string, theme: [string, string][]): string {
  return `${frameDocument(embed, "", theme)}<div id="shown"></div><script>${inline(held)}</script><script>${STAGE}</script><script>axiom.draw(function (__h, __F) {\n${inline(script)}\n});</script>`;
}

/** The variables of the page a frame is given. */
const THEME = ["--ground", "--card", "--line", "--fg", "--muted", "--faint", "--accent", "--hover", "--chosen", "--error", "--warning", "--info", "--ok",
  "--c-string", "--c-number", "--c-keyword", "--c-set", "--c-function"];

interface Held { frame: HTMLIFrameElement; document: string; ready: boolean; own: boolean }

/** The line around a frame, above and below: a frame is that much higher than the document in it. */
const EDGE = 2;

/**
 * The frames of one view. They are not rows: a row is drawn again on every
 * change of the text, and a frame that is moved in the page starts over. So
 * they stay in a layer of their own over the rows, each laid over the place
 * its row keeps free, and a frame starts over only when its document changed
 * for another reason than its own word.
 */
export class Frames {
  private readonly held = new Map<string, Held>();
  private readonly heights = new Map<string, number>();
  private readonly waiting = new Map<string, unknown>();
  private asked = 0;

  constructor(
    private readonly scroller: HTMLElement,
    private readonly layer: HTMLElement,
    /** `set` says whether the text holds the value afterwards. */
    private readonly on: { set(key: string, value: unknown): boolean; resized(): void },
  ) {
    window.addEventListener("message", event => this.heard(event));
    window.addEventListener("resize", () => this.place());
  }

  /** Shows these documents, by the key of their embed; a frame that is no longer asked for goes. */
  show(wanted: Map<string, string>): void {
    for (const [key, held] of this.held) {
      if (wanted.has(key)) continue;
      held.frame.remove();
      this.held.delete(key);
    }
    for (const [key, text] of wanted) {
      const held = this.held.get(key);
      if (!held) {
        const frame = document.createElement("iframe");
        frame.setAttribute("sandbox", "allow-scripts");
        frame.title = `Embed of ${key}`;
        frame.dataset.key = key;
        frame.src = "embed.html";
        this.layer.append(frame);
        this.held.set(key, { frame, document: text, ready: false, own: false });
      } else if (held.document !== text) {
        held.document = text;
        // Its own word changed the text: it shows that value already.
        if (held.own) continue;
        held.ready = false;
        held.frame.src = "embed.html";
      }
    }
    this.place();
  }

  /** How high the frame of an embed is: what its document asked for, or a first guess, and the line around it. */
  height(key: string): number {
    return (this.heights.get(key) ?? 72) + EDGE;
  }

  /** Lays every frame over the place its row keeps free. */
  place(): void {
    const slots = new Map<string, HTMLElement>();
    for (const slot of this.scroller.querySelectorAll<HTMLElement>("[data-frame]")) slots.set(slot.dataset.frame ?? "", slot);
    // First every height, then every place: a height moves all that is under it.
    for (const [key, slot] of slots) slot.style.height = `${this.height(key)}px`;
    const origin = this.layer.getBoundingClientRect();
    for (const [key, held] of this.held) {
      const slot = slots.get(key);
      held.frame.hidden = !slot;
      if (!slot) continue;
      const box = slot.getBoundingClientRect(), left = box.left - origin.left;
      const width = Math.max(160, Math.min(720, this.scroller.clientWidth - left - 16));
      slot.style.width = `${width}px`;
      held.frame.style.top = `${box.top - origin.top}px`;
      held.frame.style.left = `${left}px`;
      held.frame.style.width = `${width}px`;
      held.frame.style.height = `${this.height(key)}px`;
    }
  }

  private heard(event: MessageEvent): void {
    const data = event.data as { axiom?: unknown; value?: unknown; height?: unknown } | null;
    if (!data || typeof data !== "object") return;
    for (const [key, held] of this.held) {
      if (event.source !== held.frame.contentWindow) continue;
      if (data.axiom === "ready") {
        // The browser says where a message is from. A host that has an origin was not
        // served with its policy: it would be a page of the editor itself, and gets nothing.
        if (event.origin !== "null") return;
        held.ready = true;
        held.frame.contentWindow?.postMessage({ axiom: "show", html: held.document }, "*");
      } else if (data.axiom === "size" && typeof data.height === "number" && Number.isFinite(data.height)) {
        const height = Math.min(480, Math.max(20, Math.round(data.height)));
        if (height === this.heights.get(key)) return;
        this.heights.set(key, height);
        this.place();
        this.on.resized();
      } else if (data.axiom === "set") {
        // A frame may say a value many times a second: the last one of a frame is written.
        this.waiting.set(key, data.value);
        if (!this.asked) this.asked = requestAnimationFrame(() => this.write());
      }
      return;
    }
  }

  private write(): void {
    this.asked = 0;
    const waiting = [...this.waiting];
    this.waiting.clear();
    for (const [key, value] of waiting) {
      const held = this.held.get(key);
      if (!held) continue;
      held.own = true;
      let kept = false;
      // Writing takes the keys to the text. A frame that had them gets them back: its arrow keys go on working.
      const had = document.activeElement === held.frame;
      try { kept = this.on.set(key, value); } finally { held.own = false; }
      if (had) held.frame.focus({ preventScroll: true });
      // A renderer draws a change before it is written: it is told whether it was.
      held.frame.contentWindow?.postMessage({ axiom: "said", value, kept }, "*");
    }
  }
}

/** The colours of the page, for the document of a frame. */
export function themeOf(root: HTMLElement): [string, string][] {
  const style = getComputedStyle(root);
  const theme: [string, string][] = [["color-scheme", style.getPropertyValue("color-scheme") || "dark"]];
  for (const name of THEME) theme.push([name, style.getPropertyValue(name)]);
  // An embed written before the colour was called `--c-set` still asks for `--c-type`.
  theme.push(["--c-type", style.getPropertyValue("--c-set")]);
  return theme;
}

/** Paints what a row names as a colour; a text the browser does not take as a colour stays unpainted. */
export function paint(rows: HTMLElement): void {
  for (const mark of rows.querySelectorAll<HTMLElement>("[data-colour]")) {
    const colour = mark.dataset.colour ?? "";
    if (CSS.supports("color", colour)) mark.style.backgroundColor = colour;
  }
}
