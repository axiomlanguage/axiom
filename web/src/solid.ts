/**
 * Solids: a body in space, said as a set (docs/sketch/40-solids.axiom).
 *
 * The core reads the tree of a solid from the text (crates/axiom-core/src/solid.rs):
 * shapes, what is made from another solid, and the operators of sets. This
 * file is what the page does with such a tree, without touching the page:
 *
 * - `distance` says how far a point is from the solid (below zero inside it)
 *   and which shape is nearest. Every picture of a solid comes from this one
 *   question, asked along a ray until the ray arrives.
 * - `program` writes the same question as a shader, so the graphics card can
 *   ask it for every point of a picture. The sizes are not in the shader's
 *   text but in a list beside it: a size that changes needs no new shader.
 * - `cast` asks it here, for one ray: what a click points at.
 *
 * A face is drawn as what it is made of (`Material`) under the lights of the
 * text (`Light`), or, where the text names neither, as the ink of the page
 * under a light over the shoulder of whoever looks.
 *
 * The two ways of asking have to say the same; test/solid.test.mjs reads the
 * shader's text only for its shape and holds `distance` against sizes one can
 * check by hand.
 */
export type Vec = [number, number, number];

export type Node =
  | { kind: "box"; id: number; size: Vec; round: number }
  | { kind: "cylinder"; id: number; radius: number; high: number; round: number }
  | { kind: "ball"; id: number; radius: number }
  | { kind: "cone"; id: number; radius: number; top: number; high: number }
  | { kind: "move"; by: Vec; part: Node }
  | { kind: "turn"; by: Vec; part: Node }
  | { kind: "row"; count: number; step: Vec; part: Node }
  | { kind: "ring"; count: number; about: number; part: Node }
  | { kind: "mirror"; across: number; part: Node }
  | { kind: "union" | "common" | "without"; parts: Node[] };

/** The instance a shape is written as. */
export interface Source {
  name: string; set: string; start: number; end: number;
  /** What its faces are made of, as a place in `Solids.materials`; nothing is the plain face of the page. */
  material?: number | null;
}

/** What a face is made of: its colour (none is the page's ink), how much of a metal, how rough, how much it glows. */
export interface Material { name: string; start: number; end: number; colour: Vec | null; metal: number; rough: number; glow: number }

/** A light: it stands at `from` and shines at the solid that is drawn. */
export interface Light { name: string; start: number; end: number; from: Vec; colour: Vec; strength: number }

// Numbers of a set. They stand here because the sizes of a solid are such
// numbers, and the page that hosts the picture carries this file.

/**
 * Where the numbers of a set lie, as the core says it (`Bounds` in
 * crates/axiom-core/src/analysis.rs): from `low` to `high`, both among them,
 * an end that is null being open; with a `step`, only every `step`th number
 * counted from `from`. With `gaps`, numbers in between may be missing all the
 * same, and only the check of the text says which.
 */ 
export interface Bounds { low: number | null; high: number | null; step: number | null; from: number; gaps: boolean }

const places = (n: number): number => {
  const text = String(n), dot = text.indexOf("."), e = text.indexOf("e-");
  return e >= 0 ? Number(text.slice(e + 2)) + (dot >= 0 ? e - dot - 1 : 0) : dot >= 0 ? text.length - dot - 1 : 0;
};
/** A number as it is written into a text: no more places than the set and the value have, no exponent. */
export const said = (n: number, most: number): string => {
  const text = n.toFixed(Math.min(12, most));
  return text.includes(".") ? text.replace(/\.?0+$/, "") : text;
};

/** Whether a number is one the bounds allow. A set with gaps may still refuse it. */
export function within(bounds: Bounds, n: number): boolean {
  if (!Number.isFinite(n) || (bounds.low !== null && n < bounds.low) || (bounds.high !== null && n > bounds.high)) return false;
  if (bounds.step === null) return true;
  const steps = (n - bounds.from) / bounds.step;
  return Math.abs(steps - Math.round(steps)) < 1e-9;
}

/** The number the bounds allow that is nearest to `n`. */
export function nearest(bounds: Bounds, n: number): number {
  const { low, high, step, from } = bounds;
  if (step === null) return Math.min(high ?? Infinity, Math.max(low ?? -Infinity, n));
  let steps = Math.round((n - from) / step);
  if (low !== null) steps = Math.max(steps, Math.ceil((low - from) / step - 1e-9));
  if (high !== null) steps = Math.min(steps, Math.floor((high - from) / step + 1e-9));
  return Number((from + steps * step).toPrecision(12));
}


/** How the control of a number is set up. */
export interface Control {
  /** A slider needs both ends; anything else is a field with a step on either side. */
  kind: "slider" | "field";
  min: number | null;
  max: number | null;
  /** One move of the slider, one press of a step. */
  step: number;
  /** How many places a value is written with at most. */
  places: number;
}

/**
 * The control a number gets from its set and from how it is written: a slider
 * where the set has a lowest and a highest number, a field with a step on
 * either side otherwise. Without a set, a step is one of the last place
 * written, as before.
 */
export function controlOf(bounds: Bounds | null | undefined, value: string): Control {
  const written = value.includes(".") ? value.length - value.indexOf(".") - 1 : 0;
  if (!bounds) return { kind: "field", min: null, max: null, step: 10 ** -written, places: written };
  const { low, high } = bounds;
  let most = Math.max(written, ...[low, high, bounds.step, bounds.step === null ? null : bounds.from].map(n => (n === null ? 0 : places(n))));
  // A short range of any numbers is moved in parts of one, or nothing could be chosen in it: tenths up to ten wide, hundredths up to one.
  if (bounds.step === null && low !== null && high !== null && high - low <= 10) most = Math.max(most, high - low <= 1 ? 2 : 1);
  const step = bounds.step ?? 10 ** -most;
  const min = low === null ? null : nearest(bounds, low), max = high === null ? null : nearest(bounds, high);
  return { kind: min !== null && max !== null && max > min ? "slider" : "field", min, max, step, places: most };
}

