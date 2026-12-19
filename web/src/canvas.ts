/**
 * The canvas: a function drawn as a workflow that can be changed by hand
 * (docs/sketch/36-workflow.axiom). Nodes with ports, wires between them, a
 * strip under them for the node that is chosen.
 *
 * What stands where and what a change writes is said by web/src/workflow.ts;
 * this module only draws it and listens. A change goes to the text as one
 * patch and the graph is read again from the text: the canvas keeps nothing
 * of its own but the places a person dragged nodes to.
 */
import {
  type Action, type FlowNode, type Patch, type Port, type Walk, type Workflow, type Workflows,
  FOOT, HEAD, NOTE, OUT, ROW, WIDTH, ZOOM, actionStep, fitZoom, flowAt, hueOf, inputY, layout, fresh, manyOf, newAction, newWorkflow, nodeAt, nodeOf, ownFunction, portY, pushed, pushes, recontract, rewrite, rows, scrollFor, stepOf, unwire, walk, wire, wirePath, zoomTo,
} from "./workflow.js";

/** What the canvas needs from the page. */
export interface Host {
  /** The stored text the graph was read from. */
  text(): string;
  /** Writes one patch into the text; the page reads the graph again and shows it. */
  change(patch: Patch): void;
  /** Shows a place of the text and puts the caret there. */
  reveal(start: number, end: number): void;
  /** Whether the text may be changed. */
  locked(): boolean;
  /** The address of the text: the places of its nodes are kept under it. */
  name(): string;
  kept(key: string): string | null;
  keep(key: string, value: string | null): void;
  /**
   * The flow of the whole file (docs/sketch/49-operations.axiom): every
   * statement an operation, in the boxes of the architecture. Its tab comes
   * first, and it is shown wherever the caret is in no function with a body,
   * so the canvas always has a flow to show.
   */
  file?: { root: HTMLElement; draw(): void };
}

/** The path of the tab of the whole file: no function is named so. */
const FILE = "\u0000file";

const KINDS: Record<FlowNode["kind"], string> = { trigger: "Trigger", action: "Action", decision: "Decision", end: "End", source: "Source" };
/** Where the zoom is kept: one for the canvas, in the browser. */
const ZOOM_KEY = "axiom-editor-canvas-zoom";
const ZOOM_HINT = `${/Mac|iPhone|iPad/.test(navigator.platform) ? "Cmd" : "Ctrl"} and the wheel, or a pinch`;
const SVG = "http://www.w3.org/2000/svg";

const KIND_GLYPHS: Record<FlowNode["kind"], string> = {
  trigger: "M8 2 3 9h4l-1 5 7-8H8l1-4Z",
  action: "M8 2l5 3v6l-5 3-5-3V5l5-3Zm-5 3 5 3 5-3M8 8v6",
  decision: "M3 8h4m0 0 4-4m-4 4 4 4m0-8h2m-2 8h2",
  end: "M4 14V2m0 1h8l-2 3 2 3H4",
  source: "m5 5-3 3 3 3m6-6 3 3-3 3M9 3 7 13",
};

function kindGlyph(kind: FlowNode["kind"]): SVGSVGElement {
  const icon = document.createElementNS(SVG, "svg");
  icon.setAttribute("viewBox", "0 0 16 16");
  icon.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(SVG, "path");
  path.setAttribute("d", KIND_GLYPHS[kind]);
  icon.append(path);
  return icon;
}

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls = "", text = ""): HTMLElementTagNameMap[K] {
  const made = document.createElement(tag);
  if (cls) made.className = cls;
  if (text) made.textContent = text;
  return made;
}

function button(cls: string, text: string, title: string, press: (event: MouseEvent) => void): HTMLButtonElement {
  const made = el("button", cls, text);
  made.type = "button";
  if (title) made.title = title;
  made.addEventListener("click", press);
  return made;
}

/** What a pointer presses is reached with Tab and pressed with Enter or Space. */
function keyed(made: HTMLElement, part: string, label: string, press: () => void): void {
  made.tabIndex = 0;
  made.dataset.part = part;
  made.setAttribute("role", "button");
  made.setAttribute("aria-label", label);
  made.addEventListener("keydown", event => {
    if (event.key !== "Enter" && event.key !== " ") return;
    event.preventDefault();
    event.stopPropagation();
    press();
  });
}

/** Gives what shows a type its colour and says whether it holds many values: the page's styles do the rest. */
function typed(made: Element, type: string): void {
  const hue = hueOf(type);
  if (hue >= 0) made.setAttribute("data-hue", String(hue));
  if (manyOf(type)) made.setAttribute("data-many", "");
}

/** A type as it is written, in its colour. */
function typeName(type: string, cls = "type"): HTMLElement {
  const made = el("span", cls, type);
  typed(made, type);
  return made;
}

/** How long a place that had the focus is given it back after the canvas was drawn again. */
const FOCUS_KEPT = 2000;

interface Item { label: string; hint?: string; chosen?: boolean; pick: () => void }
interface Group { title: string; items: Item[] }

