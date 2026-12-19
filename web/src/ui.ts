/**
 * The UI preview (docs/sketch/47-components.axiom, point 4): a file that
 * arranges components is shown drawn beside its text, again at every
 * keystroke, like the playground of the site.
 *
 * The core decides what is drawn and writes it (crates/axiom-core/src/preview.rs):
 * the instance at the top of the file that holds the caret, through the
 * `show` line of its type. This only shows what the destination wrote, on an
 * artboard that can be zoomed and fitted into the panel.
 *
 * What a destination wrote is a page of its own. It is shown in the same
 * host as an embed (web/embed.html): a frame without an origin and without a
 * network, served with a policy of its own. A frame that is given a new page
 * starts over, so the next page is written into a second frame behind the
 * first, and the two change places once it has said its size: the preview
 * does not blink while the text is written.
 */
import { icon } from "./page.js";
import type { Preview, PreviewRoot } from "./core.js";
type Embed = NonNullable<Preview["embed"]>;

export interface Hooks {
  /** A root was chosen: the caret goes to its text. */
  pick(root: PreviewRoot): void;
  kept(key: string): string | null;
  keep(key: string, value: string | null): void;
  /** The page as it is put into the frame: the style sheets it links to put into it (`withSheets`). */
  dress?(html: string): string;
  /** A part of the page was pressed: `at` is its path (`Counter.Keys.Add`), `event` what happened, `given` what was typed (docs/sketch/62-events.axiom). */
  event?(at: string, event: string, given?: string): void;
  /** A right click on the page at `x`, `y` of the window: `path` is the part that says where it is drawn from, if one does (web/src/menu.ts). */
  menu?(x: number, y: number, path: string | null, root: PreviewRoot): void;
}

export interface Size { width: number; height: number }

export const THEMES = ["Axiom", "Shell", "Pine", "Sand", "Paper"] as const;
export const FONTS = ["System", "Avenir", "Serif", "Mono"] as const;
const THEME_KEY = "axiom-editor-ui-theme", FONT_KEY = "axiom-editor-ui-font";
const GRID_KEY = "axiom-editor-ui-grid";
/** The steps of `-` and `+`, as fractions. */
export const ZOOMS = [0.25, 0.33, 0.5, 0.67, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 2];
/** Room left free around the artboard, in pixels of the panel. */
const INSET = 24;

/** The zoom at which `content` fits into `room`, never more than 100 %. */
export function fitZoom(content: Size, room: Size): number {
  if (content.width <= 0 || content.height <= 0) return 1;
  const fit = Math.min((room.width - 2 * INSET) / content.width, (room.height - 2 * INSET) / content.height);
  return Math.max(ZOOMS[0], Math.min(1, fit));
}

/** The next step of the zoom from `zoom` in `direction` (-1 or +1). */
export function stepZoom(zoom: number, direction: number): number {
  if (direction > 0) return ZOOMS.find(step => step > zoom + 0.001) ?? ZOOMS[ZOOMS.length - 1];
  return [...ZOOMS].reverse().find(step => step < zoom - 0.001) ?? ZOOMS[0];
}

