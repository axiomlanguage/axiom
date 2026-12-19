// The playground: every text in Axiom on the page can be changed, and the checker answers.
// The answer under a text is first the one the build wrote (scripts/build-site.mjs); once the
// core is here (core.js, axiom_core.wasm) it is computed in the page on every change. The two
// buttons show the same text nested or as a stream. Needs site.js for the colours.
import { loadCore, ready, check, translate, listing } from './core.js';

const { editable, points } = window.axiom || {};
const CORE = new URL('./axiom_core.wasm', import.meta.url).href;
const RANK = { error: 3, warning: 2, open: 1, information: 1 };
const all = [];
let asked = null;
// The core is fetched when a playground comes near or is touched, once for the page.
const wake = () => asked || (asked = loadCore(CORE).then(() => { for (const answer of all) answer(); }, () => { asked = null; }));


/** A note follows its source row, without changing the textarea's geometry or scroll. */
function inlineDiagnostics(box, text) {
  const layer = document.createElement('div');
  layer.className = 'row-diagnostics';
  box.append(layer);
  const measuring = document.createElement('canvas').getContext('2d');
  let marks = [];
  const position = () => {
    if (!marks.length || !text.clientHeight) return;
    const style = getComputedStyle(text), lineHeight = parseFloat(style.lineHeight);
    const padTop = parseFloat(style.paddingTop) + parseFloat(style.borderTopWidth);
    const padLeft = parseFloat(style.paddingLeft) + parseFloat(style.borderLeftWidth);
    const width = text.clientWidth, rows = text.value.split('\n');
    if (measuring) measuring.font = style.fontWeight + ' ' + style.fontSize + ' ' + style.fontFamily;
    for (const { item, button } of marks) {
      const row = rows[item.line - 1] || '';
      let expanded = '';
      for (const char of row) expanded += char === '\t' ? ' '.repeat(4 - expanded.length % 4) : char;
      const used = measuring ? measuring.measureText(expanded).width : expanded.length * parseFloat(style.fontSize) * 0.6;
      const y = padTop + (item.line - 1) * lineHeight - text.scrollTop;
      const x = Math.max(padLeft, Math.min(width - 34, padLeft + used - text.scrollLeft + 14));
      button.hidden = y + lineHeight <= 0 || y >= text.clientHeight;
      button.style.top = y + 'px';
      button.style.left = x + 'px';
      button.style.maxWidth = Math.max(22, width - x - 7) + 'px';
      button.toggleAttribute('data-compact', width - x < 105);
    }
  };
  text.addEventListener('scroll', position, { passive: true });
  text.addEventListener('input', position);
  if ('ResizeObserver' in window) new ResizeObserver(position).observe(text);
  if (document.fonts) document.fonts.ready.then(position);
  return (items) => {
    const highest = new Map();
    for (const item of items) if (item.line > 0 && (!highest.has(item.line) || RANK[item.kind] > RANK[highest.get(item.line).kind])) highest.set(item.line, item);
    marks = [...highest.values()].map((item) => {
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'row-note';
      button.dataset.kind = item.kind;
      button.dataset.line = String(item.line);
      button.title = item.message;
      button.setAttribute('aria-label', 'Line ' + item.line + ', ' + item.kind + ': ' + item.message);
      const icon = document.createElement('span');
      icon.className = 'row-note-icon';
      icon.setAttribute('aria-hidden', 'true');
      icon.textContent = item.kind === 'error' || item.kind === 'warning' ? '!' : '·';
      const message = document.createElement('span');
      message.className = 'row-note-copy';
      message.textContent = item.code === 'invalid-value' && item.message.startsWith('Value does not belong to the declared set') ? 'Outside declared set' : item.message;
      button.append(icon, message);
      button.addEventListener('pointerdown', (event) => event.preventDefault());
      button.addEventListener('click', () => {
        const top = text.scrollTop, left = text.scrollLeft;
        text.focus({ preventScroll: true });
        text.setSelectionRange(item.start, Math.max(item.end, item.start));
        text.scrollTop = top;
        text.scrollLeft = left;
      });
      return { item, button };
    });
    layer.replaceChildren(...marks.map(({ button }) => button));
    position();
  };
}