export class Canvas {
  private found: Workflows = { flows: [], actions: [] };
  /** The workflow that is shown, by its path. */
  private path: string | null = null;
  private selected: string | null = null;
  /** The node to choose once the text has been read again. */
  private pending: string | null = null;
  /** The caret the choice was last taken from: the choice follows the caret only when it moves. */
  private caret = -1;
  private hold = false;
  /** A walk with chosen outcomes, while one is shown. */
  private run: Record<string, string> | null = null;
  private moved: Record<string, [number, number]> = {};
  private movedKey = "";
  /** The choice that was last brought into view: a new one is scrolled to, the same one is left where it is. */
  private seen: string | null = null;
  private popup: HTMLElement | null = null;
  /** How large the sheet is seen (1: as drawn), and how large it is drawn. Like the places, it is the person's and no part of the text. */
  private zoom = 1;
  private extent = { width: 0, height: 0 };
  private readonly bar = el("div", "canvas-bar");
  private readonly field = el("div", "canvas-field");
  /** As large as the sheet is seen: what the field scrolls over. The sheet lies in it at the size it is drawn in. */
  private readonly sizer = el("div", "canvas-sizer");
  private readonly sheet = el("div", "canvas-sheet");
  private readonly foot = el("div", "canvas-foot");
  private wires: SVGSVGElement = document.createElementNS(SVG, "svg");
  /** The canvas is used with the keyboard: the last thing pressed in it was a key. */
  private byKeys = false;
  /** What opened the list or the form that is open. */
  private from: HTMLElement | null = null;
  /** The place that had the focus, kept while the canvas is drawn again: a change draws every node anew. */
  private keptFocus: { key: string; until: number } | null = null;

  constructor(private readonly root: HTMLElement, private readonly host: Host) {
    for (const [property, px] of Object.entries({ width: WIDTH, head: HEAD, output: OUT, row: ROW, note: NOTE, foot: FOOT, input: inputY() })) {
      this.sheet.style.setProperty(`--node-${property}`, `${px}px`);
    }
    this.sizer.append(this.sheet);
    this.field.append(this.sizer);
    root.append(this.bar, this.field);
    if (host.file) root.append(host.file.root);
    root.append(this.foot);
    // A press anywhere else closes what is open.
    document.addEventListener("pointerdown", event => {
      if (this.popup && !this.popup.contains(event.target as Node)) this.close();
    }, true);
    root.addEventListener("keydown", event => { if (event.key === "Escape") this.close(); });
    // The focus follows the keyboard only: a pointer, or a key pressed outside the canvas, ends it.
    root.addEventListener("keydown", () => { this.byKeys = true; }, true);
    document.addEventListener("pointerdown", () => { this.byKeys = false; this.keptFocus = null; }, true);
    document.addEventListener("keydown", event => { if (!root.contains(event.target as Node)) this.keptFocus = null; }, true);
    this.field.addEventListener("pointerdown", event => {
      if (event.target === this.field || event.target === this.sizer || event.target === this.sheet || event.target === this.wires) this.pan(event);
    });
    this.zoom = zoomTo(Number(host.kept(ZOOM_KEY) ?? 1));
    // With Ctrl or Cmd the wheel zooms, as a pinch on a trackpad does; without, it scrolls.
    this.field.addEventListener("wheel", event => {
      if (!event.ctrlKey && !event.metaKey) return;
      event.preventDefault();
      const box = this.field.getBoundingClientRect();
      this.setZoom(this.zoom * Math.exp(-event.deltaY / 240), event.clientX - box.left, event.clientY - box.top);
    }, { passive: false });
  }

  /** Sees the whole workflow: as small as the field asks, never larger than it is drawn. */
  fit(): void {
    this.setZoom(fitZoom(this.extent, { width: this.field.clientWidth, height: this.field.clientHeight }));
    this.field.scrollLeft = this.field.scrollTop = 0;
  }

  /** Sees the sheet at another size. What is under (`x`, `y`) of the field, or in its middle, stays there. */
  private setZoom(value: number, x = this.field.clientWidth / 2, y = this.field.clientHeight / 2): void {
    const from = this.zoom, to = zoomTo(value);
    if (to === from) return;
    this.zoom = to;
    this.host.keep(ZOOM_KEY, to === 1 ? null : String(to));
    this.scale();
    this.field.scrollLeft = scrollFor(this.field.scrollLeft, x, from, to);
    this.field.scrollTop = scrollFor(this.field.scrollTop, y, from, to);
    this.keepFocus();
    this.drawBar(this.flow());
    this.giveFocus();
  }

  /** Puts the zoom onto the sheet. A sheet seen smaller still fills the field, so a press beside the nodes moves what is seen. */
  private scale(): void {
    const z = this.zoom, style = this.sheet.style;
    style.transform = z === 1 ? "" : `scale(${z})`;
    style.minWidth = style.minHeight = z === 1 ? "" : `${100 / z}%`;
    this.sizer.style.width = `${Math.ceil(this.extent.width * z)}px`;
    this.sizer.style.height = `${Math.ceil(this.extent.height * z)}px`;
  }

  /** Draws the workflows of a text; `caret` is where the text is being read, or -1. */
  show(found: Workflows, caret: number): void {
    this.found = found;
    if (this.pending !== null) {
      this.selected = this.pending;
      this.pending = null;
    }
    if (this.hold) {
      this.hold = false;
      this.caret = caret;
    } else if (caret !== this.caret) {
      this.caret = caret;
      const at = caret < 0 ? undefined : flowAt(found, caret);
      if (at) {
        if (at.path !== this.path) this.run = null;
        this.path = at.path;
        this.selected = nodeAt(at, caret)?.id ?? null;
      } else if (caret >= 0 && this.host.file) {
        this.path = FILE;
      }
    }
    this.draw();
  }

