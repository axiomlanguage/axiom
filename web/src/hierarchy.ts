/**
 * The architecture diagram of a text (docs/sketch/45-hierarchy.axiom): every
 * instance a box, standing inside the box it is written in or whose folder
 * holds its file, and every field that names another instance an arrow to
 * that box. The core says what stands where (crates/axiom-core/src/hierarchy.rs);
 * this draws it.
 *
 * The browser lays the boxes out: the parts of a box are a row that wraps.
 * The arrows are drawn over them afterwards, from the places the boxes got,
 * and again whenever the panel changes its size. Nothing is placed by hand,
 * and nothing is kept but which fields are hidden.
 */
import type { ArchLink, ArchPart, Hierarchy, Operation } from "./core.js";
import { hueOf } from "./workflow.js";

export interface Hooks {
  /** A box was chosen: its text is selected when it is in the open file. */
  pick(part: ArchPart): void;
  /** Opens the file of a box at its place. */
  open(part: ArchPart): void;
  kept(key: string): string | null;
  keep(key: string, value: string | null): void;
  /**
   * The document of the face of a box whose type something draws
   * (docs/sketch/45-hierarchy.axiom, point 7), as an embed gets it; null
   * while a renderer is fetched or when nothing can be drawn, and the box
   * keeps the face of the page.
   */
  face(part: ArchPart): string | null;
  /** An operation was chosen: its text is selected (docs/sketch/49-operations.axiom). */
  reach?(start: number, end: number): void;
  /** Opens the workflow of a function on the canvas. */
  workflow?(path: string): void;
}

/** What the diagram draws: the boxes alone, or the operations of the file running through them. */
export interface Mode { operations?: boolean }

/** Where the caret is: the file and the place in it. */
export interface Here { uri: string; at: number }

export interface Rect { left: number; top: number; right: number; bottom: number }

const HIDDEN_KEY = "axiom-editor-hierarchy-hidden";

/** Every box by its id, the boxes inside boxes too. */
export function boxesOf(parts: ArchPart[], into = new Map<string, ArchPart>()): Map<string, ArchPart> {
  for (const part of parts) {
    into.set(part.id, part);
    boxesOf(part.parts, into);
  }
  return into;
}

/** The fields that link, each once, in the order they are first written. */
export function linkFields(links: ArchLink[]): string[] {
  return [...new Set(links.map(link => link.field))];
}

/** The innermost box written at a place of a file. */
export function partAt(parts: ArchPart[], here: Here): ArchPart | null {
  for (const part of parts) {
    const inner = partAt(part.parts, here);
    if (inner) return inner;
    if (part.uri === here.uri && part.start <= here.at && here.at <= part.end) return part;
  }
  return null;
}

/** The links drawn as arrows: both ends are boxes of the diagram and the field is not hidden. */
export function drawnLinks(links: ArchLink[], hidden: Set<string>): ArchLink[] {
  return links.filter(link => !link.outside && !hidden.has(link.field) && link.from !== link.to);
}

/** The operations written directly in a block (`null`: the top of the file), in the order of the text. */
export function opsIn(ops: Operation[], inside: string | null): Operation[] {
  return ops.filter(op => op.inside === inside);
}

/** The innermost operation written at a place of the open file. */
export function opAt(ops: Operation[], at: number): Operation | null {
  let found: Operation | null = null;
  for (const op of ops) {
    if (op.start <= at && at <= op.end && (!found || op.end - op.start <= found.end - found.start)) found = op;
  }
  return found;
}

/**
 * The flow: from each operation to the next one in the same block, so the
 * order of the text runs down every box. `null` and every block that holds
 * operations is one chain.
 */
export function chains(ops: Operation[]): [string, string][] {
  const out: [string, string][] = [];
  const last = new Map<string | null, string>();
  for (const op of ops) {
    const before = last.get(op.inside);
    if (before !== undefined) out.push([before, op.id]);
    last.set(op.inside, op.id);
  }
  return out;
}

