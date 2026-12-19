import { inspectProjectConfiguration } from "./projectConfiguration";
import * as vscode from "vscode";
import { checkBuffers } from "./syntax";
import { complete, highlights } from "./editor";
import { definitionTargets, importUri } from "./imports";
import { SETTINGS_FILES, settingsFindings } from "./settings";
import { analyzeDocuments, documentModule, parseSource, type DocumentModel, type Source } from "./core";
import { MINE, MineFileSystem, SETTINGS_NAMES, ownSettings, realUri, shownUri, through, translate, type Move } from "./notation";
import {
  analyzeImplementationAnchors, implementationKey, implementationTargetUri, parseImplementationAnchors,
  type ImplementationAnchor, type ImplementationSource
} from "./traceability";

const LANGUAGE = "axiom";
const SELECTOR = [LANGUAGE];
const MAX_BYTES = 1024 * 1024;
const CODE_MAX_BYTES = 2 * 1024 * 1024;
const CODE_GLOB = "**/*.{ts,tsx,js,jsx,mjs,cjs,cs,rs,go,py,java,kt,kts,swift,c,cc,cpp,cxx,h,hpp,hxx,rb,php,scala,fs,fsx,vb}";
const CODE_SELECTOR: vscode.DocumentSelector = ["*"];
const EXCLUDE = "**/{node_modules,.git,out,dist,.vscode-test}/**";