export interface Parameter {
  name: string; start: number; end: number; value_start: number; value_end: number;
  shown: string; number: number | null; constrained: boolean; choices: number[];
  /** Where the numbers of its set lie, when they are not listed. */
  bounds?: Bounds | null;
}

export interface Solid {
  name: string;
  path: string;
  start: number;
  end: number;
  /** Where its text ends: the last of its fields or of its value. */
  to: number;
  /** The name of its type, or `set` for a solid said with the operators of sets. */
  made: string;
  tree: Node | null;
  /** The box it stands in: its lowest and its highest corner. */
  low: Vec | null;
  high: Vec | null;
  /** The shapes it is made of, as places in `sources`. */
  ids: number[];
  parameters: Parameter[];
  notes: string[];
}

export interface Solids { solids: Solid[]; sources: Source[]; materials?: Material[]; lights?: Light[] }

const RAD = Math.PI / 180;

/** A point turned about x, then y, then z, by degrees. */
export function turned(p: Vec, by: Vec): Vec {
  let [x, y, z] = p;
  let s = Math.sin(by[0] * RAD), c = Math.cos(by[0] * RAD);
  [y, z] = [y * c - z * s, y * s + z * c];
  s = Math.sin(by[1] * RAD); c = Math.cos(by[1] * RAD);
  [x, z] = [x * c + z * s, -x * s + z * c];
  s = Math.sin(by[2] * RAD); c = Math.cos(by[2] * RAD);
  [x, y] = [x * c - y * s, x * s + y * c];
  return [x, y, z];
}

/** The three rows that take a turned point back: row `i` is where axis `i` was turned to. */
const back = (by: Vec): [Vec, Vec, Vec] => [turned([1, 0, 0], by), turned([0, 1, 0], by), turned([0, 0, 1], by)];
const dot = (a: Vec, b: Vec) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

/** A point turned back by `angle` (radians) about an axis: where it was before copy `i` of a ring was turned there. */
function unspun(p: Vec, about: number, angle: number): Vec {
  const s = Math.sin(angle), c = Math.cos(angle), [x, y, z] = p;
  if (about === 0) return [x, y * c + z * s, -y * s + z * c];
  if (about === 1) return [x * c - z * s, y, x * s + z * c];
  return [x * c + y * s, -x * s + y * c, z];
}

const boxAt = (p: Vec, size: Vec, round: number): number => {
  const q = [0, 1, 2].map(i => Math.abs(p[i]) - (size[i] / 2 - round));
  const out = Math.hypot(Math.max(q[0], 0), Math.max(q[1], 0), Math.max(q[2], 0));
  return out + Math.min(Math.max(q[0], q[1], q[2]), 0) - round;
};
const cylinderAt = (p: Vec, radius: number, high: number, round: number): number => {
  const dx = Math.hypot(p[0], p[1]) - (radius - round), dy = Math.abs(p[2]) - (high / 2 - round);
  return Math.min(Math.max(dx, dy), 0) + Math.hypot(Math.max(dx, 0), Math.max(dy, 0)) - round;
};
const coneAt = (p: Vec, radius: number, top: number, high: number): number => {
  const qx = Math.hypot(p[0], p[1]), qy = p[2], h = high / 2;
  const k2x = top - radius, k2y = 2 * h;
  const cax = qx - Math.min(qx, qy < 0 ? radius : top), cay = Math.abs(qy) - h;
  const along = Math.min(Math.max(((top - qx) * k2x + (h - qy) * k2y) / (k2x * k2x + k2y * k2y), 0), 1);
  const cbx = qx - top + k2x * along, cby = qy - h + k2y * along;
  const sign = cbx < 0 && cay < 0 ? -1 : 1;
  return sign * Math.sqrt(Math.min(cax * cax + cay * cay, cbx * cbx + cby * cby));
};

/** How far `p` is from the solid, below zero inside it, and the shape that is nearest (-1 for none). */
export function distance(node: Node, p: Vec): [number, number] {
  switch (node.kind) {
    case "box": return [boxAt(p, node.size, node.round), node.id];
    case "cylinder": return [cylinderAt(p, node.radius, node.high, node.round), node.id];
    case "ball": return [Math.hypot(p[0], p[1], p[2]) - node.radius, node.id];
    case "cone": return [coneAt(p, node.radius, node.top, node.high), node.id];
    case "move": return distance(node.part, [p[0] - node.by[0], p[1] - node.by[1], p[2] - node.by[2]]);
    case "turn": {
      const rows = back(node.by);
      return distance(node.part, [dot(rows[0], p), dot(rows[1], p), dot(rows[2], p)]);
    }
    case "row": {
      let found: [number, number] = [Infinity, -1];
      for (let i = 0; i < node.count; i++) {
        const next = distance(node.part, [p[0] - i * node.step[0], p[1] - i * node.step[1], p[2] - i * node.step[2]]);
        if (next[0] < found[0]) found = next;
      }
      return found;
    }
    case "ring": {
      let found: [number, number] = [Infinity, -1];
      for (let i = 0; i < node.count; i++) {
        const next = distance(node.part, unspun(p, node.about, 2 * Math.PI * i / node.count));
        if (next[0] < found[0]) found = next;
      }
      return found;
    }
    case "mirror": {
      const other: Vec = [p[0], p[1], p[2]];
      other[node.across] = -other[node.across];
      const a = distance(node.part, p), b = distance(node.part, other);
      return a[0] < b[0] ? a : b;
    }
    case "union": {
      let found = distance(node.parts[0], p);
      for (let i = 1; i < node.parts.length; i++) {
        const next = distance(node.parts[i], p);
        if (next[0] < found[0]) found = next;
      }
      return found;
    }
    case "common": {
      let found = distance(node.parts[0], p);
      for (let i = 1; i < node.parts.length; i++) {
        const next = distance(node.parts[i], p);
        if (next[0] > found[0]) found = next;
      }
      return found;
    }
    case "without": {
      const [a, b] = node.parts.map(part => distance(part, p));
      // The face a cut leaves belongs to what cut it.
      return a[0] > -b[0] ? a : [-b[0], b[1]];
    }
  }
}

