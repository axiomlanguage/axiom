/**
 * The solids of a text, drawn (web/src/solid.ts says how a solid is asked).
 *
 * One picture, drawn by the graphics card only when something changed: the
 * text, the view, the size of the panel or what is lit. While the view moves
 * and a picture takes too long, the next one is drawn with fewer points (and,
 * with far fewer, without shadows); when the view rests it is drawn fine. Dragging turns the
 * solid, dragging with Shift (or the middle button) moves it, the wheel comes
 * nearer, a double click shows the whole again. A click on a face selects the
 * text of the shape it belongs to; the caret in the text of a part lights the
 * faces of that part.
 *
 * No library: a WebGL context, one triangle that covers the picture, and the
 * shader of the solid.
 */
import { HALF, LIGHTS, LIT, MATERIALS, cast, dimensionOf, frame, litOf, parameterAt, program, projectPoint, rayAt, shownOf, sized, solidAt, whole, type Node, type Parameter, type Program, type Solid, type Solids, type Vec, type View } from "./solid.js";

export interface Hooks {
  /** Selects a part of the stored text. */
  reveal(start: number, end: number): void;
  /**
   * What the view points at in the text, each time it changes: the part that
   * is lit (its whole text) and the parameter that is measured, if any. The
   * text may mark them; `hover` says it comes from the pointer over the picture.
   */
  mark?(focus: Focus): void;
}

export interface Focus {
  part: { start: number; end: number } | null;
  parameter: { start: number; end: number } | null;
  hover: boolean;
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

const VERTEX = "attribute vec2 corner; void main() { gl_Position = vec4(corner, 0.0, 1.0); }";
const NAMES = ["eye", "right", "up", "fwd", "ground", "ink", "accent", "low", "high", "res", "spread", "pixel", "far", "reach", "shadows", "u", "lit", "skin", "feel", "lamp", "hue"] as const;
/** The places of a shader's list that are not sizes of the solid: what a graphics card has to take besides them. */
const OTHER = 64;
type Places = Record<(typeof NAMES)[number], WebGLUniformLocation | null>;
interface Built { program: WebGLProgram; places: Places }

/** How many shaders are kept: a text that is being written builds a solid in many ways. */
const KEPT = 6;
const clamp = (n: number, low: number, high: number) => Math.min(high, Math.max(low, n));
const unit = (v: Vec): Vec => { const n = Math.hypot(v[0], v[1], v[2]) || 1; return [v[0] / n, v[1] / n, v[2] / n]; };
/** A colour as the screen says it, the way light adds up. */
const light = (c: Vec): Vec => c.map(n => Math.pow(Math.max(0, n), 2.2)) as Vec;

export class Model {
  private readonly tabs = el("div", "canvas-tabs");
  private readonly whole = el("button", "canvas-tool", "Fit");
  private readonly stage = el("div", "model-stage");
  private readonly picture = el("canvas", "model-picture");
  private readonly axes = svg("svg", "model-axes");
  private readonly measure = svg("svg", "model-measure");
  private readonly guide = svg("line", "model-guide");
  private readonly endpoints = [svg("circle", "model-point"), svg("circle", "model-point")];
  private readonly label = svg("text", "model-label");
  private readonly foot = el("div", "model-foot");
  private readonly empty = el("p", "model-empty");
  private readonly gl: WebGLRenderingContext | null;
  private readonly built = new Map<string, Built | null>();
  private found: Solids = { solids: [], sources: [] };
  private shown: Solid | undefined;
  private chosen: string | null = null;
  private lit: number[] = [];
  private selected: Solid | undefined;
  private parameter: Parameter | undefined;
  /** The shape under the pointer, as a place in `sources`, while it rests over the picture. */
  private hovered: number | null = null;
  /** A parameter button of the foot under the pointer: measured instead of the one at the caret. */
  private pointed: Parameter | undefined;
  private caret = -1;
  private told = "";
  private readonly observer: ResizeObserver;
  private disposed = false;
  /** The view of each solid, the box and the picture it was fitted to, and whether a person moved it. */
  private readonly views = new Map<string, { view: View; box: string; shape: number; held: boolean }>();
  private asked = false;
  /** While the view moves the picture is drawn with fewer points. */
  private moving = false;
  private settle = 0;
  /** How many of the points of the picture are drawn while it moves, along one side: fewer when a picture took long. */
  private coarse = 1;
  private last = 0;
  /** The shader's text of a tree and what its shapes wear, written once. */
  private readonly written = new WeakMap<Node, Map<string, Program>>();
  /** The colours of the page, asked again when the picture rests. */
  private colours: { ground: Vec; ink: Vec; accent: Vec } | null = null;
  /** How long a list of sizes this graphics card takes. */
  private readonly room: number;