  private flow(): Workflow | undefined {
    if (this.fileShown()) return undefined;
    return this.found.flows.find(flow => flow.path === this.path) ?? this.found.flows[0];
  }

  /** Whether the flow of the whole file is shown: chosen, or no workflow is chosen. */
  fileShown(): boolean {
    return this.host.file !== undefined && (this.path === FILE || this.path === null || !this.found.flows.some(flow => flow.path === this.path));
  }

  /** Keeps what is shown when the caret moves next: a click in the flow of the file moves it. */
  stay(): void {
    this.hold = true;
  }

  /** Shows the workflow of a function, as its tab does. */
  openFlow(path: string): void {
    const flow = this.found.flows.find(each => each.path === path);
    if (!flow) return;
    this.path = path;
    this.run = null;
    this.select(flow, flow.nodes[0]);
  }

  // ---- Drawing ----

  /** A name for the place that has the focus, which still names it after the canvas is drawn again. */
  private placeOf(at: Element | null): string | null {
    if (!at || !this.root.contains(at)) return null;
    if (this.popup?.contains(at)) return this.from ? this.placeOf(this.from) : null;
    const part = at.closest<HTMLElement>("[data-part]"), node = at.closest<HTMLElement>(".node");
    if (part && node) return `node\n${node.dataset.id}\n${part.dataset.part}`;
    for (const [name, area] of [["foot", this.foot], ["bar", this.bar]] as const) {
      const pressed = at.closest<HTMLElement>("button");
      if (pressed && area.contains(pressed)) return `${name}\n${[...area.querySelectorAll<HTMLElement>("button")].indexOf(pressed)}`;
    }
    return null;
  }

  /** Keeps the place that has the focus, when the canvas is used with the keyboard. */
  private keepFocus(): void {
    if (!this.byKeys) return;
    const key = this.placeOf(document.activeElement);
    if (key) this.keptFocus = { key, until: performance.now() + FOCUS_KEPT };
  }

  /** Gives the focus back to the place that had it. */
  private giveFocus(): void {
    const kept = this.keptFocus;
    if (!kept || this.popup || performance.now() > kept.until) return;
    const [area, first, second] = kept.key.split("\n");
    const found = area === "node"
      ? [...([...this.sheet.querySelectorAll<HTMLElement>(".node")].find(node => node.dataset.id === first)?.querySelectorAll<HTMLElement>("[data-part]") ?? [])].find(part => part.dataset.part === second)
      : [...(area === "foot" ? this.foot : this.bar).querySelectorAll<HTMLElement>("button")][Number(first)];
    if (found && document.activeElement !== found) found.focus({ preventScroll: true });
  }

  private draw(): void {
    this.keepFocus();
    this.paint();
    this.giveFocus();
  }

  private paint(): void {
    const flow = this.flow();
    this.drawBar(flow);
    const file = this.fileShown();
    this.root.toggleAttribute("data-file", file);
    if (file) {
      this.foot.replaceChildren();
      this.host.file?.draw();
      return;
    }
    if (!flow) {
      const none = el("div", "canvas-none");
      none.append(el("p", "", "No workflow in this text yet. A workflow is a function with a body: what comes in, what is done with it, and what it ends in."));
      if (!this.host.locked()) none.append(button("canvas-add", "New workflow", "", event => this.askWorkflow(event.currentTarget as HTMLElement)));
      this.sheet.style.width = this.sheet.style.height = this.sheet.style.transform = this.sheet.style.minWidth = this.sheet.style.minHeight = "";
      this.sizer.style.width = this.sizer.style.height = "";
      this.extent = { width: 0, height: 0 };
      this.sheet.replaceChildren(none);
      this.foot.replaceChildren();
      return;
    }
    const key = `axiom-editor-canvas:${this.host.name()}#${flow.path}`;
    if (key !== this.movedKey) {
      this.movedKey = key;
      this.moved = {};
      try { this.moved = JSON.parse(this.host.kept(key) ?? "{}") as Record<string, [number, number]>; } catch { /* a place that cannot be read is no place */ }
    }
    const walked = this.run ? walk(flow, this.run) : null;
    this.wires = document.createElementNS(SVG, "svg");
    this.wires.setAttribute("class", "wires");
    this.sheet.replaceChildren(this.wires);
    const placed = this.drawWires(flow, walked);
    for (const node of flow.nodes) {
      const spot = placed.places.get(node.id);
      if (spot) this.sheet.append(this.drawNode(flow, node, spot.x, spot.y, walked));
    }
    this.drawFoot(flow, walked);
    const chosen = `${flow.path}\n${this.selected}`, spot = this.selected ? placed.places.get(this.selected) : undefined;
    if (chosen !== this.seen && spot) {
      // Only as far as needed: a node that is in view stays where it is.
      const field = this.field, margin = 16, z = this.zoom;
      const left = spot.x * z, top = spot.y * z, right = (spot.x + spot.width) * z, bottom = (spot.y + spot.height) * z;
      if (left < field.scrollLeft) field.scrollLeft = left - margin;
      else if (right > field.scrollLeft + field.clientWidth) field.scrollLeft = right + margin - field.clientWidth;
      if (top < field.scrollTop) field.scrollTop = top - margin;
      else if (bottom > field.scrollTop + field.clientHeight) field.scrollTop = bottom + margin - field.clientHeight;
    }
    this.seen = chosen;
  }

