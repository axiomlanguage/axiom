/**
 * The debugger of Axiom for every editor that speaks the Debug Adapter
 * Protocol: `node debugAdapter.js`, messages on stdin and stdout, nothing
 * else on stdout.
 *
 * A value has no effects and a bound, so it is worked out once at the
 * launch and recorded. Each request only moves in the recording, forward or
 * back. Where a step or a breakpoint lands is decided in debug-policy.axiom.
 */
import { isAbsolute } from "node:path";
import { arrives, breakpointLine, stepLands, stopReason } from "./debug-policy";
import { fileKey, pathOf, Program, type Ask, type Moment, type Part, type Recording, type Shown } from "./debugProgram";

const THREAD = 1;
const UNCAUGHT = "stopped";
type Json = Record<string, unknown>;
interface Request { seq: number; type: string; command: string; arguments?: Json }
interface Breakpoint { id: number; line: number }
interface Run {
  program: Program; ask: Ask; recording: Recording; stopOnEntry: boolean; quiet: boolean;
  /** The line of each moment, and the moment of the same call before it. */
  lines: number[]; before: (number | undefined)[];
}

class DebugSession {
  private seq = 1;
  private lineBase = 1;
  private columnBase = 1;
  private run?: Run;
  private configured = false;
  private begun = false;
  private ended = false;
  private at = -1;
  private stopAtErrors = true;
  private nextBreakpoint = 1;
  private readonly breakpoints = new Map<string, Breakpoint[]>();
  private held: (() => Json[])[] = [];
  private readonly sources: string[] = [];
  private after: (() => void)[] = [];

  constructor(private readonly write: (message: object) => void, private readonly close: () => void) {}

  receive(message: Request): void {
    if (message?.type !== "request") return;
    const answer = { type: "response", request_seq: message.seq, command: message.command };
    this.after = [];
    try {
      const body = this.handle(message.command, message.arguments ?? {});
      this.send({ ...answer, success: true, ...(body && { body }) });
    } catch (error) {
      const text = error instanceof Error ? error.message : String(error);
      this.send({ ...answer, success: false, message: text, body: { error: { id: 1, format: text, showUser: message.command !== "evaluate" } } });
      return;
    }
    for (const next of this.after) next();
  }
  private send(message: object): void { this.write({ seq: this.seq++, ...message }); }
  private event(event: string, body?: Json): void { this.send({ type: "event", event, ...(body && { body }) }); }

  private handle(command: string, args: Json): Json | undefined {
    switch (command) {
      case "initialize": return this.initialize(args);
      case "launch": return this.launch(args);
      case "setBreakpoints": return this.setBreakpoints(args);
      case "setExceptionBreakpoints":
        this.stopAtErrors = Array.isArray(args.filters) && args.filters.includes(UNCAUGHT);
        return { breakpoints: [] };
      case "setFunctionBreakpoints": return { breakpoints: [] };
      case "configurationDone": this.configured = true; this.after.push(() => this.begin()); return;
      case "threads": return { threads: [{ id: THREAD, name: this.run ? this.run.recording.name : "Axiom" }] };
      case "stackTrace": return this.stackTrace(args);
      case "scopes": return this.scopes(args);
      case "variables": return this.variables(args);
      case "evaluate": return this.evaluate(args);
      case "source": return this.source(args);
      case "continue":
      case "reverseContinue": this.after.push(() => this.move(command)); return { allThreadsContinued: true };
      case "next":
      case "stepIn":
      case "stepOut":
      case "stepBack": this.after.push(() => this.move(command)); return;
      // Nothing runs between two requests, so there is nothing to interrupt.
      case "pause": return;
      case "terminate": this.after.push(() => this.end(0)); return;
      case "disconnect": this.ended = true; this.after.push(this.close); return;
      default: throw new Error(`The Axiom debugger does not know the request ${command}.`);
    }
  }

  private initialize(args: Json): Json {
    this.lineBase = args.linesStartAt1 === false ? 0 : 1;
    this.columnBase = args.columnsStartAt1 === false ? 0 : 1;
    this.after.push(() => this.event("initialized"));
    return {
      supportsConfigurationDoneRequest: true,
      supportsStepBack: true,
      supportsEvaluateForHovers: true,
      supportsTerminateRequest: true,
      exceptionBreakpointFilters: [{ filter: UNCAUGHT, label: "A value that is not reached", default: true }]
    };
  }

