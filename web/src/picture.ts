/**
 * The picture of a text: every declaration is a box, nested like the text,
 * and a function shows how it routes: its cases side by side, under each
 * what it gives or the decision it takes next. A click goes to the place in
 * the text; the box and the case at the caret are lit; the state of each
 * part (crates/axiom-core/src/routes.rs) tints its box.
 *
 * A box is as large as what it has to say, never smaller than its label:
 * the picture is read, not measured. (Before 2026-12-07 a part got as much
 * of the panel as it had text, as docs/sketch/29-picture.axiom says; a one
 * line function was a strip and a long one an empty field.) Cases stand side
 * by side with one line between them, each as wide as the results under it.
 */
import type { Finding, Route } from "./core.js";

/** One declaration of the text: `message` is its path, `severity` its kind, `key` its state. */
export type Outline = Finding;

export interface Node {
  name: string;
  path: string;
  kind: string;
  state: string;
  /** Of a target: what its split lacks; of a field it states: the step. */
  note?: string;
  /** Of a target: the targets that come first. */
  after?: string;
  start: number;
  end: number;
  parts: Node[];
}

/** The tree of a text: the file, and its declarations nested by their spans. */
export function tree(outline: Outline[], length: number): Node {
  const root: Node = { name: "", path: "", kind: "file", state: "", start: 0, end: length, parts: [] };
  const sorted = [...outline].sort((a, b) => a.start - b.start || b.end - a.end);
  const stack: Node[] = [root];
  for (const o of sorted) {
    const node: Node = {
      name: o.message.split(".").pop() ?? o.message, path: o.message, kind: o.severity,
      state: o.key ?? "", note: o.note, after: o.after, start: o.start, end: Math.max(o.end, o.start), parts: [],
    };
    while (stack.length > 1 && !(node.start >= stack[stack.length - 1].start && node.end <= stack[stack.length - 1].end)) stack.pop();
    stack[stack.length - 1].parts.push(node);
    stack.push(node);
  }
  return root;
}

/**
 * The tree of a text by the paths of its declarations: `Desk.Hub.route` is
 * a part of `Desk.Hub`, wherever it is written. In the nested form that is
 * the tree of the spans; in the stream form, where a part stands under an
 * `at` line and not inside its parent, it is still the same tree.
 */
export function nest(outline: Outline[], length: number): Node {
  const root: Node = { name: "", path: "", kind: "file", state: "", start: 0, end: length, parts: [] };
  const byPath = new Map<string, Node>();
  for (const o of [...outline].sort((a, b) => a.start - b.start || b.end - a.end)) {
    const cut = o.message.lastIndexOf(".");
    const node: Node = {
      name: o.message.slice(cut + 1), path: o.message, kind: o.severity,
      state: o.key ?? "", note: o.note, after: o.after, start: o.start, end: Math.max(o.end, o.start), parts: [],
    };
    (byPath.get(cut < 0 ? "" : o.message.slice(0, cut)) ?? root).parts.push(node);
    if (!byPath.has(node.path)) byPath.set(node.path, node);
  }
  return root;
}

/** The node whose own span holds `offset` and starts last: the one the caret is in, in either form. */
export function holding(root: Node, offset: number): Node | null {
  let found: Node | null = null;
  const walk = (node: Node): void => {
    for (const part of node.parts) {
      if (part.start <= offset && offset <= part.end && (!found || part.start >= found.start)) found = part;
      walk(part);
    }
  };
  walk(root);
  return found;
}

/** The innermost node that holds `offset`. */
export function innermost(root: Node, offset: number): Node {
  for (const part of root.parts) if (part.start <= offset && offset <= part.end) return innermost(part, offset);
  return root;
}

/**
 * One case of a decision: its label as written (`wet`, `day in Day`), where
 * it is, where its body ends, and what it leads to: a result (`gives`) or
 * the decisions taken inside it (`inner`). An open case is a member no case
 * takes yet.
 */
export interface Case { label: string; at: number; end: number; open: boolean; gives: string; inputs?: string[]; inner: Flow[] }

/** One decision: the cases of a function (`input`) or of a `match` on `subject`. */
export interface Flow { owner: string; kind: string; subject: string; at: number; cases: Case[]; unclear: boolean }