  /** The wires, and the size of the sheet: drawn again while a node is dragged. */
  private drawWires(flow: Workflow, walked: Walk | null) {
    const placed = layout(flow, this.moved);
    this.sheet.style.width = `${placed.width}px`;
    this.sheet.style.height = `${placed.height}px`;
    this.extent = { width: placed.width, height: placed.height };
    this.scale();
    this.wires.setAttribute("width", String(placed.width));
    this.wires.setAttribute("height", String(placed.height));
    this.wires.replaceChildren();
    for (const node of flow.nodes) {
      const from = placed.places.get(node.id);
      if (!from) continue;
      for (const port of node.ports) {
        const to = port.to ? placed.places.get(port.to) : undefined;
        if (!to) continue;
        const taken = walked !== null && walked.ports[node.id] === port.name && walked.nodes.includes(port.to!);
        // A wire is a tube in the colour of the set that is pushed through it, and what moves in it.
        for (const part of ["tube", "wire"]) {
          const path = document.createElementNS(SVG, "path");
          path.setAttribute("d", wirePath(from, portY(node, port), to));
          path.setAttribute("class", `${part}${taken ? " walked" : ""}`);
          typed(path, pushed(flow, node));
          this.wires.append(path);
        }
      }
    }
    return placed;
  }

  private drawBar(flow: Workflow | undefined): void {
    const tabs = el("div", "canvas-tabs");
    if (this.host.file) {
      const tab = button("canvas-tab", "File", "Every statement of the file, in the boxes of the architecture", () => {
        this.path = FILE;
        this.run = null;
        this.draw();
      });
      tab.setAttribute("aria-pressed", String(this.fileShown()));
      tabs.append(tab);
    }
    for (const each of this.found.flows) {
      const tab = button("canvas-tab", each.name, each.path, () => {
        this.path = each.path;
        this.run = null;
        this.select(each, each.nodes[0]);
      });
      tab.setAttribute("aria-pressed", String(each === flow));
      tabs.append(tab);
    }
    const tools = el("div", "canvas-tools");
    if (flow && Object.keys(this.moved).length > 0) {
      tools.append(button("canvas-tool", "Tidy", "Put every node back where the workflow places it", () => {
        this.moved = {};
        this.host.keep(this.movedKey, null);
        this.draw();
      }));
    }
    if (flow) {
      const zoom = el("div", "canvas-zoom");
      zoom.setAttribute("role", "group");
      zoom.setAttribute("aria-label", "How large the workflow is seen");
      const fit = button("canvas-tool", "Fit", "See the whole workflow", () => this.fit());
      const less = button("canvas-tool", "-", `Smaller (${ZOOM_HINT})`, () => this.setZoom(this.zoom - ZOOM.step));
      const size = button("canvas-tool canvas-size", `${Math.round(this.zoom * 100)}%`, "The size it is drawn in", () => this.setZoom(1));
      const more = button("canvas-tool", "+", `Larger (${ZOOM_HINT})`, () => this.setZoom(this.zoom + ZOOM.step));
      less.setAttribute("aria-label", "Smaller");
      more.setAttribute("aria-label", "Larger");
      less.disabled = this.zoom <= ZOOM.least;
      more.disabled = this.zoom >= ZOOM.most;
      zoom.append(fit, less, size, more);
      tools.append(zoom);
    }
    if (flow) {
      const running = this.run !== null;
      const run = button("canvas-tool", running ? "Stop" : "Run", "Walk through the workflow with outcomes you choose; nothing is called", () => {
        this.run = running ? null : {};
        this.draw();
      });
      run.setAttribute("aria-pressed", String(running));
      tools.append(run);
    }
    if (!this.host.locked()) {
      tools.append(
        button("canvas-tool", "+ Action", "A function a workflow can call", event => this.askAction(event.currentTarget as HTMLElement)),
        button("canvas-tool", "+ Workflow", "A new workflow in this text", event => this.askWorkflow(event.currentTarget as HTMLElement)),
      );
    }
    this.bar.replaceChildren(tabs, tools);
  }

