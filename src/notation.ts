/**
 * Personal notation in VS Code.
 *
 * A file opened as `axiom-mine:` shows the file of the same path in the
 * person's notation, from their own settings (~/.config/axiom/axiom.axiom, as
 * `axiom view --notation mine` reads it). Saved, it is written to the file in
 * the common signs notation. Only the signs change, and the core says where each
 * moved, so findings of the file stand on the words that show its signs.
 */
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";
import * as vscode from "vscode";
import { callCore } from "./rustBridge";
import type { Source } from "./core";

export const MINE = "axiom-mine";
export const SETTINGS_NAMES = ["axiom.axiom", "axiom.ax"];

import { mapPosition, type Move } from "./notation-map";
export type { Move } from "./notation-map";

/** Where a person's own settings stand: `$XDG_CONFIG_HOME/axiom`, else `~/.config/axiom`. */
export function ownSettingsPath(): string {
  const config = process.env.XDG_CONFIG_HOME;
  const base = config && isAbsolute(config) ? config : join(homedir(), ".config");
  return join(base, "axiom", "axiom.axiom");
}

/** The person's own settings as a source, or undefined without the file. */
export function ownSettings(): Source | undefined {
  const path = ownSettingsPath();
  try {
    return { uri: vscode.Uri.file(path).toString(), text: readFileSync(path, "utf8") };
  } catch {
    return undefined;
  }
}

/** A text from one notation into another: each is a settings file, or undefined for signs. */
export function translate(text: string, from: Source | undefined, to: Source | undefined, exact = false): { text: string; moves: Move[] } {
  return callCore("notationTranslate", { text, from: from ?? null, to: to ?? null, exact });
}

/** A place of a text where it stands after `moves`; `back` goes the other way. */
export function through(moves: Move[], at: number, back = false): number {
  return mapPosition(moves, at, back);
}

/** The file a shown file is: the same path in the scheme of files. */
export function realUri(shown: vscode.Uri): vscode.Uri {
  return shown.with({ scheme: "file" });
}
export function shownUri(real: vscode.Uri): vscode.Uri {
  return real.with({ scheme: MINE });
}

/** The settings file of the folder a file is in, when it has one. */
export async function folderSettings(real: vscode.Uri): Promise<Source | undefined> {
  const folder = vscode.workspace.getWorkspaceFolder(real)?.uri;
  if (!folder) return undefined;
  for (const name of SETTINGS_NAMES) {
    const uri = vscode.Uri.joinPath(folder, name);
    try {
      const bytes = await vscode.workspace.fs.readFile(uri);
      return { uri: uri.toString(), text: new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes) };
    } catch { /* the next name, or none */ }
  }
  return undefined;
}

/**
 * The files of the scheme `axiom-mine:`: read in the person's notation,
 * written in signs. Everything else is the file's own.
 */
export class MineFileSystem implements vscode.FileSystemProvider {
  // Absence of settings is itself a profile. Keep it stable during edits.
  private readonly profiles = new Map<string, Source | undefined>();
  profile(uri: vscode.Uri): Source | undefined {
    return this.profiles.get(uri.toString());
  }
  close(uri: vscode.Uri): void {
    this.profiles.delete(uri.toString());
  }
  private async resolveProfile(uri: vscode.Uri): Promise<Source | undefined> {
    if (this.profiles.has(uri.toString())) return this.profile(uri);
    const settings = ownSettings() ?? await folderSettings(realUri(uri));
    return this.profiles.has(uri.toString()) ? this.profile(uri) : settings;
  }

  private readonly changed = new vscode.EventEmitter<vscode.FileChangeEvent[]>();
  readonly onDidChangeFile = this.changed.event;

  watch(uri: vscode.Uri): vscode.Disposable {
    const real = realUri(uri);
    const folder = vscode.Uri.joinPath(real, "..");
    const name = real.path.split("/").pop() ?? "";
    const watcher = vscode.workspace.createFileSystemWatcher(new vscode.RelativePattern(folder, name));
    const fire = (type: vscode.FileChangeType) => () => this.changed.fire([{ type, uri }]);
    return vscode.Disposable.from(
      watcher,
      watcher.onDidChange(fire(vscode.FileChangeType.Changed)),
      watcher.onDidCreate(fire(vscode.FileChangeType.Created)),
      watcher.onDidDelete(fire(vscode.FileChangeType.Deleted))
    );
  }
  stat(uri: vscode.Uri): Thenable<vscode.FileStat> {
    return vscode.workspace.fs.stat(realUri(uri));
  }
  readDirectory(uri: vscode.Uri): Thenable<[string, vscode.FileType][]> {
    return vscode.workspace.fs.readDirectory(realUri(uri));
  }
  createDirectory(): void {
    throw vscode.FileSystemError.NoPermissions("A folder is made where the files are, not in the person's notation.");
  }
  async readFile(uri: vscode.Uri): Promise<Uint8Array> {
    const real = realUri(uri);
    const text = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(await vscode.workspace.fs.readFile(real));
    if (SETTINGS_NAMES.some(name => real.path.endsWith(`/${name}`))) return new TextEncoder().encode(text);
    const profile = await this.resolveProfile(uri);
    const shown = translate(text, undefined, profile, true).text;
    this.profiles.set(uri.toString(), profile);
    return new TextEncoder().encode(shown);
  }
  async writeFile(uri: vscode.Uri, content: Uint8Array): Promise<void> {
    const real = realUri(uri);
    const text = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(content);
    const stored = SETTINGS_NAMES.some(name => real.path.endsWith(`/${name}`)) ? text : translate(text, await this.resolveProfile(uri), undefined, true).text;
    await vscode.workspace.fs.writeFile(real, new TextEncoder().encode(stored));
  }
  delete(): void {
    throw vscode.FileSystemError.NoPermissions("A file is deleted where it is, not in the person's notation.");
  }
  rename(): void {
    throw vscode.FileSystemError.NoPermissions("A file is renamed where it is, not in the person's notation.");
  }
}
