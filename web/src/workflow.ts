/**
 * A function as a workflow (crates/axiom-core/src/flow.rs): where its nodes
 * stand on a canvas, what a change on the canvas writes into the text, and a
 * walk through it with chosen outcomes. Nothing here touches the page: the
 * canvas (web/src/canvas.ts) draws what this module says.
 *
 * The text is the source. A change is a patch: one place of the text and what
 * is written there. Everything outside that place stays as it is, byte for
 * byte, and the graph is read again from the new text.
 */

export interface Span { start: number; end: number }

export interface Port {
  /** The label of the case; empty for what simply follows. */
  name: string;
  at: Span | null;
  /** What the case does: a new target replaces it. */
  body: Span | null;
  to: string | null;
  /** A member no case takes yet. */
  open: boolean;
}

export interface FlowNode {
  /** Finite answers known for a simulated call. */
  members?: string[];
  /** The way to the node by the labels of its cases; text written above does not change it. */
  id: string;
  kind: "trigger" | "action" | "decision" | "end" | "source";
  label: string;
  detail: string;
  start: number;
  end: number;
  /** The call or the result: what a change of the node replaces. */
  edit: Span | null;
  /** The whole step, as it is written again when another branch is wired to it. */
  step: Span | null;
  /** The block of its cases: a new case is written at its end. */
  block: Span | null;
  ports: Port[];
  input: string;
  output: string;
  effects: string[];
  notes: string[];
}

export interface Workflow {
  /** Finite inputs known from this function's routes. */
  members?: string[];
  name: string;
  path: string;
  start: number;
  end: number;
  input: string;
  output: string;
  results: string[];
  names: string[];
  nodes: FlowNode[];
}

/** A function as something a workflow can call. */
export interface Action {
  name: string;
  path: string;
  input: string;
  output: string;
  effects: string[];
  gives: string[];
  start: number;
  end: number;
  /** Where its contract is written: a change of the contract replaces it. */
  contract: Span | null;
  /** The contract has a `!`: it says what it touches, be it nothing. */
  says_effects: boolean;
}

export interface Workflows { flows: Workflow[]; actions: Action[] }

/** One place of the text and what is written there. */
export interface Patch { start: number; end: number; text: string }

export const apply = (text: string, patch: Patch): string => text.slice(0, patch.start) + patch.text + text.slice(patch.end);

// ---- Where the nodes stand ----

export const WIDTH = 228, HEAD = 64, OUT = 27, ROW = 25, NOTE = 22, FOOT = 6, ACROSS = 68, DOWN = 22, EDGE = 24;

/** The ports a node shows as rows: every case, not what simply follows. */
export const rows = (node: FlowNode): Port[] => node.ports.filter(port => port.name !== "");

/**
 * Whether a node pushes a set on to what follows it: a trigger what came in, an
 * action what it gives, a decision the set it is taken over. Such a node has a
 * row for that set under its head; its cases come out of it.
 */
export const pushes = (node: FlowNode): boolean => node.kind === "trigger" || node.kind === "action" || node.kind === "decision";

/** The set a node pushes on, as it is written; empty when it pushes none. */
export const pushed = (flow: Workflow, node: FlowNode): string =>
  node.kind === "trigger" ? flow.input : node.kind === "action" ? node.output : node.kind === "decision" ? node.detail : "";

export const heightOf = (node: FlowNode): number => HEAD + (pushes(node) ? OUT : 0) + rows(node).length * ROW + node.notes.length * NOTE + FOOT;

/** Where a wire leaves a node, from its top: the row of the port, or the row of the set for what simply follows. */
export function portY(node: FlowNode, port: Port): number {
  const index = rows(node).indexOf(port), under = HEAD + (pushes(node) ? OUT : 0);
  return index < 0 ? (pushes(node) ? HEAD + OUT / 2 : HEAD / 2) : under + index * ROW + ROW / 2;
}

/** How many colours a type can have on the canvas. */
export const HUES = 7;

/**
 * The colour of a type on the canvas, as a number below HUES: the same text
 * always has the same one, so a set is followed by its colour from the node
 * that gives it to the node that takes it. Two types can share a colour; the
 * name beside it tells them apart. -1 for no type.
 */
