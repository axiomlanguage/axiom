/**
 * Follow a declaration to its direct uses in this file. One shared rail
 * stays clear of the text even when hundreds of uses are visible.
 * Cmd/Ctrl-click remains the inverse operation: go to the declaration.
 */
import { cardOf, usesOf, stepFrom, type Marked, type Step } from "./highlight.js";

const SVG = "http://www.w3.org/2000/svg";
const part = (tag: string, name: string): SVGElement => {
  const made = document.createElementNS(SVG, tag);
  made.setAttribute("class", name);
  return made;
};
const el = (tag: string, name: string, text = ""): HTMLElement => {
  const made = document.createElement(tag);
  made.className = name;
  made.textContent = text;
  return made;
};

const MAC = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform);
/** Cmd on a Mac, Ctrl elsewhere: the key that follows. */
const held = (event: { metaKey: boolean; ctrlKey: boolean }) => (MAC ? event.metaKey : event.ctrlKey);

/** The line under a card that says what a click with the key does: the key drawn as a key, ⌘ on a Mac. */
function hint(words: string): HTMLElement {
  const line = el("div", "trace-hint");
  const key = el("kbd", "trace-key", MAC ? "\u2318" : "Ctrl");
  key.title = MAC ? "Command" : "Control";
  line.append(key, el("span", "", ` click ${words}`));
  return line;
}

/** What a step reaches, said after the key. */
function said(step: Step, file: (uri: string) => string): string {
  if (step.to === "import") return "goes to the import it comes from";
  if (step.to === "file") return `opens ${file(step.uri!)}`;
  return step.uri === undefined ? "goes to its declaration" : `goes to its declaration in ${file(step.uri)}`;
}
const fileName = (uri: string) => decodeURIComponent(uri.slice(uri.lastIndexOf("/") + 1));

/** How long the pointer rests on a name before anything is drawn. */
const REST = 140;
/** How long a card that holds a value stays after the pointer left its name. */
const LEAVE = 450;
/** Branch once per destination row. Keep the rail visible if its ends
 * lie outside the viewport, without creating offscreen arrow elements. */
export function useRail(source: number, rows: number[], top: number, bottom: number) {
  let first = source, last = source;
  const arrows = new Set<number>();
  for (const y of rows) {
    first = Math.min(first, y);
    last = Math.max(last, y);
    if (y >= top && y <= bottom) arrows.add(y);
  }
  return { first: Math.max(first, top), last: Math.min(last, bottom), arrows: [...arrows] };
}

export class Trace {
  private found: Pick<Marked, "marks" | "names" | "files"> = { marks: [], names: [], files: [] };
  private text = "";
  private readonly cables = part("svg", "trace-cables");
  private readonly summary = el("span", "trace-summary");
  private readonly card = el("div", "trace-card");
  private over: HTMLElement | null = null;
  private timer = 0;
  /** A card that holds a value stays a moment after the pointer left its name, so the pointer can reach it. */
  private leaving = 0;
  private lit: Element[] = [];

  constructor(private readonly scroller: HTMLElement, private readonly layer: HTMLElement, private readonly on: { go(step: Step): void; cleared?(): void }) {
    this.cables.setAttribute("aria-hidden", "true");
    this.card.hidden = true;
    this.card.setAttribute("role", "tooltip");
    layer.append(this.cables, this.card);
    scroller.addEventListener("pointermove", event => this.moved(event));
    scroller.addEventListener("pointerleave", () => this.clear());
    scroller.addEventListener("scroll", () => this.clear());
    // Before the view takes the press as a place for the caret.
    scroller.addEventListener("pointerdown", event => this.pressed(event), true);
    // The key pressed or let go while the pointer rests on a name: what a click follows shows at once.
    const key = (event: KeyboardEvent) => { if (this.over) this.mark(this.over, held(event)); };
    window.addEventListener("keydown", key);
    window.addEventListener("keyup", key);
    window.addEventListener("blur", () => { if (this.over) this.mark(this.over, false); });
  }

