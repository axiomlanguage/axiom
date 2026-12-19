/** Draw a measured diagram. No edits to the source and no evaluation here. */
import { flowPlaces } from "./flow-places.js";
import { glyph, scale } from "./flow-view.js";
import type { FlowNode, Place, Port, Workflow } from "./workflow.js";
import type { Simulation } from "./flow-test.js";

const SVG = "http://www.w3.org/2000/svg";
export function make<K extends keyof HTMLElementTagNameMap>(tag: K, cls: string, text = "") {
  const element = document.createElement(tag);
  element.className = cls;
  element.textContent = text;
  return element;
}

export function button(text: string, title: string, fn: () => void, cls = "flow-control") {
  const control = make("button", cls, text);
  control.type = "button";
  control.title = title;
  control.addEventListener("click", fn);
  return control;
}

function place(box: HTMLElement, at: Place) {
  Object.assign(box.style, { left: at.x + "px", top: at.y + "px", width: at.width + "px", height: at.height + "px" });
}

function icon(node: FlowNode) {
  const svg = document.createElementNS(SVG, "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(SVG, "path");
  path.setAttribute("d", glyph(node.kind));
  svg.append(path);
  return svg;
}

type Hooks = {
  select: (node: FlowNode, branch?: Port) => void;
  edit: (node: FlowNode) => void;
  reply: (id: string, outcome: string) => void;
};

/** A line leaves the bottom of the step, forks, then points to its child. */
function connect(svg: SVGSVGElement, from: Place, to: Place, taken: boolean) {
  const x = from.x + from.width / 2, y = from.y + from.height;
  const target = to.x + to.width / 2, bottom = to.y - 4;
  const path = document.createElementNS(SVG, "path");
  const r = Math.min(8, Math.abs(x - target) / 2), bend = Math.sign(target - x) * r;
  const fork = y + 15;
  path.setAttribute("d", "M" + x + " " + y + "V" + (fork - r)
    + "Q" + x + " " + fork + " " + (x + bend) + " " + fork + "H" + (target - bend)
    + "Q" + target + " " + fork + " " + target + " " + (fork + r) + "V" + bottom
    + "m-3 -4 3 4 3 -4");
  if (taken) path.classList.add("taken");
  svg.append(path);
}

export class FlowGraph {
  readonly root = make("div", "flow-viewport");
  private frame = make("div", "flow-frame");
  private sheet = make("div", "flow-diagram");
  private zoom = 0;
  private width = 0;
  private height = 0;
  private active = "";
  private resize = new ResizeObserver(() => this.size());

  constructor(private hooks: Hooks) {
    this.frame.append(this.sheet);
    this.root.append(this.frame);
    this.resize.observe(this.root);
    this.root.addEventListener("wheel", event => {
      if (!event.ctrlKey && !event.metaKey) return;
      event.preventDefault();
      this.adjust(event.deltaY > 0 ? -0.1 : 0.1);
    }, { passive: false });
  }

  adjust(delta: number) {
    this.zoom = delta === 0 ? 0 : Number(this.sheet.dataset.scale || 1) + delta;
    this.size();
    if (!delta) this.root.scrollTo(0, 0);
  }

  private size() {
    if (!this.width || !this.root.clientWidth) return;
    const z = scale({ wide: this.root.clientWidth - 6, high: this.root.clientHeight - 6,
      width: this.width, height: this.height, zoom: this.zoom });
    this.sheet.dataset.scale = String(z);
    this.sheet.style.transform = "scale(" + z + ")";
    this.frame.style.width = Math.ceil(this.width * z) + "px";
    this.frame.style.height = Math.ceil(this.height * z) + "px";
  }

  draw(flow: Workflow, selected: string, test: Simulation | null) {
    // A returned call has a synthetic end spanning that very same call.
    // Show it once. Its outputs and the simulated reply stay on the action.
    const returns = new Set(flow.nodes.filter(n => n.kind === "end" && !n.step && !n.edit).map(n => n.id));
    const nodes = flow.nodes.filter(n => !returns.has(n.id)).map(n => ({
      ...n, ports: n.ports.filter(p => !p.to || !returns.has(p.to)),
    }));
    const { places, outlets, width, height } = flowPlaces({ ...flow, nodes });
    this.width = width;
    this.height = height;
    const svg = document.createElementNS(SVG, "svg");
    svg.setAttribute("width", String(width));
    svg.setAttribute("height", String(height));
    svg.setAttribute("aria-hidden", "true");
    this.sheet.style.width = width + "px";
    this.sheet.style.height = height + "px";
    this.sheet.replaceChildren(svg);
    this.sheet.toggleAttribute("data-tested", !!test?.nodes.length);
    const active = new Set(test?.nodes);
    const final = test?.nodes.at(-1) ?? selected;
    const tip = returns.has(final) ? test?.nodes.at(-2) ?? selected : final;
    let target: HTMLElement | undefined;
    const entry = places.get(flow.path);
    if (entry) {
      const stem = document.createElementNS(SVG, "path");
      stem.setAttribute("d", "M" + (entry.x + entry.width / 2) + " 0V" + entry.y);
      if (active.has(flow.path)) stem.classList.add("taken");
      svg.append(stem);
    }
    for (const node of nodes) {
      const here = places.get(node.id)!;
      const title = node.label + (node.detail ? " · " + node.detail : "");
      const picked = button("", [title, ...node.notes].join("\n"), () => this.hooks.select(node), "flow-node");
      picked.dataset.kind = node.kind;
      picked.classList.toggle("current", node.id === selected);
      picked.classList.toggle("taken", active.has(node.id));
      picked.classList.toggle("pending", test?.waits === node.id);
      picked.setAttribute("aria-label", node.kind + " " + node.label);
      picked.setAttribute("aria-pressed", String(node.id === selected));
      const name = node.kind === "end" && test?.result && node.id === tip ? test.result : node.label;
      picked.append(icon(node), make("span", "flow-name", name));
      if (node.notes.length) picked.append(make("span", "flow-note", "!"));
      place(picked, here);
      this.sheet.append(picked);
      if (node.id === tip) target = picked;
      for (const branch of node.ports) {
        const dest = outlets.get(branch) ?? places.get(branch.to!);
        if (!dest) continue;
        const taken = test?.ports[node.id] === branch.name;
        connect(svg, here, dest, taken);
        if (outlets.has(branch)) {
          const empty = button("+ Case", "Open this missing case in the wiring editor", () => this.hooks.edit(node), "flow-node open");
          empty.setAttribute("aria-label", "Open case " + branch.name);
          place(empty, dest);
          this.sheet.append(empty);
        }
        if (!branch.name) continue;
        const responds = test?.waits === node.id && !branch.name.includes(" in ");
        const label = button(branch.name, (responds ? "Use sample reply " : "Show case ") + branch.name, () => {
          if (responds) this.hooks.reply(node.id, branch.name);
          else this.hooks.select(node, branch);
        }, "flow-label");
        label.classList.toggle("taken", taken);
        label.classList.toggle("answer", responds);
        label.style.left = dest.x + dest.width / 2 + "px";
        label.style.top = dest.y - 26 + "px";
        this.sheet.append(label);
      }
    }
    this.size();
    if (this.active !== tip && target) {
      const view = this.root.getBoundingClientRect(), node = target.getBoundingClientRect();
      if (view.width && (node.left < view.left || node.right > view.right || node.bottom > view.bottom || node.top < view.top)) {
        this.root.scrollBy(node.left + node.width / 2 - view.left - view.width / 2, node.top - view.top - view.height / 2 + node.height / 2);
      }
    }
    this.active = tip;
  }
}
