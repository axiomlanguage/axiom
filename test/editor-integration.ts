import { strict as assert } from "node:assert";
import * as vscode from "vscode";

export async function runEditorChecks(root: vscode.Uri, api: vscode.TextDocument): Promise<void> {
  const uri = vscode.Uri.joinPath(root, "completion.pseudo");
  await vscode.workspace.fs.writeFile(uri, new TextEncoder().encode("project Client {\n    uses \n}\n"));
  const document = await vscode.workspace.openTextDocument(uri);
  const editor = await vscode.window.showTextDocument(document);
  const replaceRange = (range: vscode.Range, text: string) => { const edit = new vscode.WorkspaceEdit(); edit.replace(uri, range, text); return vscode.workspace.applyEdit(edit); };
  const replace = (text: string) => replaceRange(new vscode.Range(document.positionAt(0), document.positionAt(document.getText().length)), text);
  const suggestions = (position: vscode.Position) => vscode.commands.executeCommand<vscode.CompletionList>("vscode.executeCompletionItemProvider", uri, position);
  const label = (item: vscode.CompletionItem) => typeof item.label === "string" ? item.label : item.label.label;
  const first = await suggestions(new vscode.Position(1, 9));
  const candidate = first?.items.find(i => label(i) === "Api");
  assert.ok(candidate, "completion must find unopened/remote-workspace definitions");
  assert.equal(candidate.kind, vscode.CompletionItemKind.Module);
  assert.ok(!first?.items.some(i => label(i) === "Client"), "uses must not suggest itself");
  const candidateRange = candidate.range instanceof vscode.Range ? candidate.range : candidate.range!.replacing;
  await editor.edit(edit => edit.replace(candidateRange!, candidate.insertText as string));
  assert.ok(document.getText().includes("uses Api"), "completion inserts the identifier, not a new declaration");
  console.log("PASS: real completion provider, architecture candidates, and replacement edit");

  const apiEditor = await vscode.window.showTextDocument(api);
  await apiEditor.edit(edit => edit.replace(new vscode.Range(api.positionAt(0), api.positionAt(api.getText().length)), "project Backend {}\n"));
  await replace("project Client {\n    uses \n}\n");
  const changed = await suggestions(new vscode.Position(1, 9));
  assert.ok(changed?.items.some(i => label(i) === "Backend"));
  assert.ok(!changed?.items.some(i => label(i) === "Api"), "unsaved changes invalidate old candidates");
  await apiEditor.edit(edit => edit.replace(new vscode.Range(api.positionAt(0), api.positionAt(api.getText().length)), "project Api { timeout = 30 }\n"));
  await replace('doc "See $Api."\n');
  const members = await suggestions(document.positionAt(document.getText().indexOf('."') + 1));
  const member = members?.items.find(i => label(i) === "timeout");
  assert.ok(member, "qualified documentation reference offers members");
  const memberRange = member.range instanceof vscode.Range ? member.range : member.range!.replacing;
  await replaceRange(memberRange!, member.insertText as string);
  assert.equal(document.getText(), 'doc "See $Api.timeout"\n');
  console.log("PASS: dirty-buffer candidates and qualified $reference insertion");

  await replace("Draft\nResult = {ok, unavailable}\nf: Draft → Result ! ∅\nproject Shop { uses Draft }\n");
  const legend = await vscode.commands.executeCommand<vscode.SemanticTokensLegend>("vscode.provideDocumentSemanticTokensLegend", uri);
  const tokens = await vscode.commands.executeCommand<vscode.SemanticTokens>("vscode.provideDocumentSemanticTokens", uri);
  assert.ok(legend && tokens && tokens.data.length > 0);
  const roles = new Set<string>();
  for (let i = 3; i < tokens.data.length; i += 5) roles.add(legend.tokenTypes[tokens.data[i]]);
  for (const expected of ["keyword", "type", "enum", "enumMember", "function"]) assert.ok(roles.has(expected), `missing semantic role: ${expected}`);
  assert.equal(vscode.workspace.getConfiguration("editor", document).get("tabCompletion"), "on");
  assert.equal(vscode.workspace.getConfiguration("editor", document).get("semanticHighlighting.enabled"), true);
  console.log("PASS: real semantic token provider and language-scoped Tab completion defaults");

  // Start a request on an imported model. The replacement deliberately
  // moves every declaration before the old request can use its offsets.
  await replace('import { Api } from "./api.pseudo"\nproject Client {\n uses Api\n}\n');
  const pending = vscode.commands.executeCommand<vscode.SemanticTokens>("vscode.provideDocumentSemanticTokens", uri);
  await replace('doc """A 🐝\nsecond line\nthird line"""\nproject New { value: Text = "ok" }\n');
  try { await pending; } catch (error) {
    if (!(error instanceof vscode.CancellationError)) throw error;
  }
  const edited = await vscode.commands.executeCommand<vscode.SemanticTokens>("vscode.provideDocumentSemanticTokens", uri);
  assert.ok(edited?.data.length);
  let line = 0, column = 0, found = false;
  for (let i = 0; i < edited.data.length; i += 5) {
    const [delta, offset, length] = edited.data.slice(i, i + 3);
    line += delta;
    column = (delta ? 0 : column) + offset;
    const text = document.lineAt(line).text;
    assert.ok(length > 0 && column + length <= text.length, "semantic token must stay on the current line");
    if (text.slice(column, column + length) === "New") found = true;
  }
  assert.ok(found, "the provider must highlight the replacement declaration");
  console.log("PASS: semantic tokens follow a multiline edit during import lookup");
}