  constructor(private readonly host: HTMLElement, private readonly hooks: Hooks) {
    const bar = el("div", "canvas-bar");
    this.whole.type = "button";
    this.whole.title = "Show the whole solid (double click)";
    bar.append(this.tabs, this.whole);
    this.picture.tabIndex = 0;
    this.picture.setAttribute("role", "img");
    for (const axis of "xyz") {
      const line = svg("line", `model-axis model-axis-${axis}`), name = svg("text", `model-axis-name model-axis-${axis}`);
      name.textContent = axis;
      this.axes.append(line, name);
    }
    this.axes.setAttribute("viewBox", "-32 -32 64 64");
    this.axes.setAttribute("aria-hidden", "true");
    this.measure.setAttribute("aria-hidden", "true");
    for (const end of this.endpoints) end.setAttribute("r", "3");
    this.measure.append(this.guide, ...this.endpoints, this.label);
    this.stage.append(this.picture, this.axes, this.measure, this.empty);
    host.append(bar, this.stage, this.foot);
    this.gl = this.picture.getContext("webgl", { antialias: false, alpha: false });
    if (this.gl) {
      const gl = this.gl;
      gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
      // One triangle that covers the picture.
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    }
    this.room = this.gl ? (this.gl.getParameter(this.gl.MAX_FRAGMENT_UNIFORM_VECTORS) as number) - OTHER : 0;
    this.whole.addEventListener("click", () => { this.fit(); });
    this.picture.addEventListener("dblclick", () => { this.fit(); });
    this.wirePointer();
    this.wireKeys();
    this.observer = new ResizeObserver(() => this.ask());
    this.observer.observe(this.stage);
  }

  dispose(): void {
    this.disposed = true;
    this.observer.disconnect();
    clearTimeout(this.settle);
    this.gl?.getExtension("WEBGL_lose_context")?.loseContext();
  }

  /** The active main-view solid, including a manual tab selection. */
  get displayedPath(): string | undefined { return this.shown?.path; }

  /** Shows the solids of a text; `caret` is the place of the caret in it, -1 for none. */
  show(found: Solids, caret: number): void {
    if (found !== this.found) { this.hovered = null; this.pointed = undefined; }
    this.found = found;
    this.caret = caret;
    const shown = shownOf(found, this.chosen);
    if (shown?.path !== this.chosen) this.chosen = null;
    this.shown = shown;
    this.focus();
    this.drawTabs();
    this.drawFoot();
    this.ask();
  }

  /** What is lit: the shape under the pointer, else the part at the caret. */
  private focus(): void {
    const found = this.found, shown = this.shown, id = this.hovered;
    const source = id === null ? undefined : found.sources[id];
    const under = id !== null && source && shown?.ids.includes(id) ? found.solids.find(s => s.start === source.start) : undefined;
    if (under && id !== null) {
      this.lit = [id];
      this.selected = under;
      this.parameter = undefined;
    } else {
      this.lit = litOf(found, shown, this.caret);
      const here = solidAt(found, this.caret);
      this.selected = here && (here === shown || this.lit.length > 0) ? here : undefined;
      this.parameter = parameterAt(this.selected, this.caret);
    }
    if (this.pointed && this.selected?.parameters?.includes(this.pointed)) this.parameter = this.pointed;
    this.picture.toggleAttribute("data-over", !!under);
    const part = this.selected && this.lit.length ? { start: this.selected.start, end: this.selected.to } : null;
    const parameter = this.parameter ? { start: this.parameter.start, end: this.parameter.end } : null;
    const focus: Focus = { part, parameter, hover: !!under };
    const said = JSON.stringify(focus);
    if (said !== this.told) { this.told = said; this.hooks.mark?.(focus); }
  }