/**
 * The curve of an arrow from one box to another: it leaves the side that
 * faces the other box and arrives at the side that faces back. A box inside
 * the other (a field that names what it stands in) is reached at its top.
 */
export function curve(a: Rect, b: Rect): { d: string; x: number; y: number } {
  const inside = (o: Rect, i: Rect) => o.left <= i.left && o.top <= i.top && i.right <= o.right && i.bottom <= o.bottom;
  const mid = (r: Rect) => ({ x: (r.left + r.right) / 2, y: (r.top + r.bottom) / 2 });
  const ma = mid(a), mb = mid(b);
  let from: { x: number; y: number }, to: { x: number; y: number }, out: [number, number], back: [number, number];
  if (inside(a, b) || inside(b, a)) {
    from = { x: ma.x, y: a.top }; to = { x: mb.x, y: b.top }; out = [0, -1]; back = [0, -1];
  } else if (b.left >= a.right) {
    from = { x: a.right, y: ma.y }; to = { x: b.left, y: mb.y }; out = [1, 0]; back = [-1, 0];
  } else if (b.right <= a.left) {
    from = { x: a.left, y: ma.y }; to = { x: b.right, y: mb.y }; out = [-1, 0]; back = [1, 0];
  } else if (b.top >= a.bottom) {
    from = { x: ma.x, y: a.bottom }; to = { x: mb.x, y: b.top }; out = [0, 1]; back = [0, -1];
  } else {
    from = { x: ma.x, y: a.top }; to = { x: mb.x, y: b.bottom }; out = [0, -1]; back = [0, 1];
  }
  const reach = Math.max(24, Math.hypot(to.x - from.x, to.y - from.y) / 3);
  const c1 = { x: from.x + out[0] * reach, y: from.y + out[1] * reach };
  const c2 = { x: to.x + back[0] * reach, y: to.y + back[1] * reach };
  const round = (n: number) => Math.round(n * 10) / 10;
  const d = `M${round(from.x)},${round(from.y)} C${round(c1.x)},${round(c1.y)} ${round(c2.x)},${round(c2.y)} ${round(to.x)},${round(to.y)}`;
  // The middle of a cubic curve, where its field is named.
  return { d, x: round((from.x + 3 * c1.x + 3 * c2.x + to.x) / 8), y: round((from.y + 3 * c1.y + 3 * c2.y + to.y) / 8) };
}

const el = <K extends keyof HTMLElementTagNameMap>(tag: K, name: string, text = ""): HTMLElementTagNameMap[K] => {
  const made = document.createElement(tag);
  made.className = name;
  if (text) made.textContent = text;
  return made;
};
const svg = (tag: string, name: string): SVGElement => {
  const made = document.createElementNS("http://www.w3.org/2000/svg", tag);
  made.setAttribute("class", name);
  return made;
};
const hue = (made: Element, text: string) => {
  const h = hueOf(text);
  if (h >= 0) made.setAttribute("data-hue", String(h));
};

export class Diagram {
  private readonly bar = el("div", "arch-bar");
  private readonly stage = el("div", "arch-stage");
  private readonly sheet = el("div", "arch-sheet");
  private readonly lines = svg("svg", "arch-lines") as SVGSVGElement;
  private readonly foot = el("div", "arch-foot");
  private readonly empty = el("p", "arch-empty", "No instance in this file. An instance is a box: `Host qa_pc { … }`, and a folder beside a file of its name holds what stands inside it.");
  private shown: Hierarchy = { around: [], parts: [], links: [], cut: false, operations: [] };
  /** The element of each operation, and the operation chosen and at the caret. */
  private ops = new Map<string, HTMLElement>();
  private chosenOp: string | null = null;
  private hereOp: string | null = null;
  private written = "";
  private boxes = new Map<string, ArchPart>();
  private elements = new Map<string, HTMLElement>();
  private hidden: Set<string>;
  private selected: string | null = null;
  private here: string | null = null;
  private pointed: string | null = null;
  private drawing = 0;
  /** The face of each box that has one: the document, and the frame it is drawn in (embed.html, as an embed). */
  private faces = new Map<string, { document: string; frame: HTMLIFrameElement }>();
  private documents = new Map<string, string>();