/** A value of a set: the member chosen, or the members it is still open between. */
export interface Choice { chosen: string; open: string[] }

export interface Flows { flows: Map<string, Flow[]>; choices: Map<string, Choice> }

/** Project the reader's UTF-16 positions onto the exact source it read. */
export function flowsOf(routes: Route[], text: string): Flows {
  const choices = new Map<string, Choice>();
  const all: Flow[] = [];
  for (const route of routes) {
    if (route.kind === "choice") {
      const chosen = route.members.find(m => m.case);
      choices.set(route.owner, { chosen: chosen?.name ?? "", open: chosen ? [] : route.members.map(m => m.name) });
      continue;
    }
    const cases: Case[] = route.rows.map(({ at, end, result }) => ({
      label: text.slice(at.start, at.end), at: at.start, end, open: false,
      gives: result ? text.slice(result.start, result.end) : "…", inner: [],
    }));
    for (const rows of route.image ?? []) {
      const inputs = rows.map(row => cases[row].label);
      for (const row of rows) cases[row].inputs = inputs;
    }
    for (const name of route.open) cases.push({ label: name, at: -1, end: -1, open: true, gives: "", inner: [] });
    if (!cases.length) continue;
    const subject = route.subject ? text.slice(route.subject.start, route.subject.end).trim() : "";
    all.push({ owner: route.owner, kind: route.kind, subject, at: route.start, cases, unclear: route.unclear });
  }
  // A decision whose place lies in the body of a case is taken inside that case: the innermost one.
  const flows = new Map<string, Flow[]>();
  for (const flow of all) {
    let parent: Case | null = null;
    for (const other of all) {
      if (other === flow) continue;
      for (const c of other.cases) if (!c.open && c.at < flow.at && flow.at <= c.end && (!parent || c.at > parent.at)) parent = c;
    }
    if (parent) parent.inner.push(flow);
    else flows.set(flow.owner, [...(flows.get(flow.owner) ?? []), flow]);
  }
  return { flows, choices };
}

/** How many columns a decision needs: one per case that gives a result, and those of the decisions inside the others. */
export function leaves(flow: Flow): number {
  return flow.cases.reduce((sum, c) => sum + (c.inner.length ? Math.max(...c.inner.map(leaves)) : 1), 0);
}

/** Where the first field of `line` ends: at the first comma outside brackets and quoted text, or at its end. */
export function fieldEnd(line: string): number {
  let depth = 0, quoted = false;
  for (let i = 0; i < line.length; i++) {
    const c = line[i];
    if (quoted) { if (c === "\\") i++; else if (c === '"') quoted = false; continue; }
    if (c === '"') quoted = true;
    else if ("({[".includes(c)) depth++;
    else if (")}]".includes(c)) depth--;
    else if (c === "," && depth <= 0) return i;
  }
  return line.length;
}

/** What the page tells the picture besides the tree. */
export interface Shown {
  /** The decisions and choices of the text. */
  flows: Flows;
  /** The first line of a declaration behind its name: its signature or its value. */
  about(node: Node): string;
  /** The colour of a member in the wiring (`.w0` to `.w6`), or undefined. */
  colour(name: string): number | undefined;
  /** The member at the caret. */
  lit: string;
  /** The node at the caret, and the caret among the offsets of the cases (-1: not in this text). */
  here: Node | null;
  caret: number;
  /** A click: the offset in the text of the active view, or the offset of a case in the nested form. */
  pick(node: Node, at: number): void;
  /** The view whose text the boxes stand for: a box says it with its place, for the context menu (web/src/menu.ts). */
  surface?: string;
}

const el = (tag: string, cls: string, text = ""): HTMLElement => {
  const made = document.createElement(tag);
  made.className = cls;
  if (text) made.textContent = text;
  return made;
};

/** A text with the members of the wiring in their colours. */
function painted(text: string, shown: Shown, cls: string): HTMLElement {
  const into = el("span", cls);
  for (const piece of text.split(/([A-Za-z_][A-Za-z0-9_]*)/)) {
    const index = shown.colour(piece);
    if (index === undefined) { into.append(piece); continue; }
    into.append(el("span", `w w${index}${piece === shown.lit ? " lit" : ""}`, piece));
  }
  return into;
}