/** The corners of a box. */
const cornersOf = ([low, high]: [Vec, Vec]): Vec[] =>
  [0, 1, 2, 3, 4, 5, 6, 7].map(i => [i & 1 ? high[0] : low[0], i & 2 ? high[1] : low[1], i & 4 ? high[2] : low[2]] as Vec);
const aroundOf = (points: Vec[]): [Vec, Vec] | null => {
  if (!points.length) return null;
  const low: Vec = [Infinity, Infinity, Infinity], high: Vec = [-Infinity, -Infinity, -Infinity];
  for (const p of points) for (let i = 0; i < 3; i++) { low[i] = Math.min(low[i], p[i]); high[i] = Math.max(high[i], p[i]); }
  return [low, high];
};

/**
 * The box a part of a solid stands in, as the core says it for a whole solid
 * (`bounds` in crates/axiom-core/src/solid.rs). The drawing asks it for the
 * parts, to leave out what is too far from a point to matter there.
 */
export function boxOf(node: Node): [Vec, Vec] | null {
  switch (node.kind) {
    case "box": return [node.size.map(n => -n / 2) as Vec, node.size.map(n => n / 2) as Vec];
    case "cylinder": return [[-node.radius, -node.radius, -node.high / 2], [node.radius, node.radius, node.high / 2]];
    case "ball": return [[-node.radius, -node.radius, -node.radius], [node.radius, node.radius, node.radius]];
    case "cone": {
      const r = Math.max(node.radius, node.top);
      return [[-r, -r, -node.high / 2], [r, r, node.high / 2]];
    }
    case "move": {
      const own = boxOf(node.part);
      return own && (own.map(p => p.map((n, i) => n + node.by[i])) as [Vec, Vec]);
    }
    case "turn": {
      const own = boxOf(node.part);
      return own && aroundOf(cornersOf(own).map(p => turned(p, node.by)));
    }
    case "row": {
      const own = boxOf(node.part), far = Math.max(0, node.count - 1);
      return own && aroundOf([...own, ...own.map(p => p.map((n, i) => n + node.step[i] * far) as Vec)]);
    }
    case "ring": {
      const own = boxOf(node.part);
      if (!own) return null;
      const points: Vec[] = [];
      for (let i = 0; i < node.count; i++) {
        const by: Vec = [0, 0, 0];
        by[node.about] = 360 * i / node.count;
        for (const p of cornersOf(own)) points.push(turned(p, by));
      }
      return aroundOf(points);
    }
    case "mirror": {
      const own = boxOf(node.part);
      return own && aroundOf([...own, ...own.map(p => p.map((n, i) => (i === node.across ? -n : n)) as Vec)]);
    }
    case "union": return aroundOf(node.parts.flatMap(part => boxOf(part) ?? []));
    case "common": {
      let found: [Vec, Vec] | null = null;
      for (const part of node.parts) {
        const own = boxOf(part);
        if (!own) return null;
        found = found ? [found[0].map((n, i) => Math.max(n, own[0][i])) as Vec, found[1].map((n, i) => Math.min(n, own[1][i])) as Vec] : own;
      }
      return found && found[0].every((n, i) => n <= found![1][i]) ? found : null;
    }
    case "without": return node.parts[0] ? boxOf(node.parts[0]) : null;
  }
}

/** A ball: its middle and its radius. */
interface Ball { at: Vec; radius: number }

/** The smallest ball this file knows how to find around some balls: about the middle of the box they stand in. */
function ballAround(balls: Ball[]): Ball | null {
  const box = aroundOf(balls.flatMap(b => [b.at.map(n => n - b.radius) as Vec, b.at.map(n => n + b.radius) as Vec]));
  if (!box) return null;
  const at = box[0].map((n, i) => (n + box[1][i]) / 2) as Vec;
  return { at, radius: Math.max(...balls.map(b => Math.hypot(b.at[0] - at[0], b.at[1] - at[1], b.at[2] - at[2]) + b.radius)) };
}

/**
 * A ball a part of a solid lies in. It is closer around the part than the ball
 * around its box (`boxOf`), most of all for what is round or turned: the
 * closer it is, the fewer points have to ask the part.
 */
export function ballOf(node: Node): Ball | null {
  switch (node.kind) {
    case "box": return { at: [0, 0, 0], radius: Math.hypot(...node.size) / 2 };
    case "cylinder": return { at: [0, 0, 0], radius: Math.hypot(node.radius, node.high / 2) };
    case "ball": return { at: [0, 0, 0], radius: node.radius };
    case "cone": return { at: [0, 0, 0], radius: Math.hypot(Math.max(node.radius, node.top), node.high / 2) };
    case "move": {
      const own = ballOf(node.part);
      return own && { at: own.at.map((n, i) => n + node.by[i]) as Vec, radius: own.radius };
    }
    case "turn": {
      const own = ballOf(node.part);
      return own && { at: turned(own.at, node.by), radius: own.radius };
    }
    case "row": {
      const own = ballOf(node.part);
      return own && ballAround([own, { at: own.at.map((n, i) => n + node.step[i] * Math.max(0, node.count - 1)) as Vec, radius: own.radius }]);
    }
    case "ring": {
      const own = ballOf(node.part);
      if (!own) return null;
      const all: Ball[] = [];
      for (let i = 0; i < node.count; i++) {
        const by: Vec = [0, 0, 0];
        by[node.about] = 360 * i / node.count;
        all.push({ at: turned(own.at, by), radius: own.radius });
      }
      return ballAround(all);
    }
    case "mirror": {
      const own = ballOf(node.part);
      return own && ballAround([own, { at: own.at.map((n, i) => (i === node.across ? -n : n)) as Vec, radius: own.radius }]);
    }
    case "union": {
      const all = node.parts.map(ballOf);
      return all.every(one => one) ? ballAround(all as Ball[]) : null;
    }
    // What two solids share lies in the ball of each: the smaller one.
    case "common": {
      if (!boxOf(node)) return null;
      const all = node.parts.map(ballOf).filter((one): one is Ball => !!one);
      return all.length ? all.reduce((a, b) => (a.radius < b.radius ? a : b)) : null;
    }
    case "without": return node.parts[0] ? ballOf(node.parts[0]) : null;
  }
}