const play = (figure) => {
  const box = figure.querySelector('.edit'), text = box.querySelector('textarea'), found = figure.querySelector('[data-found]');
  const file = figure.dataset.file || 'play.axiom';
  const rows = figure.hasAttribute('data-inline-diagnostics') ? inlineDiagnostics(box, text) : null;
  let surface = 'braces', marks = [], timer = 0;
  // One row per line, and the height of a scrollbar under it when a line is wider than the box:
  // otherwise the scrollbar takes a line's room and the text scrolls under the colours.
  const fit = () => {
    text.rows = Math.max(3, text.value.split('\n').length);
    text.style.height = '';
    if (rows) return;
    const over = text.scrollHeight - text.clientHeight;
    if (over > 0) text.style.height = text.offsetHeight + over + 'px';
  };
  // A hidden text has no size, and a narrower window can make a line wider than the box.
  addEventListener('resize', () => { if (!figure.hidden) fit(); }, { passive: true });
  const draw = editable(box, () => marks);
  const show = (items) => {
    found.innerHTML = listing(items);
    if (rows) rows(items);
    marks = [];
    for (const item of items) if (item.line && (RANK[item.kind] || 0) > (RANK[marks[item.line - 1]] || 0)) marks[item.line - 1] = item.kind;
    fit();
    draw();
  };
  const answer = () => {
    if (!ready()) return;
    try { show(check(text.value, surface, file)); } catch (error) { show([{ kind: 'error', code: 'core', message: String(error.message || error), line: 1, column: 1, start: 0, end: 0 }]); }
    figure.setAttribute('data-live', '');
  };
  all.push(answer);
  text.addEventListener('input', () => { fit(); clearTimeout(timer); timer = setTimeout(answer, 140); wake(); });
  text.addEventListener('focus', wake);
  // Tab indents, Enter keeps the indentation of the line it leaves.
  text.addEventListener('keydown', (event) => {
    if (event.metaKey || event.ctrlKey || event.altKey || (event.key !== 'Tab' && event.key !== 'Enter') || (event.key === 'Tab' && event.shiftKey)) return;
    const at = text.selectionStart, line = text.value.slice(text.value.lastIndexOf('\n', at - 1) + 1, at);
    const put = event.key === 'Tab' ? '    ' : '\n' + /^[ \t]*/.exec(line)[0] + (/[{(]\s*$/.test(line) ? '    ' : '');
    event.preventDefault();
    text.setRangeText(put, at, text.selectionEnd, 'end');
    text.dispatchEvent(new Event('input', { bubbles: true }));
  });
  // A line of the answer leads to its place in the text.
  found.addEventListener('click', (event) => {
    const line = event.target.closest('li[data-start]');
    if (!line) return;
    text.focus(); text.setSelectionRange(Number(line.dataset.start), Math.max(Number(line.dataset.end), Number(line.dataset.start)));
  });
  // The same tree in the other surface. A text that does not read stays as it is, with the reason.
  for (const button of figure.querySelectorAll('[data-surface]')) button.addEventListener('click', async () => {
    const to = button.dataset.surface;
    if (to === surface) return;
    await wake();
    if (!ready()) return;
    let turned;
    try { turned = translate(surface, text.value, to); } catch (error) { turned = { error: { severity: 'error', code: 'core', message: String(error.message || error), start: 0, end: 0 } }; }
    if (turned.error) {
      const before = text.value.slice(0, turned.error.start);
      return show([{ kind: 'error', code: turned.error.code, message: turned.error.message, start: turned.error.start, end: turned.error.end, line: before.split('\n').length, column: turned.error.start - before.lastIndexOf('\n') }]);
    }
    surface = to;
    text.value = turned.target.replace(/\n+$/, '');
    for (const other of figure.querySelectorAll('[data-surface]')) other.setAttribute('aria-pressed', String(other === button));
    answer();
  });
  fit();
  draw();
  return { text, answer, wake, fit };
};

if (editable) {
  const made = new Map();
  for (const figure of document.querySelectorAll('figure[data-play]')) made.set(figure, play(figure));
  if ('IntersectionObserver' in window) {
    const near = new IntersectionObserver((entries) => { if (entries.some((entry) => entry.isIntersecting)) { near.disconnect(); wake(); } }, { rootMargin: '600px 0px' });
    for (const figure of made.keys()) near.observe(figure);
  } else if (made.size) wake();

  // Several texts in one place (the playground page): one is shown, a row of buttons picks it.
  for (const group of document.querySelectorAll('[data-examples]')) {
    const figures = [...group.querySelectorAll('figure[data-play]')];
    if (figures.length < 2) continue;
    const row = document.createElement('div');
    row.className = 'tabs'; row.setAttribute('role', 'group'); row.setAttribute('aria-label', 'Examples');
    const pick = (index) => {
      figures.forEach((figure, i) => { figure.hidden = i !== index; });
      [...row.children].forEach((button, i) => button.setAttribute('aria-pressed', String(i === index)));
      made.get(figures[index]).fit();
      made.get(figures[index]).answer();
    };
    figures.forEach((figure, index) => {
      const button = document.createElement('button');
      button.type = 'button'; button.className = 'pb';
      button.innerHTML = '<span class="label"></span>';
      button.firstChild.textContent = figure.dataset.file || 'text ' + (index + 1);
      button.addEventListener('click', () => pick(index));
      row.appendChild(button);
    });
    group.prepend(row);
    // A link can carry a text: #play= and the text as base64url, as in the editor.
    const carried = /^#play=([A-Za-z0-9_-]+)$/.exec(location.hash);
    if (carried) try {
      const bytes = Uint8Array.from(atob(carried[1].replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
      const first = made.get(figures[0]);
      first.text.value = new TextDecoder('utf-8', { fatal: true }).decode(bytes);
      first.text.dispatchEvent(new Event('input', { bubbles: true }));
    } catch (e) { /* not a text: the examples stay */ }
    pick(0);
    if (points) for (const button of row.children) points(button);
    const share = group.querySelector('[data-link]');
    if (share) share.addEventListener('click', async () => {
      const shown = figures.find((figure) => !figure.hidden), bytes = new TextEncoder().encode(made.get(shown).text.value);
      let binary = ''; for (const b of bytes) binary += String.fromCharCode(b);
      const address = location.origin + location.pathname + '#play=' + btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
      const word = share.querySelector('[data-word]'), label = word.textContent;
      try { await navigator.clipboard.writeText(address); word.textContent = 'Copied'; share.setAttribute('data-done', ''); } catch (e) { history.replaceState(null, '', address); word.textContent = 'In the address'; }
      setTimeout(() => { word.textContent = label; share.removeAttribute('data-done'); }, 1800);
    });
  }
}
