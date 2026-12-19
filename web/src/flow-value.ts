import { check, valueAt } from "./core.js";
import type { Workflow } from "./workflow.js";

const path = /^[\p{L}_][\p{L}\p{N}_]*(?:\.[\p{L}_][\p{L}\p{N}_]*)*$/u;
const draft = /^\s*@draft\b/;
const probe = "_axiomFlowResult";

// Accept one decimal literal, never an expression or name from the input.
// The core assumes that a value handed to a function is in its input set.
// Its hover rounds large numbers, so leave those results undecided.
function literal(raw: string, domain: string): string | null {
  if (raw.length > 64 || !/^[+-]?\d+(?:\.\d+)?$/.test(raw)) return null;
  const n = Number(raw);
  if (!Number.isFinite(n) || Math.abs(n) >= 1e15) return null;
  if (domain === "Natural" || domain === "Integer") {
    if (!Number.isInteger(n) || (domain === "Natural" && n < 0)) return null;
  } else if (domain !== "Number") return null;
  const magnitude = raw.replace(/^[+-]?0*(?=\d)/, "").replace(/(\.\d*?)0+$/, "$1").replace(/\.$/, "");
  if (String(Math.abs(n)) !== magnitude) return null;
  return String(n);
}

/**
 * On an explicit test run, ask for the hover of a temporary numeric call.
 * The original editor buffer is never written. The core checks every call
 * for ! {} and imposes its own step and depth bounds (evaluate.rs).
 */
export function calculated(uri: string, text: string, flow: Workflow, input: string, beside: { uri: string; text: string }[]): string | null {
  const argument = literal(input.trim(), flow.input);
  const trigger = flow.nodes[0];
  if (argument === null || !trigger?.block || trigger.effects.length || !path.test(flow.path)) return null;
  if (draft.test(text) || text.includes(probe) || beside.some(file => draft.test(file.text))) return null;

  // A missing effects annotation is different from a declared pure function.
  const header = text.slice(flow.start, trigger.block.start);
  const contract = /^([\p{L}_][\p{L}\p{N}_]*)\s*:\s*(Number|Integer|Natural)\s*(?:->|→)\s*(Number|Integer|Natural)\s*!\s*\{\s*\}\s*=\s*$/u.exec(header);
  if (!contract || contract[1] !== flow.path.split(".").at(-1) || contract[2] !== flow.input || contract[3] !== flow.output) return null;

  try {
    if (check(uri, text, beside).some(finding => finding.severity === "error")) return null;
    const at = text.length + 1;
    const shown = valueAt(uri, `${text}\n${probe} = ${flow.path}(${argument})\n`, at, beside);
    if (!shown?.worked_out || shown.start !== at || shown.path !== probe || shown.notes.length || shown.quoted || shown.value === null) return null;
    const number = literal(shown.value, flow.output);
    if (number === null) return null;
    // A hover rounds to twelve significant digits. Only compare its text
    // with the expectation if the original result survives that round trip.
    const equality = text + "\n" + probe + " = " + flow.path + "(" + argument + ") == " + number + "\n";
    const checked = valueAt(uri, equality, at, beside);
    return checked?.worked_out && checked.start === at && checked.path === probe
      && !checked.notes.length && !checked.quoted && checked.value === "true" ? number : null;
  } catch {
    // No prediction if the source cannot be analysed or the core reached a limit.
    return null;
  }
}