export function activate(context: vscode.ExtensionContext): void {
  const diagnostics = vscode.languages.createDiagnosticCollection(LANGUAGE);
  const implementationDiagnostics = vscode.languages.createDiagnosticCollection("axiom-implementations");
  const output = vscode.window.createOutputChannel("Axiom");
  const models = new Map<string, DocumentModel>();
  const codeSources = new Map<string, ImplementationSource>();
  const semanticRefresh = new vscode.EventEmitter<void>();
  const traceRefresh = new vscode.EventEmitter<void>();
  const legend = new vscode.SemanticTokensLegend(["namespace", "type", "enum", "enumMember", "function", "variable", "property", "parameter", "keyword"], ["declaration", "readonly", "documentation", "defaultLibrary"]);
  let initialScan: Promise<void> = Promise.resolve();
  const versions = new Map<string, number>();
  const codeVersions = new Map<string, number>();
  let timer: ReturnType<typeof setTimeout> | undefined;
  let generation = 0, codeGeneration = 0, disposed = false;
  const groupFor = (uri: vscode.Uri) => vscode.workspace.getWorkspaceFolder(uri)?.uri.toString() ?? uri.toString();
  const documentFormat = (uri: vscode.Uri): "markdown" | "mdx" | undefined => /\.mdx$/i.test(uri.path) ? "mdx" : /\.md$/i.test(uri.path) ? "markdown" : undefined;
  const relevant = (d: vscode.TextDocument) => SELECTOR.includes(d.languageId);
  const tracked = (d: vscode.TextDocument) => relevant(d) || documentFormat(d.uri) !== undefined;
  const codeRelevant = (uri: vscode.Uri) => /\.(?:ts|tsx|js|jsx|mjs|cjs|cs|rs|go|py|java|kt|kts|swift|c|cc|cpp|cxx|h|hpp|hxx|rb|php|scala|fs|fsx|vb)$/i.test(uri.path);
  const bump = (key: string) => { const v = (versions.get(key) ?? 0) + 1; versions.set(key, v); return v; };
  const bumpCode = (key: string) => { const v = (codeVersions.get(key) ?? 0) + 1; codeVersions.set(key, v); return v; };
  const currentTrace = () => analyzeImplementationAnchors([...codeSources.values()], [...models.values()]);
  const limited = (uri: vscode.Uri, code: string, message: string): DocumentModel => {
    const source = { uri: uri.toString(), text: "", group: groupFor(uri) };
    const format = documentFormat(uri);
    const model: DocumentModel = format ? documentModule(source, format) : {
      source, declarations: [], references: [], tokens: [], comments: [], regions: [], imports: [], findings: []
    };
    model.findings.push({ start: 0, end: 0, severity: "information", code, message });
    return model;
  };
  // The settings file of the folder a file is in, as it is loaded: the file is read in its notation.
  // A settings file itself is read in signs.
  const heldSettings = (uri: vscode.Uri): Source | undefined => {
    const folder = vscode.workspace.getWorkspaceFolder(uri)?.uri;
    if (!folder || SETTINGS_NAMES.some(name => uri.path.endsWith(`/${name}`))) return undefined;
    for (const name of SETTINGS_NAMES) {
      const model = models.get(vscode.Uri.joinPath(folder, name).toString());
      if (model) return { uri: model.source.uri, text: model.source.text };
    }
    return undefined;
  };
  const modelFromText = (uri: vscode.Uri, text: string): DocumentModel => {
    const source = { uri: uri.toString(), text, group: groupFor(uri) };
    const format = documentFormat(uri);
    return Buffer.byteLength(text, "utf8") > MAX_BYTES ? limited(uri, "file-limit", "File is too large; not checked (limit: 1 MiB).")
      : format ? documentModule(source, format) : parseSource(source, heldSettings(uri));
  };
  // A file shown in the person's notation (`axiom-mine:`, src/notation.ts): what is typed there
  // is the file, read back in signs, and its findings are shown where the
  // words stand. The key is the file's; `moves` go from the shown text to the file's.
  const mine = new MineFileSystem();
  const twins = new Map<string, { shown: vscode.Uri; text: string; moves: Move[] }>();
  const rememberShown = (shown: vscode.Uri, text: string) => {
    const real = realUri(shown);
    if (SETTINGS_NAMES.some(name => real.path.endsWith(`/${name}`))) { twins.set(real.toString(), { shown, text, moves: [] }); remember(real, text); return; }
    const back = translate(text, mine.profile(shown), undefined);
    twins.set(real.toString(), { shown, text, moves: back.moves });
    remember(real, back.text);
  };
  // The model a document stands for, and how a place of the document is a place of the model's
  // text and back: the same for a file, through the moves for one shown in the person's notation.
  const viewOf = (document: vscode.TextDocument) => {
    const text = document.getText();
    if (document.uri.scheme !== MINE) {
      const key = document.uri.toString();
      if (models.get(key)?.source.text !== text) remember(document.uri, text);
      const model = models.get(key);
      return model && model.source.text === text
        ? { model, toModel: (at: number) => at, toShown: (at: number) => at, text } : undefined;
    }
    rememberShown(document.uri, text);
    const key = realUri(document.uri).toString(), twin = twins.get(key), model = models.get(key);
    return model && twin && { model, toModel: (at: number) => through(twin.moves, at), toShown: (at: number) => through(twin.moves, at, true), text: twin.text };
  };
  // A place in a file, in the document that shows it: the shown one when it is open.
  const locationOf = (uriText: string, start: number, end: number): vscode.Location | undefined => {
    const twin = twins.get(uriText);
    if (twin) {
      const at = (offset: number) => positionAt(twin.text, through(twin.moves, offset, true));
      return new vscode.Location(twin.shown, new vscode.Range(at(start), at(end)));
    }
    const model = models.get(uriText);
    return model ? new vscode.Location(vscode.Uri.parse(uriText), range(model, start, end)) : undefined;
  };
  const remember = (uri: vscode.Uri, text: string) => {
    if (uri.scheme === MINE) { rememberShown(uri, text); return; }
    models.set(uri.toString(), modelFromText(uri, text));
    // The settings of a folder changed: its files are read again, in the notation they name now.
    if (SETTINGS_NAMES.some(name => uri.path.endsWith(`/${name}`))) {
      const group = groupFor(uri);
      for (const [key, model] of models) {
        if (key !== uri.toString() && model.source.group === group && !model.document) models.set(key, modelFromText(vscode.Uri.parse(key), model.source.text));
      }
    }
    if (!documentFormat(uri)) queueMicrotask(() => {
      const model = models.get(uri.toString());
      if (!model || disposed) return;
      for (const item of model.imports) {
        const targetText = importUri(model, item);
        if (!targetText || models.has(targetText)) continue;
        const target = vscode.Uri.parse(targetText);
        if (vscode.workspace.getWorkspaceFolder(target)?.uri.toString() !== model.source.group) continue;
        void load(target).then(schedule);
      }
    });
  };
  const rememberCode = (uri: vscode.Uri, text: string) => {
    const key = uri.toString(), group = groupFor(uri);
    const held = codeSources.get(key);
    if (held?.text !== text || held.group !== group) codeSources.set(key, { uri: key, text, group });
  };
  const loadCode = async (uri: vscode.Uri): Promise<void> => {
    const key = uri.toString(), revision = bumpCode(key), scan = codeGeneration;
    const open = vscode.workspace.textDocuments.find(d => d.uri.toString() === key);
    if (open && codeRelevant(open.uri)) { rememberCode(uri, open.getText()); return; }
    try {
      const stat = await vscode.workspace.fs.stat(uri);
      if (disposed || scan !== codeGeneration || codeVersions.get(key) !== revision) return;
      if (stat.size > CODE_MAX_BYTES) { codeSources.delete(key); return; }
      const bytes = await vscode.workspace.fs.readFile(uri);
      if (disposed || scan !== codeGeneration || codeVersions.get(key) !== revision) return;
      const latest = vscode.workspace.textDocuments.find(d => d.uri.toString() === key && codeRelevant(d.uri));
      rememberCode(uri, latest ? latest.getText() : new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    } catch (error) {
      if (disposed || scan !== codeGeneration || codeVersions.get(key) !== revision) return;
      codeSources.delete(key);
      if (!(error instanceof vscode.FileSystemError && error.code === "FileNotFound")) output.appendLine(`${uri.toString()}: ${String(error)}`);
    }
  };
  const ensureImplementationTarget = async (source: ImplementationSource, anchor: ImplementationAnchor): Promise<void> => {
    const targetText = implementationTargetUri(source, anchor);
    if (!targetText || models.has(targetText)) return;
    const target = vscode.Uri.parse(targetText);
    if (vscode.workspace.getWorkspaceFolder(target)?.uri.toString() !== source.group) return;
    await load(target);
  };
  const scanCodeWorkspace = async () => {
    codeGeneration++; codeSources.clear();
    const scan = codeGeneration;
    try {
      const uris = await vscode.workspace.findFiles(CODE_GLOB, EXCLUDE, 2001);
      if (scan !== codeGeneration || disposed) return;
      for (let i = 0; i < Math.min(uris.length, 2000); i += 32) {
        await Promise.all(uris.slice(i, Math.min(i + 32, 2000)).map(loadCode));
        if (scan !== codeGeneration || disposed) return;
      }
      if (uris.length > 2000) output.appendLine("Only the first 2000 source files were indexed for Axiom implementation anchors.");
    } catch (error) {
      output.appendLine(`Implementation anchors were not fully indexed: ${String(error)}`);
    }
    for (const document of vscode.workspace.textDocuments) if (codeRelevant(document.uri)) rememberCode(document.uri, document.getText());
  };
  const positionAt = (text: string, offset: number): vscode.Position => {
    const prefix = text.slice(0, Math.max(0, offset));
    const lines = prefix.split("\n");
    return new vscode.Position(lines.length - 1, lines.at(-1)!.length);
  };
  const range = (model: DocumentModel, start: number, end: number) => new vscode.Range(positionAt(model.source.text, start), positionAt(model.source.text, end));
  const codeRange = (source: ImplementationSource, start: number, end: number) =>
    new vscode.Range(positionAt(source.text, start), positionAt(source.text, end));
  const publish = () => {
    if (disposed) return;
    const documents = [...models.values()];
    const directories = new Set<string>();
    if (documents.some(d => d.source.text.includes(".."))) {
      const root = documents[0].source.group;
      for (const file of codeSources.values()) {
        const slash = file.uri.lastIndexOf("/");
        if (file.group === root && root && slash > root.length) directories.add(file.uri.slice(0, slash));
      }
    }
    const direct = documents.some(d => !d.source.text && d.findings.length)
      ? null : checkBuffers(documents.map(d => d.source), [...directories]);
    const analysis = direct ? undefined : analyzeDocuments(documents);
    const configuration = analysis && inspectProjectConfiguration(analysis);
    const held = analysis && settingsFindings(analysis);
    diagnostics.clear();
    implementationDiagnostics.clear();
    semanticRefresh.fire();
    traceRefresh.fire();
    for (const model of documents) {
      const found = direct?.get(model.source.uri) ?? [
        ...(configuration?.findings.filter(f => !model.draft && f.uri === model.source.uri) ?? []),
        ...(held?.get(model.source.uri) ?? [])
      ];
      diagnostics.set(vscode.Uri.parse(model.source.uri), found.map(f => {
        const d = new vscode.Diagnostic(range(model, f.start, f.end), f.message,
          f.severity === "error" ? vscode.DiagnosticSeverity.Error : f.severity === "warning" ? vscode.DiagnosticSeverity.Warning : vscode.DiagnosticSeverity.Information);
        d.code = f.code; d.source = "Axiom";
        return d;
      }));
      // The same findings on the file shown in the person's notation, where its words stand.
      const twin = twins.get(model.source.uri);
      if (twin) diagnostics.set(twin.shown, found.map(f => {
        const at = (offset: number) => positionAt(twin.text, through(twin.moves, offset, true));
        const d = new vscode.Diagnostic(new vscode.Range(at(f.start), at(f.end)), f.message,
          f.severity === "error" ? vscode.DiagnosticSeverity.Error : f.severity === "warning" ? vscode.DiagnosticSeverity.Warning : vscode.DiagnosticSeverity.Information);
        d.code = f.code; d.source = "Axiom";
        return d;
      }));
    }
    if (!codeSources.size) return;
    const trace = analyzeImplementationAnchors([...codeSources.values()], analysis ?? documents);
    for (const source of codeSources.values()) {
      const items = (trace.findings.get(source.uri) ?? []).map(f => {
        const diagnostic = new vscode.Diagnostic(codeRange(source, f.start, f.end), f.message, vscode.DiagnosticSeverity.Warning);
        diagnostic.code = f.code; diagnostic.source = "Axiom";
        return diagnostic;
      });
      if (items.length) implementationDiagnostics.set(vscode.Uri.parse(source.uri), items);
    }
  };
  const schedule = () => { if (timer) clearTimeout(timer); timer = setTimeout(publish, 150); };
  const load = async (uri: vscode.Uri): Promise<void> => {
    const key = uri.toString(), revision = bump(key), scan = generation;
    const open = vscode.workspace.textDocuments.find(d => d.uri.toString() === key);
    if (open && tracked(open)) { remember(uri, open.getText()); return; }
    // Shown in the person's notation and open, the file is what is typed there, not what is on disk.
    const twin = twins.get(key), shown = twin && vscode.workspace.textDocuments.find(d => d.uri.toString() === twin.shown.toString());
    if (shown) { rememberShown(shown.uri, shown.getText()); return; }
    try {
      const stat = await vscode.workspace.fs.stat(uri);
      if (disposed || scan !== generation || versions.get(key) !== revision) return;
      if (stat.size > MAX_BYTES) { models.set(key, limited(uri, "file-limit", "File is too large; not checked (limit: 1 MiB).")); return; }
      const bytes = await vscode.workspace.fs.readFile(uri);
      if (disposed || scan !== generation || versions.get(key) !== revision) return;
      const latest = vscode.workspace.textDocuments.find(d => d.uri.toString() === key && tracked(d));
      remember(uri, latest ? latest.getText() : new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    } catch (error) {
      if (disposed || scan !== generation || versions.get(key) !== revision) return;
      if (error instanceof vscode.FileSystemError && error.code === "FileNotFound") {
        models.delete(key);
        return;
      }
      models.set(key, limited(uri, "read-failed", "Could not read file; reference checking is limited."));
      output.appendLine(`${uri.toString()}: ${String(error)}`);
    }
  };
  const readInspectionModel = async (uri: vscode.Uri): Promise<DocumentModel | undefined> => {
    const open = () => vscode.workspace.textDocuments.find(d => d.uri.toString() === uri.toString() && tracked(d));
    const document = open();
    if (document) return modelFromText(uri, document.getText());
    try {
      const stat = await vscode.workspace.fs.stat(uri);
      if (stat.size > MAX_BYTES) return limited(uri, "file-limit", "File is too large; not checked (limit: 1 MiB).");
      const bytes = await vscode.workspace.fs.readFile(uri);
      return modelFromText(uri, open()?.getText() ?? new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    } catch (error) {
      if (error instanceof vscode.FileSystemError && error.code === "FileNotFound") return undefined;
      return limited(uri, "read-failed", "Could not read file; configuration inspection is limited.");
    }
  };
  // Import lookup can yield to a dirty edit or to a new settings file.
  // Never project a position from the old buffer onto the new text.
  const providerView = async (document: vscode.TextDocument, cancellation: vscode.CancellationToken) => {
    const version = document.version;
    const stale = () => disposed || cancellation.isCancellationRequested || document.isClosed || version !== document.version;
    await initialScan;
    if (stale()) return;
    const view = viewOf(document);
    if (!view) return;
    const source = view.model.source;
    const settings = heldSettings(vscode.Uri.parse(source.uri));
    await ensureImports(view.model);
    if (stale()) return;
    const latest = models.get(source.uri);
    const now = heldSettings(vscode.Uri.parse(source.uri));
    if (latest?.source.text === source.text && settings?.uri === now?.uri && settings?.text === now?.text) {
      return { ...view, model: latest };
    }
  };
  const ensureImports = async (model: DocumentModel): Promise<void> => {
    for (const item of model.imports) {
      const targetText = importUri(model, item);
      if (!targetText) continue;
      const target = vscode.Uri.parse(targetText);
      if (vscode.workspace.getWorkspaceFolder(target)?.uri.toString() !== model.source.group) continue;
      try {
        await vscode.workspace.fs.stat(target);
      } catch (error) {
        if (error instanceof vscode.FileSystemError && error.code === "FileNotFound") {
          if (models.delete(targetText)) schedule();
          continue;
        }
      }
      if (!models.has(targetText)) await load(target);
    }
  };
  const scanWorkspace = async () => {
    generation++; models.clear();
    const scan = generation;
    try {
      const [axiomUris, documentUris] = await Promise.all([
        vscode.workspace.findFiles("**/*.{axiom,ax,pseudo}", EXCLUDE, 501),
        vscode.workspace.findFiles("**/*.{md,mdx}", EXCLUDE, 501)
      ]);
      if (scan !== generation || disposed) return;
      for (const uris of [axiomUris.slice(0, 500), documentUris.slice(0, 500)]) {
        for (let i = 0; i < uris.length; i += 16) {
          await Promise.all(uris.slice(i, i + 16).map(load));
          if (scan !== generation || disposed) return;
        }
      }
      // The settings of a folder are read even when it holds more files than are loaded.
      for (const folder of vscode.workspace.workspaceFolders ?? []) for (const name of SETTINGS_FILES) {
        const uri = vscode.Uri.joinPath(folder.uri, name);
        if (!models.has(uri.toString())) await load(uri);
        if (scan !== generation || disposed) return;
      }
      if (axiomUris.length > 500) {
        const marker = axiomUris[500];
        models.set(marker.toString(), limited(marker, "workspace-limit", "Only the first 500 Axiom files were loaded; reference checking is incomplete."));
      }
      if (documentUris.length > 500) output.appendLine("Only the first 500 Markdown/MDX document modules were indexed for import completion.");
    } catch (error) {
      output.appendLine(`Workspace was not fully read: ${String(error)}`);
      void vscode.window.showWarningMessage("Axiom: Workspace was not fully read. See Output > Axiom.");
    }
    if (scan !== generation || disposed) return;
    for (const document of vscode.workspace.textDocuments) if (tracked(document)) remember(document.uri, document.getText());
    schedule();
  };
  const watchers = ["**/*.axiom", "**/*.ax", "**/*.pseudo", "**/*.md", "**/*.mdx"].map(pattern => vscode.workspace.createFileSystemWatcher(pattern));
  const codeWatcher = vscode.workspace.createFileSystemWatcher(CODE_GLOB);
  const excluded = (uri: vscode.Uri) => /(?:^|\/)(?:node_modules|\.git|out|dist|\.vscode-test)(?:\/|$)/.test(uri.path);
  const changedFile = (uri: vscode.Uri) => { if (!excluded(uri)) void load(uri).then(schedule); };
  const deletedFile = (uri: vscode.Uri) => { bump(uri.toString()); models.delete(uri.toString()); schedule(); };
  const changedCode = (uri: vscode.Uri) => { if (!excluded(uri)) void loadCode(uri).then(schedule); };
  const deletedCode = (uri: vscode.Uri) => { bumpCode(uri.toString()); codeSources.delete(uri.toString()); schedule(); };
  context.subscriptions.push(
    diagnostics, implementationDiagnostics, output, semanticRefresh, traceRefresh, ...watchers, codeWatcher,
    codeWatcher.onDidCreate(changedCode), codeWatcher.onDidChange(changedCode), codeWatcher.onDidDelete(deletedCode),
    ...watchers.flatMap(watcher => [watcher.onDidCreate(changedFile), watcher.onDidChange(changedFile), watcher.onDidDelete(deletedFile)]),
    vscode.workspace.onDidOpenTextDocument(document => {
      let changed = false;
      if (tracked(document)) { bump(document.uri.toString()); remember(document.uri, document.getText()); changed = true; }
      if (codeRelevant(document.uri)) { bumpCode(document.uri.toString()); rememberCode(document.uri, document.getText()); changed = true; }
      if (changed) schedule();
    }),
    vscode.workspace.onDidChangeTextDocument(({ document }) => {
      let changed = false;
      if (tracked(document)) { bump(document.uri.toString()); remember(document.uri, document.getText()); changed = true; }
      if (codeRelevant(document.uri)) { bumpCode(document.uri.toString()); rememberCode(document.uri, document.getText()); changed = true; }
      if (changed) schedule();
    }),
    vscode.workspace.onDidCloseTextDocument(document => {
      if (document.uri.scheme === MINE) {
        // Closed, the file is what is on disk again.
        const real = realUri(document.uri);
        mine.close(document.uri);
        twins.delete(real.toString());
        changedFile(real);
        return;
      }
      const key = document.uri.toString();
      if (models.has(key)) {
        bump(key);
        if (document.uri.scheme !== "untitled" && vscode.workspace.getWorkspaceFolder(document.uri)) changedFile(document.uri);
        else { models.delete(key); schedule(); }
      }
      if (codeSources.has(key)) {
        bumpCode(key);
        if (document.uri.scheme !== "untitled" && vscode.workspace.getWorkspaceFolder(document.uri)) changedCode(document.uri);
        else { codeSources.delete(key); schedule(); }
      }
    }),
    vscode.workspace.onDidChangeWorkspaceFolders(() => { void Promise.all([scanWorkspace(), scanCodeWorkspace()]).then(schedule); }),
    vscode.languages.registerCompletionItemProvider(SELECTOR, {
      async provideCompletionItems(document, position, cancellation) {
        const view = await providerView(document, cancellation);
        if (!view) return [];
        const { model, toModel, toShown } = view;
        const suggestions = complete([...models.values()], model, toModel(document.offsetAt(position)));
        const kinds: Record<string, vscode.CompletionItemKind> = {
          namespace: vscode.CompletionItemKind.Module, file: vscode.CompletionItemKind.File, type: vscode.CompletionItemKind.Class,
          enum: vscode.CompletionItemKind.Enum, enumMember: vscode.CompletionItemKind.EnumMember,
          function: vscode.CompletionItemKind.Function, parameter: vscode.CompletionItemKind.Variable,
          property: vscode.CompletionItemKind.Property, variable: vscode.CompletionItemKind.Variable,
          keyword: vscode.CompletionItemKind.Keyword
        };
        return suggestions.map(suggestion => {
          const item = new vscode.CompletionItem(suggestion.label, kinds[suggestion.kind]);
          item.detail = suggestion.detail;
          item.insertText = suggestion.label;
          item.range = {
            inserting: new vscode.Range(document.positionAt(toShown(suggestion.start)), position),
            replacing: new vscode.Range(document.positionAt(toShown(suggestion.start)), document.positionAt(toShown(suggestion.end)))
          };
          return item;
        });
      }
    }, ".", "$", "/"),
    vscode.languages.registerDocumentSemanticTokensProvider(SELECTOR, {
      onDidChangeSemanticTokens: semanticRefresh.event,
      async provideDocumentSemanticTokens(document, cancellation) {
        const builder = new vscode.SemanticTokensBuilder(legend);
        const view = await providerView(document, cancellation);
        if (!view) return builder.build();
        const { model, toShown } = view;
        for (const token of highlights([...models.values()], model)) {
          const first = document.positionAt(toShown(token.start)), last = document.positionAt(toShown(token.end));
          for (let line = first.line; line <= last.line; line++) {
            const start = line === first.line ? first.character : 0;
            const end = line === last.line ? last.character : document.lineAt(line).text.length;
            if (start < end) builder.push(new vscode.Range(line, start, line, end), token.type, token.modifiers);
          }
        }
        return builder.build();
      }
    }, legend),
    vscode.languages.registerDefinitionProvider(SELECTOR, {
      async provideDefinition(document, position, cancellation) {
        const view = await providerView(document, cancellation);
        if (!view) return undefined;
        const offset = view.toModel(document.offsetAt(position));
        return definitionTargets([...models.values()], view.model, offset).flatMap(target => {
          const place = locationOf(target.uri, target.start, target.end);
          if (place) return [place];
          return target.start === 0 && target.end === 0
            ? [new vscode.Location(vscode.Uri.parse(target.uri), new vscode.Position(0, 0))] : [];
        });
      }
    }),
    vscode.languages.registerDefinitionProvider(CODE_SELECTOR, {
      async provideDefinition(document, position) {
        await initialScan;
        if (disposed || !codeRelevant(document.uri)) return undefined;
        rememberCode(document.uri, document.getText());
        const source = codeSources.get(document.uri.toString()); if (!source) return undefined;
        const offset = document.offsetAt(position);
        const anchor = parseImplementationAnchors(source).find(a => a.targetSpan && a.targetSpan.start <= offset && offset <= a.targetSpan.end);
        if (!anchor) return undefined;
        await ensureImplementationTarget(source, anchor);
        if (disposed || codeSources.get(source.uri) !== source) return undefined;
        const trace = analyzeImplementationAnchors([source], [...models.values()]);
        const link = trace.links.find(item => item.anchor.start === anchor.start);
        if (!link) return undefined;
        const model = models.get(link.target.uri); if (!model) return undefined;
        return new vscode.Location(vscode.Uri.parse(link.target.uri), range(model, link.target.start, link.target.end));
      }
    }),
    vscode.languages.registerCodeLensProvider(SELECTOR, {
      onDidChangeCodeLenses: traceRefresh.event,
      async provideCodeLenses(document) {
        await initialScan;
        const view = viewOf(document); if (!view || view.model.document) return [];
        const { model } = view;
        const counts = new Map<string, number>();
        for (const { target } of currentTrace().links) {
          const key = implementationKey(target);
          counts.set(key, (counts.get(key) ?? 0) + 1);
        }
        return model.declarations.flatMap(declaration => {
          const count = counts.get(implementationKey(declaration));
          if (!count) return [];
          const place = locationOf(model.source.uri, declaration.start, declaration.end);
          if (!place) return [];
          return [new vscode.CodeLens(place.range, {
            title: `${count} implementation${count === 1 ? "" : "s"}`,
            command: "axiom.showImplementations",
            arguments: [declaration.uri, declaration.path]
          })];
        });
      }
    }),
    vscode.languages.registerCodeLensProvider(CODE_SELECTOR, {
      onDidChangeCodeLenses: traceRefresh.event,
      async provideCodeLenses(document) {
        await initialScan;
        if (!codeRelevant(document.uri)) return [];
        rememberCode(document.uri, document.getText());
        const source = codeSources.get(document.uri.toString()); if (!source) return [];
        await Promise.all(parseImplementationAnchors(source).map(anchor => ensureImplementationTarget(source, anchor)));
        if (disposed || codeSources.get(source.uri) !== source) return [];
        const trace = analyzeImplementationAnchors([source], [...models.values()]);
        return trace.links.map(link => new vscode.CodeLens(codeRange(source, link.anchor.start, link.anchor.end), {
          title: `Axiom: ${link.target.path.join(".")}`,
          command: "axiom.openSpec",
          arguments: [link.target.uri, link.target.start, link.target.end]
        }));
      }
    }),
    vscode.commands.registerCommand("axiom.openSpec", async (uriText: string, start: number, end: number) => {
      const uri = vscode.Uri.parse(uriText), model = models.get(uriText);
      const document = await vscode.workspace.openTextDocument(uri);
      const selection = model ? range(model, start, end) : new vscode.Range(document.positionAt(start), document.positionAt(end));
      await vscode.window.showTextDocument(document, { selection });
    }),
    vscode.commands.registerCommand("axiom.showImplementations", async (uriText: string, path: string[]) => {
      const trace = currentTrace();
      const links = trace.links.filter(link => link.target.uri === uriText && link.target.path.join(".") === path.join("."));
      if (!links.length) { void vscode.window.showInformationMessage("Axiom: No implementation anchors found."); return; }
      let selected = links[0];
      if (links.length > 1) {
        const pick = await vscode.window.showQuickPick(links.map(link => {
          const uri = vscode.Uri.parse(link.source.uri);
          const line = positionAt(link.source.text, link.anchor.start).line + 1;
          return { label: vscode.workspace.asRelativePath(uri), description: `line ${line}`, link };
        }), { placeHolder: `Implementations of ${path.join(".")}` });
        if (!pick) return;
        selected = pick.link;
      }
      const document = await vscode.workspace.openTextDocument(vscode.Uri.parse(selected.source.uri));
      const selection = codeRange(selected.source, selected.anchor.start, selected.anchor.end);
      await vscode.window.showTextDocument(document, { selection });
    }),
    vscode.languages.registerDocumentSymbolProvider(SELECTOR, {
      provideDocumentSymbols(document) {
        // VS Code asks for the outline as soon as a file opens, possibly before activation has
        // loaded it, and keeps the answer until the text changes: never answer from a missing
        // or older model, read the document instead.
        if (document.uri.scheme === MINE) {
          const view = viewOf(document); if (!view) return [];
          const at = (offset: number) => positionAt(view.text, view.toShown(offset));
          return view.model.declarations.filter(d => d.kind !== "parameter").map(d => new vscode.SymbolInformation(
            d.name, d.kind === "function" ? vscode.SymbolKind.Function : d.kind === "value" ? vscode.SymbolKind.Variable : vscode.SymbolKind.Namespace,
            d.scope.filter(p => !p.startsWith("@")).join("."), new vscode.Location(document.uri, new vscode.Range(at(d.start), at(d.end)))
          ));
        }
        const known = models.get(document.uri.toString()), text = document.getText();
        const model = known?.source.text === text ? known : modelFromText(document.uri, text);
        return model.declarations.filter(d => d.kind !== "parameter").map(d => new vscode.SymbolInformation(
          d.name, d.kind === "function" ? vscode.SymbolKind.Function : d.kind === "value" ? vscode.SymbolKind.Variable : vscode.SymbolKind.Namespace,
          d.scope.filter(p => !p.startsWith("@")).join("."), new vscode.Location(document.uri, range(model, d.start, d.end))
        ));
      }
    }),
    vscode.commands.registerCommand("axiom.inspectProjectConfiguration", async (selected?: vscode.Uri) => {
      await initialScan;
      const uri = selected instanceof vscode.Uri ? selected : vscode.window.activeTextEditor?.document.uri;
      if (!uri || disposed) return undefined;
      const document = await vscode.workspace.openTextDocument(uri);
      if (!relevant(document)) {
        void vscode.window.showInformationMessage("Axiom: Select a Axiom file to inspect its project configuration.");
        return undefined;
      }
      const queue = [uri.toString()], visited = new Set<string>();
      const inspected = new Map<string, DocumentModel>();
      const group = groupFor(uri);
      // Finish this explicit snapshot independently of background watcher/completion loads.
      // Those loads may supersede one another; none may cancel an awaited inspection read.
      while (queue.length && visited.size < 500 && !disposed) {
        const key = queue.shift()!;
        if (visited.has(key)) continue;
        visited.add(key);
        const model = await readInspectionModel(vscode.Uri.parse(key));
        if (!model) continue;
        inspected.set(key, model);
        for (const item of model.imports) {
          const target = importUri(model, item);
          if (target && groupFor(vscode.Uri.parse(target)) === group) queue.push(target);
        }
      }
      if (disposed) return undefined;
      const snapshot = inspectProjectConfiguration(analyzeDocuments([...inspected.values()]), uri.toString());
      if (queue.length) snapshot.findings.push({ uri: uri.toString(), path: [], start: 0, end: 0,
        severity: "information", code: "configuration-import-limit", message: "Only the first 500 imported files were inspected." });
      // An untitled inspection snapshot, not a saved/exported deployment configuration.
      const view = await vscode.workspace.openTextDocument({ language: "json", content: JSON.stringify(snapshot, null, 2) });
      await vscode.window.showTextDocument(view, { viewColumn: vscode.ViewColumn.Beside, preview: true });
      return snapshot;
    }),
    // The file in the person's own notation, saved in signs (src/notation.ts).
    vscode.workspace.registerFileSystemProvider(MINE, mine, { isCaseSensitive: true }),
    vscode.commands.registerCommand("axiom.openInMyNotation", async (selected?: vscode.Uri) => {
      const real = selected ?? vscode.window.activeTextEditor?.document.uri;
      if (!real || real.scheme !== "file") {
        void vscode.window.showInformationMessage("Axiom: open an Axiom file first; it is shown in the notation of ~/.config/axiom/axiom.axiom.");
        return;
      }
      if (!ownSettings()) void vscode.window.showInformationMessage("Axiom uses the folder default. Set your notation in ~/.config/axiom/axiom.axiom.");
      await vscode.window.showTextDocument(await vscode.workspace.openTextDocument(shownUri(real)));
    }),
    vscode.commands.registerCommand("axiom.newExample", async () => {
      const bytes = await vscode.workspace.fs.readFile(vscode.Uri.joinPath(context.extensionUri, "examples", "notes.axiom"));
      const document = await vscode.workspace.openTextDocument({ language: LANGUAGE, content: new TextDecoder().decode(bytes) });
      await vscode.window.showTextDocument(document);
    }),
    { dispose() { disposed = true; generation++; codeGeneration++; if (timer) clearTimeout(timer); models.clear(); codeSources.clear(); } }
  );
  initialScan = Promise.all([scanWorkspace(), scanCodeWorkspace()]).then(() => undefined);
}
