/**
 * The text as the editor shows it. The textarea holds the text, takes the
 * keys and keeps the selection, and is not seen; this view draws one row per
 * line, the caret and the selection, and turns the pointer into a place in
 * the text. Because the rows are its own, it can show rows that are not in
 * the text (ghost lines, folds) and a caret of any shape.
 */
import { cornerHandle, formulaAction, formulaDuration, lineIndex } from "./notation-map.js";
import { formulaMarkup, formulaParts, type FormulaPart } from "./math.js";

/** Columns belong to one indentation block. Blank lines do not break a
 * block, but returning to an outer indentation starts the next child afresh. */
export function gridColumns(lines: { indent: number; left?: number; right?: number }[]) {
  const levels: { indent: number; left: number; right: number }[] = [];
  return lines.map(line => {
    if (line.indent < 0) return undefined;
    while (levels.length && levels[levels.length - 1].indent > line.indent) levels.pop();
    if (levels.at(-1)?.indent !== line.indent) levels.push({ indent: line.indent, left: 0, right: 0 });
    const group = levels[levels.length - 1];
    group.left = Math.max(group.left, line.left ?? 0);
    group.right = Math.max(group.right, line.right ?? 0);
    return group;
  });
}

/** The syntax reader distinguishes assignment signs from comparisons,
 * comments and strings. Measure before writing any margins, including tabs. */
function alignAssignments(rows: HTMLElement) {
  const range = document.createRange();
  const cells = Array.from(rows.querySelectorAll<HTMLElement>(".row[data-line] > .text"), line => {
    const source = line.textContent ?? "";
    const indent = source.search(/\S/);
    const op = Array.from(line.querySelectorAll<HTMLElement>(".c-operator")).find(node => node.textContent === "=");
    if (!op) return { indent };
    const box = op.getBoundingClientRect();
    const space = op.nextSibling;
    let right = 0;
    if (space?.nodeType === Node.TEXT_NODE) {
      range.setStart(space, 0);
      range.setEnd(space, space.textContent?.match(/^\s*/)?.[0].length ?? 0);
      right = range.getBoundingClientRect().width;
    }
    return { indent, op, left: box.left - line.getBoundingClientRect().left, right, gap: box.width * 1.5 };
  });
  const columns = gridColumns(cells);
  cells.forEach((cell, i) => {
    const group = columns[i];
    if (!cell.op || !group) return;
    cell.op.style.marginLeft = `${group.left - cell.left + cell.gap}px`;
    cell.op.style.marginRight = `${group.right - cell.right + cell.gap}px`;
  });
}

export type Row =
  /** A line of the text: its coloured HTML, the classes of the row, a note after it and its tooltip. */
  | { kind: "line"; line: number; html: string; cls: string; note: string; title: string; sign?: { path: string; open: boolean; title: string } }
  /** A line that is not in the text yet; a click (or Tab, in the page) writes it. */
  | { kind: "ghost"; id: number; html: string; hint: string; off?: boolean }
  /** Lines shown as one; a click puts the caret on the first of them. */
  | { kind: "fold"; line: number; html: string }
  /** The path above a part that is shown alone. */
  | { kind: "crumb"; html: string }
  /** A value shown under the line that asks for it (embeds.ts); it is no place in the text. */
  | { kind: "embed"; key: string; html: string }
  /** A line of another file of the instance, shown around the open one (around.ts); a click opens that file there. */
  | { kind: "other"; path: string; line: number; html: string; depth: number }
  /** The line that names a file of the instance; a click folds or unfolds it, or, for the open file, does nothing. */
  | { kind: "head"; path: string; html: string; depth: number; open: boolean; folds: boolean; current: boolean };

export type Shape = "bar" | "block" | "underline";

interface Handlers {
  ghost(id: number): void;
  /** A click on a line of another file: its path, the line and column in it, and where the line is in the view. */
  other(path: string, line: number, col: number, y: number): void;
  /** A click on the line that names a file of the instance. */
  head(path: string): void;
  /** The caret or the selection moved. */
  moved(): void;
  /**
   * The pointer rests on a character of the text (its offset, and the box of
   * the character on the page), or left the text (-1): what is under it can
   * be shown.
   */
  hover?(offset: number, box: DOMRect | null): void;
  /** The sign of a value that something draws was pressed: its drawing opens or closes under the line. */
  sign?(path: string): void;
}

