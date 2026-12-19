import { strict as assert } from "node:assert";
import * as vscode from "vscode";
import type { ConfigurationEntry, ProjectConfigurationSnapshot } from "../src/projectConfiguration";

function fields(entry: ConfigurationEntry): ConfigurationEntry[] {
  assert.equal(entry.value.kind, "object");
  return entry.value.kind === "object" ? entry.value.entries : [];
}
async function wait(predicate: () => boolean, message: string): Promise<void> {
  for (let i = 0; i < 100; i++) {
    if (predicate()) return;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  throw new Error(message);
}

export async function runProjectConfigurationChecks(root: vscode.Uri): Promise<void> {
  const uri = vscode.Uri.joinPath(root, "project-config.axiom");
  const hostUri = vscode.Uri.joinPath(root, "config-host.axiom");
  const text = 'import { Host as QaPc } from "./config-host.axiom"\nproject App {\n config repo { url: Text = "https://example.test/app.git" }\n config deployments { config production { host = QaPc; runtime: {native, container} = native } }\n}\n';
  const hostText = 'config Host { name: Text = "node-a" }\n';
  await vscode.workspace.fs.writeFile(uri, new TextEncoder().encode(text));
  await vscode.workspace.fs.writeFile(hostUri, new TextEncoder().encode(hostText));
  const doc = await vscode.workspace.openTextDocument(uri);
  await vscode.window.showTextDocument(doc);
  // Simultaneous providers/background watchers must not cancel the inspection's import read.
  const completion = vscode.commands.executeCommand("vscode.executeCompletionItemProvider", uri, doc.positionAt(text.indexOf("host = ") + 7));
  const result = await vscode.commands.executeCommand<ProjectConfigurationSnapshot>("axiom.inspectProjectConfiguration", uri);
  await completion;
  assert.equal(result?.purpose, "inspection-only");
  assert.equal(result?.projects[0].name, "App");
  assert.deepEqual(result?.findings, []);
  assert.equal(vscode.window.activeTextEditor?.document.languageId, "json");
  assert.equal(vscode.window.activeTextEditor?.document.isUntitled, true);
  assert.deepEqual(JSON.parse(vscode.window.activeTextEditor!.document.getText()), result);
  assert.deepEqual(fields(result!.definitions.find(d => d.name === "Host")!)[0].value, { kind: "literal", value: "node-a" });

  const hostDoc = await vscode.workspace.openTextDocument(hostUri);
  const hostEditor = await vscode.window.showTextDocument(hostDoc);
  await hostEditor.edit(edit => edit.replace(new vscode.Range(hostDoc.positionAt(0), hostDoc.positionAt(hostDoc.getText().length)), hostText.replace("node-a", "unsaved-host")));
  const changed = await vscode.commands.executeCommand<ProjectConfigurationSnapshot>("axiom.inspectProjectConfiguration", uri);
  assert.deepEqual(fields(changed!.definitions.find(d => d.name === "Host")!)[0].value, { kind: "literal", value: "unsaved-host" });
  assert.equal(new TextDecoder().decode(await vscode.workspace.fs.readFile(hostUri)), hostText, "inspection does not save source");

  const editor = await vscode.window.showTextDocument(doc);
  await editor.edit(edit => edit.replace(new vscode.Range(doc.positionAt(0), doc.positionAt(doc.getText().length)), text.replace('url: Text = "https://example.test/app.git"', 'url = 7')));
  await wait(() => vscode.languages.getDiagnostics(uri).some(d => d.code === "project-configuration-type" && d.severity === vscode.DiagnosticSeverity.Warning), "invalid repo URL should be a warning");
  const broken = await vscode.commands.executeCommand<ProjectConfigurationSnapshot>("axiom.inspectProjectConfiguration", uri);
  assert.ok(broken?.findings.some(f => f.code === "project-configuration-type"));
  assert.equal(new TextDecoder().decode(await vscode.workspace.fs.readFile(uri)), text);

  await vscode.window.showTextDocument(doc);
  await editor.edit(edit => edit.replace(new vscode.Range(doc.positionAt(0), doc.positionAt(doc.getText().length)), "@draft\n" + text));
  const draft = await vscode.commands.executeCommand<ProjectConfigurationSnapshot>("axiom.inspectProjectConfiguration", uri);
  assert.equal(draft?.projects.length, 0);
  assert.ok(draft?.findings.some(f => f.code === "unvalidated-configuration"));
  await wait(() => !vscode.languages.getDiagnostics(uri).some(d => d.source === "Axiom"), "draft mode should retain its no-diagnostics behavior");
  console.log("PASS: project inspection command, unsaved imports, native JSON view, warnings, draft semantics and source preservation");
}