  private drawNode(flow: Workflow, node: FlowNode, x: number, y: number, walked: Walk | null): HTMLElement {
    const box = el("div", "node");
    box.dataset.kind = node.kind;
    box.dataset.id = node.id;
    box.classList.toggle("here", node.id === this.selected);
    box.classList.toggle("noted", node.notes.length > 0);
    box.classList.toggle("walked", walked?.nodes.includes(node.id) ?? false);
    box.classList.toggle("waits", walked?.waits === node.id);
    box.style.left = `${x}px`;
    box.style.top = `${y}px`;
    const head = el("div", "node-head");
    const kind = el("div", "node-kind");
    const badge = el("span", "node-badge");
    badge.append(kindGlyph(node.kind));
    kind.append(badge, el("span", "", KINDS[node.kind]));
    // The type beside the socket stays separate from the output in the footer.
    const edgeType = node.kind === "action" ? node.input : node.kind === "end" || node.kind === "trigger" ? flow.output : "";
    if (edgeType) {
      const contract = typeName(edgeType, "type node-contract");
      contract.title = node.kind === "action" ? `Takes ${edgeType}` : `Returns ${edgeType}`;
      kind.append(contract);
    }
    const name = el("div", "node-name");
    name.append(el("span", "node-label", node.label));
    if (node.kind === "action") name.append(el("span", "node-detail", `(${node.detail})`));
    if (node.effects.length > 0) {
      const effects = el("span", "node-effects", `! ${node.effects.length}`);
      effects.title = `Effects: ${node.effects.join(", ")}`;
      effects.setAttribute("aria-label", effects.title);
      name.append(effects);
    }
    head.append(kind, name);
    if (node.kind !== "trigger" && node.kind !== "source") {
      // Where a wire arrives: in the colour of what the node takes.
      const socket = el("span", "node-in");
      typed(socket, node.kind === "action" ? node.input : node.kind === "decision" ? node.detail : flow.output);
      box.append(socket);
    }
    head.title = node.kind === "source" ? "Not read as a step: shown as it is written, and changed only in the text." : node.label;
    head.addEventListener("pointerdown", event => this.grab(event, flow, node, box));
    keyed(head, "head", `${KINDS[node.kind]} ${node.label}${node.effects.length ? `. Effects: ${node.effects.join(", ")}` : ""}`, () => { this.keepFocus(); this.select(flow, node); });
    box.append(head);
    const set = pushed(flow, node), cases = rows(node);
    if (pushes(node)) {
      // The set the node pushes on; cases each have their own socket.
      const out = el("div", "node-out");
      typed(out, set);
      out.title = node.kind === "trigger" ? `What comes in: ${set}` : node.kind === "decision" ? `Decided over ${set}` : `What it gives: ${set}`;
      out.append(el("span", "node-out-word", node.kind === "trigger" ? "in" : node.kind === "decision" ? "over" : "out"), el("span", "node-out-set", set || "not said"));
      // One way on needs no number; several are counted, so the split is seen before its rows are read.
      if (cases.length > 1) {
        const count = el("span", "node-out-count", String(cases.length));
        count.title = `${cases.length} cases leave here`;
        out.append(count);
      }
      if (node.ports.some(port => !port.name && port.to)) out.append(el("span", "node-terminal"));
      box.append(out);
    }
    for (const port of cases) {
      const row = el("div", "node-port");
      typed(row, set);
      row.classList.toggle("open", port.open);
      row.classList.toggle("walked", walked !== null && walked.ports[node.id] === port.name);
      row.append(el("span", "node-port-name", port.name));
      if (port.open) row.append(el("span", "node-port-state", "open"));
      if (this.run) {
        // During a walk a case is an outcome to choose.
        row.classList.add("choice");
        row.title = `Go on with ${port.name}`;
        const choose = () => {
          this.run = { ...this.run, [node.id]: port.name };
          this.draw();
        };
        row.addEventListener("click", choose);
        keyed(row, `port ${port.name}`, row.title, choose);
      }
      if (this.run || this.host.locked()) {
        row.append(el("span", "node-terminal"));
      } else {
        const handle = el("span", "node-handle");
        handle.title = port.open ? `Wire ${port.name}: no case takes it yet` : `Wire ${port.name} to something else`;
        handle.addEventListener("pointerdown", event => this.pull(event, flow, node, port, handle));
        keyed(handle, `port ${port.name}`, handle.title, () => this.offer(handle, flow, node, port));
        row.append(handle);
      }
      box.append(row);
    }
    for (const note of node.notes) {
      const line = el("div", "node-note", note);
      line.title = note;
      box.append(line);
    }
    return box;
  }