  constructor(root: HTMLElement, private readonly hooks: Hooks, private readonly mode: Mode = {}) {
    if (mode.operations) this.empty.textContent = "Nothing written in this file yet. Every statement is an operation: an import, a set, an instance, a value, what is now and what shall be.";
    let kept: unknown = [];
    try { kept = JSON.parse(hooks.kept(HIDDEN_KEY) ?? "[]"); } catch { /* a broken value hides nothing */ }
    this.hidden = new Set(Array.isArray(kept) ? kept.filter((f): f is string => typeof f === "string") : []);
    this.sheet.append(this.lines);
    this.stage.append(this.sheet, this.empty);
    root.append(this.bar, this.stage, this.foot);
    this.lines.innerHTML = `<defs><marker id="arch-tip" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L8,4 L0,8 z" class="arch-tip"/></marker></defs>`;
    new ResizeObserver(() => this.later()).observe(this.stage);
    window.addEventListener("message", event => this.heard(event));
    this.stage.addEventListener("click", event => {
      if (event.target === this.stage || event.target === this.sheet) this.select(null);
    });
  }

  /** Draws a diagram; the same diagram again only moves what is lit. */
  show(found: Hierarchy, here: Here | null): void {
    const boxes = boxesOf(found.parts);
    const documents = new Map<string, string>();
    for (const [id, part] of boxes) {
      const drawn = part.face ? this.hooks.face(part) : null;
      if (drawn !== null) documents.set(id, drawn);
    }
    // A face whose renderer arrives later draws the diagram again.
    const written = JSON.stringify(found) + JSON.stringify([...documents]);
    if (written !== this.written) {
      this.written = written;
      this.shown = found;
      this.boxes = boxes;
      this.documents = documents;
      if (this.selected && !this.boxes.has(this.selected)) this.selected = null;
      if (this.chosenOp && !found.operations.some(op => op.id === this.chosenOp)) this.chosenOp = null;
      this.build();
    }
    this.here = here ? partAt(found.parts, here)?.id ?? null : null;
    this.hereOp = here && this.mode.operations ? opAt(found.operations, here.at)?.id ?? null : null;
    this.light();
    this.drawFoot();
    this.later();
  }

  private build(): void {
    const found = this.shown;
    this.elements.clear();
    for (const { frame } of this.faces.values()) frame.remove();
    this.faces.clear();
    this.ops.clear();
    for (const old of [...this.sheet.children]) if (old !== this.lines) old.remove();
    if (this.mode.operations) {
      const column = el("div", "arch-ops arch-file");
      column.append(...this.column(null, found.parts));
      this.sheet.append(column);
      this.stage.toggleAttribute("data-empty", found.operations.length === 0);
    } else {
      this.sheet.append(...found.parts.map(part => this.box(part)));
      this.stage.toggleAttribute("data-empty", found.parts.length === 0);
    }
    this.bar.replaceChildren();
    if (found.around.length) {
      const around = el("span", "arch-around");
      around.textContent = found.around.join(" › ");
      around.title = "What this file stands inside";
      this.bar.append(around);
    }
    for (const field of linkFields(found.links)) {
      const button = el("button", "arch-field", field);
      button.type = "button";
      hue(button, field);
      button.setAttribute("aria-pressed", String(!this.hidden.has(field)));
      button.title = `Arrows of the field ${field}: shown or hidden`;
      button.addEventListener("click", () => {
        if (this.hidden.has(field)) this.hidden.delete(field); else this.hidden.add(field);
        button.setAttribute("aria-pressed", String(!this.hidden.has(field)));
        this.hooks.keep(HIDDEN_KEY, this.hidden.size ? JSON.stringify([...this.hidden]) : null);
        this.draw();
      });
      this.bar.append(button);
    }
    if (found.cut) this.bar.append(el("span", "arch-cut", "cut: too many boxes"));
    // An icon is filled with `currentColor`, which a picture cannot take from the page: it gets the colour of its line.
    for (const icon of this.sheet.querySelectorAll<HTMLImageElement>("img.arch-icon")) {
      const colour = getComputedStyle(icon.parentElement ?? icon).color;
      icon.src = `data:image/svg+xml,${encodeURIComponent((icon.dataset.svg ?? "").replaceAll("currentColor", colour))}`;
    }
  }