/** How many shapes are asked for one point of a part: what leaving the part out saves. */
function weight(node: Node): number {
  if ("parts" in node) return node.parts.reduce((sum, part) => sum + weight(part), 0);
  if (!("part" in node)) return 1;
  const own = weight(node.part);
  return node.kind === "row" || node.kind === "ring" ? own * node.count : node.kind === "mirror" ? own * 2 : own;
}

/** How many parts a union is asked for at once before it is sorted into smaller ones. */
const TOGETHER = 4;
/** The unions `sorted` made: they are not sorted again. */
const made = new WeakSet<Node>();

/**
 * A union with many parts, as a union of two halves that lie apart, each
 * sorted the same way. A union says the same in whatever order and brackets
 * its parts are written, so the drawing is free to put together what lies
 * together: then a point asks only the few parts near it, however the text
 * groups them. A union that cannot be sorted (a part that is empty) stays.
 */
function sorted(node: Node & { parts: Node[] }, spread: boolean): Node[] {
  if (made.has(node)) return node.parts;
  const parts: { node: Node; middle: Vec }[] = [];
  const gather = (one: Node): boolean => {
    if (one.kind === "union") return one.parts.every(gather);
    if (spread && (one.kind === "row" || one.kind === "ring")) return copies(one).every(gather);
    const ball = ballOf(one);
    if (ball) parts.push({ node: one, middle: ball.at });
    return !!ball;
  };
  if (!gather(node) || parts.length <= TOGETHER) return node.parts;
  const split = (some: typeof parts): Node => {
    if (some.length <= TOGETHER) {
      const few: Node = { kind: "union", parts: some.map(one => one.node) };
      made.add(few);
      return some.length === 1 ? some[0].node : few;
    }
    // Along the direction in which they lie furthest apart, at the middle one.
    const span = [0, 1, 2].map(i => Math.max(...some.map(one => one.middle[i])) - Math.min(...some.map(one => one.middle[i])));
    const along = span.indexOf(Math.max(...span));
    const order = [...some].sort((a, b) => a.middle[along] - b.middle[along]), half = order.length >> 1;
    const both: Node = { kind: "union", parts: [split(order.slice(0, half)), split(order.slice(half))] };
    made.add(both);
    return both;
  };
  return (split(parts) as Node & { parts: Node[] }).parts;
}

/** The copies of a row or a ring, each as the part moved or turned to its place. */
function copies(node: Node & { kind: "row" | "ring" }): Node[] {
  const out: Node[] = [];
  for (let i = 0; i < node.count; i++) {
    const by: Vec = [0, 0, 0];
    if (node.kind === "row") out.push(i ? { kind: "move", by: node.step.map(n => n * i) as Vec, part: node.part } : node.part);
    else { by[node.about] = 360 * i / node.count; out.push(i ? { kind: "turn", by, part: node.part } : node.part); }
  }
  return out;
}

/** The shader that asks `distance` for every point of a picture, and the sizes it reads beside its text. */
export interface Program { source: string; values: number[] }

const AXES = "xyz";

class Writer {
  readonly lines: string[] = [];
  readonly values: number[] = [];
  private names = 0;
  /**
   * `wear[id]` is the material of a shape (-1 for none). `care` says how much
   * is done so a point asks few shapes: 0 nothing, 1 a ball around the parts of
   * a union, 2 also every copy of a row or a ring on its own (the longest list
   * of sizes).
   */
  constructor(readonly wear: readonly number[], readonly care: number, readonly written: boolean) {}
  get fenced(): boolean { return this.care > 0; }
  /** A size: a place in the list, not a number in the text, unless the list would be longer than the graphics card takes. */
  value(v: number): string {
    if (this.written) return `(${Number.isFinite(v) ? v.toFixed(6) : "0.0"})`;
    const at = this.values.push(v) - 1;
    return `u[${at >> 2}].${"xyzw"[at & 3]}`;
  }
  vec(v: Vec): string { return `vec3(${v.map(n => this.value(n)).join(", ")})`; }
  name(letter: string): string { return `${letter}${this.names++}`; }
  line(pad: string, text: string): void { this.lines.push(pad + text); }
  /** What a shape answers besides how far it is: which shape it is and what it is made of. */
  shape(id: number): string { return `${id}.0, ${this.value(this.wear[id] ?? -1)}`; }
  /**
   * The ball a part lies in, as a line that says how far a point is from it,
   * or nothing when asking the part costs no more than asking the ball.
   */
  fence(node: Node, p: string, pad: string): { far: string; radius: string } | null {
    if (!this.fenced || weight(node) < 2) return null;
    const ball = ballOf(node);
    if (!ball) return null;
    const far = this.name("b"), radius = this.value(ball.radius);
    this.line(pad, `float ${far} = length(${p} - ${this.vec(ball.at)}) - ${radius};`);
    return { far, radius };
  }
}

/**
 * Writes the lines that ask for `node` at the point `p`; the answer is in the
 * variable it names: how far, which shape, which material.
 *
 * A part of a union that is made of several shapes is asked only where it can
 * matter. A ball is laid around it, and the part is left out where the ball is
 * further than what was found already, or further than `cap` (the caller says
 * that no answer beyond `cap` interests it). Where the ball is still far
 * (`slack`), the way to the ball stands for the way to the part: never too
 * long, so a ray that walks by it cannot step through the solid. `sure` says
 * that such a shorter answer is allowed here; it is not for what is taken away
 * from a solid, where a shorter way would be a longer one after the cut.
 */
