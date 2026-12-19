import { runProjectConfigurationChecks } from "./projectConfiguration-integration";
import { runImportChecks } from "./imports-integration";
import { strict as assert } from "node:assert";
import * as vscode from "vscode";
import { runEditorChecks } from "./editor-integration";
import { runTraceabilityChecks } from "./traceability-integration";
import { runNotationChecks } from "./notation-integration";
import { runDebuggerChecks } from "./debug-integration";

async function waitUntil(predicate: () => boolean, message: string): Promise<void> {
  const end = Date.now() + 10000;
  while (Date.now() < end) {
    if (predicate()) return;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  throw new Error(message);
}
const diagnostics = (uri: vscode.Uri) => vscode.languages.getDiagnostics(uri).filter(d => d.source === "Axiom");

// Extension activation can finish before VS Code starts watching the workspace.
// Use a separate file so the reference test still exercises a single creation.
async function waitForWorkspaceWatcher(root: vscode.Uri): Promise<void> {
  const probe = vscode.Uri.joinPath(root, "axiom-test.watch");
  const watcher = vscode.workspace.createFileSystemWatcher("**/axiom-test.watch");
  let ready = false;
  const observe = (uri: vscode.Uri) => { if (uri.toString() === probe.toString()) ready = true; };
  watcher.onDidCreate(observe);
  watcher.onDidChange(observe);
  const end = Date.now() + 10000;
  try {
    for (let n = 0; !ready && Date.now() < end; ++n) {
      await vscode.workspace.fs.writeFile(probe, Uint8Array.of(n));
      await new Promise(resolve => setTimeout(resolve, 250));
    }
    assert.ok(ready, "VS Code did not start watching the test workspace");
  } finally {
    watcher.dispose();
    await vscode.workspace.fs.delete(probe);
  }
}

export async function run(): Promise<void> {
  const root = vscode.workspace.workspaceFolders![0].uri;
  const webUri = vscode.Uri.joinPath(root, "web.pseudo");
  const apiUri = vscode.Uri.joinPath(root, "api.pseudo");
  const missingUri = vscode.Uri.joinPath(root, "missing.pseudo");
  const web = await vscode.workspace.openTextDocument(webUri);
  await vscode.window.showTextDocument(web);
  assert.equal(web.languageId, "axiom", "file association");
  const extension = vscode.extensions.getExtension("axiomlanguage.axiom");
  assert.ok(extension, "extension is installed in the test host");
  await extension.activate();
  await waitUntil(() => diagnostics(webUri).some(d => d.message === "Missing reference: Missing"), "initial diagnostics missing");
  assert.ok(diagnostics(webUri).every(d => d.severity === vscode.DiagnosticSeverity.Information));
  assert.ok(!diagnostics(webUri).some(d => d.message.includes(": Api")), "unopened file resolves across workspace");
  console.log("PASS: activation, file association, workspace lookup, informational missing references");

  const offset = web.getText().indexOf("$Api") + 2;
  const definitions = await vscode.commands.executeCommand<vscode.Location[]>("vscode.executeDefinitionProvider", webUri, web.positionAt(offset));
  assert.ok(definitions?.some(d => d.uri.toString() === apiUri.toString()), "F12 resolves doc references");
  const symbols = await vscode.commands.executeCommand<vscode.SymbolInformation[]>("vscode.executeDocumentSymbolProvider", webUri);
  assert.ok(symbols?.some(s => s.name === "Web"), "outline includes project");
  console.log("PASS: definition navigation and outline providers");

  await waitForWorkspaceWatcher(root);
  await vscode.workspace.fs.writeFile(missingUri, new TextEncoder().encode("project Missing {}\n"));
  await waitUntil(() => !diagnostics(webUri).some(d => d.code === "missing-reference"), "file creation did not resolve reference");
  await vscode.workspace.fs.delete(missingUri);
  await waitUntil(() => diagnostics(webUri).some(d => d.message === "Missing reference: Missing"), "file deletion did not restore reference hint");
  console.log("PASS: watched file create and delete update references");

  const api = await vscode.workspace.openTextDocument(apiUri);
  const apiEditor = await vscode.window.showTextDocument(api);
  await apiEditor.edit(edit => edit.replace(new vscode.Range(api.positionAt(0), api.positionAt(api.getText().length)), "project Backend {}\n"));
  await waitUntil(() => diagnostics(webUri).some(d => d.message === "Missing reference: Api"), "unsaved edits are not reflected in workspace analysis");
  // A disk event must not replace a dirty buffer with old content.
  await vscode.workspace.fs.writeFile(apiUri, new TextEncoder().encode("project Api {}\n"));
  await new Promise(resolve => setTimeout(resolve, 300));
  assert.ok(diagnostics(webUri).some(d => d.message === "Missing reference: Api"));
  await apiEditor.edit(edit => edit.replace(new vscode.Range(api.positionAt(0), api.positionAt(api.getText().length)), "project Api {}\n"));
  await waitUntil(() => !diagnostics(webUri).some(d => d.message === "Missing reference: Api"), "live edit did not repair reference");
  console.log("PASS: dirty-buffer edits and filesystem events preserve current text");

  const draft = await vscode.workspace.openTextDocument({ language: "axiom", content: "port: {1, 2, 3} = 5\nproject Open {" });
  const editor = await vscode.window.showTextDocument(draft);
  await waitUntil(() => diagnostics(draft.uri).some(d => d.code === "invalid-value"), "literal contradiction was not reported");
  assert.equal(diagnostics(draft.uri).find(d => d.code === "invalid-value")?.severity, vscode.DiagnosticSeverity.Error);
  assert.equal(diagnostics(draft.uri).find(d => d.code === "open-bracket")?.severity, vscode.DiagnosticSeverity.Information);
  const invalidText = draft.getText();
  await editor.edit(edit => edit.insert(new vscode.Position(0, 0), "@draft\n"));
  await waitUntil(() => diagnostics(draft.uri).length === 0, "@draft did not clear Axiom diagnostics");
  const draftTokens = await vscode.commands.executeCommand<vscode.SemanticTokens>("vscode.provideDocumentSemanticTokens", draft.uri);
  assert.equal(draftTokens?.data.length ?? 0, 0, "@draft must not claim semantic tokens");
  await editor.edit(edit => edit.replace(new vscode.Range(draft.positionAt(0), draft.positionAt(draft.getText().length)), invalidText));
  await waitUntil(() => diagnostics(draft.uri).some(d => d.code === "invalid-value"), "removing @draft did not restore validation");
  await editor.edit(edit => edit.replace(new vscode.Range(draft.positionAt(0), draft.positionAt(draft.getText().length)), 'doc "Api is ordinary text; $Missing is explicit."\n'));
  await waitUntil(() => diagnostics(draft.uri).length === 1 && diagnostics(draft.uri)[0].code === "missing-reference", "diagnostics were not replaced after editing");
  console.log("PASS: value errors differ from drafting information; @draft toggles live validation and semantic tokens");

  await runEditorChecks(root, api);

  await runImportChecks(root);
  await runTraceabilityChecks(root);
  await runProjectConfigurationChecks(root);
  await runNotationChecks(root);
  await runDebuggerChecks(root);
  await vscode.commands.executeCommand("axiom.newExample");
  const example = vscode.window.activeTextEditor?.document;
  assert.equal(example?.languageId, "axiom");
  assert.ok(example?.getText().includes("project Notes") || example?.getText().includes("project Web"));
  assert.ok(example?.isUntitled, "the command never overwrites a user file");
  console.log(`PASS: packaged example command; VS Code ${vscode.version}`);
}