  private launch(args: Json): undefined {
    if (this.run) throw new Error("This session works out a value already.");
    const { program: path, expression, line } = args;
    if (typeof path !== "string" || !isAbsolute(path)) throw new Error("`program` has to be the absolute path of an Axiom file.");
    if (expression !== undefined && typeof expression !== "string") throw new Error("`expression` has to be a text: a name or a call such as `fare(3, 2)`.");
    if (line !== undefined && typeof line !== "number") throw new Error("`line` has to be the number of a line, counted from 1.");
    const ask = expression?.trim() ? { expression } : line === undefined ? {} : { line };
    const program = new Program(path), recording = program.record(ask);
    // Without a place to stand at, why it stops is all there is to say.
    if (recording.reason !== null && !recording.moments.length) throw new Error(`${recording.name}: ${recording.reason}`);
    const last = new Map<number, number>();
    const before = recording.moments.map((moment, i) => {
      const held = last.get(moment.frame);
      last.set(moment.frame, i);
      return held;
    });
    const lines = recording.moments.map(moment => program.place(moment.uri, moment.start).line);
    this.run = { program, ask, recording, lines, before, stopOnEntry: args.stopOnEntry === true, quiet: args.noDebug === true };
    this.after.push(() => this.begin());
    return;
  }

  /** Both the launch and the breakpoints are there: the walk starts. */
  private begin(): void {
    if (!this.run || !this.configured || this.begun) return;
    this.begun = true;
    const { recording, stopOnEntry, quiet } = this.run;
    if (recording.gap !== null && !quiet) {
      this.say("console", `Only the first ${recording.gap} steps and the last ones are recorded; the steps between them are left out.`);
    }
    if (recording.shortened && !quiet) this.say("console", "Long values are shortened. Evaluate a part of one to see it.");
    if (stopOnEntry && !quiet && recording.moments.length) this.stand(0, "launch", []);
    else this.move("launch");
  }
  private say(category: string, output: string, more: Json = {}): void {
    this.event("output", { category, output: output + "\n", ...more });
  }

  // Moving.

  private move(command: string): void {
    const run = this.run;
    if (!run || !this.begun || this.ended) return;
    const { moments } = run.recording, from = moments[this.at] as Moment | undefined;
    const back = command === "stepBack" || command === "reverseContinue";
    const steps = command !== "launch" && command !== "continue" && command !== "reverseContinue";
    for (let i = this.at + (back ? -1 : 1); i >= 0 && i < moments.length; i += back ? -1 : 1) {
      const moment = moments[i];
      if (moment.what === "stop" && (run.quiet || !this.stopAtErrors)) continue;
      const hits = run.quiet ? [] : this.hits(run, i);
      const lands = moment.what === "stop" || hits.length > 0 || (steps && from !== undefined && stepLands({
        command, sameFrame: moment.frame === from.frame, depth: moment.depth, from: from.depth, outermost: from.caller === null
      }));
      if (lands) { this.stand(i, command, hits); return; }
    }
    if (back) this.stand(0, "reverseContinue", []);
    else this.finish(run);
  }
  private hits(run: Run, i: number): number[] {
    const moment = run.recording.moments[i], path = pathOf(moment.uri);
    const here = path ? this.breakpoints.get(fileKey(path))?.filter(b => b.line === run.lines[i]) ?? [] : [];
    const before = run.before[i];
    const sameLine = before !== undefined && run.lines[before] === run.lines[i];
    const marked = arrives({ what: moment.what, before: sameLine ? run.recording.moments[before].what : "", marked: here.length > 0 });
    return marked ? here.map(b => b.id) : [];
  }
  private stand(i: number, command: string, hits: number[]): void {
    const { what, reason: why } = this.run!.recording.moments[i];
    this.at = i;
    this.held = [];
    const reason = stopReason({ command, what, breakpoint: hits.length > 0 });
    this.event("stopped", {
      reason, threadId: THREAD, allThreadsStopped: true,
      ...(hits.length && { hitBreakpointIds: hits }),
      ...(why !== null && { description: "The value is not reached", text: why })
    });
  }
  private finish({ recording: { name, result, reason, moments }, program, lines }: Run): void {
    if (result) this.say("stdout", `${name} = ${result.text}`);
    else {
      const i = moments.length - 1, path = moments[i] && pathOf(moments[i].uri);
      this.say("stderr", `${name}: ${reason}${path ? ` (${path}:${lines[i] + 1})` : ""}`,
        path ? { source: this.sourceOf(program, moments[i].uri), line: lines[i] + this.lineBase } : {});
    }
    this.end(result ? 0 : 1);
  }
  private end(exitCode: number): void {
    if (this.ended) return;
    this.ended = true;
    this.event("terminated");
    this.event("exited", { exitCode });
  }