  /** The names of the text that is drawn now. */
  set(found: Pick<Marked, "marks" | "names" | "files">, text: string): void {
    this.found = found;
    this.text = text;
    this.clear();
  }

  private named(target: EventTarget | null): HTMLElement | null {
    return target instanceof Element ? target.closest<HTMLElement>("[data-n], [data-f]") : null;
  }

  /** Where a click with the key on a name or a path goes; null where it goes nowhere. */
  private step(over: HTMLElement): Step | null {
    if (over.dataset.f !== undefined) {
      const file = this.found.files[Number(over.dataset.f)];
      return file ? { uri: file.uri, to: "file" } : null;
    }
    const step = stepFrom(this.found, Number(over.dataset.at));
    // The name where it is declared leads nowhere but to itself.
    return step && step.uri === undefined && step.start === Number(over.dataset.at) ? null : step;
  }

  /** Underlines what a click follows while the key is held. */
  private mark(over: HTMLElement, on: boolean): void {
    over.classList.toggle("follow", on && this.step(over) !== null);
  }

  private moved(event: PointerEvent): void {
    // The value shown in the card (web/src/app.ts, `hovered`) is used there: the card stays.
    if (event.target instanceof Element && event.target.closest(".hover-value")) { this.stay(); return; }
    // While a selection is dragged nothing is pointed at.
    const over = event.buttons ? null : this.named(event.target);
    if (over === this.over) { this.stay(); return; }
    if (!this.card.hidden && this.card.querySelector(".hover-value") && !event.buttons) {
      if (!this.leaving) this.leaving = window.setTimeout(() => { this.leaving = 0; this.clear(); }, LEAVE);
      return;
    }
    this.clear();
    this.over = over;
    if (!over) return;
    this.mark(over, held(event));
    this.timer = window.setTimeout(() => this.draw(over), REST);
  }

  private pressed(event: PointerEvent): void {
    const over = this.named(event.target);
    if (!over || event.button !== 0 || !(event.metaKey || event.ctrlKey)) return;
    const step = this.step(over);
    if (!step) return;
    event.preventDefault();
    event.stopPropagation();
    this.clear();
    this.on.go(step);
  }

  /** The pointer came back to the name or into the card: it stays. */
  private stay(): void {
    clearTimeout(this.leaving);
    this.leaving = 0;
  }

  /** Takes the card and the cables away. */
  clear(): void {
    this.stay();
    clearTimeout(this.timer);
    // A value shown in the card goes with it.
    if (this.card.querySelector(".hover-value")) this.on.cleared?.();
    this.over?.classList.remove("follow");
    this.over = null;
    this.card.hidden = true;
    this.summary.remove();
    this.cables.replaceChildren();
    for (const one of this.lit) one.classList.remove("traced");
    this.lit = [];
  }

