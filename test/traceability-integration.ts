import { strict as assert } from "node:assert";
import * as vscode from "vscode";

const axiomDiagnostics = (uri: vscode.Uri) => vscode.languages.getDiagnostics(uri).filter(d => d.source === "Axiom");

async function wait(predicate: () => boolean, message: string): Promise<void> {
  const deadline = Date.now() + 10000;
  while (Date.now() < deadline) {
    if (predicate()) return;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  throw new Error(message);
}

const label = (lens: vscode.CodeLens) => lens.command?.title ?? "";

export async function runTraceabilityChecks(root: vscode.Uri): Promise<void> {
  const specUri = vscode.Uri.joinPath(root, "trace-spec.axiom");
  const implUri = vscode.Uri.joinPath(root, "trace-impl.ts");
  const specText = "project Api {\n  save: Text → Text ! ∅\n}\n";
  const implText = [
    '// @axiom implements "./trace-spec.axiom#Api.save"',
    "export function save(value: string): string { return value; }",
    ""
  ].join("\n");

  await vscode.workspace.fs.writeFile(specUri, new TextEncoder().encode(specText));
  await vscode.workspace.fs.writeFile(implUri, new TextEncoder().encode(implText));
  const impl = await vscode.workspace.openTextDocument(implUri);
  await vscode.window.showTextDocument(impl);
  await wait(() => axiomDiagnostics(implUri).length === 0, "valid implementation anchor should have no warnings");

  const targetOffset = implText.indexOf("Api.save") + 2;
  let definitions: vscode.Location[] | undefined;
  for (let i = 0; i < 20; i++) {
    definitions = await vscode.commands.executeCommand<vscode.Location[]>(
      "vscode.executeDefinitionProvider", implUri, impl.positionAt(targetOffset)
    );
    if (definitions?.some(d => d.uri.toString() === specUri.toString())) break;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.ok(definitions?.some(d => d.uri.toString() === specUri.toString()), "F12 from implementation anchor opens Axiom target");

  const spec = await vscode.workspace.openTextDocument(specUri);
  await vscode.window.showTextDocument(spec);
  const specLenses = await vscode.commands.executeCommand<vscode.CodeLens[]>("vscode.executeCodeLensProvider", specUri);
  assert.ok(specLenses?.some(lens => label(lens) === "1 implementation"), "Axiom target shows implementation count");

  const codeLenses = await vscode.commands.executeCommand<vscode.CodeLens[]>("vscode.executeCodeLensProvider", implUri);
  assert.ok(codeLenses?.some(lens => label(lens) === "Axiom: Api.save"), "code anchor shows linked Axiom target");

  const specEditor = await vscode.window.showTextDocument(spec);
  await specEditor.edit(edit => edit.insert(new vscode.Position(0, 0), "@draft\n"));
  await wait(
    () => axiomDiagnostics(implUri).some(d => d.code === "unvalidated-implementation-target"),
    "draft spec must leave implementation anchor unverified"
  );
  assert.ok(!(await vscode.commands.executeCommand<vscode.Location[]>(
    "vscode.executeDefinitionProvider", implUri, impl.positionAt(targetOffset)
  ))?.length, "draft spec must not create a valid implementation link");
  await specEditor.edit(edit => edit.replace(
    new vscode.Range(spec.positionAt(0), spec.positionAt(spec.getText().length)), specText
  ));
  await wait(() => axiomDiagnostics(implUri).length === 0, "removing @draft must restore the anchor");
  await specEditor.edit(edit => edit.replace(
    new vscode.Range(spec.positionAt(0), spec.positionAt(spec.getText().length)),
    specText.replace("save:", "persist:")
  ));
  await wait(
    () => axiomDiagnostics(implUri).some(d => d.code === "missing-implementation-target" && d.severity === vscode.DiagnosticSeverity.Warning),
    "renaming the Axiom target should produce a warning on the code anchor"
  );
  await specEditor.edit(edit => edit.replace(
    new vscode.Range(spec.positionAt(0), spec.positionAt(spec.getText().length)),
    specText
  ));
  await wait(() => axiomDiagnostics(implUri).length === 0, "restoring the Axiom target should clear the warning");

  const implEditor = await vscode.window.showTextDocument(impl);
  await implEditor.edit(edit => edit.replace(
    new vscode.Range(impl.positionAt(0), impl.positionAt(impl.getText().length)),
    implText.replace("./trace-spec.axiom", "./missing-spec.axiom")
  ));
  await wait(
    () => axiomDiagnostics(implUri).some(d => d.code === "missing-implementation-spec" && d.severity === vscode.DiagnosticSeverity.Warning),
    "missing spec files should be warnings"
  );
  await implEditor.edit(edit => edit.replace(
    new vscode.Range(impl.positionAt(0), impl.positionAt(impl.getText().length)),
    implText
  ));
  await wait(() => axiomDiagnostics(implUri).length === 0, "repairing the anchor should clear warnings");

  console.log("PASS: implementation anchors, warnings, F12 and bidirectional CodeLens tracking");
}