/** What tells the editor how large the page is. It runs in the frame, which has no origin. */
const MEASURE = `<script>(() => {
  // The height is down to the end of the body's margin: a page that gives its body a margin (examples/ui/html.axiom) is not cut.
  const tall = () => {
    const body = document.body;
    if (!body) return document.documentElement.scrollHeight;
    const box = body.getBoundingClientRect();
    return box.bottom + scrollY + (parseFloat(getComputedStyle(body).marginBottom) || 0);
  };
  // How wide the content is: a part that is no whole page has a body as wide as it (\`documentOf\`).
  const wide = () => {
    const body = document.body;
    if (!body) return document.documentElement.scrollWidth;
    return Math.ceil(body.getBoundingClientRect().right + scrollX + (parseFloat(getComputedStyle(body).marginRight) || 0));
  };
  const say = () => parent.postMessage({ axiom: "size", width: document.documentElement.scrollWidth, content: wide(), height: Math.ceil(tall()) }, "*");
  // The wheel and a pinch on the page move and zoom the editor's canvas, which the page lies on.
  addEventListener("wheel", event => {
    event.preventDefault();
    parent.postMessage({ axiom: "wheel", x: event.clientX, y: event.clientY, dx: event.deltaX, dy: event.deltaY, mode: event.deltaMode, zoom: event.ctrlKey || event.metaKey }, "*");
  }, { passive: false });
  for (const [name, phase] of [["gesturestart", "start"], ["gesturechange", "change"]]) {
    addEventListener(name, event => {
      event.preventDefault();
      parent.postMessage({ axiom: "gesture", phase, scale: event.scale, x: event.clientX, y: event.clientY }, "*");
    });
  }
  addEventListener("load", say);
  // A part that says what pressing it does (data-ax-press) tells the editor, which works it out.
  addEventListener("click", event => {
    const part = event.target instanceof Element ? event.target.closest("[data-ax-press]") : null;
    if (!part) return;
    event.preventDefault();
    parent.postMessage({ axiom: "event", event: "press", at: part.getAttribute("data-ax-press") }, "*");
  });
  // What is typed into a part that says what it keeps (data-ax-edit) goes to the editor too.
  addEventListener("input", event => {
    const part = event.target instanceof Element ? event.target.closest("[data-ax-edit]") : null;
    if (!part) return;
    const field = event.target;
    parent.postMessage({ axiom: "event", event: "edit", at: part.getAttribute("data-ax-edit"), value: field.value, caret: [field.selectionStart, field.selectionEnd] }, "*");
  });
  // A right click asks the editor for its menu; the page's own is not shown.
  addEventListener("contextmenu", event => {
    event.preventDefault();
    const part = event.target instanceof Element ? event.target.closest("[data-ax-press],[data-ax-edit]") : null;
    parent.postMessage({ axiom: "menu", x: event.clientX, y: event.clientY, at: part ? part.getAttribute("data-ax-press") || part.getAttribute("data-ax-edit") : null }, "*");
  });
  // The page drawn after typing takes the focus back to where the typing was.
  addEventListener("message", event => {
    if (event.source !== parent || !event.data || event.data.axiom !== "focus") return;
    const part = [...document.querySelectorAll("[data-ax-edit]")].find(e => e.getAttribute("data-ax-edit") === event.data.at);
    if (!part) return;
    part.focus();
    const caret = event.data.caret;
    if (Array.isArray(caret) && part.setSelectionRange) part.setSelectionRange(caret[0], caret[1]);
  });
  // Only the editor may override the two appearance axes. Never edit the document.
  addEventListener("message", event => {
    if (event.source !== parent || event.data?.axiom !== "appearance") return;
    const root = document.documentElement;
    const { theme, font } = event.data;
    if (${JSON.stringify(THEMES)}.includes(theme)) root.dataset.axTheme = theme;
    else delete root.dataset.axTheme;
    if (${JSON.stringify(FONTS)}.includes(font)) root.dataset.axFont = font;
    else delete root.dataset.axFont;
    say();
  });
  const watch = new ResizeObserver(say);
  watch.observe(document.documentElement);
  if (document.body) watch.observe(document.body);
  say();
})();</script>`;

/**
 * The page a frame is given: what the destination wrote, in the light or
 * dark of the editor, and what says its size. A text that is no page is put
 * into one.
 */
export function documentOf(html: string, scheme: "light" | "dark"): string {
  // A part (no whole page) is as wide as its content, up to `HUG_MAX`: its frame on the canvas hugs it.
  const page = isWholePage(html) ? html : `<!doctype html><meta charset="utf-8"><style>body{width:max-content;max-width:${HUG_MAX}px}</style><body>${html}</body>`;
  // Said after the page's own styles, so it wins over `color-scheme: light dark`.
  const intrinsic = hugsContent(html) ? `body{width:max-content;max-width:${HUG_MAX}px}` : "";
  const added = `<style>:root{color-scheme:${scheme}}${intrinsic}</style>${MEASURE}`;
  const end = page.search(/<\/body\s*>/i);
  return end < 0 ? page + added : page.slice(0, end) + added + page.slice(end);
}

/**
 * The style sheets a page links to with a path of the folder
 * (`<link rel="stylesheet" href="style.css">`), as the paths of the folder,
 * read from the file the page is drawn from. A link to another place is left
 * alone: the frame has no network, so it stays without a look.
 */