  private drawUses(over: HTMLElement, index: number, origin: DOMRect, step: Step | null): void {
    const words = Array.from(this.scroller.querySelectorAll<HTMLElement>(`.row .text [data-n="${index}"]`));
    const declaration = words.find(word => word.classList.contains("def"));
    const imported = step?.to === "import" && step.start !== undefined
      ? this.scroller.querySelector<HTMLElement>(`[data-at="${step.start}"]`) : null;
    const start = declaration ?? imported ?? over;
    const gutter = start.closest(".row")?.querySelector(".no");
    this.cables.replaceChildren();
    if (!gutter) return;
    const room = this.scroller.getBoundingClientRect();
    const center = (box: DOMRect) => (box.top + box.bottom) / 2 - origin.top;
    const source = center(start.getBoundingClientRect());
    const targets: number[] = [];
    const ends = new Map<number, number[]>();
    // Read all bounds before applying highlights to avoid repeated layout.
    const visible: HTMLElement[] = [];
    for (const word of words) {
      const box = word.getBoundingClientRect();
      if (!box.height) continue;
      if (box.bottom >= room.top && box.top <= room.bottom) visible.push(word);
      if (word === start || word.classList.contains("def")) continue;
      // Bring the branch under the word, with one tip per occurrence.
      const y = box.bottom - origin.top + 4;
      targets.push(y);
      if (box.right > room.left && box.left < room.right) {
        const row = ends.get(y) ?? [];
        row.push(box.left - origin.left + Math.min(9, box.width / 2));
        ends.set(y, row);
      }
    }
    this.lit = visible;
    for (const word of visible) word.classList.add("traced");
    if (!targets.length) return;
    const top = room.top - origin.top, bottom = room.bottom - origin.top;
    const { first, last, arrows } = useRail(source, targets, top, bottom);
    const x = gutter.getBoundingClientRect().right - origin.left + 4;
    const tip = x + 20;
    const ink = over.getAttribute("data-set-ink") ?? "var(--info)";
    const path = part("path", "trace-cable");
    path.style.stroke = ink;
    // Round both ends of the rail without leaving a stub past a branch.
    const above = first < source, below = last > source;
    const from = first + (first !== source && arrows.includes(first) ? 5 : 0);
    const to = last - (last !== source && arrows.includes(last) ? 5 : 0);
    const startY = first === source && below ? source + 5 : from;
    const endY = last === source && above ? source - 5 : to;
    let d = startY < endY ? `M${x},${startY} V${endY}` : "";
    if (source >= top && source <= bottom) {
      const turn = above === below ? 0 : below ? 5 : -5;
      d += ` M${tip},${source} H${x + 5} Q${x},${source} ${x},${source + turn}`;
      const dot = part("circle", "trace-dot");
      dot.setAttribute("cx", String(tip));
      dot.setAttribute("cy", String(source));
      dot.setAttribute("r", "3");
      dot.style.fill = ink;
      this.cables.append(dot);
    }
    for (const y of arrows) {
      const bend = y > source ? 5 : -5;
      d += ` M${x},${y - bend} Q${x},${y} ${x + 5},${y} H${tip}`;
      const words = ends.get(y)?.filter(end => end > tip) ?? [];
      if (!words.length) continue;
      const branch = part("path", "trace-branch");
      branch.style.stroke = ink;
      // Stop inside the last head, so the stroke cannot blunt its point.
      branch.setAttribute("d", `M${tip},${y} H${Math.max(tip, words[words.length - 1] - 5)}`);
      this.cables.append(branch);
      for (const end of words) {
        const arrow = part("path", "trace-arrow");
        arrow.setAttribute("d", `M${end},${y} l-6,-3 v6 Z`);
        arrow.style.fill = ink;
        this.cables.append(arrow);
      }
    }
    path.setAttribute("d", d);
    this.cables.prepend(path);
  }

  private draw(over: HTMLElement): void {
    if (over !== this.over || !over.isConnected) return;
    const origin = this.layer.getBoundingClientRect();
    const step = this.step(over);
    if (over.dataset.f !== undefined) {
      // The path of an import: the file it reads.
      if (!step?.uri) return;
      const head = el("div", "trace-head");
      head.append(el("span", "trace-kind", "file"), el("span", "trace-path", fileName(step.uri)));
      this.card.replaceChildren(head, hint(said(step, fileName)));
      this.cables.replaceChildren();
      this.place(over, origin);
      return;
    }
    const index = Number(over.dataset.n), name = this.found.names[index];
    if (!name) return;
    const card = cardOf(name, this.text);
    const head = el("div", "trace-head");
    const title = el("span", "trace-path", card.path);
    const ink = over.getAttribute("data-set-ink");
    if (ink) title.style.color = ink;
    head.append(title, el("span", "trace-kind", over.classList.contains("c-set") ? "set" : card.kind),
      el("span", "trace-where", card.where));
    this.card.replaceChildren(head);
    const { sites, count } = usesOf(this.found, index, this.text);
    this.summary.textContent = `${card.path} · ${count} ${count === 1 ? "use" : "uses"}`;
    this.summary.style.color = ink ?? "";
    const uses = el("div", "trace-uses");
    uses.append(el("div", "trace-kind", count === 1 ? "1 use in this file" : `${count} uses in this file`));
    for (const site of sites) {
      const row = el("div", "trace-site");
      row.append(el("span", "trace-site-name", site.path), el("span", "trace-where", `line ${site.line}`));
      uses.append(row);
    }
    if (count > sites.length) uses.append(el("div", "trace-kind", `+ ${count - sites.length} more`));
    this.card.append(uses);
    if (card.doc) this.card.append(el("div", "trace-doc", card.doc));
    if (step) this.card.append(hint(said(step, fileName)));
    this.drawUses(over, index, origin, step);
    this.place(over, origin);
  }

