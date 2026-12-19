/** All positions are UTF-16 offsets, matching VS Code's document offsets. */
export interface Span { start: number; end: number }
export interface Finding extends Span {
  code: string; message: string; severity: "error" | "information";
}
export interface Token extends Span {
  kind: "id" | "number" | "string" | "foreign" | "symbol" | "newline";
  text: string;
  contentStart?: number;
  contentEnd?: number;
}

interface Lexed { tokens: Token[]; findings: Finding[]; pairs: [number, number][]; comments: Span[] }
type DocReference = Span & { path: string[] };
type Source = { uri: string; text: string; group?: string };
type Diagnostic = Omit<Finding, "severity"> & { severity: "error" | "information" | "warning" };
const { read, diagnose } = require("./readers.js") as {
  diagnose(sources: Source[], folder?: string, entry?: string, directories?: readonly string[]): Map<string, Diagnostic[]> | null;
  read(action: "tokens", text: string): Lexed | null;
  read(action: "docrefs", text: string): { references: DocReference[] } | null;
};

// Only buffers beyond the standalone reader's capacity need the full core.
const legacy = () => require("./rustBridge") as typeof import("./rustBridge");
export function tokenize(text: string): { tokens: Token[]; findings: Finding[]; pairs: Map<number, number>; comments: Span[] } {
  const result = read("tokens", text) ?? legacy().callCore<Lexed>("tokenize", { text });
  return { ...result, pairs: new Map(result.pairs) };
}
export function docReferences(text: string, base: number): DocReference[] {
  if (!Number.isSafeInteger(base) || base < 0 || !Number.isSafeInteger(base + text.length)) throw new RangeError("Invalid document offset");
  const result = read("docrefs", text);
  if (!result) return legacy().callCore("docReferences", { text, base });
  return result.references.map(({ start, end, path }) => ({ start: base + start, end: base + end, path }));
}

// Keep the workspace folder as the lookup boundary. A mixed or
// unsupported snapshot is handled by the full project analyzer.
export function checkBuffers(sources: Source[], directories: readonly string[] = []): Map<string, Diagnostic[]> | null {
  if (!sources.length) return new Map();
  const folder = sources[0].group;
  if (sources.some(s => s.group !== folder)) return null;
  return diagnose(sources, folder, undefined, directories);
}