const attribute = (text: string) => text.replace(/[&<>"]/g, c => (c === "&" ? "&amp;" : c === "<" ? "&lt;" : c === ">" ? "&gt;" : "&quot;"));
const WORD = /[A-Za-z0-9_]/;

type Preview = "roof" | "bubble" | "plain";
type Item = FormulaPart & { line: number };
type Box = { x: number; y: number; w: number; h: number; open: boolean };

function itemAt(el: HTMLElement): Item {
  return { line: Number(el.closest<HTMLElement>("[data-line]")!.dataset.line),
    start: Number(el.dataset.start), end: Number(el.dataset.end), gap: el.classList.contains("formula-gap") };
}

// Every frame has identical tangents and ordered control points. Using local
// coordinates keeps the contour on the line as the pane scrolls.
function contour(w: number, h: number, open: number): string {
  const r = Math.min(w / 2, h / 2, h * (.5 - .12 * open));
  const d = r * (1 - cornerHandle(open));
  return 'path("M ' + r + ' 0 H ' + (w-r) + ' C ' + [w-d,0,w,d,w,r].join(" ")
    + ' V ' + (h-r) + ' C ' + [w,h-d,w-d,h,w-r,h].join(" ")
    + ' H ' + r + ' C ' + [d,h,0,h-d,0,h-r].join(" ")
    + ' V ' + r + ' C ' + [0,d,d,0,r,0].join(" ") + ' Z")';
}

class FormulaProjection {
  private edit?: Item;
  private shown?: Item;
  private readonly gel = document.createElement("i");
  private previous?: Box;
  private lastLine = -1;
  private lift = 0;
  private priorCaret?: { x: number; y: number };
  private readonly reduced = matchMedia("(prefers-reduced-motion: reduce)");
  private mode?: Preview;
  private value = "";
  private starts = [0];
  private before?: { start: number; end: number };
  private typed?: string;
  private readonly cache = new Map<string, string>();

  constructor(private readonly input: HTMLTextAreaElement, private readonly rows: HTMLElement) {
    this.gel.className = "formula-gel";
    this.gel.setAttribute("aria-hidden", "true");
    input.addEventListener("beforeinput", () => {
      if (this.mode) this.before = { start: input.selectionStart, end: input.selectionEnd };
    });
    input.addEventListener("input", () => {
      if (!this.mode) return;
      this.typed = input.value;
      const at = this.before;
      this.before = undefined;
      const delta = input.value.length - this.value.length;
      const item = this.edit;
      if (item && at && at.start >= this.starts[item.line] + item.start &&
          at.end <= this.starts[item.line] + item.end && item.end + delta >= item.start) {
        item.end += delta;
      } else this.edit = undefined;
      const pos = input.selectionStart;
      if (!this.edit && delta > 0 && input.selectionStart === input.selectionEnd) {
        const prefix = input.value.slice(0, pos);
        const line = prefix.split("\n").length - 1;
        const col = pos - (prefix.lastIndexOf("\n") + 1);
        const part = formulaParts(input.value.split("\n")[line]).find(p => !p.gap && p.start < col && col <= p.end);
        if (part) this.edit = { ...part, line };
      }
      if (this.edit && input.value.slice(this.starts[this.edit.line] + this.edit.start,
          this.starts[this.edit.line] + this.edit.end).includes("\n")) this.edit = undefined;
    });
  }

  reset(mode: Preview | undefined, value: string, starts: number[]) {
    // A file switch or remote replacement must never inherit a local editing range.
    if (this.value !== value && this.typed !== value) this.edit = undefined;
    this.typed = undefined;
    if (!mode || this.value !== value && !this.edit) this.previous = undefined;
    if (!mode) { this.edit = undefined; this.priorCaret = undefined; }
    this.mode = mode;
    this.rows.classList.toggle("formulas", !!mode);
    this.starts = starts;
    this.value = value;
    this.shown = undefined;
  }

  private line(n: number) {
    return this.value.slice(this.starts[n], (this.starts[n+1] ?? this.value.length + 1) - 1);
  }

  private markup(source: string): string {
    let html = this.cache.get(source);
    if (html === undefined) {
      html = formulaMarkup(source);
      if (this.cache.size >= 512) this.cache.clear();
      if (source.length < 1024) this.cache.set(source, html);
    }
    return html;
  }

  html(n: number, active?: Item): string {
    const text = this.line(n);

    const part = (p: FormulaPart, editing = false) => {
      const raw = text.slice(p.start, p.end);
      const cls = p.gap ? "formula-gap" : "formula-item" + (editing ? " editing" : "");
      const content = editing ? '<span class="formula-source">' + attribute(raw) + '</span>'
        : p.gap ? attribute(raw) : this.markup(raw);
      return '<span class="' + cls + '" data-start="' + p.start + '" data-end="' + p.end + '">' + content + '</span>';
    };
    if (!active) return formulaParts(text).map(p => part(p)).join("");
    const left = formulaParts(text.slice(0, active.start)).map(p => part(p));
    const right = formulaParts(text.slice(active.end)).map(p => part({ ...p, start: p.start + active.end, end: p.end + active.end }));
    return left.join("") + part(active, true) + right.join("");
  }

  decorate(parent: HTMLElement) {
    for (const chip of parent.querySelectorAll<HTMLElement>(".formula-chip")) chip.style.backgroundColor = chip.dataset.hex!;
  }

  /** Never count MathML text nodes (which can include a TeX annotation) as
   * source characters. Inside the source measure actual glyph positions. */
  measure(text: HTMLElement, col: number, base: number) {
    let end = text.getBoundingClientRect().left;
    for (const el of text.children as HTMLCollectionOf<HTMLElement>) {
      const box = el.getBoundingClientRect();
      const a = Number(el.dataset.start), b = Number(el.dataset.end);
      end = box.right;
      if (col > b || col === b && !el.classList.contains("editing")) continue;
      const source = el.querySelector(".formula-source") ?? (el.classList.contains("formula-gap") ? el : null);
      if (source) {
        const node = source.firstChild;
        if (!node) return { x: box.left + box.width / 2 - base, w: 0 };
        const range = document.createRange();
        range.setStart(node, Math.max(0, col - a));
        range.collapse(true);
        return { x: range.getBoundingClientRect().left - base, w: 0 };
      }
      const w = box.width / Math.max(1, b - a);
      return { x: box.left - base + w * (col - a), w };
    }
    return { x: end - base, w: 0 };
  }

  pointer(event: PointerEvent) {
    if (!this.mode || event.shiftKey || event.metaKey || event.ctrlKey) return;
    const el = event.target instanceof Element ? event.target.closest<HTMLElement>(".formula-item") : null;
    this.edit = el ? itemAt(el) : undefined;
  }

  key(event: KeyboardEvent): boolean {
    const input = this.input;
    if (!this.mode || event.isComposing || event.shiftKey || event.altKey || event.metaKey ||
        input.selectionStart !== input.selectionEnd) return false;
    const pos = input.selectionStart, line = lineIndex(this.starts, pos), offset = this.starts[line];
    const col = pos - offset, item = this.edit;
    const action = formulaAction(event.key, !!item, item?.start === col, item?.end === col, event.ctrlKey);
    if (action === "native") return false;
    const all = formulaParts(this.line(line)).filter(p => !p.gap);
    const part = item ?? (action === "before" ? all.reverse().find(p => p.start < col)
      : action === "after" ? all.find(p => p.end > col)
      : all.find(p => p.start <= col && col <= p.end) ?? all.find(p => p.start > col));
    if (!part) return false;
    if (action === "open") {
      this.edit = { ...part, line };
      const at = offset + Math.max(part.start, Math.min(col, part.end));
      input.setSelectionRange(at, at);
    } else {
      this.edit = undefined;
      const left = action === "before" || (action === "close" && 2 * col < part.start + part.end);
      const at = offset + (left ? part.start : part.end);
      input.setSelectionRange(at, at);
    }
    return true;
  }

  // Anchor the preview to the rendered item. Both rectangles are relative
  // to their own row because that row itself rises and falls with the field.
  private centre(row: HTMLElement, part: Item) {
    const el = row.querySelector<HTMLElement>('.formula-item[data-start="' + part.start + '"]');
    if (!el) return;
    const box = el.getBoundingClientRect(), base = row.getBoundingClientRect();
    return { el, x: box.left - base.left + box.width / 2 };
  }

  private float(popup: HTMLElement, row: HTMLElement, item: ReturnType<FormulaProjection["centre"]>, opening: boolean) {
    if (!item || this.reduced.matches) { if (!opening) popup.remove(); return; }
    const x = item.x - popup.offsetLeft - popup.offsetWidth / 2;
    const y = row.offsetHeight / 2 - popup.offsetTop - popup.offsetHeight / 2;
    const timing = { duration: formulaDuration(!opening, opening), easing: "cubic-bezier(.32,0,.22,1)" };
    const inline = { transform: "translate(" + x + "px," + y + "px)", backgroundColor: "transparent", boxShadow: "none" };
    const above = { transform: "translate(0px,0px)", backgroundColor: getComputedStyle(popup).backgroundColor,
      boxShadow: getComputedStyle(popup).boxShadow };
    for (const a of popup.getAnimations()) a.cancel();
    const flight = popup.animate(opening ? [inline, above] : [above, inline], timing);
    if (!opening) {
      popup.dataset.returning = "";
      item.el.animate([{ opacity: 0 }, { opacity: 0 }], timing);
      flight.onfinish = () => popup.remove();
    }
  }

  sync(byLine: Map<number, HTMLElement>, focused: boolean) {
    if (!this.mode) return;
    const e = this.edit;
    if (e && (!focused || !byLine.has(e.line) || e.end > this.line(e.line).length ||
        this.input.selectionStart < this.starts[e.line] + e.start ||
        this.input.selectionEnd > this.starts[e.line] + e.end)) this.edit = undefined;
    if (this.edit === this.shown) return;
    const old = this.shown && byLine.get(this.shown.line);
    if (old) {
      const outgoing = old.querySelector<HTMLElement>(".editing .formula-source");
      if (outgoing && focused && !this.edit && !this.reduced.matches) {
        // Keep the original letter positions inside the shrinking clip.
        const offset = outgoing.getBoundingClientRect().left - old.getBoundingClientRect().left;
        const top = outgoing.getBoundingClientRect().top - old.getBoundingClientRect().top;
        old.append(outgoing);
        Object.assign(outgoing.style, { position: "absolute", left: offset + "px", top: top + "px",
          pointerEvents: "none", color: "var(--card)" });
        const fade = outgoing.animate([{ opacity: 1 }, { opacity: 0, offset: .28 }, { opacity: 0 }],
          { duration: formulaDuration(true, false), easing: "cubic-bezier(.32,0,.22,1)" });
        fade.onfinish = () => outgoing.remove();
      }
      const text = old.querySelector<HTMLElement>(".text")!;
      text.innerHTML = this.html(this.shown!.line);
      this.decorate(text);
      const popup = old.querySelector<HTMLElement>(".formula-preview:not([data-returning])");
      if (popup && !this.edit && focused) this.float(popup, old, this.centre(old, this.shown!), false);
      else popup?.remove();
      old.style.marginTop = "";
      old.style.zIndex = "";
    }
    this.shown = this.edit;
    if (!this.edit) return;
    const item = this.edit, row = byLine.get(item.line)!;
    for (const returning of row.querySelectorAll("[data-returning], :scope > .formula-source")) returning.remove();
    const inline = this.centre(row, item);
    const text = row.querySelector<HTMLElement>(".text")!;
    text.innerHTML = this.html(item.line, item);
    const field = text.querySelector<HTMLElement>(".editing")!;
    const popup = document.createElement("span");
    popup.className = "formula-preview " + this.mode;
    popup.innerHTML = this.markup(this.line(item.line).slice(item.start, item.end));
    row.append(popup);
    this.decorate(row);
    row.style.zIndex = "2";
    const rect = field.getBoundingClientRect(), base = row.getBoundingClientRect();
    const left = rect.left - base.left + (rect.width - popup.offsetWidth) / 2;
    popup.style.left = Math.max(0, Math.min(left, base.width - popup.offsetWidth)) + "px";
    row.style.marginTop = popup.offsetHeight + (this.mode === "bubble" ? 8 : 2) + "px";
    if (!this.previous?.open) this.float(popup, row, inline, true);
  }

  draw(row: HTMLElement | undefined, caret: HTMLElement, x: number) {
    if (!row || !this.mode) {
      this.gel.remove();
      this.previous = this.priorCaret = undefined;
      this.lastLine = -1;
      return;
    }
    const field = row.querySelector<HTMLElement>(".formula-item.editing");
    const base = row.getBoundingClientRect(), parent = this.rows.getBoundingClientRect();
    const rect = field?.getBoundingClientRect();
    const em = parseFloat(getComputedStyle(row).fontSize);
    const cx = base.left - parent.left + x, cy = base.top - parent.top + base.height / 2;
    const next: Box = { x: rect ? rect.left - parent.left + rect.width / 2 : cx, y: cy,
      w: rect ? rect.width : Math.max(3, em * .18), h: rect ? rect.height : em * 1.25, open: !!field };
    const last = this.previous;
    const n = Number(row.dataset.line), sameLine = n === this.lastLine;
    const margin = parseFloat(row.style.marginTop) || 0;
    const priorMargin = this.lift;
    this.lastLine = n;
    this.lift = margin;
    const moved = last && (last.open !== next.open || last.x !== next.x || last.y !== next.y || last.w !== next.w || last.h !== next.h);
    const animate = moved && !this.reduced.matches;
    const from = this.priorCaret;
    this.priorCaret = { x: cx, y: cy };
    this.previous = next;
    caret.className = "caret" + (field ? " inside" : "");
    caret.style.width = (field ? Math.max(1.75, em * .115) : next.w) + "px";
    caret.style.visibility = field ? "visible" : "hidden";
    if (field && from && last?.open && !this.reduced.matches && (from.x !== cx || from.y !== cy)) {
      caret.animate([{ translate: (from.x - cx) + "px " + (from.y - cy) + "px" }, { translate: "0 0" }], { duration: 85 });
    }
    const gel = this.gel;
    const local = (box: Box) => ({ left: box.x - box.w / 2 - base.left + parent.left,
      top: box.y - box.h / 2 - base.top + parent.top });
    const frame = (box: Box, t: number) => {
      const pos = local(box);
      return { left: pos.left + "px", top: pos.top + "px", width: box.w + "px", height: box.h + "px", clipPath: contour(box.w, box.h, t) };
    };
    if (moved || !gel.isConnected || gel.parentElement !== row) {
      let start = last;
      if (last && gel.isConnected && gel.getAnimations().length) {
        const box = gel.getBoundingClientRect();
        start = { ...last, x: box.left + box.width / 2 - parent.left, y: box.top + box.height / 2 - parent.top, w: box.width, h: box.height };
      }
      for (const motion of gel.getAnimations()) motion.cancel();
      Object.assign(gel.style, frame(next, Number(next.open)));
      row.append(gel);
      if (start && animate) {
        const morph = start.open !== next.open, duration = formulaDuration(start.open, next.open);
        const timing = { duration, easing: "cubic-bezier(.32,0,.22,1)" };
        if (sameLine && morph && margin !== priorMargin) {
          // The surface is a child of the row. Only move it vertically once.
          start = { ...start, y: next.y };
          row.animate([{ marginTop: priorMargin + "px" }, { marginTop: margin + "px" }], timing);
        }
        const origin = start;
        const frames = Array.from({length: 33}, (_, i) => {
          const t = i / 32, wave = Math.sin(Math.PI * t);
          const mix = (a: number, b: number) => a + (b - a) * t;
          return frame({ x: mix(origin.x, next.x), y: mix(origin.y, next.y),
            w: mix(origin.w, next.w) + (next.open && origin.open ? 0 : wave * em * (morph ? .28 : .14)),
            h: mix(origin.h, next.h) + (morph ? wave * em * .2 : 0), open: next.open },
            mix(Number(origin.open), Number(next.open)));
        });
        gel.animate(frames, timing);
        if (morph && field) {
          const reveal = [{opacity:0},{opacity:0,offset:.49},{opacity:1}];
          field.querySelector(".formula-source")!.animate(reveal, timing);
          caret.animate(reveal, timing);
        }
      }
    }
  }
}

export class View {
  private readonly projection: FormulaProjection;
  private formulas = false;

  formulaKey(event: KeyboardEvent): boolean {
    if (!this.projection.key(event)) return false;
    this.draw(true);
    return true;
  }

  private readonly scroller: HTMLElement;
  private readonly rows: HTMLElement;
  private readonly caret = document.createElement("i");
  private byLine = new Map<number, HTMLElement>();
  private starts: number[] = [0];
  private text = "";
  private seen = "";
  private watching = 0;
  shape: Shape = "bar";
  blink = true;
  /** Where the caret is drawn when it is not the end of the selection (Vim's normal and visual mode). */
  caretAt: (() => number) | null = null;
  private last = { x: 0, y: 0, at: 0, count: 0 };

  constructor(private readonly editor: HTMLElement, private readonly input: HTMLTextAreaElement, private readonly on: Handlers) {
    this.scroller = editor.querySelector<HTMLElement>(".view")!;
    this.rows = editor.querySelector<HTMLElement>(".rows")!;
    this.projection = new FormulaProjection(input, this.rows);
    this.caret.className = "caret";
    this.scroller.addEventListener("mousedown", event => {
      if (event.button === 0 && !(event.target instanceof Element && event.target.closest(".cad-embed, .embed-number"))) event.preventDefault();
    });
    this.scroller.addEventListener("pointerdown", event => this.press(event));
    // The pointer that rests a moment on a character: what is there can be shown.
    let resting = 0, under = -2;
    const rest = (offset: number, box: DOMRect | null) => {
      if (offset === under) return;
      under = offset;
      this.on.hover?.(offset, box);
    };
    this.scroller.addEventListener("pointermove", event => {
      if (event.buttons || event.pointerType === "touch") return;
      // Over the value shown, or the card it stands in, it stays: its controls are used there.
      if (event.target instanceof Element && event.target.closest(".hover-value, .trace-card")) { clearTimeout(resting); return; }
      clearTimeout(resting);
      const { clientX, clientY } = event;
      resting = window.setTimeout(() => {
        const at = this.charAt(clientX, clientY);
        rest(at?.offset ?? -1, at?.box ?? null);
      }, 350);
    });
    this.scroller.addEventListener("pointerleave", () => { clearTimeout(resting); rest(-1, null); });
    this.scroller.addEventListener("scroll", () => this.place());
    input.addEventListener("focus", () => this.watch());
    input.addEventListener("selectionchange", () => { if (document.activeElement === input) this.selectionChanged(); });
    input.addEventListener("blur", () => { cancelAnimationFrame(this.watching); this.watching = 0; this.seen = ""; this.draw(); });
    input.addEventListener("keydown", event => this.page(event));
  }

  /** Shows `rows` for `text`, whose lines start at `starts`. */
  setRows(rows: Row[], text: string, starts: number[], grid = false, preview?: Preview): void {
    this.formulas = !!preview;
    this.projection.reset(preview, text, starts);
    this.text = text;
    this.starts = starts;
    let html = "";
    for (const row of rows) {
      if (row.kind === "line") {
        const sign = row.sign ? `<button type="button" class="sign" tabindex="-1" data-sign="${attribute(row.sign.path)}" aria-expanded="${row.sign.open}" title="${attribute(row.sign.title)}"></button>` : "";
        const number = this.formulas ? `<math><mn>${row.line + 1}</mn></math>` : String(row.line + 1);
        const body = this.formulas ? this.projection.html(row.line) : row.html;
        html += `<div class="row ${row.cls}" data-line="${row.line}"${row.title ? ` title="${attribute(row.title)}"` : ""}><span class="no">${sign}${number}</span><span class="text">${body}</span>${row.note}</div>`;
      } else if (row.kind === "ghost") {
        html += `<div class="row ghost${row.off ? " off" : ""}" data-ghost="${row.id}"><span class="no"></span><span class="text">${row.html}</span><span class="hint">${attribute(row.hint)}</span></div>`;
      } else if (row.kind === "fold") {
        html += `<div class="row fold" data-fold="${row.line}"><span class="no">${row.line + 1}</span><span class="text">${row.html}</span></div>`;
      } else if (row.kind === "other") {
        html += `<div class="row other" data-other="${attribute(row.path)}" data-at="${row.line}" data-d="${row.depth}"><span class="no">${row.line + 1}</span><span class="text">${row.html}</span></div>`;
      } else if (row.kind === "head") {
        const cls = `row head${row.current ? " current" : ""}${row.folds ? " folds" : ""}`;
        html += `<div class="${cls}" data-head="${attribute(row.path)}" aria-expanded="${row.open}" data-d="${row.depth}"><span class="no"></span><span class="text">${row.html}</span></div>`;
      } else if (row.kind === "embed") {
        html += `<div class="row embed" data-embed="${attribute(row.key)}"><span class="no"></span><span class="text">${row.html}</span></div>`;
      } else {
        html += `<div class="row crumb"><span class="no"></span><span class="text">${row.html}</span></div>`;
      }
    }
    this.rows.innerHTML = html;
    if (this.formulas) this.projection.decorate(this.rows);
    if (grid) alignAssignments(this.rows);
    // A place kept free in a row has its height before anything is measured, so the text does not jump.
    for (const kept of this.rows.querySelectorAll<HTMLElement>("[data-height]")) kept.style.height = `${Number(kept.dataset.height) || 0}px`;
    // How far a file of the instance stands in, likewise set here: the page allows no style written into its HTML.
    for (const row of this.rows.querySelectorAll<HTMLElement>("[data-d]")) row.style.setProperty("--d", row.dataset.d ?? "0");
    this.byLine = new Map();
    for (const row of this.rows.querySelectorAll<HTMLElement>(".row[data-line]")) this.byLine.set(Number(row.dataset.line), row);
    this.draw();
  }

  private position(offset: number): [number, number] {
    const line = lineIndex(this.starts, offset);
    return [line, offset - this.starts[line]];
  }
  private lengthOf(line: number): number {
    return (this.starts[line + 1] !== undefined ? this.starts[line + 1] - 1 : this.text.length) - this.starts[line];
  }

  /** Where column `col` of a row is, from the left edge of the row, and how wide its character is. */
  private xAt(row: HTMLElement, col: number): { x: number; w: number } {
    const text = row.querySelector<HTMLElement>(".text")!;
    const base = row.getBoundingClientRect().left;
    if (this.formulas && row.dataset.line !== undefined) return this.projection.measure(text, col, base);
    const walker = document.createTreeWalker(text, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    let left = col, last: Text | null = null;
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const piece = node as Text;
      if (left < piece.length) {
        range.setStart(piece, left); range.setEnd(piece, left + 1);
        const box = range.getBoundingClientRect();
        return { x: box.left - base, w: box.width };
      }
      left -= piece.length;
      if (piece.length) last = piece;
    }
    if (last) {
      range.setStart(last, last.length - 1); range.setEnd(last, last.length);
      return { x: range.getBoundingClientRect().right - base, w: 0 };
    }
    return { x: text.getBoundingClientRect().left - base, w: 0 };
  }

  /** The place in the text under a point; -1 on a row that is no line of the text. */
  private hit(x: number, y: number): { offset: number; row: HTMLElement | null } {
    const all = [...this.rows.querySelectorAll<HTMLElement>(".row")];
    if (!all.length) return { offset: 0, row: null };
    let row = all[all.length - 1];
    for (const candidate of all) {
      if (y < candidate.getBoundingClientRect().bottom) { row = candidate; break; }
    }
    if (row.dataset.line === undefined) return { offset: -1, row };
    const line = Number(row.dataset.line), length = this.lengthOf(line);
    const local = x - row.getBoundingClientRect().left;
    // The column whose left half, or the right half of the one before, holds the point.
    let low = 0, high = length;
    while (low < high) {
      const mid = (low + high) >> 1, at = this.xAt(row, mid);
      if (local < at.x + at.w / 2) high = mid; else low = mid + 1;
    }
    return { offset: this.starts[line] + low, row };
  }

  /** The character under a point of the page and its box, when the point is on one. */
  private charAt(x: number, y: number): { offset: number; box: DOMRect } | null {
    const row = [...this.rows.querySelectorAll<HTMLElement>(".row")].find(r => {
      const box = r.getBoundingClientRect();
      return y >= box.top && y < box.bottom;
    });
    if (!row || row.dataset.line === undefined) return null;
    const line = Number(row.dataset.line), length = this.lengthOf(line);
    const left = row.getBoundingClientRect().left, local = x - left;
    for (let col = 0; col < length; col++) {
      const at = this.xAt(row, col);
      if (local >= at.x && local < at.x + at.w) {
        const box = row.getBoundingClientRect();
        return { offset: this.starts[line] + col, box: new DOMRect(left + at.x, box.top, at.w, box.height) };
      }
    }
    return null;
  }

  private press(event: PointerEvent): void {
    if (event.button !== 0) return;
    if (event.target instanceof Element && event.target.closest(".hover-value, .trace-card")) return;
    // An embed has controls of its own: a press on it is theirs, and the caret stays.
    if (event.target instanceof Element && event.target.closest(".row.embed")) return;
    const sign = event.target instanceof Element ? event.target.closest<HTMLElement>(".sign") : null;
    if (sign) { this.on.sign?.(sign.dataset.sign!); return; }
    const hit = this.hit(event.clientX, event.clientY);
    this.input.focus({ preventScroll: true });
    if (hit.row?.dataset.ghost !== undefined) { this.on.ghost(Number(hit.row.dataset.ghost)); return; }
    if (hit.row?.dataset.head !== undefined) { this.on.head(hit.row.dataset.head); return; }
    if (hit.row?.dataset.other !== undefined) {
      const row = hit.row, length = row.querySelector(".text")?.textContent?.length ?? 0;
      const local = event.clientX - row.getBoundingClientRect().left;
      let low = 0, high = length;
      while (low < high) {
        const mid = (low + high) >> 1, at = this.xAt(row, mid);
        if (local < at.x + at.w / 2) high = mid; else low = mid + 1;
      }
      this.on.other(row.dataset.other!, Number(row.dataset.at), low, row.getBoundingClientRect().top - this.scroller.getBoundingClientRect().top);
      return;
    }
    if (hit.row?.dataset.fold !== undefined) {
      const at = this.starts[Number(hit.row.dataset.fold)] ?? 0;
      this.input.setSelectionRange(at, at);
      return;
    }
    if (hit.offset < 0) return;
    // A pointer event carries no count of clicks: a press soon after the last one, on the same place, counts on.
    const now = performance.now(), near = Math.abs(event.clientX - this.last.x) < 5 && Math.abs(event.clientY - this.last.y) < 5;
    this.last = { x: event.clientX, y: event.clientY, at: now, count: near && now - this.last.at < 450 ? this.last.count + 1 : 1 };
    const unit = this.last.count >= 3 ? "line" : this.last.count === 2 ? "word" : "char";
    const anchor = event.shiftKey ? (this.input.selectionDirection === "backward" ? this.input.selectionEnd : this.input.selectionStart) : hit.offset;
    const [anchorFrom, anchorTo] = this.unit(anchor, unit);
    const extend = (offset: number) => {
      const [from, to] = this.unit(offset, unit);
      if (offset < anchor) this.input.setSelectionRange(from, anchorTo, "backward");
      else this.input.setSelectionRange(anchorFrom, to, "forward");
    };
    this.projection.pointer(event);
    extend(hit.offset);
    if (this.formulas) this.draw();
    this.scroller.setPointerCapture(event.pointerId);
    const move = (e: PointerEvent) => {
      const box = this.scroller.getBoundingClientRect();
      // Past the edge the text follows the pointer.
      if (e.clientY < box.top) this.scroller.scrollTop -= box.top - e.clientY;
      else if (e.clientY > box.bottom) this.scroller.scrollTop += e.clientY - box.bottom;
      const at = this.hit(e.clientX, Math.min(Math.max(e.clientY, box.top + 1), box.bottom - 1));
      if (at.offset >= 0) extend(at.offset);
    };
    const stop = () => {
      this.scroller.removeEventListener("pointermove", move);
      this.scroller.removeEventListener("pointerup", stop);
      this.scroller.removeEventListener("pointercancel", stop);
    };
    this.scroller.addEventListener("pointermove", move);
    this.scroller.addEventListener("pointerup", stop);
    this.scroller.addEventListener("pointercancel", stop);
  }

  /** The word or the line around an offset, for a double and a triple click. */
  private unit(offset: number, unit: string): [number, number] {
    if (unit === "char") return [offset, offset];
    const [line] = this.position(offset), start = this.starts[line], end = start + this.lengthOf(line);
    if (unit === "line") return [start, Math.min(end + 1, this.text.length)];
    const word = WORD.test(this.text[offset] ?? "") || WORD.test(this.text[offset - 1] ?? "");
    const same = (c: string) => (word ? WORD.test(c) : !WORD.test(c) && c.trim() !== "");
    let from = offset, to = offset;
    while (from > start && same(this.text[from - 1])) from--;
    while (to < end && same(this.text[to])) to++;
    return [from, to];
  }

  /** A page up or down: as many lines as the view shows. */
  private page(event: KeyboardEvent): void {
    if (event.key !== "PageDown" && event.key !== "PageUp") return;
    event.preventDefault();
    const by = Math.max(1, Math.floor(this.scroller.clientHeight / this.lineHeight()) - 1) * (event.key === "PageDown" ? 1 : -1);
    const backward = this.input.selectionDirection === "backward";
    const head = backward ? this.input.selectionStart : this.input.selectionEnd, anchor = backward ? this.input.selectionEnd : this.input.selectionStart;
    const [line, col] = this.position(head);
    const target = Math.min(Math.max(line + by, 0), this.starts.length - 1);
    const to = this.starts[target] + Math.min(col, this.lengthOf(target));
    if (event.shiftKey) this.input.setSelectionRange(Math.min(anchor, to), Math.max(anchor, to), to < anchor ? "backward" : "forward");
    else this.input.setSelectionRange(to, to);
  }

  lineHeight(): number {
    return this.rows.querySelector<HTMLElement>(".row")?.getBoundingClientRect().height || 20;
  }

  /** What the caret and the selection are now, as one text. */
  private signature(): string {
    return `${this.input.selectionStart}:${this.input.selectionEnd}:${this.input.selectionDirection}:${this.caretAt ? this.caretAt() : ""}:${this.shape}`;
  }

  /** Source lines intersecting the visible viewport, excluding embed and ghost rows. */
  visibleRange(): { startLine: number; endLine: number } | null {
    const area = this.scroller.getBoundingClientRect();
    let startLine = Infinity, endLine = 0;
    for (const row of this.rows.querySelectorAll<HTMLElement>(".row[data-line]")) {
      const box = row.getBoundingClientRect();
      if (box.bottom <= area.top || box.top >= area.bottom) continue;
      const line = Number(row.dataset.line) + 1;
      if (!Number.isInteger(line) || line < 1) continue;
      startLine = Math.min(startLine, line);
      endLine = Math.max(endLine, line);
    }
    return endLine ? { startLine, endLine } : null;
  }

  /** How far the text is scrolled. */
  get top(): number { return this.scroller.scrollTop; }
  set top(value: number) { this.scroller.scrollTop = value; this.place(); }

  /** The page set the selection, not the person: the view does not go after it. */
  settle(): void {
    if (this.seen !== "") this.seen = this.signature();
    this.draw();
  }

  /** While the textarea has the focus, a change of its selection is seen within a frame. */
  private watch(): void {
    cancelAnimationFrame(this.watching);
    const look = () => {
      this.selectionChanged();
      this.watching = requestAnimationFrame(look);
    };
    look();
  }

  private selectionChanged(): void {
    const now = this.signature();
    if (now === this.seen) return;
    const first = this.seen === "";
    this.seen = now;
    if (!first) this.on.moved();
    this.draw(true);
  }

  /** Draws the caret and the selection of the textarea; with `scroll`, brings the caret into the view. */
  draw(scroll = false): void {
    for (const old of this.rows.querySelectorAll(".sel")) old.remove();
    for (const old of this.rows.querySelectorAll(".row.at")) old.classList.remove("at");
    const from = this.input.selectionStart, to = this.input.selectionEnd;
    const focused = document.activeElement === this.input;
    this.projection.sync(this.byLine, focused);
    if (from !== to) {
      const [first, firstCol] = this.position(from), [last, lastCol] = this.position(to);
      for (let line = first; line <= last; line++) {
        const row = this.byLine.get(line);
        if (!row) continue;
        const start = this.xAt(row, line === first ? firstCol : 0).x;
        const end = this.xAt(row, line === last ? lastCol : this.lengthOf(line)).x;
        const mark = document.createElement("i");
        mark.className = "sel";
        mark.style.left = `${start}px`;
        // A line that is selected through its end shows it as half a character more.
        mark.style.width = line === last ? `${Math.max(0, end - start)}px` : `calc(${Math.max(0, end - start)}px + 0.5ch)`;
        row.append(mark);
      }
    }
    const head = this.caretAt ? this.caretAt() : this.input.selectionDirection === "backward" ? from : to;
    const [line, col] = this.position(Math.min(head, this.text.length));
    const row = this.byLine.get(line);
    this.caret.remove();
    if (!row || !focused) { this.projection.draw(undefined, this.caret, 0); return; }
    this.caret.style.visibility = "";
    const at = this.xAt(row, col);
    this.caret.className = `caret ${this.shape}${this.blink ? " blink" : ""}`;
    this.caret.style.left = `${at.x}px`;
    this.caret.style.width = this.shape === "bar" ? "" : at.w > 0 ? `${at.w}px` : "1ch";
    row.classList.add("at");
    row.append(this.caret);
    this.projection.draw(row, this.caret, at.x);
    if (scroll) {
      const box = this.scroller.getBoundingClientRect(), line = row.getBoundingClientRect();
      const margin = line.height;
      if (line.top < box.top + margin) this.scroller.scrollTop -= box.top + margin - line.top;
      else if (line.bottom > box.bottom - margin) this.scroller.scrollTop += line.bottom - (box.bottom - margin);
      const numbers = row.querySelector<HTMLElement>(".no")?.getBoundingClientRect().width ?? 0;
      const x = row.getBoundingClientRect().left + at.x;
      if (x < box.left + numbers + 8) this.scroller.scrollLeft -= box.left + numbers + 8 - x;
      else if (x > box.right - 32) this.scroller.scrollLeft += x - (box.right - 32);
    }
    this.place();
  }

  /** Keeps the unseen textarea at the caret, so what the system shows for it (composition, suggestions) is there. */
  private place(): void {
    if (!this.caret.isConnected) return;
    const box = this.editor.getBoundingClientRect(), caret = this.caret.getBoundingClientRect();
    const x = Math.min(Math.max(caret.left - box.left, 0), Math.max(0, box.width - 4));
    const y = Math.min(Math.max(caret.top - box.top, 0), Math.max(0, box.height - caret.height));
    this.input.style.transform = `translate(${Math.round(x)}px, ${Math.round(y)}px)`;
  }

  /** Puts the row of a line of the text `y` pixels below the top of the view. */
  keepAt(line: number, y: number): void {
    const row = this.byLine.get(line);
    if (!row) return;
    this.scroller.scrollTop += row.getBoundingClientRect().top - this.scroller.getBoundingClientRect().top - y;
    this.place();
  }

  /** Where the line that names a file of the instance is, from the top of the view; null when it is not shown. */
  headY(path: string): number | null {
    const head = this.rows.querySelector<HTMLElement>(`.row.head[data-head="${CSS.escape(path)}"]`);
    return head ? head.getBoundingClientRect().top - this.scroller.getBoundingClientRect().top : null;
  }

  /** Puts the line that names a file of the instance `y` pixels below the top of the view. */
  keepHead(path: string, y: number): void {
    const now = this.headY(path);
    if (now === null) return;
    this.scroller.scrollTop += now - y;
    this.place();
  }

  /** Puts the line that names the open file at the top of the view, when the view has one. */
  toCurrent(): void {
    const head = this.rows.querySelector<HTMLElement>(".row.head.current");
    if (!head) return;
    this.scroller.scrollTop += head.getBoundingClientRect().top - this.scroller.getBoundingClientRect().top;
    this.place();
  }

  /** Brings a line of the text to the middle of the view. */
  reveal(line: number): void {
    const row = this.byLine.get(line);
    if (!row) return;
    const box = this.scroller.getBoundingClientRect(), at = row.getBoundingClientRect();
    this.scroller.scrollTop += at.top - box.top - box.height / 2 + at.height / 2;
    this.place();
  }
}
