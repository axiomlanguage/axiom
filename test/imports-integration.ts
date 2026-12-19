import { strict as assert } from "node:assert";
import * as vscode from "vscode";

export async function runImportChecks(root: vscode.Uri): Promise<void> {
  const uri = vscode.Uri.joinPath(root, "client.plan.axiom"), apiUri = vscode.Uri.joinPath(root, "contracts.axiom");
  const text = 'import { Api as Backend, Mode } from "./contracts.axiom"\nproject Client {\n uses Backend\n mode: Mode = safe\n doc "$Backend.save"\n}\n';
  await vscode.workspace.fs.writeFile(uri, new TextEncoder().encode(text));
  const document = await vscode.workspace.openTextDocument(uri);
  assert.equal(document.languageId, "axiom", ".plan.axiom identifies the Axiom language");
  await vscode.window.showTextDocument(document);
  const diagnostics = () => vscode.languages.getDiagnostics(uri).filter(d => d.source === "Axiom");
  const wait = async (check: () => boolean, message: string) => {
    for (let i = 0; i < 150; i++) { if (check()) return; await new Promise(r => setTimeout(r, 50)); }
    throw new Error(message);
  };
  await wait(() => diagnostics().some(d => d.code === "missing-import"), "missing import file must be reported");
  assert.ok(diagnostics().every(d => d.severity === vscode.DiagnosticSeverity.Information));
  const apiText = 'Draft\nMode = {fast, safe}\nproject Api {\n save: Draft → Mode ! ∅\n}\n';
  await vscode.workspace.fs.writeFile(apiUri, new TextEncoder().encode(apiText));
  await wait(() => diagnostics().length === 0, "creating an imported .axiom file must clear hints");
  const defs = (offset: number) => vscode.commands.executeCommand<vscode.Location[]>("vscode.executeDefinitionProvider", uri, document.positionAt(offset));
  for (const offset of [text.indexOf("./contracts.axiom") + 3, text.indexOf("Api") + 1, text.indexOf("uses Backend") + 7, text.indexOf("$Backend.save") + 10]) {
    const result = await defs(offset);
    assert.ok(result?.some(d => d.uri.toString() === apiUri.toString()), "F12 navigates to the imported file/member, not a global name");
  }
  console.log("PASS: .axiom association, missing import lifecycle and cross-file F12");
  const suggestions = (offset: number) => vscode.commands.executeCommand<vscode.CompletionList>("vscode.executeCompletionItemProvider", uri, document.positionAt(offset));
  const label = (item: vscode.CompletionItem) => typeof item.label === "string" ? item.label : item.label.label;
  const files = await suggestions(text.indexOf("./contracts.axiom") + 2);
  assert.ok(files?.items.some(i => label(i) === "./contracts.axiom" && i.kind === vscode.CompletionItemKind.File));
  const names = await suggestions(text.indexOf("{ Api") + 2);
  assert.ok(names?.items.some(i => label(i) === "Api"));
  const api = await vscode.workspace.openTextDocument(apiUri);
  const apiEditor = await vscode.window.showTextDocument(api);
  await apiEditor.edit(e => e.replace(new vscode.Range(api.positionAt(0), api.positionAt(api.getText().length)), apiText.replace("project Api", "project Renamed")));
  await wait(() => diagnostics().some(d => d.code === "missing-import-name"), "unsaved changes must invalidate imported names");
  await vscode.workspace.fs.writeFile(apiUri, new TextEncoder().encode(apiText));
  await new Promise(r => setTimeout(r, 250));
  assert.ok(diagnostics().some(d => d.code === "missing-import-name"), "disk watcher must not overwrite a dirty target");
  await apiEditor.edit(e => e.replace(new vscode.Range(api.positionAt(0), api.positionAt(api.getText().length)), apiText));
  await wait(() => diagnostics().length === 0, "repairing the target must repair dependent diagnostics");
  await apiEditor.edit(e => e.insert(new vscode.Position(0, 0), "@draft\n"));
  await wait(() => diagnostics().some(d => d.code === "unvalidated-import"), "draft target must make imports unverified");
  assert.ok(diagnostics().some(d => d.code === "unvalidated-reference"));
  assert.ok(!diagnostics().some(d => ["missing-import-name", "missing-reference"].includes(String(d.code))));
  assert.ok(!(await defs(text.indexOf("uses Backend") + 7))?.length, "draft imports must not create a definition");
  await apiEditor.edit(e => e.replace(new vscode.Range(api.positionAt(0), api.positionAt(api.getText().length)), apiText));
  await wait(() => diagnostics().length === 0, "removing @draft must restore imported definitions");
  await api.save();
  await vscode.commands.executeCommand("workbench.action.closeActiveEditor");
  await vscode.workspace.fs.delete(apiUri);
  await wait(() => diagnostics().some(d => d.code === "missing-import"), "deleting the target must restore missing-import hints");
  await vscode.workspace.fs.writeFile(apiUri, new TextEncoder().encode(apiText));
  await wait(() => diagnostics().length === 0, "restored target must resolve again");
  const overviewUri = vscode.Uri.joinPath(root, "overview.md");
  const guideUri = vscode.Uri.joinPath(root, "guide.mdx");
  await vscode.workspace.fs.writeFile(overviewUri, new TextEncoder().encode("# Overview\n"));
  await vscode.workspace.fs.writeFile(guideUri, new TextEncoder().encode("# Guide\n\n<Component />\n"));
  const editor = await vscode.window.showTextDocument(document);
  const docsText = 'import Overview from "./overview.md"\nimport Guide from "./guide.mdx"\ndoc Overview\n';
  await editor.edit(e => e.replace(new vscode.Range(document.positionAt(0), document.positionAt(document.getText().length)), docsText));
  await wait(() => diagnostics().length === 0, "document modules should resolve without Axiom parsing");
  let docSuggestions: vscode.CompletionList | undefined;
  for (let i = 0; i < 20; i++) {
    docSuggestions = await suggestions(docsText.lastIndexOf("doc ") + 4);
    if (docSuggestions?.items.some(i => label(i) === "Overview")) break;
    await new Promise(r => setTimeout(r, 100));
  }
  assert.ok(docSuggestions?.items.some(i => label(i) === "Overview"), "doc completion includes Markdown module");
  const overviewOffset = document.getText().lastIndexOf("Overview") + 2;
  const docDefs = await vscode.commands.executeCommand<vscode.Location[]>("vscode.executeDefinitionProvider", uri, document.positionAt(overviewOffset));
  assert.ok(docDefs?.some(d => d.uri.toString() === overviewUri.toString()), "F12 from doc module opens Markdown source");
  const pathText = 'import Overview from "./"\n';
  await editor.edit(e => e.replace(new vscode.Range(document.positionAt(0), document.positionAt(document.getText().length)), pathText));
  const pathSuggestions = await suggestions(pathText.indexOf('./"') + 2);
  assert.ok(pathSuggestions?.items.some(i => label(i).endsWith("overview.md")));
  assert.ok(pathSuggestions?.items.some(i => label(i).endsWith("guide.mdx")));
  await editor.edit(e => e.replace(new vscode.Range(document.positionAt(0), document.positionAt(document.getText().length)), docsText));
  await wait(() => diagnostics().length === 0, "restoring document imports should resolve before lifecycle check");
  await vscode.workspace.fs.delete(overviewUri);
  // Older VS Code file watcher implementations may coalesce Markdown events; a language request must still refresh the target.
  await suggestions(docsText.lastIndexOf("doc ") + 4);
  await wait(() => diagnostics().some(d => d.code === "missing-import"), "deleting Markdown module restores missing-import information");
  await vscode.workspace.fs.writeFile(overviewUri, new TextEncoder().encode("# Overview\n"));
  console.log("PASS: Markdown/MDX document modules, doc completion, F12 and file lifecycle");

  const namespace = 'import * as Contracts from "./contracts.axiom"\ndoc "$Contracts.Api."\n';
  await editor.edit(e => e.replace(new vscode.Range(document.positionAt(0), document.positionAt(document.getText().length)), namespace));
  const members = await suggestions(namespace.indexOf('."') + 1);
  assert.ok(members?.items.some(i => label(i) === "save"));
  const tokens = await vscode.commands.executeCommand<vscode.SemanticTokens>("vscode.provideDocumentSemanticTokens", uri);
  assert.ok(tokens?.data.length);
  console.log("PASS: import path/name completion, namespace members, dirty buffers, create/delete and semantic tokens");
}