  private box(part: ArchPart): HTMLElement {
    const box = el("div", part.parts.length ? "arch" : "arch leaf");
    box.dataset.id = part.id;
    hue(box, part.type);
    const drawn = this.documents.get(part.id);
    if (drawn !== undefined) {
      // The face what draws its type gives, in a frame of its own that is looked at, not used.
      const frame = el("iframe", "arch-face");
      frame.setAttribute("sandbox", "allow-scripts");
      frame.title = `Face of `;
      frame.tabIndex = -1;
      frame.src = "embed.html";
      box.classList.add("faced");
      box.append(frame);
      this.faces.set(part.id, { document: drawn, frame });
    } else {
      const head = el("div", "arch-head");
      if (part.icon) {
        const icon = el("img", "arch-icon");
        icon.dataset.svg = part.icon;
        icon.alt = "";
        head.append(icon);
      }
      head.append(el("span", "arch-name", part.name));
      if (part.type) head.append(el("span", "arch-type", part.type));
      box.append(head);
      if (part.description) box.append(el("div", "arch-about", part.description));
    }
    for (const note of part.face?.notes ?? []) box.append(el("div", "arch-misplaced", note));
    if (part.misplaced) { box.classList.add("misplaced"); box.append(el("div", "arch-misplaced", part.misplaced)); }
    const outside = this.shown.links.filter(link => link.from === part.id && link.outside);
    for (const link of outside) box.append(el("div", "arch-out", `${link.field} → ${link.to.split(".").slice(-2).join(".")}`));
    box.title = [`${part.type} ${part.id}`, ...part.fields.map(f => `${f.name} = ${f.text}`)].join("\n");
    const written = this.mode.operations ? opsIn(this.shown.operations, part.id) : [];
    if (written.length) {
      const column = el("div", "arch-ops");
      column.append(...this.column(part.id, part.parts));
      box.append(column);
      box.classList.remove("leaf");
    }
    // What stands inside it and is not written here: the boxes of its folder.
    const inBlock = new Set(written.map(op => op.id));
    const rest = part.parts.filter(p => !inBlock.has(p.id));
    if (rest.length) {
      const inner = el("div", "arch-parts");
      inner.append(...rest.map(p => this.box(p)));
      box.append(inner);
    }
    box.addEventListener("click", event => {
      event.stopPropagation();
      this.select(part.id);
      this.hooks.pick(part);
    });
    box.addEventListener("pointerover", event => { event.stopPropagation(); this.point(part.id); });
    box.addEventListener("pointerleave", () => { if (this.pointed === part.id) this.point(null); });
    this.elements.set(part.id, box);
    return box;
  }

  /**
   * The operations of a block in the order of the text: an instance is its
   * box, with its own operations inside; any other operation is a step,
   * with what its block holds under it.
   */
  private column(inside: string | null, parts: ArchPart[]): HTMLElement[] {
    const byId = new Map(parts.map(part => [part.id, part]));
    return opsIn(this.shown.operations, inside).map(op => {
      const part = op.kind === "instance" ? byId.get(op.id) ?? this.boxes.get(op.id) : undefined;
      if (part) {
        const box = this.box(part);
        this.ops.set(op.id, box);
        return box;
      }
      return this.step(op);
    });
  }

