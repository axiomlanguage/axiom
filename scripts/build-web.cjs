// Builds the editor page into out/web: the TypeScript, the static files and the core as WebAssembly.
const { copyFileSync, mkdirSync, readFileSync, writeFileSync } = require('node:fs');
const { resolve } = require('node:path');
const root = resolve(__dirname, '..');
const out = resolve(root, 'out/web');
mkdirSync(out, { recursive: true });
// editor.axiom: the description of the page, read by the page itself (web/src/page.ts).
// embed.html: the host of one embed, served with a policy of its own (crates/axiom-cli/src/serve.rs).
for (const file of ['index.html', 'embed.html', 'style.css', 'editor.axiom', 'features.html']) copyFileSync(resolve(root, 'web', file), resolve(out, file));
// The fonts (OFL-1.1), from web/fonts with their licences: FiraCode Nerd Font SemiBold for code, JetBrains Mono for the rest.
for (const file of ['FiraCodeNerdFont-SemiBold.woff2', 'FiraCodeNerdFont.LICENSE.txt', 'JetBrainsMono-Variable.woff2', 'JetBrainsMono.LICENSE.txt']) copyFileSync(resolve(root, 'web/fonts', file), resolve(out, file));
copyFileSync(resolve(root, 'out/src/axiom_core.wasm'), resolve(out, 'axiom_core.wasm'));

// One document binding, bundled with Yjs for every editor host, including offline builds.
const notices = ['yjs', 'lib0', 'isomorphic.js'].map(name =>
  name + '\n' + readFileSync(resolve(root, 'node_modules', name, 'LICENSE'), 'utf8')).join('\n');
require('esbuild').buildSync({
  entryPoints: [resolve(root, 'web/live/session.mjs')], outfile: resolve(out, 'live.js'),
  format: 'esm', bundle: true, minify: true, target: 'es2022',
  banner: { js: '/*!\n' + notices + '\n*/' },
});

// preact.js: Preact (MIT) and its hooks as one plain script that says two
// names, `preact` and `preactHooks`. A renderer (web/src/jsx.ts) runs in a
// frame that has no network, so it cannot load a module: the editor hands the
// frame this text. Preact ships as modules; a module here is its body with
// one `export { a as b }` at the end and, for the hooks, one import of
// `preact` at the start. If a new version is built another way this throws.
const script = (file, before) => {
  const text = readFileSync(resolve(root, 'node_modules/preact', file), 'utf8').replace(/\n\/\/# sourceMappingURL=.*\s*$/, '\n');
  const exported = /export\s*\{([^}]*)\}\s*;?\s*$/.exec(text);
  if (!exported) throw new Error(`${file}: no export list at its end`);
  let body = text.slice(0, exported.index);
  if (before) {
    const imported = /^import\s*\{([^}]*)\}\s*from\s*["']preact["']\s*;?/.exec(body);
    if (!imported) throw new Error(`${file}: no import of preact at its start`);
    body = `var {${imported[1].replace(/\s+as\s+/g, ':')}}=${before};${body.slice(imported[0].length)}`;
  }
  if (/\b(import|export)\b\s*[{*"']/.test(body)) throw new Error(`${file}: more imports or exports than expected`);
  const names = exported[1].split(',').map(name => name.trim()).filter(Boolean).map(name => {
    const [local, as] = name.split(/\s+as\s+/);
    return `${as ?? local}:${local}`;
  });
  return `(function(){${body}\nreturn {${names.join(',')}};})()`;
};
const licence = readFileSync(resolve(root, 'node_modules/preact/LICENSE'), 'utf8').trim();
const version = JSON.parse(readFileSync(resolve(root, 'node_modules/preact/package.json'), 'utf8')).version;
const held = `/*\nPreact ${version}, https://preactjs.com\n\n${licence}\n*/\nconst preact=${script('dist/preact.mjs')};\nconst preactHooks=${script('hooks/dist/hooks.mjs', 'preact')};\n`;
if (/<\/script|<!--/i.test(held)) throw new Error('preact.js would end the script it is written into');
writeFileSync(resolve(out, 'preact.js'), held);

// gpu-lexer (MIT, Vercel Labs): the guessed colours of a text in a language the
// core does not colour (web/src/highlight.ts). Pinned in package.json and
// package-lock.json, shipped as it is published with its licence.
copyFileSync(resolve(root, 'node_modules/gpu-lexer/dist/index.js'), resolve(out, 'gpu-lexer.js'));
copyFileSync(resolve(root, 'node_modules/gpu-lexer/LICENSE'), resolve(out, 'gpu-lexer.LICENSE.txt'));

// KaTeX emits native MathML: no CDN, script injection, or third-party font assets.
// Copy the upstream ES module, which the ChatGPT build also bundles into the editor.
const mathLicence = readFileSync(resolve(root, 'node_modules/katex/LICENSE'), 'utf8');
const mathEngine = readFileSync(resolve(root, 'node_modules/katex/dist/katex.mjs'), 'utf8');
writeFileSync(resolve(out, 'math-katex.js'), ['/*!', mathLicence, '*/', mathEngine].join('\n'));
copyFileSync(resolve(root, 'node_modules/katex/LICENSE'), resolve(out, 'KaTeX.LICENSE.txt'));

// mcp-view.html: the view of `axiom mcp` (crates/axiom-cli/src/mcp.rs) as one
// page that loads nothing, because the program that shows it gives it no
// network: web/mcp-view.html with the script of web/src/mcp-view.ts in it.
const view = readFileSync(resolve(out, 'mcp-view.js'), 'utf8');
if (/<\/script|<!--/i.test(view)) throw new Error('mcp-view.js would end the script it is written into');
if (/^\s*import\b/m.test(view)) throw new Error('mcp-view.js imports something, and the page has nowhere to load it from');
const page = readFileSync(resolve(root, 'web/mcp-view.html'), 'utf8');
if (page.split('/*SCRIPT*/').length !== 2) throw new Error('web/mcp-view.html: one place for the script is expected');
writeFileSync(resolve(out, 'mcp-view.html'), page.replace('/*SCRIPT*/', () => view));