function drawFlow(flow: Flow, node: Node, shown: Shown): HTMLElement {
  const box = el("div", `flow${flow.unclear ? " unclear" : ""}`);
  if (flow.subject) box.append(painted(flow.subject, shown, "flow-subject"));
  const cases = el("div", "cases");
  for (const c of flow.cases) {
    const column = el("div", `case${c.open ? " open" : ""}`);
    column.style.flexGrow = String(c.inner.length ? Math.max(...c.inner.map(leaves)) : 1);
    if (!c.open && shown.caret >= c.at && shown.caret <= c.end) column.classList.add("here");
    column.append(painted(c.label, shown, "case-label"));
    if (c.open) column.append(el("span", "case-gives", "open"));
    else if (c.inner.length) for (const inner of c.inner) column.append(drawFlow(inner, node, shown));
    else column.append(painted(c.gives, shown, "case-gives"));
    column.title = c.open ? `${c.label}: no case takes it yet` : `${c.label} => ${c.inner.length ? c.inner.map(i => i.subject).join(", ") : c.gives}`;
    if (c.inputs && c.inputs.length > 1) column.title += `\nInputs giving this result: ${c.inputs.join(", ")}`;
    column.addEventListener("click", event => { event.stopPropagation(); shown.pick(node, c.at); });
    cases.append(column);
  }
  box.append(cases);
  return box;
}

function drawNode(node: Node, shown: Shown): HTMLElement {
  const box = el("div", "box");
  box.dataset.kind = node.kind;
  box.dataset.start = String(node.start);
  box.dataset.end = String(node.end);
  if (shown.surface) box.dataset.surface = shown.surface;
  if (node.state) box.dataset.state = node.state;
  if (node === shown.here) box.classList.add("here");
  box.title = `${node.kind} ${node.path}${node.state ? ` · ${node.state}` : ""}${node.after ? ` · after ${node.after}` : ""}${node.note ? ` · ${node.note}` : ""}`;
  const head = el("div", "box-head");
  head.append(el("span", "box-label", node.name));
  const choice = shown.flows.choices.get(node.path);
  const about = shown.about(node);
  if (choice?.open.length) {
    head.append(painted(about.replace(/^:\s*/, ""), shown, "box-about"));
    head.append(painted(choice.open.join(" | "), shown, "box-about choice open"));
  } else if (about) head.append(painted(about, shown, "box-about"));
  // A target: what it waits for, and what its parts do not give or give beyond it.
  if (node.after) head.append(el("span", "box-about", `after ${node.after}`));
  if (node.note && node.kind !== "value") head.append(el("span", "box-about open", node.note));
  if (node.state && node.kind !== "function" && node.kind !== "value") head.append(el("span", "box-state", node.state === "effects" ? "state at the ends" : node.state));
  box.append(head);
  for (const flow of shown.flows.flows.get(node.path) ?? []) box.append(drawFlow(flow, node, shown));
  if (node.parts.length) {
    const parts = el("div", "box-parts");
    for (const part of node.parts) parts.append(drawNode(part, shown));
    box.append(parts);
  }
  box.addEventListener("click", event => { event.stopPropagation(); shown.pick(node, -1); });
  return box;
}

/** Draws the picture of `root` into `into`, and brings the box at the caret into view. */
export function draw(into: HTMLElement, root: Node, shown: Shown): void {
  into.replaceChildren(...root.parts.map(part => drawNode(part, shown)));
  // Of the cases around the caret only the innermost is lit.
  const around = [...into.querySelectorAll<HTMLElement>(".case.here")];
  for (const outer of around.slice(0, -1)) outer.classList.remove("here");
  const lit = around[around.length - 1] ?? into.querySelector<HTMLElement>(".box.here");
  if (!lit) return;
  // Only as far as needed, and only inside the picture: the page itself never moves.
  const frame = into.getBoundingClientRect(), at = lit.getBoundingClientRect();
  if (at.top < frame.top) into.scrollTop -= frame.top - at.top + 8;
  else if (at.bottom > frame.bottom) into.scrollTop += Math.min(at.bottom - frame.bottom + 8, at.top - frame.top);
}
