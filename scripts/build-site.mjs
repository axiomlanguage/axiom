// Builds the public page into out/site: the homepage (site/index.html), the docs (site/docs/*.mdx),
// the playground page (site/play.mdx), their styles and scripts, and the core as WebAssembly.
//
//   node scripts/build-site.mjs        after `npm run build`, which makes out/src/axiom_core.wasm
//
// Every text in Axiom on these pages goes through the core here: a text marked `wrong` must have
// an error and every other text must have none, and the answer of the checker is written under
// the text. In the browser the same core answers again while the text is changed (site/play.js).
//
// MDX is compiled with @mdx-js/mdx and rendered to plain HTML with Preact, here only: the pages
// carry no Preact. out/site.files lists what was written; site/publish.sh publishes exactly that.
import { readFileSync, writeFileSync, mkdirSync, readdirSync, existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { evaluate } from '@mdx-js/mdx';
import * as runtime from 'preact/jsx-runtime';
import { render } from 'preact-render-to-string';
import { loadCore, check, listing, pictures, solids, deltas, render as renderUi } from '../site/core.js';
import { embedHtml } from '../site/draw.js';
import { framePage, notesHtml } from '../site/ui.js';
import { roadmapHtml } from '../site/roadmap.js';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const site = join(root, 'site'), out = join(root, 'out/site');
const fail = (message) => { console.error('build-site: ' + message); process.exit(1); };
const wasm = join(root, 'out/src/axiom_core.wasm');
if (!existsSync(wasm)) fail('out/src/axiom_core.wasm is missing; run `npm run build` first');
await loadCore(readFileSync(wasm));

const made = [];
const put = (name, data) => { const to = join(out, name); mkdirSync(dirname(to), { recursive: true }); writeFileSync(to, data); made.push(name); };
const version = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')).version;

const esc = (s) => String(s).replace(/[&<>"]/g, (c) => (c === '&' ? '&amp;' : c === '<' ? '&lt;' : c === '>' ? '&gt;' : '&quot;'));
const unesc = (s) => s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&');
const icon = (path, more = '') => '<svg class="i" viewBox="0 0 24 24" aria-hidden="true">' + path.split('|').map((d) => '<path ' + more + 'd="' + d + '"/>').join('') + '</svg>';
const NESTED = 'M9 4c-2 0-3 1-3 3v2.5c0 1.5-.8 2.5-2 2.5 1.2 0 2 1 2 2.5V17c0 2 1 3 3 3M15 4c2 0 3 1 3 3v2.5c0 1.5.8 2.5 2 2.5-1.2 0-2 1-2 2.5V17c0 2-1 3-3 3M12 12h0';
const STREAM = 'M4 6h10M8 10h12M8 14h8M4 18h6';
const INDENT = 'M4 6h9M8 11h9M12 16h8M17 6h0';

// A text in Axiom, written in a page as `<figure class="code" data-play data-file="…"><textarea>…`,
// becomes a playground: the text, a switch for its two surfaces and what the checker says.
// data-mode holds `wrong` (the text has an error, on purpose), `still` (shown, not changed),
// `sketch` (design the checker does not read; shown without an answer), `flow` (its functions
// with a body are drawn as graphs under it), `shown` (every value, drawn as its type says,
// stands in a row under it), `model` (the solid it builds is drawn under or beside it) and `ui` (its
// structure goes through the destination in it, and the page that gives is shown under or beside it). A text
// with rows, a solid or a page has no switch for its surface: both are read from the stored form
// (site/draw.js, site/solids.js).
let texts = 0;
const playgrounds = (html, where) => html.replace(/<figure class="code" data-play(?:="")?((?: data-[a-z]+="[^"]*")*)>\s*<textarea>([\s\S]*?)<\/textarea>\s*<\/figure>/g, (whole, given, raw) => {
  const said = Object.fromEntries([...given.matchAll(/ data-([a-z]+)="([^"]*)"/g)].map((m) => [m[1], unesc(m[2])]));
  const file = said.file || 'play.axiom', mode = new Set((said.mode || '').split(' ').filter(Boolean));
  const text = unesc(raw).replace(/^\n+/, '').replace(/\s+$/, '');
  texts++;
  if (mode.has('sketch')) return '<figure class="code"><figcaption><span>' + esc(file) + '</span><span class="tag">in design</span></figcaption><pre data-code>' + esc(text) + '</pre></figure>';
  const items = check(text, 'braces', file), errors = items.filter((item) => item.kind === 'error');
  if (mode.has('wrong') && !errors.length) fail(where + ': ' + file + ' is marked wrong, and the checker finds no error in it');
  if (!mode.has('wrong') && errors.length) fail(where + ': ' + file + ': ' + errors.map((e) => e.line + ':' + e.column + ' ' + e.message).join('; '));
  const found = '<ul class="found" data-found aria-live="polite">' + listing(items) + '</ul>';
  if (mode.has('still')) return '<figure class="code"><figcaption><span>' + esc(file) + '</span></figcaption><pre data-code>' + esc(text) + '</pre>' + found + '</figure>';
  const button = (name, word, path, on) => '<button type="button" class="pb" data-surface="' + name + '" aria-pressed="' + on + '" aria-label="' + word + '"><span class="label">' + icon(path) + '<span class="word">' + word + '</span></span></button>';
  const drawn = mode.has('shown') ? pictures(text, file) : null;
  if (mode.has('model')) {
    // A text that is shown with its solid builds one, and nothing in it is left unread.
    const built = solids(text, file).solids, last = built[built.length - 1];
    if (!last || !last.tree) fail(where + ': ' + file + ' is marked model, and the core reads no solid from it that can be drawn');
    const notes = built.flatMap((solid) => solid.notes);
    if (notes.length) fail(where + ': ' + file + ': ' + notes.join(' '));
  }
  // A text that is shown as a page renders, and nothing in it is left out.
  const page = mode.has('ui') ? renderUi(text, file) : null;
  const plan = mode.has('roadmap') ? deltas(text, file) : null;
  if (plan && !plan.targets.length) fail(where + ': ' + file + ' has no roadmap target');
  if (page && page.error) fail(where + ': ' + file + ' is marked ui, and it does not render: ' + page.error);
  if (page && page.notes.length) fail(where + ': ' + file + ': ' + page.notes.map((note) => note.message).join(' '));
  const bench = mode.has('workbench') && page;
  const editor = '<figure class="code" data-play data-file="' + esc(file) + '"' + (bench ? ' id="ui-source" data-inline-diagnostics' : '') + '>'
    + '<figcaption><span>' + esc(file) + '</span>' + (drawn || mode.has('model') || page || plan ? '' : '<span class="switch" role="group" aria-label="Surface">' + button('braces', 'Nested', NESTED, true) + button('indent', 'Indent', INDENT, false) + button('lines', 'Stream', STREAM, false) + '</span>') + '</figcaption>'
    + '<div class="edit"><pre data-back aria-hidden="true"></pre><textarea rows="' + text.split('\n').length + '" spellcheck="false" autocomplete="off" autocapitalize="off" wrap="off" aria-label="' + esc(file) + ', a text in Axiom. Change it and the checker answers.">' + esc(text) + '</textarea></div>'
    + (mode.has('shown') ? '<div class="rows" data-drawn="shown" aria-live="polite">' + embedHtml(drawn.embeds) + '</div>' : '')
    + found + '</figure>';
  if (bench) {
    const frame = '<iframe sandbox title="' + esc(file) + ', rendered as HTML" srcdoc="' + esc(framePage(page.text)) + '"></iframe>';
    return '<div class="ui-workbench" data-ui-workbench>'
      + '<div class="bench-toolbar" role="group" aria-label="Demo panels">'
      + '<button type="button" data-panel-button="code" aria-pressed="true" aria-controls="ui-source">Code</button>'
      + '<button type="button" data-panel-button="preview" aria-pressed="true" aria-controls="ui-preview">Preview</button>'
      + '<label class="bench-resize">Split <input type="range" min="30" max="70" value="49" data-bench-split aria-label="Preview width" aria-valuetext="Preview 49%"></label>'
      + '<span class="bench-status" role="status" data-preview-state></span></div>'
      + '<div class="bench-layout" data-bench-layout>' + editor
      + '<div class="bench-split" aria-hidden="true"></div>'
      + '<div class="ui bench-preview" id="ui-preview" data-ui><div class="bench-preview-head"><span>HTML</span>'
      + '<div class="bench-zoom" role="group" aria-label="Preview zoom"><button type="button" data-zoom="out" aria-label="Zoom out">−</button>'
      + '<output data-zoom-value aria-label="Preview scale">100%</output><button type="button" data-zoom="in" aria-label="Zoom in">+</button>'
      + '<button type="button" data-zoom="fit" aria-label="Fit artboard to preview">Fit</button></div></div>'
      + '<div class="bench-canvas" data-bench-canvas><div class="bench-artboard" data-bench-artboard>' + frame + '</div></div>'
      + '<div class="bench-preview-notes" data-notes aria-live="polite"></div></div></div></div>';
  }
  return editor
    + (mode.has('flow') ? '<div class="canvas" data-canvas aria-label="' + esc(file) + ' as a workflow"></div>' : '')
    + (mode.has('model') ? '<div class="model" data-model aria-label="' + esc(file) + ' as a solid"></div>' : '')
    + (plan ? '<div class="roadmap" data-roadmap><p class="roadmap-title">Project status</p><div data-roadmap-steps aria-live="polite">' + roadmapHtml(plan) + '</div></div>' : '')
    + (page ? '<div class="ui" data-ui><iframe sandbox title="' + esc(file) + ', rendered as HTML" srcdoc="' + esc(framePage(page.text)) + '"></iframe><div data-notes aria-live="polite">' + notesHtml(page.notes) + '</div></div>' : '');
});

// The files that are copied as they are.
for (const file of ['site.css', 'docs.css', 'site.js', 'play.js', 'core.js', 'draw.js', 'nodes.js', 'solids.js', 'ui.js', 'roadmap.js', 'read.js', 'logo.js', 'engine.js', 'mark.svg']) put(file, readFileSync(join(site, file)));
// The node editor is the editor's own (2026-12-08):
// its two compiled modules, and the rules of web/style.css between the two marks. So is the
// picture of a solid (2026-12-08): the Model view's two compiled
// modules and its rules. Nothing else of the editor is copied.
for (const file of ['canvas.js', 'workflow.js', 'solid.js', 'model.js', 'model-embeds.js']) {
  if (!existsSync(join(root, 'out', 'web', file))) fail('out/web/' + file + ' is missing: run `npm run build` first');
  put(file, readFileSync(join(root, 'out', 'web', file)));
}
{
  const styles = readFileSync(join(root, 'web', 'style.css'), 'utf8');
  const rules = /\/\* canvas:begin[^\n]*\n([\s\S]*?)\/\* canvas:end \*\//.exec(styles);
  if (!rules) fail('web/style.css has no rules between canvas:begin and canvas:end');
  put('canvas.css', '/* The rules of the node editor, copied from the editor\'s page by scripts/build-site.mjs. */\n' + rules[1]);
  const model = /\/\* model:begin[^\n]*\n([\s\S]*?)\/\* model:end \*\//.exec(styles);
  if (!model) fail('web/style.css has no rules between model:begin and model:end');
  put('model.css', '/* The rules of the Model view, copied from the editor\'s page by scripts/build-site.mjs. */\n' + model[1]);
}
for (const file of ['three.min.js', 'three.LICENSE.txt']) put('vendor/' + file, readFileSync(join(site, 'vendor', file)));
for (const file of ['JetBrainsMono-Variable.woff2', 'JetBrainsMono.LICENSE.txt']) put('fonts/' + file, readFileSync(join(root, 'web/fonts', file)));
put('axiom_core.wasm', readFileSync(wasm));

// The homepage is written by hand; only its texts in Axiom are filled in.
put('index.html', playgrounds(readFileSync(join(site, 'index.html'), 'utf8'), 'site/index.html'));

// MDX: a table is written with pipes; a fenced block ```axiom name.axiom [wrong] [still] [sketch] [flow] [shown] [model] [ui] is a text for the playground,
// ```sh is a command line. The words after the language reach the page as data-meta.
const fenceMeta = () => (tree) => {
  const walk = (node) => {
    if (node.type === 'element' && node.tagName === 'code' && node.data && node.data.meta) node.properties['data-meta'] = node.data.meta;
    for (const child of node.children || []) walk(child);
  };
  walk(tree);
};
// A table written with pipes, as in Markdown on the forge: a paragraph whose lines start with
// `|` and whose second line is only dashes. Text in backticks keeps its pipes.
const tables = () => (tree) => {
  const words = (nodes) => nodes.map((n) => n.value || '').join('');
  const walk = (node) => {
    if (!node.children) return;
    node.children = node.children.map((child) => {
      if (child.type !== 'paragraph') { walk(child); return child; }
      const first = child.children[0];
      if (!first || first.type !== 'text' || !first.value.startsWith('|')) return child;
      const rows = [[[]]];
      for (const part of child.children) {
        if (part.type !== 'text') { rows.at(-1).at(-1).push(part); continue; }
        part.value.split('\n').forEach((line, i) => {
          if (i) rows.push([[]]);
          line.split('|').forEach((piece, j) => { if (j) rows.at(-1).push([]); if (piece) rows.at(-1).at(-1).push({ type: 'text', value: piece }); });
        });
      }
      const cells = rows.map((row) => row.slice(1, -1).map((nodes) => {
        if (nodes[0] && nodes[0].type === 'text') nodes[0].value = nodes[0].value.replace(/^\s+/, '');
        const last = nodes[nodes.length - 1];
        if (last && last.type === 'text') last.value = last.value.replace(/\s+$/, '');
        return nodes.filter((n) => n.type !== 'text' || n.value);
      }));
      if (cells.length < 2 || !cells[1].length || !cells[1].every((cell) => /^:?-+:?$/.test(words(cell)))) return child;
      return { type: 'table', align: cells[0].map(() => null), children: [cells[0], ...cells.slice(2)].map((row) => ({ type: 'tableRow', children: row.map((nodes) => ({ type: 'tableCell', children: nodes })) })) };
    });
  };
  walk(tree);
};
const { jsx } = runtime;
const wordsOf = (children) => [].concat(children).map((c) => (c == null || c === false ? '' : typeof c === 'object' ? wordsOf(c.props && c.props.children) : String(c))).join('');
const slug = (s) => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');
const components = {
  pre: (props) => {
    const code = props.children && props.children.props ? props.children.props : {}, kind = String(code.className || ''), text = wordsOf(code.children).replace(/\n$/, '');
    const meta = String(code['data-meta'] || '').split(/\s+/).filter(Boolean);
    if (/language-axiom/.test(kind)) {
      const mode = meta.filter((m) => m === 'wrong' || m === 'still' || m === 'sketch' || m === 'flow' || m === 'shown' || m === 'model' || m === 'ui').join(' ');
      return jsx('figure', { class: 'code', 'data-play': '', 'data-file': meta.find((m) => m.includes('.')) || 'play.axiom', 'data-mode': mode || undefined, children: jsx('textarea', { children: text }) });
    }
    if (/language-(sh|shell)/.test(kind)) return jsx('pre', { class: 'term', children: text.split('\n').map((line) => (/^\s*(#|$)/.test(line) ? jsx('span', { class: 'c-comment', children: line + '\n' }) : [jsx('span', { class: 'prompt', 'aria-hidden': 'true', children: '$ ' }), line + '\n'])) });
    return jsx('pre', { class: 'plain', children: text });
  },
  h2: (props) => jsx('h2', { ...props, id: slug(wordsOf(props.children)) }),
  // A part of the language that is designed and not built yet.
  Design: (props) => jsx('aside', { class: 'design', children: [jsx('span', { class: 'tag', children: 'in design' }), props.children] }),
};

const pages = [];
const read = async (file, path) => {
  const mdx = await evaluate(readFileSync(file, 'utf8'), { ...runtime, baseUrl: pathToFileURL(file).href, remarkPlugins: [tables], rehypePlugins: [fenceMeta] });
  if (!mdx.meta || !mdx.meta.title) fail(file + ': export const meta = { title, group, order } is missing');
  pages.push({ file: file.slice(root.length + 1), path, meta: mdx.meta, body: render(jsx(mdx.default, { components })) });
};
for (const name of readdirSync(join(site, 'docs')).filter((n) => n.endsWith('.mdx')).sort()) await read(join(site, 'docs', name), name === 'index.mdx' ? '/docs/' : '/docs/' + name.slice(0, -4) + '/');
await read(join(site, 'play.mdx'), '/play/');

const GROUPS = ['Start', 'Language', 'Tools', 'In design'];
const docs = pages.filter((p) => p.path.startsWith('/docs/')).sort((a, b) => GROUPS.indexOf(a.meta.group) - GROUPS.indexOf(b.meta.group) || a.meta.order - b.meta.order);
for (const p of docs) if (!GROUPS.includes(p.meta.group)) fail(p.file + ': group is one of ' + GROUPS.join(', '));

const MARK = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" aria-hidden="true"><path d="M22.67 55.80L6.68 55.80L6.68 52.90L34.11 8.20L50.10 8.20L50.10 11.10L32.52 39.75L42.67 39.75L42.67 47.25L27.92 47.25Z"/><path d="M13.90 11.10L13.90 8.20L29.89 8.20L57.32 52.90L57.32 55.80L41.33 55.80Z"/></svg>';
const shell = (page) => {
  const at = docs.indexOf(page), before = at > 0 ? docs[at - 1] : null, after = at >= 0 && at < docs.length - 1 ? docs[at + 1] : null;
  const link = (path, word, here) => '<a class="quiet" href="' + path + '"' + (here ? ' aria-current="page"' : '') + '>' + word + '</a>';
  const side = at < 0 ? '' : '<nav class="side" aria-label="Docs">' + GROUPS.map((group) => {
    const of = docs.filter((p) => p.meta.group === group);
    return of.length ? '<p>' + group + '</p><ul>' + of.map((p) => '<li><a href="' + p.path + '"' + (p === page ? ' aria-current="page"' : '') + '>' + esc(p.meta.title) + '</a></li>').join('') + '</ul>' : '';
  }).join('') + '</nav>';
  const turn = at < 0 ? '' : '<nav class="turn" aria-label="More">'
    + (before ? '<a href="' + before.path + '"><span>Before</span>' + esc(before.meta.title) + '</a>' : '<span></span>')
    + (after ? '<a class="next" href="' + after.path + '"><span>Next</span>' + esc(after.meta.title) + '</a>' : '<span></span>') + '</nav>';
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(page.meta.title)} · Axiom</title>
<meta name="description" content="${esc(page.meta.about || 'Axiom: ' + page.meta.title)}">
<meta name="theme-color" content="#111316">
<link rel="icon" href="/mark.svg" type="image/svg+xml">
<link rel="preload" href="/fonts/JetBrainsMono-Variable.woff2" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="/site.css">
<link rel="stylesheet" href="/docs.css">
<link rel="stylesheet" href="/canvas.css">
<link rel="stylesheet" href="/model.css">
<script>try { if (localStorage.getItem('axiom-colour') === 'on') document.documentElement.setAttribute('data-colour', ''); } catch (e) {}</script>
</head>
<body class="${at < 0 ? 'wide' : 'docs'}">

<header class="bar" data-bar data-solid>
<a class="home" href="/">${MARK}axiom</a>
<nav aria-label="Page">
${link('/docs/', 'Docs', at >= 0)}
${link('/play/', 'Play', page.path === '/play/').replace('class="quiet"', 'class="quiet more"')}
<button type="button" class="pb" data-colour-toggle aria-pressed="false" aria-label="Colour"><span class="label">${icon('M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18Z').replace('</svg>', '<path class="full" d="M12 3a9 9 0 0 0 0 18Z"/></svg>')}<span class="word">Colour</span></span></button>
<a class="pb" href="/#install"><span class="label">${icon('M12 4v11M7 10.5l5 5 5-5M5 20h14')}Install</span></a>
</nav>
</header>

<div class="shell">
${side}
<main class="doc">
${at < 0 ? '' : '<p class="crumb">Docs <span aria-hidden="true">/</span> ' + esc(page.meta.group) + '</p>'}
${page.body}
${turn}
</main>
</div>

<footer>
<span>axiom ${esc(version)}, in design</span><a href="/#install">Source release</a>
</footer>

<script src="/site.js" defer></script>
<script type="module" src="/play.js"></script>
<script type="module" src="/draw.js"></script>
<script type="module" src="/nodes.js"></script>
<script type="module" src="/solids.js"></script>
</body>
</html>
`;
};
for (const page of pages) put(page.path.slice(1) + 'index.html', playgrounds(shell(page), page.file));

writeFileSync(join(root, 'out/site.files'), made.join('\n') + '\n');
console.log('out/site: ' + made.length + ' files, ' + pages.length + ' pages from MDX, ' + texts + ' texts through the checker');
