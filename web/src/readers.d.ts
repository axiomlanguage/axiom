// The same Axiom-generated module runs in the extension and the page.
import type { Finding } from "./core.js";
export function parseDocument(source: { uri: string; text: string; group?: string }, settings?: { uri: string; text: string }): import("./core.js").Model | null;
export function fileLinks(model: import("./core.js").Model): import("./highlight.js").FileLink[] | null;
export function diagnose(sources: { uri: string; text: string }[], folder?: string, entry?: string, directories?: readonly string[]): Map<string, Finding[]> | null;
export function read(action: "imports", text: string): { imports: string[] } | null;