export function hueOf(type: string): number {
  const written = type.replace(/\s+/g, "");
  if (written === "") return -1;
  let hash = 2166136261;
  for (let i = 0; i < written.length; i++) hash = Math.imul(hash ^ written.charCodeAt(i), 16777619);
  return (hash >>> 0) % HUES;
}

/**
 * Whether a type holds many values at once (`List(Order)`, `Set(Order)`)
 * instead of one member of a set. The checker does not read these two yet
 * (they belong to the accepted algorithm design); the canvas only draws them
 * differently. Axiom writes them with round brackets only
 * (docs/sketch/59-sets-and-maps.axiom).
 */
export const manyOf = (type: string): boolean => /^(List|Set)\s*\(/.test(type.trim());

export interface Place { x: number; y: number; width: number; height: number }
export interface Layout { places: Map<string, Place>; width: number; height: number }

/**
 * The nodes from left to right: a node stands one column behind the node that
 * leads to it, in the middle of everything it leads to. `moved` holds the
 * nodes a person has dragged somewhere else; that is layout only and never
 * reaches the text.
 */
export function layout(flow: Workflow, moved: Record<string, [number, number]> = {}): Layout {
  const byId = new Map(flow.nodes.map(node => [node.id, node]));
  const places = new Map<string, Place>();
  const place = (node: FlowNode, depth: number, top: number): number => {
    // A node is placed once; a second way to it would be a wire, not a copy.
    if (places.has(node.id)) return 0;
    const own = heightOf(node);
    const spot: Place = { x: EDGE + depth * (WIDTH + ACROSS), y: top, width: WIDTH, height: own };
    places.set(node.id, spot);
    let used = 0;
    for (const port of node.ports) {
      const next = port.to ? byId.get(port.to) : undefined;
      if (!next || places.has(next.id)) continue;
      const taken = place(next, depth + 1, top + used);
      if (taken > 0) used += taken + DOWN;
    }
    const below = Math.max(0, used - DOWN);
    spot.y = top + Math.max(0, (below - own) / 2);
    return Math.max(own, below);
  };
  let top = EDGE;
  for (const node of flow.nodes) {
    // What nothing leads to still stands on the canvas, under the rest.
    if (!places.has(node.id)) top += place(node, 0, top) + DOWN;
  }
  for (const [id, [x, y]] of Object.entries(moved)) {
    const spot = places.get(id);
    if (spot) { spot.x = x; spot.y = y; }
  }
  let width = 0, height = 0;
  for (const spot of places.values()) {
    width = Math.max(width, spot.x + spot.width);
    height = Math.max(height, spot.y + spot.height);
  }
  return { places, width: width + EDGE, height: height + EDGE };
}

/** Y of a receiving socket, shared by the wire geometry and the card. */
export const inputY = (): number => HEAD / 2;

/** A wire as an SVG path: out of the right side of a port, into the left side of a node. */
export function wirePath(from: Place, y: number, to: Place): string {
  const ax = from.x + from.width, ay = from.y + y, bx = to.x, by = to.y + inputY();
  const bend = Math.max(24, Math.abs(bx - ax) / 2);
  return `M${ax} ${ay}C${ax + bend} ${ay} ${bx - bend} ${by} ${bx} ${by}`;
}

// ---- Finding things ----

export const nodeOf = (flow: Workflow, id: string | null): FlowNode | undefined => flow.nodes.find(node => node.id === id);

// ---- How large the sheet is seen ----

/** The zoom of a canvas: 1 is the size the sheet is drawn in. */
export const ZOOM = { least: 0.3, most: 2, step: 0.1 };

/** A zoom the canvas can take: within its ends, in whole percent. */
export const zoomTo = (value: number): number =>
  Math.round(Math.min(ZOOM.most, Math.max(ZOOM.least, Number.isFinite(value) ? value : 1)) * 100) / 100;

/** The zoom at which a sheet is seen whole in a view; never larger than it is drawn. */
export const fitZoom = (sheet: { width: number; height: number }, view: { width: number; height: number }): number =>
  zoomTo(Math.min(1, view.width / Math.max(sheet.width, 1), view.height / Math.max(sheet.height, 1)));

/** How far a view is scrolled after a change of zoom, so that the place `at` of the view shows what it showed before. */
export const scrollFor = (scroll: number, at: number, from: number, to: number): number =>
  Math.max(0, Math.round(((scroll + at) / from) * to - at));

/** The workflow a place of the text is in. */
export const flowAt = (found: Workflows, offset: number): Workflow | undefined =>
  found.flows.find(flow => offset >= flow.start && offset <= flow.end);

/** What a node covers in the text: its whole step when it has one. */
const reach = (node: FlowNode): Span => node.step ?? { start: node.start, end: node.end };

/** The node a place of the text belongs to: the smallest step around it. */
export function nodeAt(flow: Workflow, offset: number): FlowNode | undefined {
  let best: FlowNode | undefined;
  for (const node of flow.nodes) {
    const span = reach(node);
    if (node.kind === "trigger" || offset < span.start || offset > span.end) continue;
    if (!best || span.end - span.start < reach(best).end - reach(best).start) best = node;
  }
  return best ?? (offset >= flow.start && offset <= flow.end ? flow.nodes[0] : undefined);
}

/** The names a person has given so far, so a new one does not take one of them. */
const taken = (found: Workflows): Set<string> => new Set(found.actions.map(action => action.name));

/** `name`, or `name2`, `name3`, … when it is taken. */
export function fresh(found: Workflows, name: string): string {
  const names = taken(found);
  if (!names.has(name)) return name;
  for (let n = 2; ; n++) if (!names.has(`${name}${n}`)) return `${name}${n}`;
}

// ---- What a change writes ----

/** The spaces a line starts with. */
export function indentAt(text: string, offset: number): string {
  const from = text.lastIndexOf("\n", offset - 1) + 1;
  return /^[ \t]*/.exec(text.slice(from))![0];
}

const STEP = "    ";

/** The call of an action, or the subject of a decision, or the result of an end. */
export function rewrite(node: FlowNode, value: string): Patch | null {
  return node.edit ? { start: node.edit.start, end: node.edit.end, text: value } : null;
}

/** An action as the step of a case: a `match` over what it gives, every member still open, or its result passed on. */
export function actionStep(action: Action, argument: string, indent: string): string {
  const call = `${action.name}(${argument})`;
  return action.gives.length > 1 ? `match ${call}: ${action.output} {\n${indent}}` : `return ${call}`;
}

/** The step of a node as it is written under another case: the same text, moved to the indentation of that case. */
export function stepOf(text: string, node: FlowNode, indent: string): string {
  const span = reach(node), base = indentAt(text, span.start);
  return text.slice(span.start, span.end).split("\n")
    .map((line, i) => (i === 0 ? line : indent + (line.startsWith(base) ? line.slice(base.length) : line.trimStart())))
    .join("\n");
}

/** The indentation the cases of a node are written with. */
function caseIndent(text: string, node: FlowNode): string {
  const first = node.ports.find(port => port.at);
  if (first?.at) return indentAt(text, first.at.start);
  return (node.block ? indentAt(text, node.block.start) : "") + STEP;
}

/**
 * A port is wired to a step. A case that is written gets a new body; a member
 * no case takes gets its case, at the end of the block. `make` writes the
 * step for the indentation of the case.
 */
export function wire(text: string, node: FlowNode, port: Port, make: (indent: string) => string): Patch | null {
  if (port.body && port.at) return { start: port.body.start, end: port.body.end, text: make(indentAt(text, port.at.start)) };
  if (port.at) {
    // A case with nothing behind its arrow: the step goes to the end of its line.
    const line = text.indexOf("\n", port.at.end), end = line < 0 ? text.length : line;
    return { start: end, end, text: ` ${make(indentAt(text, port.at.start))}` };
  }
  if (!node.block) return null;
  const indent = caseIndent(text, node), close = node.block.end - 1;
  const line = `${indent}${port.name} => ${make(indent)}\n`;
  const lineStart = text.lastIndexOf("\n", close - 1) + 1;
  // The closing brace on a line of its own: the case becomes the line before it.
  if (lineStart > node.block.start && text.slice(lineStart, close).trim() === "") return { start: lineStart, end: lineStart, text: line };
  return { start: close, end: close, text: `\n${line}${indentAt(text, node.block.start)}` };
}

/** A case is taken out again: its member is open, as before it was wired. */
export function unwire(text: string, port: Port): Patch | null {
  if (!port.at) return null;
  const last = port.body?.end ?? text.indexOf("=>", port.at.end) + 2;
  const lineStart = text.lastIndexOf("\n", port.at.start - 1) + 1;
  const lineEnd = text.indexOf("\n", last);
  const whole = text.slice(lineStart, port.at.start).trim() === "" && text.slice(last, lineEnd < 0 ? text.length : lineEnd).trim() === "";
  return whole ? { start: lineStart, end: lineEnd < 0 ? text.length : lineEnd + 1, text: "" } : { start: port.at.start, end: last, text: "" };
}

/** A list of members as a set: `paid, declined` gives `{paid, declined}`; a name stays a name. */
export function setOf(written: string): string {
  const value = written.trim();
  if (!value) return "{}";
  return value.includes(",") || value.includes(" ") ? `{${value.replace(/^\{|\}$/g, "").split(/[,\s]+/).filter(Boolean).join(", ")}}` : value;
}

/** A type as a person writes it into a field: a list of members becomes a set, anything that is already a type (a name, a set, a union, a function) stays as written. */
export function typeOf(written: string): string {
  const value = written.trim();
  if (!value) return "{}";
  return /[|&\\()]|->|→|\sof\s/.test(value) || /^\{.*\}$/.test(value) ? value : setOf(value);
}

/**
 * The contract of a function, written again: what it takes, what it gives
 * and the effects it says. No effects named stays unsaid where it was
 * unsaid (`a -> b`), and stays `! {}` where the contract said so.
 */
export function recontract(action: Action, takes: string, gives: string, touches: string): Patch | null {
  if (!action.contract) return null;
  const effects = touches.replace(/^!?\s*\{|\}$/g, "").split(/[,\s]+/).filter(Boolean);
  const says = effects.length > 0 || action.says_effects;
  return { start: action.contract.start, end: action.contract.end, text: `${typeOf(takes)} -> ${typeOf(gives)}${says ? ` ! {${effects.join(", ")}}` : ""}` };
}

/** Where a new function is written: after the last one of the file with its indentation, or at the end of the text. */
function slot(text: string, found: Workflows): { at: number; indent: string; before: string } {
  const last = [...found.actions].sort((a, b) => a.end - b.end).pop();
  if (!last) return { at: text.length, indent: "", before: text === "" || text.endsWith("\n") ? "" : "\n" };
  const lineEnd = text.indexOf("\n", last.end);
  return { at: lineEnd < 0 ? text.length : lineEnd, indent: indentAt(text, last.start), before: "\n" };
}

/** A function a workflow can call: its contract, with no body. */
export function newAction(text: string, found: Workflows, name: string, takes: string, gives: string): Patch {
  const { at, indent, before } = slot(text, found);
  const line = `${indent}${fresh(found, name)}: ${setOf(takes)} -> ${setOf(gives)} ! {}`;
  return { start: at, end: at, text: at === text.length && before === "" ? `${line}\n` : `${before}${line}` };
}

/** A workflow: a function that takes every state of its input and gives its first result. */
export function newWorkflow(text: string, found: Workflows, name: string, takes: string, gives: string): Patch {
  const { at, indent, before } = slot(text, found);
  const input = setOf(takes), output = setOf(gives);
  const first = output.replace(/^\{|\}$/g, "").split(",")[0].trim() || "done";
  const body = `${indent}${fresh(found, name)}: ${input} -> ${output} ! {} = {\n${indent}${STEP}event in ${input} => ${first}\n${indent}}`;
  return { start: at, end: at, text: at === text.length && before === "" ? `${body}\n` : `${before}${body}` };
}

/** A step made a function: the patch and the name it got, or why it cannot be one. */
export type Made = { patch: Patch; name: string } | { why: string };

/**
 * A step with everything behind it, written as a function of its own and
 * called where it stood. The body of a function is a tree, so two cases that
 * lead to one step are two copies of it; a step that is a function is called
 * by both and changed in one place.
 *
 * One patch, from the step to where the new function is written. The function
 * takes the one name of the workflow the step uses, gives what the workflow
 * gives, and says the effects of the actions in it.
 */
export function ownFunction(text: string, found: Workflows, flow: Workflow, node: FlowNode, name: string): Made {
  const step = node.step;
  if (!step || (node.kind !== "action" && node.kind !== "decision")) return { why: "Only an action or a decision, with what follows it, is made a function." };
  // It has to be all a case does: the call takes its place.
  const whole = flow.nodes.some(from => from.ports.some(port => port.to === node.id && port.body?.start === step.start && port.body.end === step.end));
  if (!whole) return { why: "This step is one line of a longer body. Only all that a case does is made a function." };
  // A call whose result leaves is one function already: another case calls it as it is.
  if (node.kind === "action" && !node.block) return { why: `This step is the one call of ${node.label} already; another case can call it too.` };
  const written = text.slice(step.start, step.end);
  const used = flow.names.filter(given => new RegExp(`(?<![\\w.])${given.replace(/[^\w]/g, "\\$&")}(?!\\w)`).test(written));
  if (used.length === 0) return { why: "This step uses no name of the workflow, so there is nothing to give a function." };
  if (used.length > 1) return { why: `This step uses ${used.join(" and ")}. A function takes one value.` };
  const [given] = used;
  // What the name stands for is written where the workflow takes it: `order in Order`.
  const trigger = flow.nodes.find(from => from.kind === "trigger");
  const taken = trigger?.ports
    .filter(port => port.to !== null && (node.id === port.to || node.id.startsWith(`${port.to}/`)))
    .map(port => /^(\w+) in (.+)$/.exec(port.name))
    .find(match => match?.[1] === given);
  if (!taken) return { why: `${given} is not what the workflow takes on this way, so its set is not written.` };
  const called = fresh(found, name.trim().replace(/[^A-Za-z0-9_]/g, "").replace(/^[0-9]+/, "") || "step");
  const { at, indent } = slot(text, found);
  const effects = [...new Set(flow.nodes.filter(below => below.id === node.id || below.id.startsWith(`${node.id}/`)).flatMap(below => below.effects))];
  const says = found.actions.find(action => action.path === flow.path)?.says_effects ?? effects.length > 0;
  const inner = indent + STEP;
  const made = `${indent}${called}: ${taken[2]} -> ${flow.output}${says ? ` ! {${effects.join(", ")}}` : ""} = {\n${inner}${given} in ${taken[2]} => ${stepOf(text, node, inner)}\n${indent}}`;
  return { name: called, patch: { start: step.start, end: at, text: `return ${called}(${given})${text.slice(step.end, at)}\n\n${made}` } };
}

// ---- A walk with chosen outcomes ----

export interface Walk {
  /** The nodes that were reached, in order. */
  nodes: string[];
  /** The port each of them was left by. */
  ports: Record<string, string>;
  /** What the workflow gives, when the walk reached an end. */
  result: string | null;
  /** The node that needs an outcome to go on. */
  waits: string | null;
  /** The walk stopped at a member no case takes. */
  open: boolean;
}

/**
 * The way through a workflow for outcomes that are given, not computed: which
 * case of the trigger comes in, and what each action gives. Nothing is called.
 */
export function walk(flow: Workflow, choices: Record<string, string>): Walk {
  const out: Walk = { nodes: [], ports: {}, result: null, waits: null, open: false };
  let node: FlowNode | undefined = flow.nodes[0];
  while (node && !out.nodes.includes(node.id)) {
    out.nodes.push(node.id);
    if (node.kind === "end") { out.result = node.label; break; }
    if (node.ports.length === 0) break;
    const only: Port | undefined = node.ports.length === 1 && (node.ports[0].name === "" || node.kind === "trigger") ? node.ports[0] : undefined;
    const chosen = choices[node.id];
    const port: Port | undefined = only ?? node.ports.find(candidate => candidate.name === chosen);
    if (!port) { out.waits = node.id; break; }
    out.ports[node.id] = port.name;
    if (port.open || !port.to) { out.open = true; break; }
    node = nodeOf(flow, port.to);
  }
  return out;
}
