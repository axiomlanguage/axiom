/** The editor's compact diagram and sample node. Full wiring is still
 * available in the shared canvas. Only that editor can issue a text patch. */
import { Canvas, type Host } from "./canvas.js";
import { blank, readFlows, runSample, type Sample } from "./flow-data.js";
import { button, FlowGraph, make } from "./flow-graph.js";
import type { Simulation } from "./flow-test.js";
import { revise, visibleFlow } from "./flow-view.js";
import { nodeAt, nodeOf, type FlowNode, type Port, type Workflow, type Workflows } from "./workflow.js";

type Source = { uri: string; text: string };
type Cases = { samples: Sample[]; index: number; reports: (Simulation | null)[]; calls?: string };

function field(label: string, value: string, hint: string, choices: string[], change: (value: string) => void) {
  const holder = make("label", "flow-field", label);
  const input = make("input", "flow-value");
  input.setAttribute("aria-label", label);
  input.placeholder = hint;
  input.spellcheck = false;
  input.autocomplete = "off";
  input.value = value;
  input.addEventListener("input", () => change(input.value));
  holder.append(input);
  if (choices.length) {
    const values = make("datalist", "");
    values.id = "flow-" + label.split(" ")[0].toLowerCase();
    for (const choice of choices) values.append(new Option(choice, choice));
    input.setAttribute("list", values.id);
    holder.append(values);
  }
  return holder;
}

export class FlowEditor {
  private readonly canvas: Canvas;
  private readonly board = make("section", "flow-board");
  private readonly bar = make("div", "flow-bar");
  private readonly form = make("form", "flow-sample");
  private readonly result = make("div", "flow-result");
  private readonly details = make("div", "flow-details");
  private readonly graph = new FlowGraph({
    select: (node, port) => this.select(node, port),
    edit: node => this.edit(node),
    reply: (node, value) => this.reply(node, value),
  });
  private readonly cases = new Map<string, Cases>();
  private source: Source = { uri: "", text: "" };
  private beside: Source[] = [];
  private key = "";
  private found: Workflows = { flows: [], actions: [] };
  private flow?: Workflow;
  private selected = "";
  private lastCaret = -1;
  private editing = false;
  private get test() { return this.suite.reports[this.suite.index] ?? null; }
  private set test(result: Simulation | null) { this.suite.reports[this.suite.index] = result; }
  private readonly count = make("span", "flow-count");
  private suite: Cases = { samples: [blank()], index: 0, reports: [] };

  constructor(private root: HTMLElement, private host: Host) {
    this.canvas = new Canvas(root, host);
    const back = button("← Flow", "Return to the diagram and test cases", () => this.overview(), "flow-back");
    this.board.setAttribute("aria-label", "Flow diagram");
    this.form.setAttribute("aria-label", "Test input");
    this.form.addEventListener("submit", event => { event.preventDefault(); this.run(); });
    this.result.setAttribute("role", "status");
    this.board.append(this.bar, this.form, this.graph.root, this.result, this.details);
    root.prepend(back, this.board);
  }

  private get sample(): Sample { return this.suite.samples[this.suite.index]; }

