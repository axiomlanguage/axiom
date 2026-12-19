/** A single analysis feeds the diagram and the choices on the sample node. */
import { routesOf, workflowsOf, type Way } from "./core.js";
import { type Workflow, type Workflows } from "./workflow.js";
import { simulate, type Simulation } from "./flow-test.js";
import { calculated } from "./flow-value.js";
import type { Reply } from "./flow-view.js";

type Source = { uri: string; text: string };

/** The file canvas also covers functions nested in projects. Keep custom views intact. */
export function flowWays(ways: Way[] | undefined, otherLanguage: boolean): Way[] {
  const all: Way[] = ways ?? [{ name: "boxes", by: "editor" }];
  if (otherLanguage || all.some(w => w.name === "workflow")) return all;
  const docs = all.findIndex(w => w.by === "editor" && w.name === "docs");
  const result = all.slice();
  result.splice(docs < 0 ? all.length : docs, 0, { name: "workflow", by: "editor" });
  return result;
}

export function readFlows(uri: string, text: string, beside: Source[] = [], held?: Source): Workflows {
  const data = workflowsOf(uri, text, beside, held);
  if (!data.flows.length) return data;
  const routes = routesOf(uri, text, beside, held);
  // An open domain has a route named by the domain itself (e.g. Number).
  // It does not enumerate the values that can go through that route.
  const members = (domain: string, names?: string[]) =>
    domain === "Bool" ? ["true", "false"] : names?.length === 1 && names[0] === domain ? undefined : names;
  const inputs = new Map(routes.filter(r => r.kind === "input" && !r.unclear).map(r => [r.owner, r]));
  for (const flow of data.flows) {
    flow.members = members(flow.input, inputs.get(flow.path)?.members.map(m => m.name));
    for (const node of flow.nodes) {
      if (node.kind !== "action" && node.kind !== "decision") continue;
      // Match a case by its original source offset. A declared return call
      // has no match, but its own contract can still list the allowed replies.
      const branch = node.ports.find(p => p.at !== null);
      const route = branch && routes.find(r => r.owner === flow.path && r.kind === "match"
        && !r.unclear && r.members.some(m => m.case?.start === branch.at?.start));
      const same = data.actions.filter(a => (a.path === node.label || a.name === node.label) && a.output === node.output);
      const full = flow.path.split(".").slice(0, -1).concat(node.label).join(".");
      const local = same.find(a => a.path === full) ?? (same.length === 1 ? same[0] : undefined);
      node.members = members(node.output || node.detail, local?.gives.length ? local.gives : route?.members.map(m => m.name));
    }
  }
  return data;
}

export interface Sample {
  input: string;
  expected: string;
  history: Reply[];
}

export const blank = (): Sample => ({ input: "", expected: "", history: [] });

export function runSample(source: Source, beside: Source[], flow: Workflow, sample: Sample): Simulation {
  const { input, expected, history } = sample;
  const report = simulate(flow, input, expected, Object.fromEntries(history.map(r => [r.node, r.value])));
  if (report.status !== "unknown" || history.length || !/^(Number|Integer|Natural)$/.test(flow.output)) return report;
  const actual = calculated(source.uri, source.text, flow, input, beside);
  if (actual === null) return report;
  // The same Axiom comparison applies to an arithmetic result and a literal.
  const last = report.nodes.at(-1);
  if (!last) return report;
  const nodes = flow.nodes.map(node => node.id === last && node.kind === "end"
    ? { ...node, label: actual } : node);
  return simulate({ ...flow, nodes }, input, expected, {});
}
