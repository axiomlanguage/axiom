/**
 * The settings of a folder (crates/axiom-core/src/settings.rs) as the
 * extension holds its files to them: the workspace folder's `axiom.axiom`
 * (or `axiom.ax`), and what each file of that folder does not keep of it.
 * Spelling is left out: it needs lists of words that only the command reads.
 */
import type { Analysis, DocumentModel } from "./core";
import type { Span } from "./syntax";
import { analysisHandle } from "./analysisOwner";
import { callCore } from "./rustBridge";

export interface SettingsFinding extends Span {
  code: string; message: string; severity: "error" | "warning" | "information";
}

/** The names a settings file may have, in the order they are looked for. */
export const SETTINGS_FILES = ["axiom.axiom", "axiom.ax"];

/** Whether a file holds the settings of its folder. */
export const says = (model: DocumentModel): boolean => model.declarations.some(d =>
  (d.kind === "set" || d.kind === "config") && d.path.length === 1 && d.path[0] === "Axiom");

/** The settings file of each folder that has one: the first of the names that holds an `Axiom { }`. */
export function settingsFiles(analysis: Analysis): Map<string, DocumentModel> {
  const byUri = new Map(analysis.documents.map(d => [d.source.uri, d]));
  const found = new Map<string, DocumentModel>();
  for (const { source: { group } } of analysis.documents) {
    if (!group || found.has(group)) continue;
    const root = group.replace(/\/+$/, "");
    for (const name of SETTINGS_FILES) {
      const model = byUri.get(`${root}/${name}`);
      if (model && model.source.group === group && !model.document && says(model)) { found.set(group, model); break; }
    }
  }
  return found;
}

/**
 * What every file does not keep of the settings of its folder, by file. A
 * folder without settings asks nothing; a Markdown document is not held to
 * them; for the settings file itself the findings say what is wrong in it.
 */
export function settingsFindings(analysis: Analysis): Map<string, SettingsFinding[]> {
  const files = settingsFiles(analysis), found = new Map<string, SettingsFinding[]>();
  if (!files.size) return found;
  const handle = analysisHandle(analysis);
  for (const model of analysis.documents) {
    const held = model.source.group ? files.get(model.source.group) : undefined;
    if (!held || model.document) continue;
    const findings = callCore<SettingsFinding[]>("settingsFindings", { handle, uri: model.source.uri, settings: held.source });
    if (findings.length) found.set(model.source.uri, findings.sort((a, b) => a.start - b.start));
  }
  return found;
}