function write(w: Writer, node: Node, p: string, pad: string, sure: boolean): string {
  const r = w.name("r");
  switch (node.kind) {
    case "box": w.line(pad, `vec3 ${r} = vec3(box(${p}, ${w.vec(node.size)} * 0.5, ${w.value(node.round)}), ${w.shape(node.id)});`); return r;
    case "cylinder": w.line(pad, `vec3 ${r} = vec3(cylinder(${p}, ${w.value(node.radius)}, ${w.value(node.high)} * 0.5, ${w.value(node.round)}), ${w.shape(node.id)});`); return r;
    case "ball": w.line(pad, `vec3 ${r} = vec3(length(${p}) - ${w.value(node.radius)}, ${w.shape(node.id)});`); return r;
    case "cone": w.line(pad, `vec3 ${r} = vec3(cone(${p}, ${w.value(node.high)} * 0.5, ${w.value(node.radius)}, ${w.value(node.top)}), ${w.shape(node.id)});`); return r;
    case "move": {
      const q = w.name("p");
      w.line(pad, `vec3 ${q} = ${p} - ${w.vec(node.by)};`);
      return write(w, node.part, q, pad, sure);
    }
    case "turn": {
      const q = w.name("p"), rows = back(node.by);
      w.line(pad, `vec3 ${q} = vec3(dot(${w.vec(rows[0])}, ${p}), dot(${w.vec(rows[1])}, ${p}), dot(${w.vec(rows[2])}, ${p}));`);
      return write(w, node.part, q, pad, sure);
    }
    case "row":
    case "ring": {
      // Every copy on its own, so a point asks only the copies near it.
      if (w.care > 1 && node.count > 1) return write(w, { kind: "union", parts: copies(node) }, p, pad, sure);
      const i = w.name("i"), q = w.name("p");
      w.line(pad, `vec3 ${r} = vec3(1e9, -1.0, -1.0);`);
      // The point is taken one step back for each copy: no angle is asked again.
      w.line(pad, `vec3 ${q} = ${p};`);
      w.line(pad, `for (int ${i} = 0; ${i} < ${node.count}; ${i}++) {`);
      const part = write(w, node.part, q, `${pad}  `, sure);
      w.line(pad, `  if (${part}.x < ${r}.x) ${r} = ${part};`);
      if (node.kind === "row") w.line(pad, `  ${q} -= ${w.vec(node.step)};`);
      else w.line(pad, `  ${q} = unspin${AXES[node.about]}(${q}, ${(2 * Math.PI / node.count).toFixed(8)});`);
      w.line(pad, "}");
      return r;
    }
    case "mirror": {
      const q = w.name("p"), a = write(w, node.part, p, pad, sure);
      w.line(pad, `vec3 ${q} = ${p}; ${q}.${AXES[node.across]} = -${q}.${AXES[node.across]};`);
      const b = write(w, node.part, q, pad, sure);
      w.line(pad, `vec3 ${r} = ${a}.x < ${b}.x ? ${a} : ${b};`);
      return r;
    }
    case "union": {
      w.line(pad, `vec3 ${r} = vec3(1e9, -1.0, -1.0);`);
      for (const one of w.fenced ? sorted(node, w.care > 1) : node.parts) {
        const fence = w.fence(one, p, pad);
        if (!fence) {
          const part = write(w, one, p, pad, sure);
          w.line(pad, `if (${part}.x < ${r}.x) ${r} = ${part};`);
          continue;
        }
        w.line(pad, `if (${fence.far} < min(${r}.x, cap)) {`);
        let inner = `${pad}  `;
        if (sure) {
          w.line(inner, `if (${fence.far} > slack + 0.1 * ${fence.radius}) ${r} = vec3(${fence.far}, -1.0, -1.0);`);
          w.line(inner, "else {");
          inner += "  ";
        }
        const part = write(w, one, p, inner, sure);
        w.line(inner, `if (${part}.x < ${r}.x) ${r} = ${part};`);
        if (sure) w.line(`${pad}  `, "}");
        w.line(pad, "}");
      }
      return r;
    }
    case "common": {
      const parts = node.parts.map(part => write(w, part, p, pad, sure));
      w.line(pad, `vec3 ${r} = ${parts[0]};`);
      for (const part of parts.slice(1)) w.line(pad, `if (${part}.x > ${r}.x) ${r} = ${part};`);
      return r;
    }
    case "without": {
      const a = write(w, node.parts[0], p, pad, sure);
      w.line(pad, `vec3 ${r} = ${a};`);
      // The face a cut leaves belongs to what cut it, and wears the material of the solid when the cutter names none.
      const cut = (b: string) => `if (-${b}.x > ${a}.x) ${r} = vec3(-${b}.x, ${b}.y, ${b}.z < 0.0 ? ${a}.z : ${b}.z);`;
      const fence = w.fence(node.parts[1], p, pad);
      if (!fence) { w.line(pad, cut(write(w, node.parts[1], p, pad, false))); return r; }
      // What is taken away is asked only where it reaches into the solid.
      w.line(pad, `if (${fence.far} < -${a}.x) {`);
      w.line(`${pad}  `, cut(write(w, node.parts[1], p, `${pad}  `, false)));
      w.line(pad, "}");
      return r;
    }
  }
}

/** How many shapes can be lit at once; more are not marked. */
export const LIT = 8;
/** How many materials and how many lights one picture takes. */
export const MATERIALS = 12;
export const LIGHTS = 4;