  /** Recompute after the value preview is added to a name card. */
  reposition(): void {
    if (this.over && !this.card.hidden) this.place(this.over, this.layer.getBoundingClientRect());
  }

  /** Prefer the empty end of the row. Check neighbouring lines too, so a
   * short hovered line cannot hide a longer one immediately underneath. */
  private place(over: HTMLElement, origin: DOMRect): void {
    this.summary.remove();
    this.card.classList.remove("docked");
    this.card.hidden = false;
    const box = over.getBoundingClientRect(), room = this.scroller.getBoundingClientRect();
    this.card.classList.toggle("compact", room.width < 500);
    this.card.style.maxWidth = `${Math.max(1, Math.min(400, room.width - 24))}px`;
    const high = this.card.offsetHeight, wide = this.card.offsetWidth;
    const row = over.closest(".row");
    const cap = (y: number) => Math.max(room.top + 4, Math.min(y, room.bottom - high - 6));
    const right = room.right - wide - 14;
    let left = Math.max(room.left + 4, Math.min(box.left, right));
    let top = cap(box.bottom + 6 + high <= room.bottom ? box.bottom + 6 : box.top - 6 - high);
    if (row) {
      const obstacles: DOMRect[] = [];
      const measure = (line: Element) => {
        for (const node of line.querySelectorAll(":scope > .text, :scope > .note, :scope > .inline-result > bdi")) {
          const bounds = node.getBoundingClientRect();
          if (bounds.width) obstacles.push(bounds);
        }
      };
      if (this.cables.childElementCount) obstacles.push(this.cables.getBoundingClientRect());
      measure(row);
      for (const key of ["previousElementSibling", "nextElementSibling"] as const) {
        for (let other = row[key]; other; other = other[key]) {
          const bounds = other.getBoundingClientRect();
          if (bounds.bottom < room.top || bounds.top > room.bottom) break;
          measure(other);
        }
      }
      const beside = cap(box.top - 9);
      const positions = [beside, cap(box.bottom + 12), cap(box.top - high - 12), cap(room.bottom)];
      // In a narrow pane a free column may only begin farther down.
      const rest = obstacles.flatMap(r => [cap(r.top - high - 6), cap(r.bottom + 6)]);
      rest.sort((a, b) => Math.abs(a - beside) - Math.abs(b - beside));
      let best = Infinity;
      let fits = false;
      for (const y of new Set([...positions, ...rest])) {
        let x = room.left + 4, overlap = 0;
        for (const r of obstacles) {
          if (r.bottom <= y - 4 || r.top >= y + high + 4) continue;
          x = Math.max(x, r.right + 20);
          overlap += Math.max(0, Math.min(room.right, r.right) - right);
        }
        if (x <= right) {
          left = Math.min(right, Math.max(x, box.left));
          top = y;
          fits = true;
          break;
        }
        if (overlap < best && (y + high < box.top || y > box.bottom || right > box.right)) {
          left = Math.max(room.left + 4, right);
          top = y;
          best = overlap;
        }
      }
      if (!fits && this.card.querySelector(".trace-uses") && !this.card.querySelector(".hover-value")) {
        const bar = this.scroller.closest(".workbench")?.querySelector<HTMLElement>(".crumbs");
        if (bar?.offsetWidth) {
          bar.append(this.summary);
          this.card.classList.add("docked");
        }
      }
    }
    this.card.style.top = `${top - origin.top}px`;
    this.card.style.left = `${left - origin.left}px`;
  }
}
