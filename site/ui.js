// A user interface written once in Axiom and rendered: the structure of a text goes through the
// destination in the same text (crates/axiom-core/src/render.rs, core.js `render`), and what it
// gives is shown as a page of its own under or beside the text. The page is a sandboxed frame:
// it runs no script and reaches nothing of this page. The first part holds no element and is also
// used by scripts/build-site.mjs, which writes the first page into the frame; the second part is
// the page. The core is fetched when the frame comes near, once for the page (core.js).
import { loadCore, ready, render, check } from './core.js';

const plain = (s) => String(s).replace(/[&<>"]/g, (c) => (c === '&' ? '&amp;' : c === '<' ? '&lt;' : c === '>' ? '&gt;' : '&quot;'));

/** The page a frame shows: what the destination wrote, on the ground of the playground. */
export const framePage = (html) => '<!doctype html><html><head><meta charset="utf-8"><style>'
  + 'html{color-scheme:dark}body{margin:0;padding:20px;background:#111316;color:#f2f2f2;font:14px/1.45 ui-sans-serif,system-ui,sans-serif}'
  + 'h1{margin:0;font-size:22px;font-weight:650}.badge{padding:2px 10px;border-radius:999px;font-size:12px;background:color-mix(in srgb,currentColor 16%,transparent)}'
  + 'button{padding:6px 14px;border:1px solid #3a3a3a;border-radius:8px;background:#1b1b1d;color:inherit;font:inherit}button:disabled{opacity:.45}'
  + '</style></head><body>' + html + '</body></html>';

/** What could not be written out, one line each. */
export const notesHtml = (notes) => notes.map((note) => '<p class="noted">' + plain(note.message) + '</p>').join('');


/** The demo's split and artboard are independent of Axiom source and iframe content. */
function workbench(root) {
  const layout = root.querySelector('[data-bench-layout]');
  const split = root.querySelector('[data-bench-split]');
  const splitLabel = split.closest('label');
  const canvas = root.querySelector('[data-bench-canvas]');
  const artboard = root.querySelector('[data-bench-artboard]');
  const zoomValue = root.querySelector('[data-zoom-value]');
  const buttons = [...root.querySelectorAll('[data-panel-button]')];
  const panels = buttons.map((button) => document.getElementById(button.getAttribute('aria-controls')));
  const narrow = window.matchMedia('(max-width: 899px)');
  const ARTBOARD = { width: 360, height: 224 };
  let zoom = null, actual = 1;
  const fit = () => Math.min(1, Math.max(0.2, Math.min(
    (canvas.clientWidth - 48) / ARTBOARD.width, (canvas.clientHeight - 48) / ARTBOARD.height
  )));
  const syncZoom = () => {
    if (!canvas.clientWidth || !canvas.clientHeight) return;
    actual = zoom ?? fit();
    artboard.style.setProperty('--board-zoom', String(actual));
    artboard.style.width = ARTBOARD.width * actual + 'px';
    artboard.style.height = ARTBOARD.height * actual + 'px';
    zoomValue.value = Math.round(actual * 100) + '%';
  };
  const toggle = () => {
    buttons.forEach((button, index) => {
      const shown = !panels[index].hidden;
      button.setAttribute('aria-pressed', String(shown));
      button.disabled = shown && panels[1 - index].hidden;
    });
    root.toggleAttribute('data-single', panels.some((panel) => panel.hidden));
    splitLabel.hidden = narrow.matches || panels.some((panel) => panel.hidden);
    requestAnimationFrame(syncZoom);
  };
  buttons.forEach((button, index) => button.addEventListener('click', () => {
    panels[index].hidden = !panels[index].hidden;
    toggle();
  }));
  narrow.addEventListener('change', toggle);
  toggle();

  const resize = () => {
    const percent = split.value + '%';
    layout.style.setProperty('--preview-split', percent);
    split.setAttribute('aria-valuetext', 'Preview ' + percent);
  };
  split.addEventListener('input', resize);
  resize();
  root.querySelectorAll('[data-zoom]').forEach((button) => button.addEventListener('click', () => {
    const direction = button.dataset.zoom;
    zoom = direction === 'fit' ? null : Math.min(2, Math.max(0.25, actual + (direction === 'in' ? 0.25 : -0.25)));
    syncZoom();
  }));
  if ('ResizeObserver' in window) new ResizeObserver(syncZoom).observe(canvas);
  else window.addEventListener('resize', syncZoom, { passive: true });
  syncZoom();
}

if (typeof document !== 'undefined') {
  const CORE = new URL('./axiom_core.wasm', import.meta.url).href;

  for (const root of document.querySelectorAll('[data-ui-workbench]')) workbench(root);
  for (const view of document.querySelectorAll('[data-ui]')) {
    const bench = view.closest('[data-ui-workbench]');
    const figure = bench?.querySelector('figure[data-play]') || view.previousElementSibling;
    const text = figure && figure.querySelector('textarea');
    const frame = view.querySelector('iframe'), said = view.querySelector('[data-notes]');
    if (!text || !frame) continue;
    const file = figure.dataset.file || 'play.axiom';
    const state = bench?.querySelector('[data-preview-state]');
    const status = (message) => { if (state && state.textContent !== message) state.textContent = message; };
    let timer = 0, shown = frame.getAttribute('srcdoc') || '';
    const draw = () => {
      if (!ready()) return;
      // The workbench does not replace a good frame while a source row is invalid.
      let made;
      try {
        if (bench && check(text.value, 'braces', file).some((item) => item.kind === 'error')) {
          status('Last valid preview');
          return;
        }
        made = render(text.value, file);
      } catch { status('Last valid preview'); return; }
      if (made.error || typeof made.text !== 'string') { status('Last valid preview'); return; }
      status('');
      const page = framePage(made.text);
      if (page !== shown) { shown = page; frame.srcdoc = page; }
      if (said) said.innerHTML = notesHtml(made.notes || []);
    };
    const wake = () => loadCore(CORE).then(draw, () => {});
    text.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(wake, 160); });
    text.addEventListener('focus', wake);
    if ('IntersectionObserver' in window) {
      const near = new IntersectionObserver((entries) => { if (entries.some((entry) => entry.isIntersecting)) { near.disconnect(); wake(); } }, { rootMargin: '600px 0px' });
      near.observe(view);
    } else wake();
  }
}
