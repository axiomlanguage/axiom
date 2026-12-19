/**
 * Pointing at a name: a card that says what it is, and cables to where it
 * comes from (web/src/highlight.ts has the chain; this file draws it).
 *
 * A name in the text is drawn with the declaration it is or points at
 * (`data-n`) and its place (`data-at`). While the pointer rests on one, a
 * cable runs from the declaration to it, and from every name the declaration
 * is made of to its own declaration, a few steps on: the small graph of where
 * a value comes from, drawn over the text it is written in. Cmd or Ctrl and a
 * click take one step back along that graph (highlight.ts, `stepFrom`): to the
 * declaration, or for a name of another file to the import that brings it in,
 * and from there into that file. The path of an import opens its file. While
 * Cmd or Ctrl is held, what a click follows is underlined.
 *
 * The card and the cables are no rows: they live in the layer over the rows
 * and go when the pointer leaves, the text changes or the view is scrolled.
 */
import { cardOf, chain, stepFrom, type Marked, type Step } from "./highlight.js";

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
/** Up to how many pixels apart two names are joined by a hanging cable; farther, the cable runs along the edge of the text. */
const NEAR = 70;
/** How many cables run beside each other at the edge before a lane is used twice. */
const LANES = 3;

export class Trace {
  private found: Pick<Marked, "marks" | "names" | "files"> = { marks: [], names: [], files: [] };
  private text = "";
  private readonly cables = part("svg", "trace-cables");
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
    this.cables.replaceChildren();
    for (const one of this.lit) one.classList.remove("traced");
    this.lit = [];
  }

  /** The first span that draws the name written at an offset. */
  private at(offset: number): HTMLElement | null {
    return this.scroller.querySelector<HTMLElement>(`[data-at="${offset}"]`);
  }

  private light(one: Element | null): void {
    if (!one || this.lit.includes(one)) return;
    one.classList.add("traced");
    this.lit.push(one);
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
    head.append(el("span", "trace-kind", card.kind), el("span", "trace-path", card.path), el("span", "trace-where", card.where));
    this.card.replaceChildren(head);
    if (card.line) this.card.append(el("div", "trace-line", card.line));
    if (card.doc) this.card.append(el("div", "trace-doc", card.doc));
    const points = !over.classList.contains("def") && name.uri === undefined;
    if (step) this.card.append(hint(said(step, fileName)));
    // The cables: from the declaration to the name pointed at, then on through what the declaration is made of.
    const paths: SVGElement[] = [];
    let laid = 0;
    const cable = (from: Element | null, to: Element | null, depth: number) => {
      if (!from || !to || from === to) return;
      this.light(from); this.light(to);
      const a = from.getBoundingClientRect(), b = to.getBoundingClientRect();
      let ax = a.left + Math.min(a.width / 2, 14) - origin.left;
      const bx = b.left + Math.min(b.width / 2, 14) - origin.left;
      const level = Math.abs(a.top - b.top) < 2, down = b.top > a.top;
      let ay: number, by: number, d: string;
      if (level) {
        // On one line: an arc over it.
        ay = a.top - origin.top; by = b.top - origin.top;
        const lift = Math.min(18, 6 + Math.abs(bx - ax) / 8);
        d = `M${ax},${ay} C${ax},${ay - lift} ${bx},${by - lift} ${bx},${by}`;
      } else if (Math.abs(a.top - b.top) < NEAR) {
        // A few lines apart: it hangs from one to the other.
        ay = (down ? a.bottom : a.top) - origin.top; by = (down ? b.top : b.bottom) - origin.top;
        const pull = Math.max(10, Math.abs(by - ay) / 2) * (down ? 1 : -1);
        d = `M${ax},${ay} C${ax},${ay + pull} ${bx},${by - pull} ${bx},${by}`;
      } else {
        // Far apart: it leaves the declaration to the left, runs along the edge
        // of the text in a lane of its own and comes in between two lines, so
        // it crosses no word on its way.
        const text = (from.closest(".row")?.querySelector(".text") ?? from).getBoundingClientRect();
        const rail = Math.min(text.left, a.left, b.left) - origin.left - 8 - (laid++ % LANES) * 5;
        const way = down ? 1 : -1, r = 5;
        // It leaves between the line of the declaration and the next, under the words that stand before the name.
        ay = (down ? a.bottom : a.top) - origin.top;
        const out = ay + way * 3, lane = (down ? b.top - 3 : b.bottom + 3) - origin.top;
        by = (down ? b.top : b.bottom) - origin.top;
        d = `M${ax},${ay} V${out} H${rail + r} Q${rail},${out} ${rail},${out + way * r} V${lane - way * r} Q${rail},${lane} ${rail + r},${lane} H${bx} V${by}`;
      }
      const line = part("path", `trace-cable${depth > 1 ? " far" : ""}`);
      line.setAttribute("d", d);
      paths.push(line);
      for (const [x, y] of [[ax, ay], [bx, by]]) {
        const dot = part("circle", `trace-dot${depth > 1 ? " far" : ""}`);
        dot.setAttribute("cx", String(x)); dot.setAttribute("cy", String(y)); dot.setAttribute("r", "2.5");
        paths.push(dot);
      }
    };
    if (name.uri === undefined) {
      if (points) cable(this.at(name.start), over, 1);
      else this.light(over);
      for (const link of chain(this.found, index)) cable(this.at(this.found.names[link.name].start), this.at(link.from), link.depth + (points ? 1 : 0));
    } else if (step?.to === "import" && step.start !== undefined) {
      // A name of another file comes in through its import: the cable runs from there.
      cable(this.at(step.start), over, 1);
    }
    this.cables.replaceChildren(...paths);
    this.place(over, origin);
  }

  /** Shows the card under the name, or over it where there is no room under it. */
  private place(over: HTMLElement, origin: DOMRect): void {
    this.card.hidden = false;
    const box = over.getBoundingClientRect(), room = this.scroller.getBoundingClientRect();
    const high = this.card.offsetHeight, wide = this.card.offsetWidth;
    const under = box.bottom + 6 + high <= room.bottom;
    this.card.style.top = `${(under ? box.bottom + 6 : box.top - 6 - high) - origin.top}px`;
    this.card.style.left = `${Math.max(room.left + 4, Math.min(box.left, room.right - wide - 8)) - origin.left}px`;
  }
}