export function linkedSheets(html: string, from: string): { tag: string; path: string }[] {
  const found: { tag: string; path: string }[] = [];
  for (const match of html.matchAll(/<link\b[^>]*>/gi)) {
    const tag = match[0];
    if (!/\brel\s*=\s*["']?stylesheet\b/i.test(tag)) continue;
    const href = /\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i.exec(tag);
    const link = href?.[1] ?? href?.[2] ?? href?.[3];
    if (!link || /^[a-z][a-z0-9+.-]*:|^\/\//i.test(link)) continue;
    let url: URL;
    try { url = new URL(link, "file:///" + from.split("/").map(encodeURIComponent).join("/")); } catch { continue; }
    if (url.protocol !== "file:") continue;
    const path = decodeURIComponent(url.pathname.slice(1));
    if (path) found.push({ tag, path });
  }
  return found;
}

/**
 * The page with each linked style sheet of the folder put into it
 * (`linkedSheets`): what `sheetOf` gives for its path, or the link as it was
 * when it gives nothing. A `</style` in a sheet cannot close the element.
 */
export function withSheets(html: string, from: string, sheetOf: (path: string) => string | undefined): string {
  let out = html;
  for (const { tag, path } of linkedSheets(html, from)) {
    const sheet = sheetOf(path);
    if (sheet === undefined) continue;
    const safe = sheet.replace(/<\/(style)/gi, "<\\/$1");
    out = out.replace(tag, () => `<style data-sheet="${path.replace(/[&"<>]/g, c => `&#${c.charCodeAt(0)};`)}">\n${safe}\n</style>`);
  }
  return out;
}

/**
 * The window a whole page (`<!doctype html>` or `<html>`) is laid out in: a
 * page such as the editor's fills its window and has no height of its own,
 * so it is drawn as on a screen and fitted into the panel.
 */
export const WINDOW: Size = { width: 1280, height: 800 };

/** Whether a destination wrote a whole page rather than a part of one. */
export function isWholePage(html: string): boolean {
  return /^\s*(<!doctype|<html)/i.test(html);
}

/** Ordinary axiom:ui components measure their content. Window and custom pages keep a viewport. */
export function hugsContent(html: string): boolean {
  return isWholePage(html) && html.includes("--ax-ground:") && !html.includes('class="ax-window ');
}

/** The words for a file with nothing to draw. */
export const NOTHING = "Nothing here is drawn. A structure of components from axiom:ui, or an instance whose type something draws (a function on it, or a destination with a text for it), is drawn here as you write it.";

interface Held { frame: HTMLIFrameElement; page: string; ready: boolean; size: Size | null }

/** Where the canvas is looked at from: its point at the top left of the stage, and the zoom. */
export interface View { x: number; y: number; zoom: number }

/** How far the canvas zooms out and in with a pinch or Cmd+scroll. */
export const MIN_ZOOM = 0.1, MAX_ZOOM = 4;
/** The room between two frames on the canvas, in its own pixels. */
export const FRAME_GAP = 80;
/** How wide a part that is no whole page may grow before it wraps. */
export const HUG_MAX = 1200;

/** The frames side by side, their tops in a line, in the order given. */
export function layoutFrames(sizes: Size[], gap = FRAME_GAP): { x: number; y: number }[] {
  let x = 0;
  return sizes.map(size => {
    const at = { x, y: 0 };
    x += size.width + gap;
    return at;
  });
}

/** The view zoomed to `zoom` about `point` of the stage: what is under the pointer stays under it. */
export function zoomAt(view: View, point: { x: number; y: number }, zoom: number): View {
  const next = Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, zoom));
  const worldX = (point.x - view.x) / view.zoom, worldY = (point.y - view.y) / view.zoom;
  return { zoom: next, x: point.x - worldX * next, y: point.y - worldY * next };
}

/** The view that shows `bounds` of the canvas whole in `room`, centred, never above 100 %. */
export function fitView(bounds: { x: number; y: number; width: number; height: number }, room: Size): View {
  // As far out as it takes, down to MIN_ZOOM: the canvas has no smallest step.
  const zoom = Math.max(MIN_ZOOM, Math.min(1, (room.width - 2 * INSET) / bounds.width, (room.height - 2 * INSET - LABEL) / bounds.height));
  return {
    zoom,
    x: (room.width - bounds.width * zoom) / 2 - bounds.x * zoom,
    y: (room.height + LABEL - bounds.height * zoom) / 2 - bounds.y * zoom,
  };
}

/** A plain scroll can reveal more content but cannot throw an entire board off screen.
 * The hand tool still permits free movement in both directions. */
export function scrollView(view: View, bounds: Size & { x: number; y: number }, room: Size, dx: number, dy: number): View {
  const axis = (start: number, delta: number, edge: number, length: number, span: number, label: number) => {
    if (!delta || length * view.zoom + label <= span - 2 * INSET + 0.01) return start;
    const low = span - INSET - (edge + length) * view.zoom;
    const high = INSET + label - edge * view.zoom;
    return Math.max(low, Math.min(high, start - delta));
  };
  return { zoom: view.zoom,
    x: axis(view.x, dx, bounds.x, bounds.width, room.width, 0),
    y: axis(view.y, dy, bounds.y, bounds.height, room.height, LABEL) };
}

/** One step of the buttons and keys: the steps of `ZOOMS`, and beyond its ends a quarter at a time. */
export function stepView(zoom: number, direction: 1 | -1): number {
  if (direction > 0 && zoom >= ZOOMS[ZOOMS.length - 1] - 0.001) return Math.min(MAX_ZOOM, zoom * 1.25);
  if (direction < 0 && zoom <= ZOOMS[0] + 0.001) return Math.max(MIN_ZOOM, zoom / 1.25);
  return stepZoom(zoom, direction);
}

/** The room the name of a frame takes over it, in pixels of the stage. */
const LABEL = 22;

/** One frame on the canvas: a part at the top of the file, drawn by its way. */
interface Slot {
  key: string;
  root: PreviewRoot;
  board: HTMLElement;
  label: HTMLButtonElement;
  /** The frame that is seen, and the one the next page is written into. */
  shown: Held | null;
  next: Held | null;
  whole: boolean;
  moved?: { x: number; y: number };
  at: { x: number; y: number };
  /** Where typing in the page was, for the page drawn after it, for a moment. */
  typing: { at: string; caret: unknown; until: number } | null;
}

/**
 * The UI preview as a canvas, as in Figma (2026-12-10): every part at
 * the top of the file that something draws is a frame of its own, side by
 * side, its name over it; the part at the caret is lit. Two fingers or
 * Space and a drag (or a drag on the canvas, or the middle button) move it,
 * a pinch or Cmd/Ctrl+scroll zooms at the pointer, Shift+1 fits all,
 * Shift+2 the lit frame, Shift+0 is 100 %. A page wheels and pinches the
 * canvas too: its frame tells the editor (`MEASURE`).
 */
export class UiPreview {
  private readonly theme: HTMLSelectElement;
  private readonly font: HTMLSelectElement;
  private readonly pointer: HTMLButtonElement;
  private readonly hand: HTMLButtonElement;
  private readonly zoomOut: HTMLButtonElement;
  private readonly zoomIn: HTMLButtonElement;
  private readonly zoomValue: HTMLButtonElement;
  private readonly fitButton: HTMLButtonElement;
  private readonly stage: HTMLElement;
  private readonly world: HTMLElement;
  private readonly labels: HTMLElement;
  private readonly shield: HTMLElement;
  private readonly empty: HTMLElement;
  private readonly notes: HTMLElement;
  private slots: Slot[] = [];
  /** Manual zoom is local to this canvas. New documents always start in Fit. */
  private zoom: number | null = null;
  private view: View = { x: INSET, y: INSET + LABEL, zoom: 1 };
  /** The frames the view was set for: other frames (another file) set it again. */
  private viewFor = "";
  private last: Preview | null = null;
  private chosen: PreviewRoot | null = null;
  private drag: { x: number; y: number; view: View } | null = null;
  private space = false;
  private moving = false;
  private gestureZoom = 1;

  constructor(root: HTMLElement, private readonly hooks: Hooks) {
    root.replaceChildren();
    const bar = add(root, "div", "ui-bar");
    bar.setAttribute("role", "group");
    bar.setAttribute("aria-label", "Canvas");
    const tools = add(bar, "div", "ui-tools");
    this.pointer = button(tools, "", "Interact (V)");
    this.pointer.append(icon("canvasPointer"));
    this.hand = button(tools, "", "Pan (H or hold Space)");
    this.hand.append(icon("canvasHand"));
    this.pointer.addEventListener("click", () => this.tool(false));
    this.hand.addEventListener("click", () => this.tool(true));
    const grid = button(tools, "", "Toggle grid");
    grid.append(icon("canvasGrid"));
    const settings = add(bar, "div", "ui-settings");
    this.theme = this.picker(settings, "Theme", THEME_KEY, THEMES, icon("canvasPalette"));
    this.font = this.picker(settings, "Font", FONT_KEY, FONTS, icon("canvasFont"));
    const zoom = add(bar, "div", "ui-zoom");
    zoom.setAttribute("role", "group");
    zoom.setAttribute("aria-label", "Zoom");
    this.zoomOut = button(zoom, "−", "Smaller");
    this.zoomValue = button(zoom, "", "Actual size (Shift+0)");
    this.zoomValue.className = "ui-zoom-value";
    this.zoomIn = button(zoom, "+", "Larger");
    this.fitButton = button(zoom, "", "Fit all frames (Shift+1)");
    this.fitButton.append(icon("canvasFit"));
    this.zoomValue.addEventListener("click", () => this.zoomBy(1));
    this.stage = add(root, "div", "ui-stage");
    this.stage.tabIndex = 0;
    this.stage.setAttribute("aria-label", "UI preview canvas");
    this.world = add(this.stage, "div", "ui-world");
    this.labels = add(this.stage, "div", "ui-labels");
    this.shield = add(this.stage, "div", "ui-shield");
    this.empty = add(this.stage, "p", "ui-empty");
    this.empty.textContent = NOTHING;
    root.append(bar);
    this.notes = add(root, "ul", "ui-notes");
    this.tool(false);
    const showGrid = (on: boolean) => {
      grid.setAttribute("aria-pressed", String(on));
      this.stage.classList.toggle("grid", on);
    };
    showGrid(hooks.kept(GRID_KEY) === "on");
    grid.addEventListener("click", () => {
      const next = !this.stage.classList.contains("grid");
      showGrid(next);
      hooks.keep(GRID_KEY, next ? "on" : null);
    });
    this.zoomOut.addEventListener("click", () => this.zoomBy(stepView(this.view.zoom, -1)));
    this.zoomIn.addEventListener("click", () => this.zoomBy(stepView(this.view.zoom, 1)));
    this.fitButton.addEventListener("click", () => this.fit());
    window.addEventListener("message", event => this.heard(event));
    new ResizeObserver(() => {
      if (!this.stage.clientWidth || !this.stage.clientHeight) return;
      if (this.zoom === null) this.fitAll();
      else this.place();
    }).observe(this.stage);
    this.wire();
  }

  private picker(parent: HTMLElement, name: string, key: string, choices: readonly string[], mark: SVGSVGElement): HTMLSelectElement {
    const label = add(parent, "label", "ui-picker");
    label.append(mark);
    const select = add(label, "select", "ui-select") as HTMLSelectElement;
    select.setAttribute("aria-label", name);
    select.add(new Option("Document", ""));
    for (const choice of choices) select.add(new Option(choice, choice));
    const kept = this.hooks.kept(key);
    select.value = kept && choices.includes(kept) ? kept : "";
    const update = () => {
      label.title = name + ": " + (select.value || "Follow document");
      label.dataset.value = select.value || name;
    };
    update();
    select.addEventListener("change", () => {
      update();
      this.hooks.keep(key, select.value || null);
      for (const slot of this.slots) {
        for (const held of [slot.shown, slot.next]) if (held?.size) this.appearance(held);
      }
    });
    return select;
  }

  private appearance(held: Held): void {
    held.frame.contentWindow?.postMessage({ axiom: "appearance", theme: this.theme.value, font: this.font.value }, "*");
  }

  private tool(moving: boolean): void {
    this.moving = moving;
    this.pointer.setAttribute("aria-pressed", String(!moving));
    this.hand.setAttribute("aria-pressed", String(moving));
    this.stage.classList.toggle("panning", moving || this.space);
  }

  /** The pointer, the wheel, pinches and keys on the canvas. */
  private wire(): void {
    const stage = this.stage;
    stage.addEventListener("wheel", event => {
      event.preventDefault();
      const box = stage.getBoundingClientRect();
      this.wheel(event.clientX - box.left, event.clientY - box.top, event.deltaX, event.deltaY, event.deltaMode, event.ctrlKey || event.metaKey);
    }, { passive: false });
    // WebKit pinches as gestures (the desktop app); Chromium as a wheel with Ctrl.
    const gesture = (name: string, on: (event: Event & { scale?: number; clientX?: number; clientY?: number }) => void) => stage.addEventListener(name, event => { event.preventDefault(); on(event as Event & { scale?: number }); });
    gesture("gesturestart", () => { this.gestureZoom = this.view.zoom; });
    gesture("gesturechange", event => {
      const box = stage.getBoundingClientRect();
      this.pinch(this.gestureZoom * (event.scale ?? 1), (event.clientX ?? box.left + box.width / 2) - box.left, (event.clientY ?? box.top + box.height / 2) - box.top);
    });
    stage.addEventListener("pointerdown", event => {
      // A drag on the canvas itself, with the middle button, or while Space is held moves it.
      const onCanvas = event.target === stage || event.target === this.world || event.target === this.shield;
      if (!(event.button === 1 || (event.button === 0 && (onCanvas || this.space)))) return;
      event.preventDefault();
      stage.focus({ preventScroll: true });
      this.drag = { x: event.clientX, y: event.clientY, view: { ...this.view } };
      stage.setPointerCapture(event.pointerId);
      stage.classList.add("dragging");
    });
    stage.addEventListener("pointermove", event => {
      if (!this.drag) return;
      this.setView({ ...this.drag.view, x: this.drag.view.x + event.clientX - this.drag.x, y: this.drag.view.y + event.clientY - this.drag.y });
    });
    const stop = () => { this.drag = null; stage.classList.remove("dragging"); };
    stage.addEventListener("pointerup", stop);
    stage.addEventListener("pointercancel", stop);
    stage.addEventListener("keydown", event => {
      if (event.ctrlKey || event.metaKey || event.altKey) return;
      if (event.code === "KeyH" || event.code === "KeyV" || event.key === "Escape") {
        this.tool(event.code === "KeyH");
        return;
      }
      if (event.key === " " && !event.repeat) { this.space = true; stage.classList.add("panning"); }
      else if (event.shiftKey && event.code === "Digit1") this.fit();
      else if (event.shiftKey && event.code === "Digit2") this.fitChosen();
      else if (event.shiftKey && event.code === "Digit0") this.zoomBy(1);
      else if (event.key === "+" || event.key === "=") this.zoomBy(stepView(this.view.zoom, 1));
      else if (event.key === "-") this.zoomBy(stepView(this.view.zoom, -1));
      else return;
      event.preventDefault();
    });
    const release = () => { this.space = false; this.tool(this.moving); };
    stage.addEventListener("keyup", event => { if (event.key === " ") release(); });
    stage.addEventListener("blur", release);
  }

  /** A wheel on the canvas or a page on it, at `x`, `y` of the stage: with Ctrl or Cmd it zooms there, else it moves the canvas. */
  private wheel(x: number, y: number, dx: number, dy: number, mode: number, zoom: boolean): void {
    const unit = mode === 1 ? 16 : mode === 2 ? this.stage.clientHeight : 1;
    if (zoom) this.pinch(this.view.zoom * Math.exp(-dy * unit * 0.01), x, y);
    else {
      const bounds = this.bounds(this.slots);
      if (bounds) {
        const next = scrollView(this.view, bounds, this.room(), dx * unit, dy * unit);
        if (next.x !== this.view.x || next.y !== this.view.y) this.setView(next);
      }
    }
  }

  private pinch(zoom: number, x: number, y: number): void {
    this.setView(zoomAt(this.view, { x, y }, zoom));
  }

  private setView(view: View): void {
    this.view = view;
    this.zoom = view.zoom;
    this.place();
  }

  /** The zoom at the middle of the stage (the buttons, Shift+0). */
  private zoomBy(zoom: number): void {
    this.setView(zoomAt(this.view, { x: this.stage.clientWidth / 2, y: this.stage.clientHeight / 2 }, zoom));
  }

  /** Fits all frames, and keeps fitting them as they change (Fit, Shift+1). */
  private fit(): void {
    this.zoom = null;
    this.fitAll();
  }

  private fitAll(): void {
    if (!this.stage.clientWidth || !this.stage.clientHeight) return;
    const bounds = this.bounds(this.slots);
    if (bounds) this.view = fitView(bounds, this.room());
    this.place();
  }

  /** Shows the frame of the part at the caret whole (Shift+2). */
  private fitChosen(): void {
    const slot = this.slots.find(s => s.root === this.chosen) ?? this.slots[0];
    const bounds = slot && this.bounds([slot]);
    if (bounds) this.setView(fitView(bounds, this.room()));
  }

  private room(): Size { return { width: this.stage.clientWidth, height: this.stage.clientHeight }; }

  private bounds(slots: Slot[]): { x: number; y: number; width: number; height: number } | null {
    if (!slots.length) return null;
    const left = Math.min(...slots.map(s => s.at.x)), top = Math.min(...slots.map(s => s.at.y));
    const right = Math.max(...slots.map(s => s.at.x + this.size(s).width)), bottom = Math.max(...slots.map(s => s.at.y + this.size(s).height));
    return { x: left, y: top, width: right - left, height: bottom - top };
  }

  /**
   * Shows what the core gave: `preview` for the part at the caret, and
   * `frames` the page of every part at the top of the file (the one at the
   * caret among them), in the light or dark of the editor.
   */
  show(preview: Preview, scheme: "light" | "dark", frames: { root: PreviewRoot; embed: Embed | null }[] = preview.roots.map((root, i) => ({ root, embed: i === preview.chosen ? preview.embed : null }))): void {
    this.last = preview;
    this.chosen = preview.chosen === null ? null : preview.roots[preview.chosen] ?? null;
    const notes = new Set<string>();
    const drawn: { root: PreviewRoot; html: string }[] = [];
    for (const { root, embed } of frames) {
      // A stylesheet is an asset of the page, not a second HTML artboard.
      if (preview.embed?.through === "Html" && embed?.through === "Css") continue;
      for (const note of embed?.notes ?? []) notes.add(note);
      if (embed?.renderer) notes.add(`${embed.name} is drawn by the component of ${embed.renderer}. The preview draws what a destination writes; resting the pointer on ${embed.name} in the text draws the component.`);
      else if (embed?.shown) drawn.push({ root, html: embed.shown });
    }
    this.notes.replaceChildren(...[...notes].map(note => {
      const item = document.createElement("li");
      item.textContent = note;
      return item;
    }));
    const keys = new Map<string, number>();
    const next: Slot[] = drawn.map(({ root, html }) => {
      const base = `${root.type} ${root.name}`, n = keys.get(base) ?? 0;
      keys.set(base, n + 1);
      const key = `${base}#${n}`;
      const slot = this.slots.find(s => s.key === key) ?? this.slot(key, root);
      slot.root = root;
      slot.whole = isWholePage(html) && !hugsContent(html);
      this.drawLabel(slot);
      this.write(slot, documentOf(this.hooks.dress ? this.hooks.dress(html) : html, scheme));
      return slot;
    });
    for (const gone of this.slots.filter(s => !next.includes(s))) { gone.board.remove(); gone.label.remove(); }
    this.slots = next;
    this.stage.toggleAttribute("data-empty", next.length === 0);
    this.empty.textContent = frames.some(f => f.embed?.renderer) ? "" : NOTHING;
    this.arrange();
  }

  private slot(key: string, root: PreviewRoot): Slot {
    const board = add(this.world, "div", "ui-board");
    const label = add(this.labels, "button", "ui-root") as HTMLButtonElement;
    label.type = "button";
    const slot: Slot = { key, root, board, label, shown: null, next: null, whole: false, at: { x: 0, y: 0 }, typing: null };
    let start: { x: number; y: number; left: number; top: number } | null = null;
    let dragged = false;
    label.addEventListener("pointerdown", event => {
      if (event.button !== 0 || this.space || this.moving) return;
      dragged = false;
      start = { x: event.clientX, y: event.clientY, left: slot.at.x, top: slot.at.y };
      label.setPointerCapture(event.pointerId);
    });
    label.addEventListener("pointermove", event => {
      if (!start) return;
      const dx = event.clientX - start.x, dy = event.clientY - start.y;
      if (!dragged && Math.hypot(dx, dy) < 4) return;
      dragged = true;
      const zoom = this.view.zoom;
      this.zoom = zoom;
      slot.at = slot.moved = { x: start.left + dx / zoom, y: start.top + dy / zoom };
      this.place();
    });
    label.addEventListener("lostpointercapture", () => { start = null; });
    label.addEventListener("click", e => { if (!dragged || e.detail === 0) this.hooks.pick(slot.root); });
    return slot;
  }

  private drawLabel(slot: Slot): void {
    const { root, label } = slot;
    const name = document.createElement("span");
    name.className = "ui-root-name";
    name.textContent = root.name || root.type;
    const dimensions = document.createElement("span");
    dimensions.className = "ui-dimensions";
    label.replaceChildren(name, dimensions);
    label.title = `${root.type} ${root.name}. Click to go to source or drag to arrange.`;
    label.setAttribute("aria-pressed", String(root === this.chosen));
    label.dataset.start = String(root.start);
    label.dataset.end = String(root.end);
    label.dataset.surface = "braces";
    slot.board.classList.toggle("chosen", root === this.chosen);
  }

  /** The size a frame takes on the canvas: a whole page its window; a part as wide and tall as it is. */
  private size(slot: Slot): Size {
    if (slot.whole) return WINDOW;
    const size = slot.shown?.size;
    return { width: Math.max(120, size?.width ?? 480), height: Math.max(40, size?.height ?? 120) };
  }

  /** Lays the frames side by side; a new set of frames (another file) is fitted or shown from its start. */
  private arrange(): void {
    const at = layoutFrames(this.slots.map(s => this.size(s)));
    this.slots.forEach((slot, i) => { slot.at = slot.moved ?? at[i]; });
    const set = this.slots.map(s => s.key).join("\u0000");
    if (set !== this.viewFor && this.slots.length) {
      this.viewFor = set;
      this.zoom = null;
    }
    if (this.zoom === null) this.fitAll();
    else this.place();
  }

  /** Writes a page into the frame behind the one that is seen, or into the one that is seen when there is none. */
  private write(slot: Slot, page: string): void {
    if (slot.next?.page === page || (!slot.next && slot.shown?.page === page)) return;
    if (slot.next) slot.next.frame.remove();
    const frame = document.createElement("iframe");
    frame.setAttribute("sandbox", "allow-scripts");
    frame.title = `UI preview of ${slot.root.name}`;
    frame.className = "ui-frame";
    frame.src = "embed.html";
    const held: Held = { frame, page, ready: false, size: null };
    // A part is laid out wide and says how wide it is (`HUG_MAX`); a whole page in its window.
    frame.style.width = `${slot.whole ? WINDOW.width : HUG_MAX}px`;
    frame.style.height = `${slot.whole ? WINDOW.height : this.size(slot).height}px`;
    if (slot.shown) frame.classList.add("behind");
    slot.board.append(frame);
    if (slot.shown) slot.next = held; else slot.shown = held;
  }

  private heard(event: MessageEvent): void {
    const data = event.data as { axiom?: unknown; width?: unknown; height?: unknown; content?: unknown; at?: unknown; event?: unknown; value?: unknown; caret?: unknown; x?: unknown; y?: unknown; dx?: unknown; dy?: unknown; mode?: unknown; zoom?: unknown; scale?: unknown; phase?: unknown } | null;
    if (!data || typeof data !== "object") return;
    let slot: Slot | undefined, held: Held | null = null;
    for (const s of this.slots) {
      held = [s.shown, s.next].find(h => h && event.source === h.frame.contentWindow) ?? null;
      if (held) { slot = s; break; }
    }
    if (!slot || !held) return;
    // Only a page without an origin speaks; only the frame that is seen is pressed.
    if (event.origin !== "null") return;
    const seen = held === slot.shown;
    const point = (x: number, y: number) => {
      const box = held!.frame.getBoundingClientRect(), stage = this.stage.getBoundingClientRect();
      const scale = held!.frame.offsetWidth ? box.width / held!.frame.offsetWidth : 1;
      return { x: box.left + x * scale - stage.left, y: box.top + y * scale - stage.top, scale };
    };
    if (data.axiom === "wheel" && seen && typeof data.x === "number" && typeof data.y === "number" && typeof data.dx === "number" && typeof data.dy === "number") {
      const at = point(data.x, data.y);
      // The wheel's distance is the pointer's, whatever the zoom of the page.
      this.wheel(at.x, at.y, data.dx, data.dy, typeof data.mode === "number" ? data.mode : 0, data.zoom === true);
    } else if (data.axiom === "gesture" && seen && typeof data.scale === "number" && typeof data.x === "number" && typeof data.y === "number") {
      if (data.phase === "start") this.gestureZoom = this.view.zoom;
      const at = point(data.x, data.y);
      this.pinch(this.gestureZoom * data.scale, at.x, at.y);
    } else if (data.axiom === "menu") {
      if (!seen || typeof data.x !== "number" || typeof data.y !== "number") return;
      const box = held.frame.getBoundingClientRect(), scale = held.frame.offsetWidth ? box.width / held.frame.offsetWidth : 1;
      this.hooks.menu?.(box.left + data.x * scale, box.top + data.y * scale, typeof data.at === "string" ? data.at : null, slot.root);
    } else if (data.axiom === "event") {
      if (seen && typeof data.at === "string" && typeof data.event === "string") {
        const given = typeof data.value === "string" ? data.value : undefined;
        slot.typing = data.event === "edit" ? { at: data.at, caret: data.caret, until: Date.now() + 1500 } : null;
        this.hooks.event?.(data.at, data.event, given);
      }
    } else if (data.axiom === "ready") {
      if (held.ready) return;
      held.ready = true;
      held.frame.contentWindow?.postMessage({ axiom: "show", html: held.page }, "*");
    } else if (data.axiom === "size" && typeof data.width === "number" && typeof data.height === "number"
      && Number.isFinite(data.width) && Number.isFinite(data.height)) {
      const width = typeof data.content === "number" && Number.isFinite(data.content) ? data.content : data.width;
      if (!held.size) this.appearance(held);
      held.size = { width: Math.max(1, Math.round(slot.whole ? data.width : Math.min(width, HUG_MAX))), height: Math.max(1, Math.round(data.height)) };
      if (held === slot.next) {
        slot.shown?.frame.remove();
        held.frame.classList.remove("behind");
        slot.shown = held;
        slot.next = null;
        if (slot.typing && slot.typing.until > Date.now()) {
          held.frame.focus();
          held.frame.contentWindow?.postMessage({ axiom: "focus", at: slot.typing.at, caret: slot.typing.caret }, "*");
        }
      }
      this.arrange();
    }
  }

  /** Draws the canvas from the view: the frames where they stand, their names over them at the size of the stage, the dots. */
  private place(): void {
    const { x, y, zoom } = this.view;
    this.world.style.transform = `translate(${x}px, ${y}px) scale(${zoom})`;
    // Keep grid dots sparse when zooming out.
    let dot = 24 * zoom;
    while (dot < 16) dot *= 2;
    this.stage.style.backgroundSize = `${dot}px ${dot}px`;
    this.stage.style.backgroundPosition = `${x}px ${y}px`;
    for (const slot of this.slots) {
      const size = this.size(slot);
      slot.label.classList.toggle("compact", size.width * zoom < 130);
      const dimensions = slot.label.querySelector(".ui-dimensions");
      const text = `${size.width} × ${size.height}`;
      if (dimensions && dimensions.textContent !== text) dimensions.textContent = text;
      Object.assign(slot.board.style, { left: `${slot.at.x}px`, top: `${slot.at.y}px`, width: `${size.width}px`, height: `${size.height}px` });
      for (const held of [slot.shown, slot.next]) {
        if (!held) continue;
        held.frame.style.width = `${slot.whole ? WINDOW.width : held.size ? size.width : HUG_MAX}px`;
        held.frame.style.height = `${slot.whole ? WINDOW.height : held.size?.height ?? size.height}px`;
      }
      slot.label.style.transform = `translate(${x + slot.at.x * zoom}px, ${y + slot.at.y * zoom - LABEL}px)`;
      slot.label.style.maxWidth = `${Math.max(60, size.width * zoom)}px`;
    }
    this.zoomValue.textContent = `${Math.round(zoom * 100)}%`;
    this.fitButton.setAttribute("aria-pressed", String(this.zoom === null));
    this.zoomOut.disabled = zoom <= MIN_ZOOM + 0.001;
    this.zoomIn.disabled = zoom >= MAX_ZOOM - 0.001;
  }

  /** What the preview shows now, for tests and the page's own checks. */
  get current(): Preview | null { return this.last; }
}

function add(parent: HTMLElement, tag: string, className: string): HTMLElement {
  const made = document.createElement(tag);
  made.className = className;
  parent.append(made);
  return made;
}

function button(parent: HTMLElement, text: string, label: string): HTMLButtonElement {
  const made = add(parent, "button", "ui-zoom-button") as HTMLButtonElement;
  made.type = "button";
  made.textContent = text;
  made.title = label;
  made.setAttribute("aria-label", label);
  return made;
}