const HEAD = `precision highp float;
uniform vec4 u[SIZES];
uniform vec3 eye, right, up, fwd, ground, ink, accent, low, high;
uniform vec2 res;
uniform float spread, pixel, far, reach, shadows;
uniform float lit[${LIT}];
// A material: its colour and how much of a metal it is; how rough, how much it glows, and whether it has a colour of its own.
uniform vec4 skin[${MATERIALS}], feel[${MATERIALS}];
// A light: where it shines from and how strong; its colour.
uniform vec4 lamp[${LIGHTS}];
uniform vec3 hue[${LIGHTS}];
// What the one who asks allows: no answer beyond \`cap\` is needed, and a part further than \`slack\` may answer with the way to the ball around it.
float cap, slack;
float box(vec3 p, vec3 halves, float rim) {
  vec3 q = abs(p) - (halves - rim);
  return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0) - rim;
}
float cylinder(vec3 p, float radius, float halves, float rim) {
  vec2 d = abs(vec2(length(p.xy), p.z)) - vec2(radius - rim, halves - rim);
  return min(max(d.x, d.y), 0.0) + length(max(d, 0.0)) - rim;
}
float cone(vec3 p, float h, float r1, float r2) {
  vec2 q = vec2(length(p.xy), p.z);
  vec2 k1 = vec2(r2, h), k2 = vec2(r2 - r1, 2.0 * h);
  vec2 ca = vec2(q.x - min(q.x, q.y < 0.0 ? r1 : r2), abs(q.y) - h);
  vec2 cb = q - k1 + k2 * clamp(dot(k1 - q, k2) / dot(k2, k2), 0.0, 1.0);
  float s = cb.x < 0.0 && ca.y < 0.0 ? -1.0 : 1.0;
  return s * sqrt(min(dot(ca, ca), dot(cb, cb)));
}
// The angle is a number of the text: its sine and cosine are worked out once, not for every point.
vec3 unspinx(vec3 p, float a) { float s = sin(a), c = cos(a); return vec3(p.x, p.y * c + p.z * s, -p.y * s + p.z * c); }
vec3 unspiny(vec3 p, float a) { float s = sin(a), c = cos(a); return vec3(p.x * c - p.z * s, p.y, p.x * s + p.z * c); }
vec3 unspinz(vec3 p, float a) { float s = sin(a), c = cos(a); return vec3(p.x * c + p.y * s, -p.x * s + p.y * c, p.z); }
`;

// The solid is asked at one place of this text only, inside one loop: along
// the ray until it arrives, then at twelve points around where it arrived,
// then along the way to the first light. The program that turns this text
// into the graphics card's own language (measured on an Apple M4 through ANGLE
// and Metal) leaves the branches of `map` alone only there: asked once more
// after the loop, every shape of the solid was worked out for every point of
// the picture, and one such question took longer than the whole ray. It also
// writes the whole of `map` out again wherever it is asked, so one place is
// the shortest text to build.
const TAIL = `vec3 linear(vec3 c) { return pow(max(c, 0.0), vec3(2.2)); }
// What is seen in a mirror that looks along d: bright above, dim below, a little of the page's ground in it.
vec3 around(vec3 d) {
  float h = smoothstep(-0.35, 0.9, d.z);
  return mix(vec3(0.16), vec3(1.0), h) * mix(vec3(1.0), linear(ground) + 0.5, 0.25);
}
void main() {
  vec2 at = (gl_FragCoord.xy * 2.0 - res) / res.y;
  vec3 ray = normalize(fwd + (at.x * right + at.y * up) * spread);
  // The ray is walked only inside the box the solid stands in.
  vec3 turn = 1.0 / (ray + step(abs(ray), vec3(1e-7)) * 1e-7);
  vec3 a = (low - eye) * turn, b = (high - eye) * turn;
  vec3 first = min(a, b), last = max(a, b);
  float t = max(max(max(first.x, first.y), first.z), 0.0), end = min(min(min(last.x, last.y), last.z), far);
  vec3 hit = vec3(far, -1.0, -1.0), p = eye, n = vec3(0.0), wide = vec3(0.0);
  // What is being asked: 0 the ray, 1 the points around where it arrived, 2 the way to the light, 3 nothing more.
  float asking = t < end ? 0.0 : 3.0, e = 0.0, turnOf = 0.0, near = 0.0, arrives = 1.0, way = 0.0, before = 1e20;
  bool found = false;
  for (int i = 0; i < 320; i++) {
    if (asking > 2.5) break;
    // Where the solid is asked, and what the one who asks allows (see cap and slack above).
    vec3 where = eye + ray * t;
    cap = 1e9;
    slack = 2.0 * pixel * t;
    // Twelve points around the one the ray arrived at. Four close by say which
    // way the face looks, four further out which way it looks at large (an edge
    // is where the two differ), and four along that way how near a corner is,
    // which takes light away. Every answer is exact here, and only what is
    // near is asked: nothing further than cap can change it.
    float k = mod(turnOf, 4.0), span = turnOf < 3.5 ? e : e * 4.0, gone = reach * 0.03 * (turnOf - 7.0);
    vec3 corner = vec3(k < 0.5 || k > 2.5 ? 1.0 : -1.0, k > 1.5 ? 1.0 : -1.0, abs(k - 2.0) > 0.5 && k > 0.5 ? 1.0 : -1.0);
    if (asking > 0.5 && asking < 1.5) {
      where = turnOf < 7.5 ? p + corner * span : p + n * gone;
      cap = turnOf < 7.5 ? span * 3.0 : gone * 1.5;
      slack = 1e9;
    }
    if (asking > 1.5) {
      // The way starts a little off the face, or a round wall would shade itself in stripes.
      where = p + n * (e * 2.0 + reach * 0.004) + lamp[0].xyz * way;
      slack = reach * 0.01 + way * 0.05;
    }
    vec3 got = map(where);
    if (asking < 0.5) {
      if (got.x < pixel * t) {
        found = true; hit = got; p = where;
        e = max(pixel * t, reach * 0.0002);
        asking = 1.0;
      } else {
        t += got.x;
        if (t > end) asking = 3.0;
      }
    } else if (asking < 1.5) {
      if (turnOf < 3.5) n += corner * got.x;
      else if (turnOf < 7.5) wide += corner * got.x;
      else near += (gone - min(got.x, gone)) / (reach * 0.03 * 5.0 * (turnOf - 7.0));
      turnOf += 1.0;
      if (turnOf > 3.5 && turnOf < 4.5) n = normalize(n);
      if (turnOf > 11.5) {
        // The first light throws the shadow, on a face that looks at it.
        asking = shadows > 0.5 && lamp[0].w > 0.0 && dot(n, lamp[0].xyz) > 0.0 ? 2.0 : 3.0;
        way = reach * 0.02;
      }
    } else {
      // How much of the light arrives: none behind the solid, part of it where the solid is near the way.
      // The ball around a part is not the part: only a shape itself dims the light.
      // How near the solid came to the way is taken between this step and the one before, or a wall beside the way would show every step as a stripe.
      float back = got.x * got.x / (2.0 * before);
      if (got.y >= 0.0) arrives = min(arrives, 8.0 * sqrt(max(got.x * got.x - back * back, 0.0)) / max(way - back, reach * 0.001));
      before = got.x;
      way += max(got.x, reach * 0.002);
      if (got.x < reach * 0.0005) { arrives = 0.0; asking = 3.0; }
      if (way > reach * 2.5) asking = 3.0;
    }
  }
  vec3 colour = ground;
  if (found) {
    wide = normalize(wide);
    arrives = clamp(arrives, 0.0, 1.0);
    float open = clamp(1.0 - 0.6 * near, 0.35, 1.0);
    // What the face is made of: the page's ink, without a metal in it, when it names no material.
    vec4 made = vec4(ink, 0.0), felt = vec4(0.6, 0.0, 0.0, 0.0);
    for (int i = 0; i < ${MATERIALS}; i++) if (abs(hit.z - float(i)) < 0.5) {
      felt = feel[i];
      made = vec4(felt.z > 0.5 ? skin[i].rgb : ink, skin[i].a);
    }
    vec3 base = linear(made.rgb), see = -ray;
    float metal = made.a, rough = clamp(felt.x, 0.04, 1.0), nv = max(dot(n, see), 1e-3);
    vec3 mirror = mix(vec3(0.04), base, metal), matt = base * (1.0 - metal);
    float a2 = rough * rough * rough * rough, k = (rough + 1.0) * (rough + 1.0) / 8.0;
    // The light that comes from everywhere: more from above, and what a mirror shows of it.
    vec3 edge = mirror + (max(vec3(1.0 - rough), mirror) - mirror) * pow(1.0 - nv, 5.0);
    colour = (matt * (0.07 + 0.11 * (0.5 + 0.5 * n.z)) + edge * around(reflect(ray, n)) * mix(1.0, 0.25, rough)) * open;
    for (int i = 0; i < ${LIGHTS}; i++) {
      float nl = max(dot(n, lamp[i].xyz), 0.0);
      vec3 middle = normalize(lamp[i].xyz + see);
      float nh = max(dot(n, middle), 0.0), lobe = nh * nh * (a2 - 1.0) + 1.0;
      float shine = a2 / (lobe * lobe) / (nv * (1.0 - k) + k) / (nl * (1.0 - k) + k) / 4.0;
      vec3 glance = mirror + (1.0 - mirror) * pow(1.0 - max(dot(middle, see), 0.0), 5.0);
      colour += (matt * (1.0 - glance) + glance * min(shine, 16.0)) * hue[i] * lamp[i].w * nl * (i == 0 ? arrives : 1.0) * mix(open, 1.0, 0.5);
    }
    colour += base * felt.y;
    // An edge: where the face turns within a few points of the picture.
    colour *= mix(0.3, 1.0, smoothstep(0.78, 0.985, dot(n, wide)));
    // Bright light bends over instead of cutting off; then the picture is written the way a screen reads it.
    colour = pow(colour / (1.0 + max(colour - 0.7, 0.0)), vec3(1.0 / 2.2));
    // A lit shape takes the colour of a type and is never as dark as a face in shadow: a hole is seen by its wall.
    float on = 0.0;
    for (int i = 0; i < ${LIT}; i++) if (hit.y >= 0.0 && abs(lit[i] - hit.y) < 0.5) on = 1.0;
    float bright = max(colour.r, max(colour.g, colour.b));
    colour = mix(colour, accent * max(bright, 0.55), 0.7 * on);
  }
  gl_FragColor = vec4(colour, 1.0);
}
`;