  /** The strip under the canvas: the chosen node, what can be changed about it, or how the walk stands. */
  private drawFoot(flow: Workflow, walked: Walk | null): void {
    this.foot.replaceChildren();
    if (walked) {
      const waits = nodeOf(flow, walked.waits);
      const says = walked.result !== null ? `Ends in ${walked.result}.`
        : walked.open ? `Stops at ${nodeOf(flow, walked.nodes[walked.nodes.length - 1])?.label ?? "a node"}: no case takes ${walked.ports[walked.nodes[walked.nodes.length - 1]]}.`
        : waits ? (waits.kind === "trigger" ? `Choose what comes in to ${waits.label}.` : `Choose what ${waits.label} gives.`)
        : "Stops at a step that is not read.";
      const line = el("div", "canvas-walk", says);
      line.classList.toggle("done", walked.result !== null);
      line.classList.toggle("stuck", walked.open);
      this.foot.append(line);
      if (Object.keys(this.run ?? {}).length > 0) {
        this.foot.append(button("canvas-tool", "Again", "Forget the chosen outcomes", () => { this.run = {}; this.draw(); }));
      }
      return;
    }
    const node = nodeOf(flow, this.selected);
    if (!node) {
      this.foot.append(el("div", "canvas-hint", "Click a node to see its text. Pull the dot of a case onto a node, or click it, to wire it."));
      return;
    }
    const title = el("div", "canvas-about");
    title.append(el("span", "canvas-about-kind", KINDS[node.kind]), el("span", "canvas-about-label", node.label));
    this.foot.append(title);
    const locked = this.host.locked();
    if (node.kind === "action" && node.edit && !locked) {
      const current = this.found.actions.find(action => action.name === node.label || action.path === node.label);
      const argument = node.detail.split(" → ")[0];
      this.foot.append(
        this.row("Does", this.pick(node.label, () => [{
          title: "Function",
          items: this.found.actions.filter(action => action.path !== flow.path).map(action => ({
            label: action.name, hint: `${action.input} → ${action.output}`, chosen: action === current,
            pick: () => this.change(rewrite(node, `${action.name}(${argument})`), node.id),
          })),
        }])),
        this.row("Given", this.pick(argument || "nothing", () => [{
          title: "A name of this workflow",
          items: ["", ...flow.names].map(name => ({
            label: name || "nothing", chosen: name === argument,
            pick: () => this.change(rewrite(node, `${node.label}(${name})`), node.id),
          })),
        }])),
      );
      if (node.input || node.output) this.foot.append(this.contractRow(current, `${node.input} → ${node.output}${node.effects.length || current?.says_effects ? ` ! {${node.effects.join(", ")}}` : ""}`));
    } else if (node.kind === "decision" && node.edit && !locked) {
      this.foot.append(this.row("Over", this.pick(node.label, () => [{
        title: "A name of this workflow",
        items: flow.names.map(name => ({ label: name, chosen: name === node.label, pick: () => this.change(rewrite(node, name), node.id) })),
      }])), this.row("Of", el("span", "canvas-value", node.detail)));
    } else if (node.kind === "end" && node.edit && !locked) {
      this.foot.append(this.row("Gives", this.pick(node.label, () => [{
        title: `A member of ${flow.output}`,
        items: flow.results.map(result => ({ label: result, chosen: result === node.label, pick: () => this.change(rewrite(node, result), node.id) })),
      }])));
    } else if (node.kind === "trigger") {
      const own = this.found.actions.find(action => action.path === flow.path);
      this.foot.append(this.contractRow(own, `${flow.input} → ${flow.output}${own?.says_effects ? ` ! {${own.effects.join(", ")}}` : ""}`));
    } else if (node.kind === "source") {
      this.foot.append(el("span", "canvas-hint", "Not read as a step. It is shown as written and changed only in the text."));
    }
    if ((node.kind === "action" || node.kind === "decision") && node.step && !locked) this.foot.append(this.ownButton(flow, node));
    for (const note of node.notes) this.foot.append(el("div", "canvas-note", note));
  }

  private row(label: string, value: HTMLElement): HTMLElement {
    const field = el("label", "canvas-row");
    field.append(el("span", "canvas-row-label", label), value);
    return field;
  }

  /** A value that is chosen from a list: the page's own list, not the browser's. */
  private pick(value: string, groups: () => Group[]): HTMLElement {
    const made = button("canvas-pick", value, "", event => {
      event.preventDefault();
      this.menu(made, groups());
    });
    return made;
  }

  // ---- Lists and forms that open over the canvas ----

  private close(): void {
    // What opened it has the focus again, when the focus was in it.
    const back = this.popup?.contains(document.activeElement) ? this.from : null;
    this.popup?.remove();
    this.popup = null;
    if (back?.isConnected) back.focus({ preventScroll: true });
  }

  private open(anchor: HTMLElement, popup: HTMLElement): void {
    this.close();
    this.popup = popup;
    this.from = anchor;
    this.root.append(popup);
    const frame = this.root.getBoundingClientRect(), at = anchor.getBoundingClientRect();
    const width = popup.offsetWidth, height = popup.offsetHeight;
    const left = Math.max(4, Math.min(at.left - frame.left, frame.width - width - 4));
    // Under what was pressed, or over it when there is no room under it.
    const under = at.bottom - frame.top + 4;
    const top = under + height > frame.height - 4 ? Math.max(4, at.top - frame.top - height - 4) : under;
    popup.style.left = `${left}px`;
    popup.style.top = `${top}px`;
  }

  private menu(anchor: HTMLElement, groups: Group[]): void {
    const list = el("div", "canvas-menu");
    list.setAttribute("role", "menu");
    for (const group of groups.filter(group => group.items.length > 0)) {
      if (group.title) list.append(el("div", "canvas-menu-title", group.title));
      for (const item of group.items) {
        const row = button("canvas-menu-item", "", "", () => { this.keepFocus(); this.close(); item.pick(); });
        row.setAttribute("role", "menuitem");
        row.classList.toggle("chosen", item.chosen ?? false);
        row.append(el("span", "", item.label));
        if (item.hint) row.append(el("span", "canvas-menu-hint", item.hint));
        list.append(row);
      }
    }
    if (!list.firstChild) list.append(el("div", "canvas-menu-title", "Nothing to choose here yet."));
    // The arrows go through the list, around its ends.
    list.addEventListener("keydown", event => {
      if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
      event.preventDefault();
      const items = [...list.querySelectorAll<HTMLButtonElement>("button")], at = items.indexOf(document.activeElement as HTMLButtonElement);
      items[(at + (event.key === "ArrowDown" ? 1 : items.length - 1)) % items.length]?.focus({ preventScroll: true });
    });
    this.open(anchor, list);
    list.querySelector<HTMLButtonElement>("button")?.focus({ preventScroll: true });
  }

