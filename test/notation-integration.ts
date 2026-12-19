// A file shown in the person's own notation and saved in signs
// (src/notation.ts). The test host's
// XDG_CONFIG_HOME holds axiom/axiom.axiom with `notation = en` and
// `"|" = "oder"` (scripts/test-extension.cjs).
import { strict as assert } from "node:assert";
import * as vscode from "vscode";

async function waitUntil(predicate: () => boolean, message: string): Promise<void> {
  const end = Date.now() + 10000;
  while (Date.now() < end) {
    if (predicate()) return;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  throw new Error(message);
}
const diagnostics = (uri: vscode.Uri) => vscode.languages.getDiagnostics(uri).filter(d => d.source === "Axiom");

export async function runNotationChecks(root: vscode.Uri): Promise<void> {
  const file = vscode.Uri.joinPath(root, "sizes.axiom");
  await vscode.workspace.fs.writeFile(file, new TextEncoder().encode("Size = 0..10 | 20..30\nx: Size = 15\n"));
  await vscode.commands.executeCommand("axiom.openInMyNotation", file);
  const shown = vscode.window.activeTextEditor!;
  assert.equal(shown.document.uri.scheme, "axiom-mine");
  assert.equal(shown.document.getText(), "Size = 0 through 10 oder 20 through 30\nx: Size = 15\n");
  // The file's finding stands where the shown text has the value.
  await waitUntil(() => diagnostics(shown.document.uri).some(d => d.code === "invalid-value"), "the file's finding is not shown in the person's notation");
  const wrong = diagnostics(shown.document.uri).find(d => d.code === "invalid-value")!;
  assert.equal(shown.document.getText(wrong.range).includes("15"), true, shown.document.getText(wrong.range));
  // What the file offers is offered in the shown file, at the places the words give.
  const uri = shown.document.uri, text = shown.document.getText();
  const sizeUse = shown.document.positionAt(text.indexOf("Size", 10) + 1);
  const found = await vscode.commands.executeCommand<vscode.Location[]>("vscode.executeDefinitionProvider", uri, sizeUse);
  assert.ok(found?.some(l => l.uri.toString() === uri.toString() && l.range.start.line === 0), "F12 stays in the shown file");
  const outline = await vscode.commands.executeCommand<vscode.SymbolInformation[]>("vscode.executeDocumentSymbolProvider", uri);
  assert.ok(outline?.some(s => s.name === "Size"), "the shown file has an outline");
  const tokens = await vscode.commands.executeCommand<vscode.SemanticTokens>("vscode.provideDocumentSemanticTokens", uri);
  assert.ok(tokens && tokens.data.length > 0, "the shown file has colours");
  const typed = shown.document.lineAt(1).range.end;
  await shown.edit(edit => edit.insert(typed, "\ny = Si"));
  const offered = await vscode.commands.executeCommand<vscode.CompletionList>("vscode.executeCompletionItemProvider", uri, shown.document.lineAt(2).range.end);
  assert.ok(offered?.items.some(i => i.label === "Size"), "completion in the shown file");
  await shown.edit(edit => edit.delete(new vscode.Range(typed, shown.document.lineAt(2).range.end)));
  // Typed in words, read as signs: 25 is in the set, 15 no longer is wrong.
  const line = shown.document.lineAt(1);
  await shown.edit(edit => edit.replace(line.range, "x: Size = 25"));
  await waitUntil(() => !diagnostics(shown.document.uri).some(d => d.code === "invalid-value"), "a value typed in the shown file is not checked");
  const first = shown.document.lineAt(0);
  await shown.edit(edit => edit.insert(first.range.end, " oder 40 through 50"));
  await shown.document.save();
  const stored = new TextDecoder().decode(await vscode.workspace.fs.readFile(file));
  assert.equal(stored, "Size = 0..10 | 20..30 | 40..50\nx: Size = 25\n");
  // Changing the profile must not reinterpret an open document.
  const config = process.env.XDG_CONFIG_HOME!;
  assert.match(config, /axiom-config-[^/\\]+$/);
  const settings = vscode.Uri.joinPath(vscode.Uri.file(config), "axiom", "axiom.axiom");
  const original = await vscode.workspace.fs.readFile(settings);
  try {
    const changed = new TextDecoder().decode(original).replace('"oder"', '"either"');
    await vscode.workspace.fs.writeFile(settings, new TextEncoder().encode(changed));
    assert.equal(new TextDecoder().decode(await vscode.workspace.fs.readFile(uri)), shown.document.getText());
    await vscode.workspace.fs.writeFile(uri, new TextEncoder().encode(shown.document.getText()));
    assert.equal(new TextDecoder().decode(await vscode.workspace.fs.readFile(file)), stored);
    const other = vscode.Uri.joinPath(root, "other-sizes.axiom");
    await vscode.workspace.fs.writeFile(other, new TextEncoder().encode(stored));
    const otherView = other.with({ scheme: uri.scheme });
    const rendered = await vscode.workspace.fs.readFile(otherView);
    assert.equal(new TextDecoder().decode(rendered), shown.document.getText().replaceAll(" oder ", " either "));
    await vscode.workspace.fs.writeFile(otherView, rendered);
    assert.equal(new TextDecoder().decode(await vscode.workspace.fs.readFile(other)), stored);
    await vscode.workspace.fs.delete(other);
  } finally {
    await vscode.workspace.fs.writeFile(settings, original);
  }
  // A second spelling cannot silently replace the preferred word.
  const ambiguous = shown.document.getText().replace(" oder ", " union ");
  await assert.rejects(async () => vscode.workspace.fs.writeFile(uri, new TextEncoder().encode(ambiguous)));
  assert.equal(new TextDecoder().decode(await vscode.workspace.fs.readFile(file)), stored);
  assert.equal(new TextDecoder().decode(await vscode.workspace.fs.readFile(uri)), shown.document.getText());
  await vscode.commands.executeCommand("workbench.action.closeActiveEditor");
  console.log("PASS: a file in the person's notation: checked, completed, F12, outline and colours, saved in signs");
}