  /** The shape under the pointer changed (null: none). */
  private hover(id: number | null): void {
    if (id === this.hovered) return;
    this.hovered = id;
    this.focus();
    this.drawFoot();
    this.ask();
  }

  private drawTabs(): void {
    this.tabs.replaceChildren(...this.found.solids.map(solid => {
      const tab = el("button", "canvas-tab", solid.name);
      tab.type = "button";
      tab.title = `${solid.made === "set" ? "Solid" : solid.made} ${solid.path}`;
      tab.setAttribute("aria-pressed", String(solid === this.shown));
      tab.addEventListener("click", () => {
        this.chosen = solid.path;
        this.show(this.found, -1);
        this.hooks.reveal(solid.start, solid.start);
      });
      return tab;
    }));
    // The row of names is moved, never the page it stands in (scrollIntoView moves every scroller above it).
    const chosen = this.tabs.querySelector<HTMLElement>('[aria-pressed="true"]');
    if (chosen) {
      const row = this.tabs.getBoundingClientRect(), one = chosen.getBoundingClientRect();
      if (one.left < row.left) this.tabs.scrollLeft += one.left - row.left;
      else if (one.right > row.right) this.tabs.scrollLeft += one.right - row.right;
    }
  }

  private drawFoot(): void {
    const solid = this.shown, parts: HTMLElement[] = [];
    if (solid) {
      parts.push(el("span", "model-name", solid.name));
      const size = sized(solid);
      if (size) parts.push(el("span", "model-size", `${size} mm`));
      const part = this.selected;
      if (part && part.made !== "set") {
        if (part !== solid) parts.push(el("span", "model-selected", part.name));
        const fields = el("div", "model-parameters");
        for (const field of part.parameters ?? []) {
          const button = el("button", "model-parameter", `${field.name} · ${field.shown}`);
          button.type = "button";
          button.setAttribute("aria-pressed", String(field === this.parameter));
          button.title = `Select ${part.name}.${field.name} in the source`;
          button.addEventListener("click", () => this.hooks.reveal(field.start, field.end));
          // Pointing at a parameter measures it in the picture and marks its line in the text.
          button.addEventListener("pointerenter", () => { this.pointed = field; this.focus(); this.ask(); });
          button.addEventListener("pointerleave", () => { if (this.pointed === field) { this.pointed = undefined; this.focus(); this.ask(); } });
          fields.append(button);
        }
        if (fields.childElementCount) parts.push(fields);
      }
      for (const note of solid.notes) parts.push(el("span", "model-note", note));
    }
    this.foot.replaceChildren(...parts);
    this.picture.setAttribute("aria-label", solid ? `The solid ${solid.name}${sized(solid) ? `, ${sized(solid)} millimetres` : ""}` : "No solid");
  }

  /** The view of the shown solid: the one it had, fitted again when the solid stands in another box. */
  private view(): View | null {
    const solid = this.shown;
    if (!solid?.tree || !solid.low || !solid.high) return null;
    const box = `${solid.low} ${solid.high}`, had = this.views.get(solid.path);
    const shape = Math.round(100 * this.stage.clientWidth / Math.max(1, this.stage.clientHeight)) / 100 || 1;
    // A view a person moved stays when the panel changes; one nobody touched follows the panel.
    if (had && had.box === box && (had.held || had.shape === shape)) return had.view;
    const view = whole(solid.low, solid.high, shape);
    // What a person turned to stays; only where the solid is and how far away it is follow the solid.
    if (had) { view.around = had.view.around; view.above = had.view.above; }
    this.views.set(solid.path, { view, box, shape, held: false });
    return view;
  }

  private reach(): number {
    const solid = this.shown;
    if (!solid?.low || !solid.high) return 1;
    return Math.max(1e-6, Math.hypot(solid.high[0] - solid.low[0], solid.high[1] - solid.low[1], solid.high[2] - solid.low[2]) / 2);
  }

  private fit(): void {
    if (this.shown) this.views.delete(this.shown.path);
    this.ask();
  }

  private ask(): void {
    if (this.asked) return;
    this.asked = true;
    requestAnimationFrame(() => { this.asked = false; this.draw(); });
  }

