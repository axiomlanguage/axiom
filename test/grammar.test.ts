import { strict as assert } from "node:assert";
import { test } from "node:test";
import { readFileSync } from "node:fs";
import { Registry, parseRawGrammar, INITIAL, type IGrammar } from "vscode-textmate";
import { loadWASM, OnigScanner, OnigString } from "vscode-oniguruma";

let promise: Promise<IGrammar> | undefined;
function grammar(): Promise<IGrammar> {
  promise ??= (async () => {
    const wasm = readFileSync(require.resolve('vscode-oniguruma/release/onig.wasm'));
    await loadWASM(wasm.buffer.slice(wasm.byteOffset, wasm.byteOffset + wasm.byteLength));
    const registry = new Registry({
      onigLib: Promise.resolve({createOnigScanner: p => new OnigScanner(p), createOnigString: s => new OnigString(s)}),
      loadGrammar: async scope => {
        // Use the real embedded grammars, not a stub that hides nested-state leaks.
        const paths: Record<string, string> = {
          'source.axiom': 'syntaxes/axiom.tmLanguage.json',
          'text.html.markdown': 'test/fixtures/grammars/markdown.json',
          'text.html.basic': 'test/fixtures/grammars/html.json',
          'text.html.derivative': 'test/fixtures/grammars/html-derivative.json',
        };
        const path = paths[scope];
        return path ? parseRawGrammar(readFileSync(path, 'utf8'), path) : null;
      }
    });
    const result = await registry.loadGrammar('source.axiom');
    assert.ok(result);
    return result;
  })();
  return promise;
}
async function scopes(text: string): Promise<{text:string; scopes:string[]}[]> {
  const g = await grammar(); let state = INITIAL;
  return text.split('\n').flatMap(line => {
    const result = g.tokenizeLine(line,state); state = result.ruleStack;
    return result.tokens.map(t => ({text:line.slice(t.startIndex,t.endIndex),scopes:t.scopes}));
  });
}
const has = (tokens: {text:string;scopes:string[]}[], text: string, scope: string) => tokens.some(t => t.text === text && t.scopes.includes(scope));

test('the contributed grammar compiles in the real TextMate/Oniguruma engine', async () => { await grammar(); });
test('native grammar highlights declarations, mathematical operators and numbers', async () => {
  const ts = await scopes('project Api {\n n: ℕ = 2000\n f: Text → Text ! ∅\n}');
  assert.ok(has(ts,'project','keyword.declaration.axiom'));
  assert.ok(has(ts,'Api','entity.name.type.axiom'));
  assert.ok(has(ts,'ℕ','support.type.axiom'));
  assert.ok(has(ts,'2000','constant.numeric.axiom'));
  assert.ok(has(ts,'→','keyword.operator.axiom'));
});
test('draft marker and recognizable future-file code retain lexical coloring', async () => {
  const ts = await scopes('@draft\nproject Api {\n save(input) = future |> result\n if ready return input\n}');
  assert.ok(has(ts, '@draft', 'keyword.control.axiom'));
  assert.ok(has(ts, 'project', 'keyword.declaration.axiom'));
  assert.ok(has(ts, 'Api', 'entity.name.type.axiom'));
  assert.ok(has(ts, 'save', 'entity.name.function.axiom'));
  assert.ok(has(ts, 'if', 'keyword.control.axiom'));
  assert.ok(has(ts, 'return', 'keyword.control.axiom'));
  const crlf = await scopes('\uFEFF@draft\r\nproject Api {}');
  assert.ok(crlf.some(t => t.text.includes('@draft') && t.scopes.includes('keyword.control.axiom')));
});
test('doc refs receive their own token scope', async () => {
  assert.ok(has(await scopes('doc "Die Speicherung übernimmt $Api."'), '$Api', 'entity.name.type.reference.axiom'));
});
test('escaped references and code examples do not receive ref scope', async () => {
  const ts = await scopes('doc """\n\\$Escape `$Inline`\n```text\n$Fenced\n```\n$Real\n"""');
  assert.deepEqual(ts.filter(t => t.scopes.includes('entity.name.type.reference.axiom')).map(t=>t.text), ['$Real']);
});
test('doc closure returns to axiom highlighting', async () => {
  const ts = await scopes('doc """\nDescription\n"""\nproject Api {}');
  assert.ok(has(ts,'Api','entity.name.type.axiom'));
});
test('ordinary strings and comments never create reference tokens', async () => {
  const ts = await scopes('value = "$NotLinked"\n// $Comment');
  assert.ok(!ts.some(t=>t.scopes.includes('entity.name.type.reference.axiom')));
});
test('language configuration and manifest point at packaged files', () => {
  const manifest = JSON.parse(readFileSync('package.json','utf8'));
  assert.deepEqual(manifest.contributes.languages[0].extensions,['.axiom', '.ax', '.pseudo']);
  JSON.parse(readFileSync(manifest.contributes.languages[0].configuration,'utf8'));
  assert.ok(readFileSync(manifest.main).length > 0);
  assert.ok(readFileSync('test/fixtures/doc-html.axiom').length > 0);
});