/**
 * The shader of a solid. Its text changes only when the solid is built another
 * way, not when a size or a material changes. `wear[id]` is the material of
 * shape `id` (a place among the materials of the picture, -1 or nothing for
 * none). `care` says how much is done so a point asks only the shapes near
 * it (2 the most, 0 nothing); less care is a shorter list of sizes, for a
 * graphics card that takes few. With `written`, the sizes stand in the text
 * as numbers and the list stays empty: for a solid with more sizes than any
 * list takes, at the price of a new shader for every size that changes.
 */
export function program(tree: Node, wear: readonly number[] = [], care = 2, written = false): Program {
  const w = new Writer(wear, care, written);
  const answer = write(w, tree, "p", "  ", true);
  // The list is given in fours, and its length in steps of eight, so a solid that grows a little keeps its shader.
  const sizes = Math.max(8, Math.ceil(Math.ceil(w.values.length / 4) / 8) * 8);
  const source = `${HEAD.replace("SIZES", String(sizes))}vec3 map(vec3 p) {\n${w.lines.join("\n")}\n  return ${answer};\n}\n${TAIL}`;
  const values = w.values.concat(new Array<number>(sizes * 4 - w.values.length).fill(0));
  return { source, values };
}

/** Where a ray from `eye` along `ray` (of length one) arrives at the solid, and at which shape. */
export function cast(tree: Node, eye: Vec, ray: Vec, far: number, box?: [Vec, Vec] | null): { at: Vec; id: number } | null {
  let t = 0;
  if (box) {
    // Only inside the box the solid stands in.
    let from = 0, to = far;
    for (let i = 0; i < 3; i++) {
      const turn = 1 / (Math.abs(ray[i]) < 1e-9 ? 1e-9 : ray[i]);
      const a = (box[0][i] - eye[i]) * turn, b = (box[1][i] - eye[i]) * turn;
      from = Math.max(from, Math.min(a, b)); to = Math.min(to, Math.max(a, b));
    }
    if (from > to) return null;
    t = from; far = to + 1e-6;
  }
  for (let i = 0; i < 400 && t < far; i++) {
    const at: Vec = [eye[0] + ray[0] * t, eye[1] + ray[1] * t, eye[2] + ray[2] * t];
    const [d, id] = distance(tree, at);
    if (d < Math.max(1e-4, t * 1e-4)) return { at, id };
    t += d;
  }
  return null;
}