  show(caret: number, beside: Source[], held?: Source) {
    const uri = this.host.name(), text = this.host.text(), key = JSON.stringify([uri, text, beside, held]);
    const changed = this.key !== key;
    if (changed) {
      if (uri !== this.source.uri) { this.flow = undefined; this.editing = false; }
      this.key = key;
      this.source = { uri, text };
      this.beside = beside;
      for (const suite of this.cases.values()) suite.reports = [];
      try { this.found = readFlows(uri, text, beside, held); }
      catch { this.found = { flows: [], actions: [] }; }
    }
    const moved = caret !== this.lastCaret;
    this.lastCaret = caret;
    const path = visibleFlow({ functions: this.found.flows, selected: this.flow?.path ?? "", caret: moved || changed ? caret : -1 });
    const flow = this.found.flows.find(each => each.path === path);
    const switched = flow !== this.flow;
    this.flow = flow;
    this.root.toggleAttribute("data-overview", !!flow && !this.editing);
    this.root.toggleAttribute("data-editing", !!flow && this.editing);
    if (flow && switched) {
      const name = JSON.stringify([uri, path]);
      this.suite = this.cases.get(name) ?? { samples: [blank()], index: 0, reports: [] };
      this.cases.set(name, this.suite);
      const calls = JSON.stringify(flow.nodes.filter(n => n.kind === "action").map(n => [n.id, n.label, n.detail, n.output, n.members]));
      if (calls !== this.suite.calls) {
        this.suite.calls = calls;
        for (const sample of this.suite.samples) sample.history = [];
      }
    }
    if (flow && (switched || moved)) {
      const near = nodeAt(flow, caret);
      if (near || switched) this.selected = near?.id ?? flow.path;
    }
    if (!flow || this.editing) {
      this.canvas.show(this.found, changed || moved ? caret : -1);
      return;
    }
    if (changed || switched || !this.form.childElementCount) this.controls(flow);
    if (changed || switched || moved) this.paint();
  }

  stay() { this.canvas.stay(); }
  openFlow(path: string) {
    const flow = this.found.flows.find(item => item.path === path);
    if (flow) {
      this.editing = false;
      this.lastCaret = -1;
      this.host.reveal(flow.start, flow.start + flow.name.length);
      this.overview();
    }
  }

  overview() {
    this.editing = false;
    if (!this.flow) return;
    this.root.setAttribute("data-overview", "");
    this.root.removeAttribute("data-editing");
    this.controls(this.flow);
    this.paint();
  }

  private edit(node: FlowNode) {
    this.editing = true;
    this.root.removeAttribute("data-overview");
    this.root.setAttribute("data-editing", "");
    this.canvas.show(this.found, node.start);
    this.host.reveal(node.start, node.end);
  }

  private select(node: FlowNode, branch?: Port) {
    const area = branch?.at ?? node;
    this.host.reveal(area.start, area.end);
    this.selected = node.id;
    this.paint();
  }

  private controls(flow: Workflow) {
    const functions = make("select", "flow-picker");
    functions.setAttribute("aria-label", "Function");
    for (const item of this.found.flows) functions.add(new Option(item.path, item.path, false, item === flow));
    functions.onchange = () => this.openFlow(functions.value);
    const cases = make("select", "flow-picker");
    cases.setAttribute("aria-label", "Test case");
    this.suite.samples.forEach((_, i) => cases.add(new Option("Test " + (i + 1), String(i), false, i === this.suite.index)));
    cases.title = "Test cases stay in this tab until it is reloaded";
    const choose = (index: number) => {
      this.suite.index = index;
      this.controls(flow);
      this.paint();
      this.form.querySelector("input")?.focus();
    };
    cases.onchange = () => choose(Number(cases.value));
    const add = button("+ Test", "New test case for this function", () => choose(this.suite.samples.push(blank()) - 1));
    const fit = button("Fit", "Fit with readable labels", () => this.graph.adjust(0));
    const less = button("−", "Zoom out", () => this.graph.adjust(-0.1));
    const more = button("+", "Zoom in", () => this.graph.adjust(0.1));
    const all = button("Run all", "Run each test using its current sample replies", () => {
      this.suite.reports = this.suite.samples.map(sample => runSample(this.source, this.beside, flow, sample));
      this.paint();
    });
    this.bar.replaceChildren(functions, cases, add);
    if (this.suite.samples.length > 1) this.bar.append(all, this.count);
    const zoom = make("div", "flow-zoom");
    zoom.append(less, fit, more);
    this.bar.append(zoom);
    const sample = this.sample;
    const update = (name: "input" | "expected", value: string) => {
      sample[name] = value;
      if (name === "input") sample.history = [];
      if (this.test) { this.test = null; this.paint(); }
    };
    const values = flow.members ?? [];
    const run = make("button", "flow-run", "▷ Run");
    run.type = "submit";
    run.title = "Test this input. Calls use sample replies.";
    run.setAttribute("aria-label", "Run test");
    this.form.replaceChildren(
      field("Input · " + flow.input, sample.input, values.slice(0, 3).join(" / ") || "Enter value", values, v => update("input", v)),
      field("Expected", sample.expected, "Optional", flow.results, v => update("expected", v)), run,
    );
  }