  // Breakpoints.

  private setBreakpoints(args: Json): Json {
    const path = (args.source as { path?: string } | undefined)?.path;
    const asked = (args.breakpoints as { line: number }[] | undefined) ?? ((args.lines as number[] | undefined) ?? []).map(line => ({ line }));
    const set: Breakpoint[] = [];
    let find: (line: number) => number | string;
    try { find = this.stops(path); }
    catch (error) { const why = (error as Error).message; find = () => why; }
    const breakpoints = asked.map(({ line }) => {
      const id = this.nextBreakpoint++, found = find(line - this.lineBase);
      if (typeof found === "string") return { id, verified: false, line, message: found };
      set.push({ id, line: found });
      return { id, verified: true, line: found + this.lineBase, source: args.source };
    });
    if (path) this.breakpoints.set(fileKey(path), set);
    return { breakpoints };
  }
  /** Where a breakpoint on a line of this file goes, or why it goes nowhere. */
  private stops(path: string | undefined): (line: number) => number | string {
    if (!path || !isAbsolute(path)) throw new Error("A breakpoint needs a file on disk.");
    const held = this.run?.program.find(path), program = held ? this.run!.program : new Program(path), uri = held ?? program.uri;
    const line = (offset: number) => program.place(uri, offset).line + 1;
    const stretches = program.stretches(uri).map(s => ({ name: s.name, first: line(s.start), last: line(s.end), stops: s.stops.map(stop => line(stop.start)) }));
    return wanted => {
      const inside = stretches.filter(s => s.first <= wanted + 1 && wanted + 1 <= s.last);
      for (const { first, last, stops } of inside) {
        const found = breakpointLine({ line: wanted + 1, first, last }, stops);
        if (found) return found - 1;
      }
      return inside.length ? `No statement of ${inside[0].name} follows this line.` : "Nothing runs on this line: it is in no function and in no value that calls one.";
    };
  }

  // What is shown where the debugger stands.