  /** The view was moved: drawn coarse at once and fine when it rests. */
  private moved(): void {
    const had = this.shown ? this.views.get(this.shown.path) : undefined;
    if (had) had.held = true;
    this.moving = true;
    clearTimeout(this.settle);
    this.settle = window.setTimeout(() => { this.moving = false; this.ask(); }, 140);
    this.ask();
  }

  private say(text: string): void {
    this.empty.textContent = text;
    this.stage.toggleAttribute("data-empty", text !== "");
  }

  /** The shader of a solid, built once for each way a solid is built. */
  private build(source: string): Built | null {
    const gl = this.gl!, had = this.built.get(source);
    if (had !== undefined) { this.built.delete(source); this.built.set(source, had); return had; }
    const made = gl.createProgram();
    let ok = made !== null;
    for (const [kind, text] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, source]] as const) {
      const shader = gl.createShader(kind);
      if (!shader || !made) { ok = false; break; }
      gl.shaderSource(shader, text);
      gl.compileShader(shader);
      ok = ok && gl.getShaderParameter(shader, gl.COMPILE_STATUS) === true;
      gl.attachShader(made, shader);
      gl.deleteShader(shader);
    }
    let built: Built | null = null;
    if (ok && made) {
      gl.bindAttribLocation(made, 0, "corner");
      gl.linkProgram(made);
      if (gl.getProgramParameter(made, gl.LINK_STATUS) === true) {
        const places = {} as Places;
        for (const name of NAMES) places[name] = gl.getUniformLocation(made, name);
        built = { program: made, places };
      }
    }
    if (!built && made) gl.deleteProgram(made);
    this.built.set(source, built);
    // The oldest goes when there are too many.
    for (const [key, old] of this.built) {
      if (this.built.size <= KEPT) break;
      if (old) gl.deleteProgram(old.program);
      this.built.delete(key);
    }
    return built;
  }

  /** A colour of the page, as three parts from 0 to 1. */
  private colour(name: string): Vec {
    const probe = el("i", "");
    probe.style.color = `var(${name})`;
    this.host.append(probe);
    const said = getComputedStyle(probe).color;
    probe.remove();
    const parts = (said.match(/-?[\d.]+/g) ?? []).map(Number);
    // `rgb(…)` counts to 255, `color(srgb …)` to 1.
    const scale = said.startsWith("rgb") ? 255 : 1;
    return [(parts[0] ?? 0) / scale, (parts[1] ?? 0) / scale, (parts[2] ?? 0) / scale];
  }

  /** The shader of a tree, written once for what its shapes wear and for how much care is taken (web/src/solid.ts, `program`). */
  private write(tree: Node, wear: number[], care: number, written = false): Program {
    const key = `${care} ${written} ${wear.join(",")}`;
    let had = this.written.get(tree);
    if (!had) this.written.set(tree, had = new Map());
    let made = had.get(key);
    if (!made) had.set(key, made = program(tree, wear, care, written));
    return made;
  }

  /** The shader with the most care this graphics card has room for and builds. */
  private shader(tree: Node, wear: number[]): { made: Program; built: Built } | null {
    for (let care = 2; care >= 0; care--) {
      const made = this.write(tree, wear, care);
      if (care > 0 && made.values.length / 4 > this.room) continue;
      const built = this.build(made.source);
      if (built) return { made, built };
    }
    // More sizes than the list takes: they are written into the text of the shader.
    const made = this.write(tree, wear, 2, true), built = this.build(made.source);
    return built ? { made, built } : null;
  }

  /** What the shapes of the shown solid wear: for each shape a place among the materials of this picture, and those materials. */
  private worn(solid: Solid): { wear: number[]; skin: Float32Array; feel: Float32Array } {
    const all = this.found.materials ?? [], places = new Map<number, number>();
    const wear: number[] = this.found.sources.map(() => -1);
    const skin = new Float32Array(MATERIALS * 4), feel = new Float32Array(MATERIALS * 4);
    for (const id of solid.ids) {
      const named = this.found.sources[id]?.material, material = named == null ? undefined : all[named];
      if (named == null || !material) continue;
      let at = places.get(named);
      if (at === undefined) {
        // More materials than one picture takes are drawn as the plain face.
        if (places.size >= MATERIALS) continue;
        at = places.size;
        places.set(named, at);
        skin.set([...(material.colour ?? [0, 0, 0]), material.metal], at * 4);
        feel.set([material.rough, material.glow, material.colour ? 1 : 0, 0], at * 4);
      }
      wear[id] = at;
    }
    return { wear, skin, feel };
  }

  /**
   * The lights of the picture: those of the text, each shining at the middle
   * of the solid; without one, a light from over the left shoulder of whoever
   * looks, so a face is read from every side, and a weak one from the right.
   */
  private lamps(solid: Solid, right: Vec, up: Vec, fwd: Vec): { lamp: Float32Array; hue: Float32Array } {
    const lamp = new Float32Array(LIGHTS * 4), hue = new Float32Array(LIGHTS * 3);
    const said = (this.found.lights ?? []).filter(one => one.strength > 0).slice(0, LIGHTS);
    const middle = solid.low && solid.high ? solid.low.map((n, i) => (n + solid.high![i]) / 2) : [0, 0, 0];
    if (said.length) said.forEach((one, i) => {
      lamp.set([...unit(one.from.map((n, axis) => n - middle[axis]) as Vec), one.strength], i * 4);
      hue.set(light(one.colour), i * 3);
    });
    else {
      const mixed = (r: number, u: number, f: number): Vec => unit([0, 1, 2].map(i => right[i] * r + up[i] * u + fwd[i] * f) as Vec);
      lamp.set([...mixed(-0.45, 0.75, -0.5), 0.62], 0); hue.set([1, 1, 1], 0);
      lamp.set([...mixed(0.8, 0.1, -0.35), 0.1], 4); hue.set([1, 1, 1], 3);
    }
    return { lamp, hue };
  }

  private draw(): void {
    const wide = this.stage.clientWidth, high = this.stage.clientHeight;
    if (this.disposed || !wide || !high) return;
    const solid = this.shown, view = this.view();
    if (!solid) { this.say("No solid in this text. A Box, a Cylinder, a Ball or a Cone is one."); return; }
    if (!solid.tree || !view) { this.say(`${solid.name} cannot be drawn yet.`); return; }
    const gl = this.gl;
    if (!gl) { this.say("This browser draws no solids (WebGL is not there)."); return; }
    const worn = this.worn(solid);
    const { made, built } = this.shader(solid.tree, worn.wear) ?? { made: null, built: null };
    if (!made || !built) { this.say(`${solid.name} is made of more than this graphics card takes in one picture.`); return; }
    this.say("");
    // A picture that took long while the view moves is drawn with fewer points the next time, a quick one with more.
    const now = performance.now(), took = now - this.last;
    this.last = now;
    if (this.moving && took < 250) this.coarse = clamp(this.coarse * (took > 34 ? 0.8 : took < 20 ? 1.08 : 1), 0.15, 1);
    const fine = Math.min(window.devicePixelRatio || 1, 2) * (this.moving ? this.coarse : 1);
    const w = Math.max(1, Math.round(wide * fine)), h = Math.max(1, Math.round(high * fine));
    if (this.picture.width !== w || this.picture.height !== h) { this.picture.width = w; this.picture.height = h; }
    gl.viewport(0, 0, w, h);
    gl.useProgram(built.program);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    const { eye, right, up, fwd } = frame(view), at = built.places, reach = this.reach();
    gl.uniform3fv(at.eye, eye); gl.uniform3fv(at.right, right); gl.uniform3fv(at.up, up); gl.uniform3fv(at.fwd, fwd);
    // Asking the page for a colour lays the page out again: not while the view moves.
    if (!this.colours || !this.moving) this.colours = { ground: this.colour("--card"), ink: this.colour("--fg"), accent: this.colour("--model-accent, var(--c-set)") };
    gl.uniform3fv(at.ground, this.colours.ground); gl.uniform3fv(at.ink, this.colours.ink); gl.uniform3fv(at.accent, this.colours.accent);
    // The ray is walked inside the box of the solid, a little wider than it.
    gl.uniform3fv(at.low, solid.low!.map(n => n - reach * 0.01)); gl.uniform3fv(at.high, solid.high!.map(n => n + reach * 0.01));
    // A picture drawn with few points to keep up is drawn without shadows too.
    gl.uniform1f(at.shadows, this.moving && this.coarse < 0.6 ? 0 : 1);
    gl.uniform4fv(at.skin, worn.skin); gl.uniform4fv(at.feel, worn.feel);
    const lamps = this.lamps(solid, right, up, fwd);
    gl.uniform4fv(at.lamp, lamps.lamp); gl.uniform3fv(at.hue, lamps.hue);
    gl.uniform2f(at.res, w, h);
    gl.uniform1f(at.spread, Math.tan(HALF));
    gl.uniform1f(at.pixel, Math.tan(HALF) / h);
    gl.uniform1f(at.far, view.away + reach * 3);
    gl.uniform1f(at.reach, reach);
    gl.uniform4fv(at.u, made.values);
    gl.uniform1fv(at.lit, Array.from({ length: LIT }, (_, i) => this.lit[i] ?? -1));
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    this.drawAxes(right, up);
    this.drawMeasure(view, wide, high);
  }

  private drawMeasure(view: View, width: number, height: number): void {
    const tree = this.shown?.tree, id = this.lit[0], field = this.parameter;
    const ends = tree && field && id !== undefined ? dimensionOf(tree, id, field.name) : null;
    const from = ends && projectPoint(view, ends[0], width, height);
    const to = ends && projectPoint(view, ends[1], width, height);
    this.measure.classList.toggle("visible", !!from && !!to);
    if (!from || !to || !ends || !field) return;
    // The label says the parameter and the length it drives, also when the text names another value.
    const length = Math.round(Math.hypot(...ends[1].map((n, i) => n - ends[0][i])) * 100) / 100;
    this.label.textContent = field.number === null ? `${field.name} = ${field.shown} = ${length}` : `${field.name} = ${field.shown}`;
    const mx = (from[0] + to[0]) / 2, my = (from[1] + to[1]) / 2;
    // Beside the line, away from it, and kept inside the picture.
    const dx = to[0] - from[0], dy = to[1] - from[1], n = Math.hypot(dx, dy) || 1;
    let ox = -dy / n * 14, oy = dx / n * 14;
    if (oy > 0) { ox = -ox; oy = -oy; }
    const lx = clamp(mx + ox, 8, width - 8), ly = clamp(my + oy, 16, height - 8);
    this.label.setAttribute("x", String(lx));
    this.label.setAttribute("y", String(ly));
    this.label.setAttribute("text-anchor", lx < width * 0.25 ? "start" : lx > width * 0.75 ? "end" : "middle");
    this.measure.setAttribute("viewBox", `0 0 ${width} ${height}`);
    this.guide.setAttribute("x1", String(from[0]));
    this.guide.setAttribute("y1", String(from[1]));
    this.guide.setAttribute("x2", String(to[0]));
    this.guide.setAttribute("y2", String(to[1]));
    [from, to].forEach(([x, y], i) => {
      this.endpoints[i].setAttribute("cx", String(x));
      this.endpoints[i].setAttribute("cy", String(y));
    });
  }

  /** The three directions of space as the view sees them, in the corner of the picture. */
  private drawAxes(right: Vec, up: Vec): void {
    const lines = this.axes.querySelectorAll("line"), names = this.axes.querySelectorAll("text");
    for (let axis = 0; axis < 3; axis++) {
      const x = right[axis] * 22, y = -up[axis] * 22;
      lines[axis].setAttribute("x2", x.toFixed(1)); lines[axis].setAttribute("y2", y.toFixed(1));
      names[axis].setAttribute("x", (x * 1.3).toFixed(1)); names[axis].setAttribute("y", (y * 1.3 + 3).toFixed(1));
    }
  }

  /** The ray through a place of the page. */
  private rayOf(view: View, clientX: number, clientY: number): { eye: Vec; ray: Vec } {
    const box = this.picture.getBoundingClientRect();
    const y = 1 - 2 * (clientY - box.top) / box.height, x = (2 * (clientX - box.left) / box.width - 1) * box.width / box.height;
    return rayAt(view, x, y);
  }

  private wirePointer(): void {
    let from: { x: number; y: number; far: number; pan: boolean } | null = null;
    this.picture.addEventListener("pointerdown", event => {
      if (!this.view()) return;
      from = { x: event.clientX, y: event.clientY, far: 0, pan: event.shiftKey || event.button === 1 };
      this.picture.setPointerCapture(event.pointerId);
      this.picture.focus({ preventScroll: true });
      event.preventDefault();
    });
    // Over the picture with a mouse or a pen, the shape under the pointer is lit and its text marked.
    let asking = 0, at = { x: 0, y: 0 };
    const look = () => {
      asking = 0;
      const view = this.view(), solid = this.shown;
      if (from || !view || !solid?.tree) return;
      const { eye, ray } = this.rayOf(view, at.x, at.y);
      const hit = cast(solid.tree, eye, ray, view.away + this.reach() * 3, solid.low && solid.high ? [solid.low, solid.high] : null);
      this.hover(hit && this.found.sources[hit.id] ? hit.id : null);
    };
    this.picture.addEventListener("pointerleave", () => { if (!from) this.hover(null); });
    this.picture.addEventListener("pointermove", event => {
      const view = this.view();
      if (!from && event.pointerType !== "touch") {
        at = { x: event.clientX, y: event.clientY };
        if (!asking) asking = requestAnimationFrame(look);
      }
      if (!from || !view) return;
      const dx = event.clientX - from.x, dy = event.clientY - from.y;
      from.x = event.clientX; from.y = event.clientY; from.far += Math.abs(dx) + Math.abs(dy);
      if (from.pan) this.pan(view, dx, dy);
      else { view.around -= dx * 0.008; view.above = clamp(view.above + dy * 0.008, -1.55, 1.55); }
      this.moved();
    });
    const done = (event: PointerEvent) => {
      const was = from, view = this.view(), solid = this.shown;
      from = null;
      if (!was || was.far > 4 || !view || !solid?.tree || event.type !== "pointerup") return;
      // A click: the shape under it is selected in the text.
      const { eye, ray } = this.rayOf(view, event.clientX, event.clientY);
      const hit = cast(solid.tree, eye, ray, view.away + this.reach() * 3, solid.low && solid.high ? [solid.low, solid.high] : null), source = hit ? this.found.sources[hit.id] : undefined;
      // A tap has no hover: what it selects stays lit by the caret it leaves in the part.
      this.hovered = null;
      if (source) this.hooks.reveal(source.start, source.end);
      else this.focus();
    };
    this.picture.addEventListener("pointerup", done);
    this.picture.addEventListener("pointercancel", done);
    this.picture.addEventListener("wheel", event => {
      const view = this.view();
      if (!view) return;
      event.preventDefault();
      this.zoom(view, Math.exp(clamp(event.deltaY, -120, 120) * 0.0022));
    }, { passive: false });
  }

  private pan(view: View, dx: number, dy: number): void {
    const { right, up } = frame(view), per = 2 * view.away * Math.tan(HALF) / Math.max(1, this.stage.clientHeight);
    for (let i = 0; i < 3; i++) view.target[i] += (-dx * right[i] + dy * up[i]) * per;
  }

  private zoom(view: View, by: number): void {
    const reach = this.reach();
    view.away = clamp(view.away * by, reach * 0.3, reach * 60);
    this.moved();
  }

  private wireKeys(): void {
    this.picture.addEventListener("keydown", event => {
      const view = this.view();
      if (!view || event.metaKey || event.ctrlKey || event.altKey) return;
      const turn = 0.12;
      if (event.key === "ArrowLeft") view.around += turn;
      else if (event.key === "ArrowRight") view.around -= turn;
      else if (event.key === "ArrowUp") view.above = clamp(view.above + turn, -1.55, 1.55);
      else if (event.key === "ArrowDown") view.above = clamp(view.above - turn, -1.55, 1.55);
      else if (event.key === "+" || event.key === "=") { this.zoom(view, 0.85); event.preventDefault(); return; }
      else if (event.key === "-") { this.zoom(view, 1 / 0.85); event.preventDefault(); return; }
      else if (event.key === "0" || event.key === "f") { this.fit(); event.preventDefault(); return; }
      else return;
      event.preventDefault();
      this.moved();
    });
  }
}