  private run() {
    if (!this.flow) return;
    this.test = runSample(this.source, this.beside, this.flow, this.sample);
    this.paint();
    if (this.test.status === "input") this.form.querySelector("input")?.focus();
  }

  private reply(node: string, value: string) {
    this.sample.history = revise({ history: this.sample.history, node, value });
    this.run();
  }

  private paint() {
    const flow = this.flow;
    if (!flow) return;
    const picker = this.bar.querySelector<HTMLSelectElement>('[aria-label="Test case"]');
    const reports = this.suite.reports;
    if (picker) for (const option of picker.options) {
      const status = reports[option.index]?.status;
      option.text = "Test " + (option.index + 1) + (status ? " · " + status : "");
    }
    this.count.textContent = reports.some(Boolean)
      ? reports.filter(r => r?.status === "pass").length + "/" + this.suite.samples.length + " passed" : "";
    this.graph.draw(flow, this.selected, this.test);
    this.result.hidden = !this.test;
    this.result.replaceChildren();
    if (this.test) this.report(flow, this.test);
    const node = nodeOf(flow, this.selected) ?? flow.nodes[0];
    const contract = node.kind === "trigger" ? flow.input + " → " + flow.output :
      node.kind === "action" ? node.input + " → " + node.output : node.detail || flow.output;
    const name = make("strong", "flow-selected", node.label);
    name.title = node.label;
    const signature = make("span", "flow-signature", contract);
    signature.title = contract;
    this.details.replaceChildren(name, signature);
    if (node.notes.length) {
      const note = make("span", "flow-note", node.notes.join(" "));
      note.title = note.textContent!;
      this.details.append(note);
    }
    this.details.append(button(this.host.locked() ? "Inspect" : "Edit", "Open wiring and the file overview", () => this.edit(node)));
  }

  private report(flow: Workflow, test: Simulation) {
    this.result.dataset.status = test.status;
    const line = make("div", "flow-feedback");
    const verdict = make("span", "", test.message);
    line.append(verdict);
    const history = this.sample.history;
    const last = history.at(-1);
    if (last) line.append(button("Back", "Change the last sample reply", () => this.reply(last.node, "")));
    line.append(button("Reset", "Clear the run and sample replies", () => {
      this.sample.history = [];
      this.test = null;
      this.paint();
    }));
    this.result.append(line);
    const wait = nodeOf(flow, test.waits);
    if (wait) {
      const actions = make("form", "flow-replies");
      const choices = wait.members?.length ? wait.members : wait.ports.map(p => p.name).filter(name => name && !name.includes(" in "));
      if (choices.length && choices.length <= 8) {
        for (const value of choices) actions.append(button(value, "Reply with " + value, () => this.reply(wait.id, value)));
      } else {
        const entry = field("Reply", "", wait.output, choices, () => {});
        const submit = make("button", "flow-control", "Use reply");
        submit.type = "submit";
        actions.append(entry, submit);
        actions.onsubmit = event => {
          event.preventDefault();
          const value = entry.querySelector("input")!.value;
          if (value.trim()) this.reply(wait.id, value);
        };
      }
      this.result.append(actions);
    }
    if (history.length) {
      const trail = make("div", "flow-trail");
      for (const item of history) {
        const action = nodeOf(flow, item.node);
        if (action) trail.append(button(action.label + " → " + item.value, "Change this reply", () => this.reply(item.node, "")));
      }
      this.result.append(trail);
    }
  }
}