  private form(anchor: HTMLElement, title: string, fields: { label: string; value: string; hint: string }[], done: (values: string[]) => void, verb = "Add"): void {
    const form = el("form", "canvas-form");
    form.append(el("div", "canvas-menu-title", title));
    const inputs = fields.map(field => {
      const input = el("input");
      input.type = "text";
      input.value = field.value;
      input.placeholder = field.hint;
      input.spellcheck = false;
      input.autocomplete = "off";
      const row = el("label", "canvas-row");
      row.append(el("span", "canvas-row-label", field.label), input);
      form.append(row);
      return input;
    });
    const add = el("button", "canvas-add", verb);
    add.type = "submit";
    form.append(add);
    form.addEventListener("submit", event => {
      event.preventDefault();
      const values = inputs.map(input => input.value.trim());
      if (!values[0]) { inputs[0].focus(); return; }
      this.keepFocus();
      this.close();
      done(values);
    });
    this.open(anchor, form);
    inputs[0].focus({ preventScroll: true });
    inputs[0].select();
  }

  private askWorkflow(anchor: HTMLElement): void {
    this.form(anchor, "New workflow", [
      { label: "Name", value: "handle", hint: "handle" },
      { label: "Takes", value: "{received}", hint: "a set: Order, or {received}" },
      { label: "Gives", value: "done, failed", hint: "its results: done, failed" },
    ], ([name, takes, gives]) => {
      const text = this.host.text(), patch = newWorkflow(text, this.found, name, takes, gives);
      this.run = null;
      this.path = null;
      this.change(patch, null, patch.start + patch.text.length);
    });
  }

  private askAction(anchor: HTMLElement): void {
    this.form(anchor, "New action", [
      { label: "Name", value: "check", hint: "check" },
      { label: "Takes", value: this.flow()?.input ?? "{received}", hint: "a set: Order" },
      { label: "Gives", value: "ok, failed", hint: "what it can give: ok, failed" },
    ], ([name, takes, gives]) => this.change(newAction(this.host.text(), this.found, name, takes, gives), this.selected));
  }

  /** The contract of a function, changed where it is declared: what it takes, what it gives, the effects it says. */
  private askContract(anchor: HTMLElement, action: Action): void {
    this.form(anchor, `Contract of ${action.name}`, [
      { label: "Takes", value: action.input, hint: "a set: Order, or received, lost" },
      { label: "Gives", value: action.output, hint: "what it can give: ok, failed" },
      { label: "Touches", value: action.effects.join(", "), hint: "the effects it says: Bank, Post" },
    ], ([takes, gives, touches]) => this.change(recontract(action, takes, gives, touches), this.selected), "Change");
  }

  /** The way to make a step, with what follows it, a function of its own; when it cannot be one, the button says why. */
  private ownButton(flow: Workflow, node: FlowNode): HTMLElement {
    const probe = ownFunction(this.host.text(), this.found, flow, node, "step");
    const can = "Write this step, with what follows it, as a function of its own and call it here. Another case can then call the same function instead of holding a copy of the step.";
    const made = button("canvas-tool", "To function", "why" in probe ? probe.why : can, event => {
      this.form(event.currentTarget as HTMLElement, "A function of its own", [
        { label: "Name", value: fresh(this.found, `${node.label}Step`), hint: "what the function is called" },
      ], ([name]) => {
        const result = ownFunction(this.host.text(), this.found, flow, node, name);
        if ("patch" in result) this.change(result.patch, node.id);
      }, "Make");
    });
    made.disabled = "why" in probe;
    return made;
  }

  /** A row of the strip that shows a contract, with the way to change it. */
  private contractRow(action: Action | undefined, written: string): HTMLElement {
    const value = el("span", "canvas-value", written);
    if (!action?.contract || this.host.locked()) return this.row("Contract", value);
    const holder = el("span", "canvas-contract");
    holder.append(value, button("canvas-tool", "Change", `Change what ${action.name} takes, gives and touches, where it is declared`, event => this.askContract(event.currentTarget as HTMLElement, action)));
    return this.row("Contract", holder);
  }

  /** What a port can be wired to. */
  private offer(anchor: HTMLElement, flow: Workflow, node: FlowNode, port: Port): void {
    const text = this.host.text();
    // What an action is given: a name the workflow binds, or the member that came in.
    const argument = flow.names[0] ?? (node.kind === "trigger" && /^[A-Za-z_]\w*$/.test(port.name) ? port.name : "");
    const inside = (other: FlowNode): boolean => !!port.at && !!other.step && other.step.start <= port.at.start && port.at.end <= other.step.end;
    const groups: Group[] = [
      {
        title: `End with a member of ${flow.output}`,
        items: flow.results.map(result => ({ label: result, pick: () => this.rewire(node, port, () => result) })),
      },
      {
        title: "Do",
        items: this.found.actions.filter(action => action.path !== flow.path).map((action: Action) => ({
          label: action.name, hint: `${action.input} → ${action.output}`,
          pick: () => this.rewire(node, port, indent => actionStep(action, argument, indent)),
        })),
      },
      {
        title: "The same as",
        items: flow.nodes
          .filter(other => other.step && (other.kind === "action" || other.kind === "decision") && other.id !== port.to && other.id !== node.id && !inside(other))
          .map(other => ({ label: other.label, hint: other.id.slice(flow.path.length + 1), pick: () => this.rewire(node, port, indent => stepOf(text, other, indent)) })),
      },
    ];
    if (port.at) groups.push({ title: "", items: [{ label: "Leave open", hint: "takes the case out", pick: () => this.change(unwire(text, port), node.id) }] });
    this.menu(anchor, groups);
  }

  // ---- Changes ----

