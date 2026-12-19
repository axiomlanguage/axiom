// The checker in the page: the core of Axiom as WebAssembly (axiom_core.wasm, the same core
// the `axiom` command is built from) and the few calls the playground needs. Used by play.js
// in the browser and by scripts/build-site.mjs, which writes the first answers into the page.
let core = null, loading = null;
const encoder = new TextEncoder(), decoder = new TextDecoder('utf-8', { fatal: true });

/** Loads the core once: from an address in the browser, from bytes in a build. */
export const loadCore = (source) => loading || (loading = (async () => {
  let made;
  if (typeof source === 'string') {
    const response = await fetch(source);
    if (!response.ok) throw new Error('Could not load the core: ' + response.status);
    try { made = await WebAssembly.instantiateStreaming(response.clone(), {}); } catch (e) { made = await WebAssembly.instantiate(await response.arrayBuffer(), {}); }
  } else made = await WebAssembly.instantiate(source, {});
  core = made.instance.exports;
})().catch((error) => { loading = null; throw error; }));
export const ready = () => !!core;

// A text field can hold half a character pair, the core's strings cannot: such halves travel
// as characters from a private range and come back the same way.
const HALF = 0xF0000, MARK = 0xF0800;
const out = (text) => {
  let s = '';
  for (const ch of text) { const c = ch.codePointAt(0); s += c >= 0xD800 && c <= 0xDFFF ? String.fromCodePoint(HALF + c - 0xD800) : c >= HALF && c <= MARK ? String.fromCodePoint(MARK) + ch : ch; }
  return s;
};
const back = (text) => {
  let s = ''; const it = text[Symbol.iterator]();
  for (let n = it.next(); !n.done; n = it.next()) { const c = n.value.codePointAt(0); s += c === MARK ? (it.next().value || '') : c >= HALF && c < MARK ? String.fromCharCode(0xD800 + c - HALF) : n.value; }
  return s;
};
const each = (value, f) => typeof value === 'string' ? f(value) : Array.isArray(value) ? value.map((v) => each(v, f))
  : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).map(([k, v]) => [f(k), each(v, f)])) : value;

const call = (op, args) => {
  if (!core) throw new Error('The core is not loaded yet.');
  const input = encoder.encode(JSON.stringify(each(Object.assign({ op }, args), out)));
  const at = core.axiom_alloc(input.length);
  let result = 0, length = 0;
  try {
    new Uint8Array(core.memory.buffer, at, input.length).set(input);
    result = core.axiom_call(at, input.length);
    length = core.axiom_result_len();
    const answer = each(JSON.parse(decoder.decode(new Uint8Array(core.memory.buffer, result, length))), back);
    if (answer.error) throw new Error('Axiom core: ' + answer.error);
    return answer.ok;
  } finally {
    if (result) core.axiom_free(result, length);
    core.axiom_free(at, input.length);
  }
};

/** A text read in one surface (`braces` or `lines`) and written in the other. */
export const translate = (from, text, to) => call('surfaceTranslate', { from, to, text });

const place = (text, offset) => {
  const before = text.slice(0, offset), line = before.split('\n').length;
  return { line, column: offset - before.lastIndexOf('\n') };
};

/**
 * What the checker says about one text on its own, in the order of the text. `surface` is
 * how the text is written; a stream or an indented text is turned into its stored form first, and every place is
 * given in the text as it was written. Each item: `kind` (error, warning, information, open),
 * `code`, `message`, `line`, `column`, and `start`, `end` in the text.
 */
export const check = (text, surface = 'braces', name = 'play.axiom') => {
  const uri = 'file:///' + name;
  let stored = text, shown = null;
  if (surface !== 'braces') {
    const t = translate(surface, text, 'braces');
    if (t.error) return [Object.assign({ kind: t.error.severity || 'error', code: t.error.code, message: t.error.message, start: t.error.start, end: t.error.end }, place(text, t.error.start))];
    stored = t.stored; shown = t.map;
  }
  const model = call('parseSource', { source: { uri, text: stored, group: 'editor' } });
  const analysis = call('analyzeDocuments', { documents: [model] });
  let items = [];
  try {
    const seen = JSON.parse(call('inspectProjectConfiguration', { handle: analysis.handle }));
    for (const f of seen.findings) if (f.uri === uri) items.push({ kind: f.severity, code: f.code, message: f.message, start: f.start, end: f.end });
    // A member no case takes, and a value with no member chosen, are open: the editor's note.
    for (const route of call('routes', { handle: analysis.handle, uri }).routes) {
      if (!route.open.length) continue;
      const first = route.members.find((m) => !m.case && m.at && m.name === route.open[0]);
      const at = first ? first.at : route;
      items.push({ kind: 'open', code: 'route', message: 'open: ' + route.open.join(', '), start: at.start, end: at.end });
    }
  } finally { call('release', { handle: analysis.handle }); }
  items.sort((a, b) => a.start - b.start);
  const starts = [0]; for (let i = 0; i < text.length; i++) if (text[i] === '\n') starts.push(i + 1);
  return items.map((item) => {
    const p = place(stored, item.start);
    if (!shown) return Object.assign(item, p);
    // Where a stored line stands in the stream as it was written.
    const to = shown[p.line - 1];
    if (!to) return Object.assign(item, { line: 1, column: 1, start: 0, end: 0 });
    const column = Math.max(1, p.column - to.storedIndent + to.shownIndent), start = (starts[to.line] || 0) + column - 1;
    return Object.assign(item, { line: to.line + 1, column, start, end: start + Math.max(0, item.end - item.start) });
  });
};