  /** One operation that makes no box: its kind, what it names, what is written after it. */
  private step(op: Operation): HTMLElement {
    const step = el("div", "op");
    step.dataset.kind = op.kind;
    step.dataset.id = op.id;
    const head = el("div", "op-head");
    head.append(el("span", "op-kind", op.kind));
    if (op.name && op.name !== op.kind) head.append(el("span", "op-name", op.name));
    if (op.detail) head.append(el("span", "op-detail", op.detail));
    step.title = `${op.kind} ${op.name} ${op.detail}`.trim();
    if (op.flow && this.hooks.workflow) {
      const open = el("button", "op-flow", "Workflow");
      open.type = "button";
      open.title = `Open the workflow of ${op.name} on the canvas`;
      open.addEventListener("click", event => { event.stopPropagation(); this.hooks.workflow?.(op.flow!); });
      head.append(open);
    }
    step.append(head);
    if (opsIn(this.shown.operations, op.id).length) {
      const block = el("div", "arch-ops op-block");
      block.append(...this.column(op.id, []));
      step.append(block);
    }
    step.addEventListener("click", event => {
      event.stopPropagation();
      this.chosenOp = op.id;
      this.select(null);
      this.hooks.reach?.(op.start, op.start);
    });
    this.ops.set(op.id, step);
    return step;
  }

  /** What a frame says: that it is ready for its document, and how high that is. */
  private heard(event: MessageEvent): void {
    const data = event.data as { axiom?: unknown; height?: unknown } | null;
    if (!data || typeof data !== "object") return;
    for (const { document: drawn, frame } of this.faces.values()) {
      if (event.source !== frame.contentWindow) continue;
      // As for an embed: a host with an origin was not served with its policy and gets nothing.
      if (data.axiom === "ready" && event.origin === "null") frame.contentWindow?.postMessage({ axiom: "show", html: drawn }, "*");
      else if (data.axiom === "size" && typeof data.height === "number" && Number.isFinite(data.height)) {
        frame.style.height = `${Math.min(320, Math.max(18, Math.round(data.height)))}px`;
        this.later();
      }
      return;
    }
  }

  private point(id: string | null): void {
    this.pointed = id;
    this.light();
  }

  private select(id: string | null): void {
    this.selected = id;
    this.light();
    this.drawFoot();
  }

  /** The box chosen, the box at the caret and the one pointed at, each with its arrows. */
  private focus(): string | null {
    return this.pointed ?? this.selected ?? this.here;
  }

  private light(): void {
    for (const [id, step] of this.ops) {
      if (!step.classList.contains("op")) continue;
      step.classList.toggle("here", id === this.hereOp);
      step.classList.toggle("chosen", id === this.chosenOp);
    }
    for (const [id, box] of this.elements) {
      box.classList.toggle("here", id === this.here);
      box.classList.toggle("chosen", id === this.selected);
      box.classList.toggle("pointed", id === this.pointed);
    }
    const focus = this.focus();
    this.sheet.toggleAttribute("data-focus", focus !== null);
    for (const line of this.lines.querySelectorAll<SVGGElement>(".arch-link")) {
      line.classList.toggle("lit", focus !== null && (line.dataset.from === focus || line.dataset.to === focus));
    }
    for (const [id, box] of this.elements) {
      box.classList.toggle("linked", focus !== null && id !== focus && this.shown.links.some(link =>
        !this.hidden.has(link.field) && ((link.from === focus && link.to === id) || (link.to === focus && link.from === id))));
    }
  }