test('HTML at the end of a doc does not swallow its delimiter or following code', async () => {
  const ts = await scopes(readFileSync('test/fixtures/doc-html.axiom', 'utf8'));
  assert.ok(has(ts, 'Storage', 'entity.name.type.axiom'));
  assert.ok(has(ts, 'project', 'keyword.declaration.axiom'));
  assert.ok(has(ts, '2000', 'constant.numeric.axiom'));
  assert.ok(has(ts, '→', 'keyword.operator.axiom'));
  assert.ok(has(ts, 'todo', 'keyword.control.axiom'));
});

test('doc references are highlighted within real Markdown paragraphs and emphasis', async () => {
  const ts = await scopes('doc """\nA paragraph with $Api and **$Web**.\n# Heading $Api\n\n- Item $Web\n"""');
  assert.deepEqual(ts.filter(t => t.scopes.includes('entity.name.type.reference.axiom')).map(t => t.text), ['$Api', '$Web', '$Api', '$Web']);
});

for (const content of [
  '<details>\n<summary>Why?</summary>\n<p>Details.</p>\n</details>\n',
  '<details>Details</details>',
  '<details>\nMore details.',
  '<!-- unclosed HTML comment\n',
  '```text\nunclosed fence\n',
  '<a title="unfinished\n',
]) {
  test('doc delimiter wins over nested markup: ' + JSON.stringify(content), async () => {
    const ts = await scopes('doc """' + content + '"""\nproject Api {}');
    assert.ok(has(ts, 'Api', 'entity.name.type.axiom'));
    assert.ok(ts.filter(t => t.text === 'Api').every(t => !t.scopes.some(s => s.includes('markdown'))));
  });
}

test('single-line doc cannot leak Markdown state into the next declaration', async () => {
  const ts = await scopes('doc "A paragraph with $Api."\nproject Api {}\ndoc "<p>**More**</p>"\nproject Web {}');
  assert.ok(has(ts, 'Api', 'entity.name.type.axiom'));
  assert.ok(has(ts, 'Web', 'entity.name.type.axiom'));
});

test('HTML attributes, code examples and URLs never become highlighted doc references', async () => {
  const ts = await scopes('doc """\n<p title="$Attribute">$Body</p>\n\n`$Code` and \\$Escaped and [site](https://example.test/$Path)\n"""');
  assert.deepEqual(ts.filter(t => t.scopes.includes('entity.name.type.reference.axiom')).map(t => t.text), ['$Body']);
});


test('Axiom identity is consistent across manifest, activation, grammar and commands', () => {
  const manifest = JSON.parse(readFileSync('package.json', 'utf8'));
  assert.equal(`${manifest.publisher}.${manifest.name}`, 'axiomlanguage.axiom');
  assert.equal(manifest.repository.url, 'https://github.com/axiomlanguage/axiom.git');
  assert.deepEqual(manifest.activationEvents, ['onLanguage:axiom']);
  assert.ok(manifest.contributes.languages.every((l: { id: string }) => l.id === 'axiom'));
  assert.ok(manifest.contributes.grammars.every((g: { scopeName: string; path: string }) => g.scopeName === 'source.axiom' && g.path.includes('/axiom.')));
  assert.ok(manifest.contributes.commands.every((c: { command: string }) => c.command.startsWith('axiom.')));
  const extension = readFileSync('out/src/extension.js', 'utf8');
  assert.ok(!/pseudocode/i.test(extension), 'no legacy activation, output or command IDs');
  assert.ok(!/pseudocode/i.test(readFileSync('syntaxes/axiom.tmLanguage.json', 'utf8')));
});