/**
 * What the editor draws from one text on its own: `flows`, its functions with a body as
 * workflows (and every function one of them can call), and `embeds`, every value of the
 * text drawn as its type says (the editor shows one while the pointer rests on its name). Both are read from the text every time; nothing is kept.
 */
export const pictures = (text, name = 'play.axiom') => {
  const uri = 'file:///' + name;
  const model = call('parseSource', { source: { uri, text, group: 'editor' } });
  const analysis = call('analyzeDocuments', { documents: [model] });
  try {
    const embeds = call('values', { handle: analysis.handle, uri });
    let icons = 0;
    for (const embed of embeds) {
      if (embed.type !== 'Icon' || embed.through !== null) continue;
      if (++icons > 16) { embed.notes.push('Inline SVG preview limit reached.'); continue; }
      try { embed.svg = call('iconSvg', { handle: analysis.handle, uri, name: embed.path }); }
      catch (error) { embed.notes.push(String(error).replace(/^Error: Axiom core: /, '')); }
    }
    return { flows: call('flows', { handle: analysis.handle, uri }), embeds };
  } finally { call('release', { handle: analysis.handle }); }
};

/**
 * The solids of one text on its own, as the editor's Model view draws them (solids.js):
 * `solids`, each a tree of shapes and set operators with the box it stands in, and `sources`,
 * for every shape the place of the instance it is written as. Read from the text every time.
 */
export const solids = (text, name = 'play.axiom') => {
  const uri = 'file:///' + name;
  const model = call('parseSource', { source: { uri, text, group: 'editor' } });
  const analysis = call('analyzeDocuments', { documents: [model] });
  try { return call('solids', { handle: analysis.handle, uri }); } finally { call('release', { handle: analysis.handle }); }
};

const ICONS = {
  error: 'M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18ZM12 7.5v5.5M12 16.5h0',
  warning: 'M12 4 21 19.5H3ZM12 10v4.5M12 17h0',
  information: 'M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18ZM12 11v5.5M12 7.5h0',
  open: 'M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18ZM8 12h8',
  ok: 'M12 3a9 9 0 1 1 0 18 9 9 0 0 1 0-18ZM8 12.5l2.8 2.8L16 9.5',
};
const plain = (s) => String(s).replace(/[&<>"]/g, (c) => (c === '&' ? '&amp;' : c === '<' ? '&lt;' : c === '>' ? '&gt;' : '&quot;'));

/** The answer as the lines of a list, the way `axiom check` prints them. */
export const listing = (items) => {
  const icon = (kind) => '<svg class="i" viewBox="0 0 24 24" aria-hidden="true"><path d="' + (ICONS[kind] || ICONS.information) + '"/></svg>';
  if (!items.some((item) => item.kind !== 'open')) items = [{ kind: 'ok', message: 'No language errors.' }].concat(items);
  return items.map((item) => item.kind === 'ok' ? '<li data-kind="ok">' + icon('ok') + '<span>' + item.message + '</span></li>'
    : '<li data-kind="' + plain(item.kind) + '" data-start="' + item.start + '" data-end="' + item.end + '">' + icon(item.kind) + '<span>' + item.line + ':' + item.column + ' '
      + (item.kind === 'open' ? plain(item.message) : plain(item.kind) + ' [' + plain(item.code) + '] ' + plain(item.message)) + '</span></li>').join('');
};

/**
 * A structure written out through a destination, as `axiom render` does (crates/axiom-core/src/render.rs):
 * one text that holds both. The structure is the instance at its top that is not a destination, the
 * destination the one of type `Destination`. Gives `text`, what was written, and `notes`, what could not
 * be; `error` when there is nothing to write out. Read from the text every time.
 */
export const render = (text, name = 'play.axiom') => {
  const uri = 'file:///' + name;
  const model = call('parseSource', { source: { uri, text, group: 'editor' } });
  const top = (model.declarations || []).filter((d) => !(d.scope || []).length && d.kind === 'instance');
  const kind = (d) => ((d.annotation || [])[0] || {}).text, to = top.find((d) => kind(d) === 'Destination'), view = top.find((d) => kind(d) !== 'Destination');
  const analysis = call('analyzeDocuments', { documents: [model] });
  try { return call('render', { handle: analysis.handle, uri, view: view ? view.name : null, to: to ? to.name : null }); } finally { call('release', { handle: analysis.handle }); }
};

/** Read targets and evaluate their steps with the same rules as `axiom deltas`. */
export const deltas = (text, name = 'play.axiom') => {
  const uri = 'file:///' + name;
  const model = call('parseSource', { source: { uri, text, group: 'editor' } });
  const analysis = call('analyzeDocuments', { documents: [model] });
  try { return call('deltas', { handle: analysis.handle, uri }); } finally { call('release', { handle: analysis.handle }); }
};
