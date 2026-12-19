/** Convert the source reader's labels and the test form into Axiom values.
 * The generated simulator owns routing, bindings, validation and comparison. */
import { simulate as run, type Atom, type Branch, type Domain, type Step, type Verdict } from "./simulation.js";
import type { FlowNode, Port, Workflow } from "./workflow.js";

export interface Simulation {
  nodes: string[];
  ports: Record<string, string>;
  result: string | null;
  waits: string | null;
  status: Verdict;
  message: string;
}

const identifier = /^[\p{L}_][\p{L}\p{N}_]*$/u;
const reserved = /^(true|false|null)$/;

// A quoted name and the same unquoted name denote one member. "1" and
// "true" remain texts, distinct from the number and the boolean.
function quoted(value: string): Atom {
  return { text: identifier.test(value) && !reserved.test(value) ? value : JSON.stringify(value), kind: "text" };
}

function atom(written: string, fieldType = ""): Atom {
  const text = written.trim();
  if (!text) return { text, kind: "" };
  if (text.startsWith('"')) {
    try { return quoted(JSON.parse(text)); } catch { return { text, kind: "" }; }
  }
  if (/^'[^'\\]*'$/.test(text)) return quoted(text.slice(1, -1));
  if (fieldType === "Text" || fieldType === "String") return quoted(text);
  if (reserved.test(text)) return { text, kind: text === "null" ? "null" : "bool" };
  if (/^[+-]?\d+(\.\d+)?$/.test(text)) {
    // Keep every digit, including integers too large for a JS number.
    const [whole, fraction = ""] = text.replace(/^[+-]/, "").split(".");
    const decimal = fraction.replace(/0+$/, "");
    const digits = whole.replace(/^0+(?=\d)/, "") + (decimal ? "." + decimal : "");
    const negative = text.startsWith("-") && digits !== "0";
    return { text: (negative ? "-" : "") + digits, kind: decimal ? "number" : negative ? "integer" : "natural" };
  }
  return { text, kind: identifier.test(text) ? "name" : "" };
}

function branch(port: Port, domain: string): Branch {
  const binding = /^([\p{L}_][\p{L}\p{N}_]*)\s+in\s+(.+)$/u.exec(port.name);
  const binds = binding && binding[2] === domain ? binding[1] : "";
  const value = atom(port.name);
  return { name: port.name, literal: value.kind ? value.text : "", binds, next: port.to ?? "", open: port.open };
}

// Raw workflows may have no route metadata. A list of simple literals can
// be read directly, but never infer a complete domain from the cases taken.
function domain(name: string, members?: string[]): Domain {
  if (members?.length) return { name, members: members.map(member => atom(member).text) };
  if (/^\{[^{}]+\}$/.test(name)) {
    const values = name.slice(1, -1).split(",").map(token => atom(token));
    if (values.every(value => value.kind)) return { name, members: values.map(value => value.text) };
  }
  return { name, members: [] };
}

function step(flow: Workflow, node: FlowNode, replies: Record<string, string>): Step {
  const { id, kind, label, detail } = node;
  const name = kind === "trigger" ? flow.input : kind === "decision" ? detail : node.output;
  const members = node.members ?? (name === flow.input ? flow.members : undefined) ?? (name === flow.output ? flow.results : undefined);
  const answer = Object.hasOwn(replies, id) ? replies[id] : "";
  const subject = atom(label);
  // The evaluator can substitute local names inside a body string. A
  // sample field containing the same characters remains ordinary text.
  if (subject.kind === "text" && /\$[\p{L}_]/u.test(subject.text)) subject.kind = "";
  return {
    id, kind, subject, domain: domain(name, members),
    branches: node.ports.map(port => branch(port, name)), reply: atom(answer, name),
    // flow.rs writes a bound call's detail as "argument → name". A direct
    // return call has an extra end with no source expression of its own.
    binds: kind === "action" ? / → ([\p{L}_][\p{L}\p{N}_]*)$/u.exec(detail)?.[1] ?? "" : "",
    forwarded: kind === "end" && node.edit === null && node.step === null,
  };
}

export function simulate(flow: Workflow, input: string, expected: string, replies: Record<string, string>): Simulation {
  const report = run({
    first: flow.nodes[0]?.id ?? "", steps: flow.nodes.map(node => step(flow, node, replies)),
    given: atom(input, flow.input), expected: atom(expected, flow.output).text,
    output: domain(flow.output, flow.results),
  });
  const { trace, status, waits, result } = report;
  const last = flow.nodes.find(node => node.id === trace.nodes.at(-1));
  const messages: Record<Verdict, string> = {
    input: `Enter a sample value for ${flow.input}.`,
    invalid: last?.kind === "action" ? `Choose a valid reply for ${last.label}.` : `Enter a value in ${flow.input}.`,
    waiting: `Choose a sample reply for ${last?.label}.`,
    open: `No case handles this value at ${last?.label ?? flow.name}.`,
    unknown: `Cannot determine a result at ${last?.label ?? flow.name}.`,
    pass: `Passed · Returned ${result}.`, fail: `Expected ${expected.trim()}, got ${result}.`, done: `Returned ${result}.`,
  };
  return {
    nodes: trace.nodes, ports: Object.fromEntries(trace.ports.map(port => [port.id, port.name])),
    result: result || null, waits: waits || null, status, message: messages[status],
  };
}
