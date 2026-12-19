/**
 * The page as web/editor.axiom describes it. The description is read through
 * the core; a value that is missing or of the wrong kind keeps its default,
 * so the page always has a complete description to draw from.
 */
import { describe, type Described } from "./core.js";

import { DEFAULTS } from "./defaults.js";
import { palette, type Theme } from "./ink.js";

export { DEFAULTS };
export type Page = typeof DEFAULTS;

/** The file that describes the page, as a path in the served folder. */
export const PAGE_FILE = "web/editor.axiom";
/** The project in that file that is the page. */
const PAGE_PROJECT = "EditorPage";

/** `described` laid over `defaults`: same shape, and only values of the same kind are taken. */
function over<T>(defaults: T, described: Described | undefined): T {
  if (typeof defaults === "object" && defaults !== null) {
    const from = typeof described === "object" && described !== null ? described : {};
    const result: Record<string, unknown> = {};
    for (const [key, value] of Object.entries(defaults)) result[key] = over(value, from[key]);
    return result as T;
  }
  return typeof described === typeof defaults ? described as T : defaults;
}

/** A table of the design system: the described names and their texts, over the built-in ones. */
function table(defaults: Record<string, string>, described: Described | undefined): Record<string, string> {
  const result = { ...defaults };
  if (typeof described === "object" && described !== null) {
    for (const [name, value] of Object.entries(described)) if (typeof value === "string") result[name] = value;
  }
  return result;
}

/** Why the last description that reads was not taken: a text it cannot make readable. */
export let refusal = "";

/** The page a description gives, or null when the text has an error, describes no page, or cannot be read in a theme. */
export function readPage(text: string): Page | null {
  refusal = "";
  if (!text.includes(PAGE_PROJECT)) return null;
  const described = describe(`file:///${PAGE_FILE}`, text, PAGE_PROJECT);
  if (!described) return null;
  const page = over(DEFAULTS, described);
  const system = typeof described.system === "object" ? described.system : {};
  page.system = {
    families: table(DEFAULTS.system.families, system.families),
    colours: table(DEFAULTS.system.colours, system.colours),
    icons: table(DEFAULTS.system.icons, system.icons),
  };
  for (const theme of ["light", "dark"] as const) {
    const colours = palette(page.look, page.system.colours, theme);
    if ("error" in colours) { refusal = colours.error; return null; }
  }
  return page;
}

/** The icons in use: the paths of the page last applied. */
let icons: Record<string, string> = DEFAULTS.system.icons;
const SVG = "http://www.w3.org/2000/svg";

/** The elements an icon may hold: what draws (as crates/axiom-core/src/foreign.rs lets through for `svg"…"`). */
const DRAWS = new Set(["g", "path", "circle", "ellipse", "rect", "line", "polyline", "polygon", "title", "desc", "defs",
  "linearGradient", "radialGradient", "stop", "clipPath", "mask", "symbol", "text", "tspan"]);

/**
 * The elements of an icon, read from its text: SVG elements (`<path d='…'/>`,
 * as axiom:icons writes them), or the data of one path as an older
 * description wrote it. Only what draws is taken: a text in plain quotes is
 * not read as SVG by the core, so nothing that runs, links or loads is let
 * through here either.
 */
export function drawing(text: string): Element[] {
  if (!text.trimStart().startsWith("<")) {
    const path = document.createElementNS(SVG, "path");
    path.setAttribute("d", text);
    return [path];
  }
  const parsed = new DOMParser().parseFromString(`<svg xmlns="${SVG}">${text}</svg>`, "image/svg+xml");
  if (parsed.getElementsByTagName("parsererror").length) return [];
  const clean = (element: Element): Element | null => {
    if (element.namespaceURI !== SVG || !DRAWS.has(element.localName)) return null;
    const copy = document.createElementNS(SVG, element.localName);
    for (const attribute of [...element.attributes]) {
      const name = attribute.name.toLowerCase();
      if (name.startsWith("on") || name === "href" || name.endsWith(":href") || name === "style") continue;
      if (/url\(\s*['"]?(?!#)/i.test(attribute.value)) continue;
      copy.setAttribute(attribute.name, attribute.value);
    }
    for (const child of [...element.childNodes]) {
      if (child.nodeType === Node.TEXT_NODE) copy.append(child.textContent ?? "");
      else if (child instanceof Element) { const kept = clean(child); if (kept) copy.append(kept); }
    }
    return copy;
  };
  return [...parsed.documentElement.children].map(clean).filter((e): e is Element => e !== null);
}

/** An icon of the design system as an inline SVG element; its strokes take the colour of the text. */
export function icon(name: string): SVGSVGElement {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 24 24");
  svg.setAttribute("class", `icon icon-${name}`);
  svg.setAttribute("aria-hidden", "true");
  svg.append(...drawing(icons[name] ?? ""));
  return svg;
}

/** Fills `element` with an icon and, unless `text` is empty, a label after it. */
export function labelled(element: Element, name: string, text: string): void {
  const label = document.createElement("span");
  label.className = "label";
  label.textContent = text;
  element.replaceChildren(icon(name), ...(text ? [label] : []));
}

/**
 * Puts the look of a page onto the document as custom properties; style.css
 * draws from them and nothing else. A name the design system has no text for
 * keeps the built-in value of its place.
 */
export function applyLook(page: Page): void {
  const root = document.documentElement.style;
  const { text, shape } = page.look;
  const { families } = page.system;
  icons = page.system.icons;
  const px = (n: number) => `${n}px`;
  const set = (name: string, value: string | undefined) => {
    if (value) root.setProperty(name, value); else root.removeProperty(name);
  };
  set("--font-ui", families[text.family]);
  set("--font-code", families[text.codeFamily]);
  set("--size", px(text.size));
  set("--size-code", px(text.codeSize));
  set("--code-weight", String(text.codeWeight));
  set("--size-small", px(text.small));
  set("--label-case", text.capitals === "on" ? "uppercase" : "none");
  set("--tracking", `${text.tracking}em`);
  set("--radius", px(shape.radius));
  set("--radius-card", px(shape.card));
  set("--radius-pill", px(shape.pill));
  set("--gap", px(shape.gap));
  set("--inset", px(shape.inset));
  set("--pad", px(shape.pad));
  set("--control-height", px(shape.control));
  set("--badge-height", px(shape.badge));
  set("--sidebar", px(page.sidebar.width));
  set("--indent", px(page.sidebar.indent));
  set("--row", px(page.sidebar.row));
  applied = page;
  paint();
}

/** The page whose colours are drawn, so a change of theme can draw them again. */
let applied: Page = DEFAULTS;
const darkScheme = typeof matchMedia === "function" ? matchMedia("(prefers-color-scheme: dark)") : null;
darkScheme?.addEventListener("change", () => { paint(); window.dispatchEvent(new Event("axiom-appearance")); });

/** Puts the colours of the current theme onto :root; readPage has made sure they exist. */
function paint(): void {
  const preferred = document.documentElement.dataset.appearance;
  const theme: Theme = preferred === "light" || preferred === "dark" ? preferred : darkScheme?.matches ? "dark" : "light";
  document.documentElement.style.colorScheme=theme;
  const colours = palette(applied.look, applied.system.colours, theme);
  if ("error" in colours) return;
  const root = document.documentElement.style;
  for (const [name, value] of Object.entries(colours.values)) root.setProperty(`--${name}`, value);
}
