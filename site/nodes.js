// The node editor on a text of this page: the canvas of the editor (web/src/canvas.ts,
// here as canvas.js with workflow.js) under a playground. A function with a body is drawn
// as its workflow; wiring a dot, picking in the strip or adding an action writes one place
// of the text, and the graph is read again from the text by the core (core.js, `pictures`).
// Nothing is kept: where a node was dragged to is forgotten with the page.
import { loadCore, ready, pictures } from './core.js';
import { Canvas } from './canvas.js';

const CORE = new URL('./axiom_core.wasm', import.meta.url).href;

for (const root of document.querySelectorAll('[data-canvas]')) {
  const figure = root.previousElementSibling, text = figure && figure.querySelector('textarea');
  if (!text) continue;
  const file = figure.dataset.file || 'play.axiom', kept = new Map();
  // The canvas works on the nested text: while the stream is shown it waits.
  const nested = () => { const on = figure.querySelector('[data-surface][aria-pressed="true"]'); return !on || on.dataset.surface === 'braces'; };
  let timer = 0;
  const draw = () => {
    if (!ready()) return;
    root.toggleAttribute('data-off', !nested());
    if (!nested()) return;
    let seen;
    // A text that does not read keeps the last picture: the checker says why under the text.
    try { seen = pictures(text.value, file); } catch (error) { return; }
    canvas.show(seen.flows, document.activeElement === text ? text.selectionStart : -1);
    if (root.hasAttribute('data-live')) return;
    root.setAttribute('data-live', '');
    // The first time, the whole workflow is seen; after that the size is the reader's.
    canvas.fit();
    document.dispatchEvent(new Event('axiom-drawn'));
  };
  const canvas = new Canvas(root, {
    text: () => text.value,
    change: (patch) => {
      if (patch.start === patch.end && patch.text === '') return;
      text.focus({ preventScroll: true });
      text.setSelectionRange(patch.start, patch.end);
      // Through the browser's own editing, so an undo takes it back; where that is refused, written directly.
      let done = false;
      try { done = document.execCommand(patch.text === '' ? 'delete' : 'insertText', false, patch.text); } catch (error) { done = false; }
      if (!done) { text.setRangeText(patch.text, patch.start, patch.end, 'end'); text.dispatchEvent(new Event('input', { bubbles: true })); }
      clearTimeout(timer); draw();
    },
    reveal: (start, end) => { text.focus({ preventScroll: true }); text.setSelectionRange(start, end); },
    locked: () => !nested(),
    name: () => file,
    kept: (key) => (kept.has(key) ? kept.get(key) : null),
    keep: (key, value) => { if (value === null) kept.delete(key); else kept.set(key, value); },
  });
  const wake = () => loadCore(CORE).then(draw, () => {});
  const soon = (after) => () => { clearTimeout(timer); timer = setTimeout(wake, after); };
  text.addEventListener('input', soon(160));
  for (const on of ['keyup', 'click', 'focus']) text.addEventListener(on, soon(60));
  figure.addEventListener('click', (event) => { if (event.target.closest('[data-surface]')) soon(60)(); });
  if ('IntersectionObserver' in window) {
    const near = new IntersectionObserver((entries) => { if (entries.some((entry) => entry.isIntersecting)) { near.disconnect(); wake(); } }, { rootMargin: '600px 0px' });
    near.observe(root);
  } else wake();
}