  private change(patch: Patch | null, select: string | null, caret?: number): void {
    if (!patch || this.host.locked()) return;
    this.close();
    this.pending = select;
    if (caret === undefined) this.hold = true;
    this.host.change(patch);
  }

  private rewire(node: FlowNode, port: Port, make: (indent: string) => string): void {
    const patch = wire(this.host.text(), node, port, make), under = `${node.id}/${port.name}`;
    if (!patch || this.host.locked()) return;
    // What stood behind this case is gone: the places it was dragged to go with it.
    const kept = Object.keys(this.moved).filter(id => id === under || id.startsWith(`${under}/`) || id.startsWith(`${under}#`));
    if (kept.length > 0) {
      for (const id of kept) delete this.moved[id];
      this.host.keep(this.movedKey, Object.keys(this.moved).length > 0 ? JSON.stringify(this.moved) : null);
    }
    this.change(patch, under);
  }

  private select(flow: Workflow, node: FlowNode): void {
    this.selected = node.id;
    this.path = flow.path;
    this.hold = true;
    this.host.reveal(node.start, node.kind === "trigger" ? node.start + node.label.length : node.end);
    // The page draws again when it shows the place; when it could not, the choice is still drawn.
    if (this.hold) {
      this.hold = false;
      this.draw();
    }
  }

  // ---- The pointer ----

  /** A press on a node: a click chooses it, a drag moves it. Moving is layout only. */
  private grab(event: PointerEvent, flow: Workflow, node: FlowNode, box: HTMLElement): void {
    if (event.button !== 0) return;
    event.preventDefault();
    const fromX = event.clientX, fromY = event.clientY, left = box.offsetLeft, top = box.offsetTop;
    let dragged = false;
    const move = (e: PointerEvent) => {
      const dx = e.clientX - fromX, dy = e.clientY - fromY;
      if (!dragged && Math.hypot(dx, dy) < 4) return;
      dragged = true;
      box.classList.add("dragged");
      // A way on the screen is a longer way on a sheet that is seen smaller.
      const x = Math.max(0, left + dx / this.zoom), y = Math.max(0, top + dy / this.zoom);
      this.moved[node.id] = [x, y];
      box.style.left = `${x}px`;
      box.style.top = `${y}px`;
      this.drawWires(flow, this.run ? walk(flow, this.run) : null);
    };
    const up = () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      if (!dragged) { this.select(flow, node); return; }
      this.host.keep(this.movedKey, JSON.stringify(this.moved));
      this.draw();
    };
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
  }

  /** A press on the dot of a case: a click lists what it can be wired to, a drag onto a node wires it to that node. */
  private pull(event: PointerEvent, flow: Workflow, node: FlowNode, port: Port, handle: HTMLElement): void {
    if (event.button !== 0) return;
    event.preventDefault();
    event.stopPropagation();
    const fromX = event.clientX, fromY = event.clientY;
    const sheet = this.sheet.getBoundingClientRect(), at = handle.getBoundingClientRect(), z = this.zoom;
    const ax = (at.left + at.width / 2 - sheet.left) / z, ay = (at.top + at.height / 2 - sheet.top) / z;
    let line: SVGPathElement | null = null, over: HTMLElement | null = null;
    const under = (e: PointerEvent): HTMLElement | null => {
      const hit = document.elementFromPoint(e.clientX, e.clientY)?.closest<HTMLElement>(".node") ?? null;
      const other = hit ? nodeOf(flow, hit.dataset.id ?? null) : undefined;
      return other && other.step && other.id !== node.id && other.kind !== "trigger" ? hit : null;
    };
    const move = (e: PointerEvent) => {
      if (!line && Math.hypot(e.clientX - fromX, e.clientY - fromY) < 4) return;
      if (!line) {
        line = document.createElementNS(SVG, "path");
        line.setAttribute("class", "wire pulled");
        this.wires.append(line);
      }
      const bx = (e.clientX - sheet.left) / z, by = (e.clientY - sheet.top) / z, bend = Math.max(24, Math.abs(bx - ax) / 2);
      line.setAttribute("d", `M${ax} ${ay}C${ax + bend} ${ay} ${bx - bend} ${by} ${bx} ${by}`);
      over?.classList.remove("target");
      over = under(e);
      over?.classList.add("target");
    };
    const up = (e: PointerEvent) => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      over?.classList.remove("target");
      if (!line) { this.offer(handle, flow, node, port); return; }
      line.remove();
      const other = nodeOf(flow, under(e)?.dataset.id ?? null);
      if (other) {
        const text = this.host.text();
        // An end is wired by its result; any other step is written again under this case.
        this.rewire(node, port, indent => (other.kind === "end" && other.edit ? text.slice(other.edit.start, other.edit.end) : stepOf(text, other, indent)));
      }
    };
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
  }

  /** A press on the empty canvas: a drag moves what is seen. */
  private pan(event: PointerEvent): void {
    if (event.button !== 0) return;
    const fromX = event.clientX, fromY = event.clientY, left = this.field.scrollLeft, top = this.field.scrollTop;
    const move = (e: PointerEvent) => {
      this.field.scrollLeft = left - (e.clientX - fromX);
      this.field.scrollTop = top - (e.clientY - fromY);
    };
    const up = () => {
      window.removeEventListener("pointermove", move);
      window.removeEventListener("pointerup", up);
      this.field.classList.remove("panning");
    };
    this.field.classList.add("panning");
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
  }
}