  private moment(frameId: unknown): { run: Run; i: number; moment: Moment } {
    const i = typeof frameId === "number" ? frameId - 1 : this.at, moment = this.run?.recording.moments[i];
    if (!this.run || !moment) throw new Error("Nothing is stopped here.");
    return { run: this.run, i, moment };
  }
  private sourceOf(program: Program, uri: string): Json {
    const path = pathOf(uri);
    if (path) return { name: path.split(/[\\/]/).at(-1), path };
    // A file of the standard library is on no disk: its text is asked for.
    if (!this.sources.includes(uri)) this.sources.push(uri);
    return { name: uri, sourceReference: program.textOf(uri) === undefined ? 0 : this.sources.indexOf(uri) + 1, presentationHint: "deemphasize" };
  }
  private source(args: Json): Json {
    const uri = this.sources[(args.sourceReference as number) - 1], content = uri && this.run?.program.textOf(uri);
    if (content === undefined) throw new Error("This text is not held.");
    return { content };
  }
  private stackTrace(args: Json): Json {
    const frames: Json[] = [];
    if (!this.run || this.at < 0) return { stackFrames: frames, totalFrames: 0 };
    const { program, recording: { moments } } = this.run;
    for (let i: number | null = this.at; i !== null; i = moments[i].caller) {
      const { uri, name, start, end } = moments[i], from = program.place(uri, start), to = program.place(uri, end);
      frames.push({
        id: i + 1, name, source: this.sourceOf(program, uri),
        line: from.line + this.lineBase, column: from.column + this.columnBase,
        endLine: to.line + this.lineBase, endColumn: to.column + this.columnBase
      });
    }
    const first = Number(args.startFrame ?? 0), count = Number(args.levels ?? 0) || frames.length;
    return { stackFrames: frames.slice(first, first + count), totalFrames: frames.length };
  }
  private scopes(args: Json): Json {
    const { moment } = this.moment(args.frameId);
    const variablesReference = this.hold(() => [
      ...(moment.result ? [this.variable("(return)", moment.result)] : []),
      ...moment.locals.map(({ name, value }) => this.variable(name, value, name))
    ]);
    return { scopes: [{ name: "Locals", presentationHint: "locals", variablesReference, expensive: false }] };
  }
  private hold(list: () => Json[]): number { return this.held.push(list); }
  private variable(name: string, value: Shown, path?: string): Json {
    return { name, value: value.text, type: value.kind, variablesReference: this.inside(value, path), ...(path && { evaluateName: path }) };
  }
  /** The parts of a value, read only when the editor opens it. */
  private inside(value: Shown, path?: string): number {
    const { parts = [], more, kind } = value;
    if (!parts.length) return 0;
    return this.hold(() => [
      ...parts.map(part => this.variable(part.name, part.value, path && (kind === "List" ? `${path}(${part.name})` : `${path}.${part.name}`))),
      ...(more ? [{ name: "…", value: `${more} more`, variablesReference: 0 }] : [])
    ]);
  }
  private variables(args: Json): Json {
    const list = this.held[(args.variablesReference as number) - 1];
    if (!list) throw new Error("These variables belong to an earlier stop.");
    const all = list(), first = Number(args.start ?? 0), count = Number(args.count ?? 0) || all.length;
    return { variables: args.filter === "indexed" ? [] : all.slice(first, first + count) };
  }
  private evaluate(args: Json): Json {
    const { run, i, moment } = this.moment(args.frameId), expression = String(args.expression ?? "").trim();
    // A name is read from the recording. Anything else is worked out with
    // the whole values of the last statement of this call.
    let value = named(moment.locals, expression);
    if (!value || value.cut) {
      const runs = moment.what === "return" || moment.what === "stop" ? run.before[i] : i;
      if (runs === undefined) throw new Error("No case was chosen here, so no name holds a value.");
      value = run.program.valueAt(run.ask, runs, expression);
    }
    return { result: value.text, type: value.kind, variablesReference: this.inside(value, expression) };
  }
}

/** `trip.stops(0).zone` in the recorded values. */
function named(locals: Part[], path: string): Shown | undefined {
  const [name, ...steps] = path.match(/[\p{L}_][\p{L}\p{N}_]*|\d+/gu) ?? [];
  if (!/^[\p{L}_][\p{L}\p{N}_]*(?:\.[\p{L}_][\p{L}\p{N}_]*|\(\d+\))*$/u.test(path)) return undefined;
  return steps.reduce<Shown | undefined>((value, step) => value?.parts?.find(p => p.name === step)?.value, locals.find(p => p.name === name)?.value);
}

/** Splits a stream into messages: `Content-Length: n`, an empty line, n bytes of JSON. */
function messages(take: (message: Request) => void): (chunk: Buffer) => void {
  let rest = Buffer.alloc(0);
  return chunk => {
    rest = Buffer.concat([rest, chunk]);
    for (let end = rest.indexOf("\r\n\r\n"); end >= 0; end = rest.indexOf("\r\n\r\n")) {
      const length = /^content-length:\s*(\d+)\s*$/im.exec(rest.toString("latin1", 0, end))?.[1];
      const start = end + 4, until = start + Number(length ?? 0);
      if (rest.length < until) return;
      const text = rest.toString("utf8", start, until);
      rest = rest.subarray(until);
      if (length === undefined) { process.stderr.write("A message without Content-Length was skipped.\n"); continue; }
      let message: Request;
      try { message = JSON.parse(text) as Request; }
      catch { process.stderr.write("A message that is no JSON was skipped.\n"); continue; }
      take(message);
    }
  };
}

// This file is always the program, never a module: VS Code starts it through
// `require` in its own Node, where it is not `require.main`.
const session = new DebugSession(message => {
  const body = Buffer.from(JSON.stringify(message));
  process.stdout.write(Buffer.concat([Buffer.from(`Content-Length: ${body.length}\r\n\r\n`), body]));
}, () => process.stdin.destroy());
process.stdin.on("data", messages(message => session.receive(message)));
