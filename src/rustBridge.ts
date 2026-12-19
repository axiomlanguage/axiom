import { readFileSync } from "node:fs";
import { join } from "node:path";

interface CoreExports extends WebAssembly.Exports {
  memory: WebAssembly.Memory;
  axiom_alloc(length: number): number;
  axiom_free(pointer: number, length: number): void;
  axiom_call(pointer: number, length: number): number;
  axiom_result_len(): number;
}

// WASM is bundled in the VSIX. No native addon, Node subprocess, WASI or source
// execution is involved. Instantiation is synchronous to retain the public API.
let loaded: CoreExports | undefined;
function loadCore(): CoreExports {
  const moduleBytes = readFileSync(join(__dirname, "axiom_core.wasm"));
  return new WebAssembly.Instance(new WebAssembly.Module(moduleBytes), {}).exports as CoreExports;
}
const encoder = new TextEncoder(), decoder = new TextDecoder("utf-8", { fatal: true });

// JavaScript editor buffers can temporarily contain lone UTF-16 units. Rust
// strings cannot; transport them as private-use scalars, escaping every original
// scalar in that range. This is injective and stable across retained analyses.
const surrogateStart = 0xF0000, surrogateEscape = 0xF0800;
function encodeEditorString(text: string): string {
  let out = "";
  for (const char of text) {
    const code = char.codePointAt(0)!;
    if (code >= 0xD800 && code <= 0xDFFF) out += String.fromCodePoint(surrogateStart + code - 0xD800);
    else if (code >= surrogateStart && code <= surrogateEscape) out += String.fromCodePoint(surrogateEscape) + char;
    else out += char;
  }
  return out;
}
function decodeEditorString(text: string): string {
  let out = "";
  const chars = text[Symbol.iterator]();
  for (let item = chars.next(); !item.done; item = chars.next()) {
    const code = item.value.codePointAt(0)!;
    if (code === surrogateEscape) out += chars.next().value ?? "";
    else if (code >= surrogateStart && code < surrogateEscape) out += String.fromCharCode(0xD800 + code - surrogateStart);
    else out += item.value;
  }
  return out;
}
function mapEditorStrings(value: unknown, map: (text: string) => string): unknown {
  if (typeof value === "string") return map(value);
  if (Array.isArray(value)) return value.map(item => mapEditorStrings(item, map));
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [map(key), mapEditorStrings(item, map)]));
  return value;
}

export function callCore<T>(op: string, args: object = {}): T {
  const core = loaded ??= loadCore();
  const input = encoder.encode(JSON.stringify(mapEditorStrings({ op, ...args }, encodeEditorString)));
  const pointer = core.axiom_alloc(input.length);
  let output = 0, length = 0;
  try {
    new Uint8Array(core.memory.buffer, pointer, input.length).set(input);
    output = core.axiom_call(pointer, input.length);
    length = core.axiom_result_len();
    const response = mapEditorStrings(JSON.parse(decoder.decode(new Uint8Array(core.memory.buffer, output, length))), decodeEditorString) as { ok: T; error?: string };
    if (response.error) throw new Error(`Axiom Rust core: ${response.error}`);
    return response.ok;
  } finally {
    if (output) core.axiom_free(output, length);
    core.axiom_free(pointer, input.length);
  }
}
