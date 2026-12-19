// The view of `axiom mcp` (web/src/mcp-view.ts): what it makes of a text, its
// colours and its findings, without a page.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { lexed, linkOf, pageOf, painted, shownOf, stateOf, LINKED, PLAYGROUND } from '../out/web/mcp-view.js';

const text = 'Size = {small, large}\nsize: Size = huge\n';
const finding = { line: 2, column: 14, start: 35, end: 39, severity: 'information', code: 'missing-reference', message: 'Missing reference: huge' };

test('a text is drawn a row a line, in the colours it was given', () => {
  const html = painted(text, [[0, 4, 'set'], [5, 6, 'operator']], []);
  assert.equal(html.match(/class="row"/g).length, 2);
  assert.match(html, /<span class="no">1<\/span><span class="code"><span class="c-set">Size<\/span> <span class="c-operator">=<\/span> \{small, large\}<\/span>/);
  assert.match(html, /id="l2"/);
  // A text that ends without a line break has its last line too.
  assert.equal(painted('a\nb', [], []).match(/class="row"/g).length, 2);
  assert.equal(painted('', [], []).match(/class="row"/g).length, 1);
});

test('what was found is drawn under the words it was found at', () => {
  const html = painted(text, [[22, 26, 'variable'], [28, 32, 'set'], [35, 39, 'constant']], [finding]);
  assert.match(html, /<div class="row has info" id="l2">/);
  assert.match(html, /<span class="c-constant found info" title="Missing reference: huge">huge<\/span>/);
  assert.doesNotMatch(html, /<div class="row has[^"]*" id="l1">/);
  // A mark that a finding starts in the middle of is cut there.
  const cut = painted('abcdef', [[0, 6, 'set']], [{ ...finding, start: 2, end: 4, severity: 'error' }]);
  assert.match(cut, /<span class="c-set">ab<\/span><span class="c-set found error"[^>]*>cd<\/span><span class="c-set">ef<\/span>/);
  // A finding at the end of a line still shows.
  const end = painted('ab\ncd', [], [{ ...finding, start: 2, end: 2, severity: 'error' }]);
  assert.match(end, /id="l1">.*<span class="found error"[^>]*> <\/span>/);
});

test('what a text says is never taken for a tag', () => {
  const html = painted('a = "<b>&"', [[4, 10, 'string']], [{ ...finding, start: 0, end: 1, message: 'say "x" <now>' }]);
  assert.match(html, /&quot;&lt;b&gt;&amp;&quot;/);
  assert.match(html, /title="say &quot;x&quot; &lt;now&gt;"/);
  assert.doesNotMatch(pageOf({ title: '<img src=x>', text: 'a', draft: false, outline: [{ path: '<p>', kind: '<i>', line: 1 }] }), /<img|<p>|<i>/);
});

test('a text without colours is coloured by its signs', () => {
  const marks = lexed('// a note\n@show\nturn: Angle = 45 // more\nname = "a // b"\nA = 0..11\nf: A -> B ! {}\n');
  const said = marks.map(([from, to, kind]) => `${kind}:${'// a note\n@show\nturn: Angle = 45 // more\nname = "a // b"\nA = 0..11\nf: A -> B ! {}\n'.slice(from, to)}`);
  assert.deepEqual(said.slice(0, 7), ['comment:// a note', 'decorator:@show', 'operator::', 'set:Angle', 'operator:=', 'number:45', 'comment:// more']);
  assert.ok(said.includes('string:"a // b"'));
  assert.ok(said.includes('number:0') && said.includes('number:11'));
  assert.ok(said.includes('operator:->'));
  // No two marks overlap, and they stand in the order of the text.
  for (let i = 1; i < marks.length; i++) assert.ok(marks[i][0] >= marks[i - 1][1]);
});

test('the state of a text is said in a few words', () => {
  const shown = { title: '', text, draft: false, outline: [] };
  assert.deepEqual(stateOf({ ...shown, findings: [] }), { text: 'no findings', tone: 'ok' });
  assert.deepEqual(stateOf({ ...shown, findings: [finding] }), { text: '1 finding', tone: 'info' });
  assert.deepEqual(stateOf({ ...shown, findings: [finding, { ...finding, severity: 'error' }] }), { text: '1 error, 1 more', tone: 'error' });
  assert.equal(stateOf({ ...shown, draft: true, findings: [] }).text, 'draft: not checked');
  assert.equal(stateOf(shown).text, 'not checked yet');
});

test('a link carries the text to the playground', () => {
  const link = linkOf('a = "ä"\n');
  assert.ok(link.startsWith(`${PLAYGROUND}#play=`));
  const carried = link.split('#play=')[1];
  assert.match(carried, /^[A-Za-z0-9_-]+$/);
  assert.equal(Buffer.from(carried, 'base64url').toString('utf8'), 'a = "ä"\n');
  assert.equal(linkOf('a'.repeat(LINKED + 1)), undefined);
  assert.doesNotMatch(pageOf({ title: '', text: 'a'.repeat(LINKED + 1), draft: false, outline: [] }), /class="open"/);
});

test('what is drawn comes from the answer, and from the call while there is none', () => {
  assert.equal(shownOf(undefined, undefined), undefined);
  const early = shownOf({ text: 'A = {a}', title: 'Sets' }, undefined);
  assert.deepEqual(early, { title: 'Sets', text: 'A = {a}', draft: false, marks: undefined, findings: undefined, outline: [] });
  const answer = {
    structuredContent: { title: 'Sets', draft: false, errors: 0, findings: [finding] },
    _meta: { 'axiom/view': { title: 'Sets', text, draft: false, marks: [[0, 4, 'set']], outline: [{ path: 'Size', kind: 'set', line: 1 }], findings: [finding] } },
  };
  const whole = shownOf({ text: 'older' }, answer);
  assert.equal(whole.text, text);
  assert.deepEqual(whole.marks, [[0, 4, 'set']]);
  assert.equal(whole.outline.length, 1);
  // A host that keeps back what stands beside the answer: the text of the call, the findings, no colours.
  const kept = shownOf({ text }, { structuredContent: answer.structuredContent });
  assert.equal(kept.marks, undefined);
  assert.deepEqual(kept.findings, [finding]);
  const page = pageOf(kept);
  assert.match(page, /<span class="state info">1 finding<\/span>/);
  assert.match(page, /<ol class="findings">/);
  assert.match(page, /<span class="c-set">Size<\/span>/);
});

test('the page holds its script and loads nothing', () => {
  const page = readFileSync(new URL('../out/web/mcp-view.html', import.meta.url), 'utf8');
  assert.ok(page.startsWith('<!doctype html>'));
  assert.doesNotMatch(page, /\/\*SCRIPT\*\//);
  assert.match(page, /ui\/notifications\/size-changed/);
  // Nothing is fetched: no script, style, font or picture from an address.
  assert.doesNotMatch(page, /<script[^>]*\ssrc=|<link\b|@import|url\(|<img\b|fetch\(|XMLHttpRequest|WebSocket/);
  assert.equal(page.match(/<script/g).length, 1);
});