  private drawFoot(): void {
    this.foot.replaceChildren();
    const part = this.selected ? this.boxes.get(this.selected) : undefined;
    if (!part) return;
    const head = el("div", "arch-foot-head");
    head.append(el("span", "arch-type", part.type), el("span", "arch-name", part.id));
    const file = decodeURIComponent(new URL(part.uri).pathname).replace(/^\//, "");
    const open = el("button", "arch-open", `Open ${file.split("/").pop()}`);
    open.type = "button";
    open.title = file;
    open.addEventListener("click", () => this.hooks.open(part));
    head.append(open);
    this.foot.append(head);
    if (part.description) this.foot.append(el("div", "arch-about", part.description));
    if (part.misplaced) this.foot.append(el("div", "arch-misplaced", part.misplaced));
    for (const field of part.fields) {
      const row = el("div", "arch-row");
      row.append(el("span", "arch-key", field.name), el("span", "arch-value", field.text));
      this.foot.append(row);
    }
    const into = this.shown.links.filter(link => link.to === part.id);
    for (const link of into) {
      const row = el("div", "arch-row");
      row.append(el("span", "arch-key", `← ${link.field}`), el("span", "arch-value", link.from));
      this.foot.append(row);
    }
  }

  private later(): void {
    cancelAnimationFrame(this.drawing);
    this.drawing = requestAnimationFrame(() => this.draw());
  }

  /** Draws the arrows over the boxes where the browser put them. */
  private draw(): void {
    for (const old of [...this.lines.querySelectorAll(".arch-link, .op-order")]) old.remove();
    const width = this.sheet.scrollWidth, height = this.sheet.scrollHeight;
    this.lines.setAttribute("width", String(width));
    this.lines.setAttribute("height", String(height));
    this.lines.setAttribute("viewBox", `0 0 ${width} ${height}`);
    const origin = this.sheet.getBoundingClientRect();
    const place = (id: string): Rect | null => {
      const box = this.elements.get(id);
      if (!box || !box.isConnected) return null;
      const r = box.getBoundingClientRect();
      if (r.width === 0 && r.height === 0) return null;
      return { left: r.left - origin.left, top: r.top - origin.top, right: r.right - origin.left, bottom: r.bottom - origin.top };
    };
    if (this.mode.operations) {
      const at = (id: string): Rect | null => {
        const made = this.ops.get(id);
        if (!made || !made.isConnected) return null;
        const r = made.getBoundingClientRect();
        return { left: r.left - origin.left, top: r.top - origin.top, right: r.right - origin.left, bottom: r.bottom - origin.top };
      };
      for (const [from, to] of chains(this.shown.operations)) {
        const a = at(from), b = at(to);
        if (!a || !b) continue;
        // One under the other in a column: straight down along its left edge.
        const x = Math.round(Math.min(a.left, b.left) + 14);
        const path = svg("path", "op-order");
        path.setAttribute("d", `M${x},${Math.round(a.bottom)} L${x},${Math.round(b.top)}`);
        path.setAttribute("marker-end", "url(#arch-tip)");
        this.lines.append(path);
      }
      for (const op of this.shown.operations) {
        if (this.hidden.has(op.name)) continue;
        for (const to of op.reads) {
          const a = at(op.id), b = place(to);
          if (!a || !b) continue;
          const { d, x, y } = curve(a, b);
          const group = svg("g", "arch-link") as SVGGElement;
          group.dataset.from = op.inside ?? "";
          group.dataset.to = to;
          hue(group, op.name);
          const path = svg("path", "arch-wire");
          path.setAttribute("d", d);
          path.setAttribute("marker-end", "url(#arch-tip)");
          const label = svg("text", "arch-label");
          label.setAttribute("x", String(x));
          label.setAttribute("y", String(y));
          label.textContent = op.name;
          group.append(path, label);
          this.lines.append(group);
        }
      }
      this.light();
      return;
    }
    for (const link of drawnLinks(this.shown.links, this.hidden)) {
      const a = place(link.from), b = place(link.to);
      if (!a || !b) continue;
      const { d, x, y } = curve(a, b);
      const group = svg("g", "arch-link") as SVGGElement;
      group.dataset.from = link.from;
      group.dataset.to = link.to;
      hue(group, link.field);
      const path = svg("path", "arch-wire");
      path.setAttribute("d", d);
      path.setAttribute("marker-end", "url(#arch-tip)");
      const label = svg("text", "arch-label");
      label.setAttribute("x", String(x));
      label.setAttribute("y", String(y));
      label.textContent = link.field;
      group.append(path, label);
      this.lines.append(group);
    }
    this.light();
  }
}