/** From where a solid is seen: the point looked at, how far away, and the two angles (radians) around and above it. */
export interface View { target: Vec; away: number; around: number; above: number }

/** Half of the angle the picture spans from top to bottom. */
export const HALF = 15 * RAD;

/**
 * The view that shows the whole box, from the front left, a little from above.
 * `shape` is the width of the picture over its height: a narrow picture has to stand further away.
 */
export function whole(low: Vec, high: Vec, shape = 1): View {
  const target: Vec = [(low[0] + high[0]) / 2, (low[1] + high[1]) / 2, (low[2] + high[2]) / 2];
  const reach = Math.max(1e-6, Math.hypot(high[0] - low[0], high[1] - low[1], high[2] - low[2]) / 2);
  const half = Math.atan(Math.tan(HALF) * Math.min(1, Math.max(0.05, shape)));
  return { target, away: reach / Math.sin(half) * 1.08, around: -60 * RAD, above: 28 * RAD };
}

/** The eye of a view and the three directions of its picture: to the right, up and forward. */
export function frame(view: View): { eye: Vec; right: Vec; up: Vec; fwd: Vec } {
  const ca = Math.cos(view.above), sa = Math.sin(view.above), cr = Math.cos(view.around), sr = Math.sin(view.around);
  const out: Vec = [ca * cr, ca * sr, sa];
  const eye: Vec = [view.target[0] + out[0] * view.away, view.target[1] + out[1] * view.away, view.target[2] + out[2] * view.away];
  const fwd: Vec = [-out[0], -out[1], -out[2]];
  const right: Vec = [-sr, cr, 0];
  const up: Vec = [-sa * cr, -sa * sr, ca];
  return { eye, right, up, fwd };
}

/** The ray through a place of the picture: `x` and `y` from -1 to 1 over its height, `x` wider by the picture's shape. */
export function rayAt(view: View, x: number, y: number): { eye: Vec; ray: Vec } {
  const { eye, right, up, fwd } = frame(view), spread = Math.tan(HALF);
  const ray: Vec = [0, 1, 2].map(i => fwd[i] + (x * right[i] + y * up[i]) * spread) as Vec;
  const length = Math.hypot(ray[0], ray[1], ray[2]);
  return { eye, ray: [ray[0] / length, ray[1] / length, ray[2] / length] };
}

const trim = (n: number) => String(Math.round(n * 100) / 100);

/** How large the box a solid stands in is, along x, y and z: `80 × 50 × 6`. */
export function sized(solid: Solid): string {
  if (!solid.low || !solid.high) return "";
  return [0, 1, 2].map(i => trim(solid.high![i] - solid.low![i])).join(" × ");
}

/** The solid a view shows: the one a person chose, or the last of the text, which is what the text builds up to. */
export function shownOf(found: Solids, chosen: string | null): Solid | undefined {
  return found.solids.find(solid => solid.path === chosen) ?? found.solids[found.solids.length - 1];
}

/** The innermost solid a place of the text is in. */
export function solidAt(found: Solids, offset: number): Solid | undefined {
  return found.solids.filter(solid => offset >= solid.start && offset <= solid.to).sort((a, b) => (a.to - a.start) - (b.to - b.start))[0];
}

/** The parameter the caret is in, without treating whitespace or a neighbour as its value. */
export function parameterAt(solid: Solid | undefined, offset: number): Parameter | undefined {
  return solid?.parameters?.find(p => offset >= p.start && offset <= p.end);
}

/** One representative dimension in the coordinates of the drawn solid. */
export function dimensionOf(node: Node, id: number, field: string): [Vec, Vec] | null {
  if ("parts" in node) {
    for (const part of node.parts) {
      const found = dimensionOf(part, id, field);
      if (found) return found;
    }
    return null;
  }
  if ("part" in node) {
    const line = dimensionOf(node.part, id, field);
    if (!line) return null;
    // The first copy of a row/ring or a mirror is the original part.
    if (node.kind === "turn") return [turned(line[0], node.by), turned(line[1], node.by)];
    if (node.kind === "move") {
      const shift = (p: Vec): Vec => [p[0] + node.by[0], p[1] + node.by[1], p[2] + node.by[2]];
      return [shift(line[0]), shift(line[1])];
    }
    return line;
  }
  if (node.id !== id) return null;
  if (node.kind === "box") {
    const [x, y, z] = node.size.map(n => n / 2);
    if (field === "wide") return [[-x, -y, z], [x, -y, z]];
    if (field === "deep") return [[x, -y, z], [x, y, z]];
    if (field === "high") return [[x, -y, -z], [x, -y, z]];
  }
  if (node.kind === "ball" && field === "radius") return [[0, 0, 0], [node.radius, 0, 0]];
  if (node.kind === "cylinder" || node.kind === "cone") {
    const h = node.high / 2, r = node.radius;
    if (field === "high") return [[r, 0, -h], [r, 0, h]];
    if (field === "radius") {
      const z = node.kind === "cone" ? -h : h;
      return [[0, 0, z], [r, 0, z]];
    }
    if (field === "top" && node.kind === "cone") return [[0, 0, h], [node.top, 0, h]];
  }
  return null;
}

/** Project a world point using the same camera as the shader. */
export function projectPoint(view: View, point: Vec, width: number, height: number): [number, number] | null {
  const { eye, right, up, fwd } = frame(view);
  const delta = point.map((n, i) => n - eye[i]);
  const dot = (direction: Vec) => delta.reduce((sum, n, i) => sum + n * direction[i], 0);
  const depth = dot(fwd);
  if (depth <= 0) return null;
  const scale = height / (2 * depth * Math.tan(HALF));
  return [width / 2 + dot(right) * scale, height / 2 - dot(up) * scale];
}

/** The shapes of the shown solid that the solid at the caret is made of: what is lit. */
export function litOf(found: Solids, shown: Solid | undefined, offset: number): number[] {
  const here = offset < 0 ? undefined : solidAt(found, offset);
  if (!here || !shown || (here === shown && here.made === "set")) return [];
  return here.ids.filter(id => shown.ids.includes(id)).slice(0, LIT);
}
