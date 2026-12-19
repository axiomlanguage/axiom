// The solid of a text of this page, drawn: the Model view of the editor (web/src/model.ts,
// here as model.js with solid.js) under or beside a playground. The solids are read from the
// text by the core (core.js, `solids`) on every change, so a changed number is a changed
// picture. A click on a face selects the text of its shape; the caret in a part lights the
// faces of that part. Both ways the text is marked too: the lines of the lit part get a band,
// the line of the measured parameter a stronger one. The pointer resting over the text or over
// the picture does the same as the caret, without moving it. Nothing is kept: how the solid
// was turned is forgotten with the page.
import { loadCore, ready, solids } from './core.js';

const CORE = new URL('./axiom_core.wasm', import.meta.url).href;

// The view brings the name of the shown solid into its row with scrollIntoView. In the editor
// nothing else can move; here it would move the page under the reader each time the text is
// read. So inside a solid of this page only the row itself moves.
const into = Element.prototype.scrollIntoView;
Element.prototype.scrollIntoView = function (...how) {
  const row = this.closest('[data-model] .canvas-tabs');
  if (!row) return into.apply(this, how);
  const box = this.getBoundingClientRect(), within = row.getBoundingClientRect();
  if (box.left < within.left) row.scrollLeft -= within.left - box.left;
  else if (box.right > within.right) row.scrollLeft += box.right - within.right;
};

for (const root of document.querySelectorAll('[data-model]')) {
  const figure = root.previousElementSibling, text = figure && figure.querySelector('textarea');
  if (!text) continue;
  const file = figure.dataset.file || 'play.axiom';
  let model = null, previews = null, seen = null, previous = null, timer = 0, last = -1, over = -1;
  let cards = new Map();
  // Hover and touch: a device without a hovering pointer gets no keyboard when the picture is tapped.
  const touch = window.matchMedia ? window.matchMedia('(hover: none)') : { matches: false };
  const box = text.parentElement;
  const band = document.createElement('div');
  band.className = 'solid-marks';
  band.setAttribute('aria-hidden', 'true');
  const partBand = document.createElement('i'), fieldBand = document.createElement('i');
  partBand.className = 'solid-part'; fieldBand.className = 'solid-field';
  band.append(partBand, fieldBand);
  box.prepend(band);
  let marked = { part: null, parameter: null, hover: false };
  const lineOf = (offset) => text.value.slice(0, offset).split('\n').length - 1;
  const paint = () => {
    const style = getComputedStyle(text), high = parseFloat(style.lineHeight) || 22;
    const top = (parseFloat(style.paddingTop) || 0) + (parseFloat(style.borderTopWidth) || 0) - text.scrollTop;
    const place = (el, range) => {
      el.hidden = !range;
      if (!range) return;
      const from = lineOf(range.start), to = lineOf(range.end);
      el.style.top = top + from * high + 'px';
      el.style.height = (to - from + 1) * high + 'px';
    };
    place(partBand, marked.part);
    place(fieldBand, marked.parameter);
    band.toggleAttribute('data-hover', marked.hover);
  };
  text.addEventListener('scroll', paint, { passive: true });
  // The place in the text under the pointer: the text is monospaced and does not wrap.
  const measuring = document.createElement('canvas').getContext('2d');
  const offsetAt = (x, y) => {
    const style = getComputedStyle(text), rect = text.getBoundingClientRect(), high = parseFloat(style.lineHeight) || 22;
    if (measuring) measuring.font = style.fontWeight + ' ' + style.fontSize + ' ' + style.fontFamily;
    const wide = measuring ? measuring.measureText('0').width : parseFloat(style.fontSize) * 0.6;
    const row = Math.floor((y - rect.top - (parseFloat(style.paddingTop) || 0) - (parseFloat(style.borderTopWidth) || 0) + text.scrollTop) / high);
    const rows = text.value.split('\n');
    if (row < 0 || row >= rows.length) return -1;
    const column = Math.round((x - rect.left - (parseFloat(style.paddingLeft) || 0) - (parseFloat(style.borderLeftWidth) || 0) + text.scrollLeft) / wide);
    // Past the end of a line or on its indentation, the line still counts.
    const at = Math.max(0, Math.min(rows[row].length, Math.max(column, rows[row].length - rows[row].trimStart().length)));
    return rows.slice(0, row).reduce((sum, r) => sum + r.length + 1, 0) + at;
  };
  const inline = document.createElement('section');
  inline.className = 'cad-site-embeds';
  root.after(inline);
  // The caret counts while the text has it, and stays where it was while the picture is turned.
  const caret = () => {
    if (document.activeElement === text) last = text.selectionStart;
    else if (!root.contains(document.activeElement) && !inline.contains(document.activeElement)) last = -1;
    // The pointer resting on the text shows what is under it; the caret comes back when it leaves.
    return over >= 0 ? over : last;
  };
  const draw = () => {
    if (!ready() || !model) return;
    // A text that does not read keeps the last picture: the checker says why under the text.
    const active = caret();
    if (text.value !== previous) {
      try {
        const source = text.value;
        const next = solids(source, file);
        // No part has a preview of its own here: the editor shows one while the pointer rests on its name.
        const nextCards = new Map();
        seen = next;
        previous = source;
        cards = nextCards;
        inline.replaceChildren(...[...cards.keys()].map(key => {
          const section = document.createElement('div'), slot = document.createElement('div');
          section.dataset.embed = key;
          slot.className = 'cad-embed-slot';
          section.append(slot);
          return section;
        }));
      } catch { if (!seen) return; }
    }
    model.show(seen, active);
    previews.show(inline, previous, seen, cards, active, text.value !== previous, model.displayedPath);
    root.setAttribute('data-live', '');
  };
  const reveal = (start, end) => {
    if (touch.matches && document.activeElement !== text) {
      // On a phone the selection is shown without opening the keyboard.
      text.setSelectionRange(start, end);
      last = start;
    } else {
      text.focus({ preventScroll: true });
      text.setSelectionRange(start, end);
    }
    clearTimeout(timer); draw();
    // In a deck the whole text is in the window, and the place of the scroll says which step is shown.
    if (root.closest('.tour[data-deck]')) return;
    // The selected line is brought into the window when it stands outside it, and no further.
    const box = text.getBoundingClientRect(), style = getComputedStyle(text), high = parseFloat(style.lineHeight) || 22;
    const top = box.top + (parseFloat(style.paddingTop) || 0) + (text.value.slice(0, start).split('\n').length - 1) * high;
    const bar = document.querySelector('.bar'), over = (bar ? bar.offsetHeight : 0) + 12;
    if (top < over) window.scrollBy({ top: top - over });
    else if (top + high > window.innerHeight - 12) window.scrollBy({ top: top + high - window.innerHeight + 12 });
  };
  // The view is fetched with the core, when the text comes near: a page without a solid loads neither.
  let asked = null;
  const write = (before, field, value) => {
    if (text.value !== before) return;
    text.focus({ preventScroll: true });
    text.setSelectionRange(field.value_start, field.value_end);
    if (!document.execCommand('insertText', false, value)) {
      text.setRangeText(value, field.value_start, field.value_end, 'select');
      text.dispatchEvent(new Event('input', { bubbles: true }));
    }
    reveal(field.start, field.start);
  };
  const retry = document.createElement('button');
  retry.type = 'button';
  retry.className = 'model-retry';
  retry.textContent = '3D preview could not load. Retry';
  const wake = () => {
    asked ||= Promise.all([loadCore(CORE), import('./model.js'), import('./model-embeds.js')]).then(([, made, embeds]) => {
      retry.remove();
      previews = new embeds.ModelEmbeds(reveal, write, source => solids(source, file), (preview, at) => model?.show(preview, at));
      model = new made.Model(root, { reveal, mark: (focus) => { marked = focus; paint(); } });
      root.removeAttribute('data-model-error');
    }).catch(error => {
      asked = null;
      root.setAttribute('data-model-error', '');
      root.append(retry);
      console.warn('Could not open the 3D preview.', error);
    });
    return asked.then(draw);
  };
  retry.addEventListener('click', wake);
  const soon = (after) => () => { clearTimeout(timer); timer = setTimeout(wake, after); };
  text.addEventListener('input', soon(160));
  text.addEventListener('pointermove', (event) => {
    if (event.pointerType === 'touch' || event.buttons) return;
    const at = offsetAt(event.clientX, event.clientY);
    if (at !== over) { over = at; soon(40)(); }
  });
  text.addEventListener('pointerleave', () => { if (over !== -1) { over = -1; soon(40)(); } });
  if ('ResizeObserver' in window) new ResizeObserver(paint).observe(text);
  for (const on of ['keyup', 'click', 'focus', 'blur']) text.addEventListener(on, soon(60));
  // The wheel belongs to the page. It comes nearer to the solid only with Ctrl or Cmd, which is
  // also what a pinch on a trackpad sends, as on the node editor.
  for (const region of [root, inline]) region.addEventListener('wheel', (event) => { if (!event.ctrlKey && !event.metaKey) event.stopPropagation(); }, { capture: true });
  // The view reads its colours from the page when it draws: it draws again when they change.
  new MutationObserver(() => { if (model && seen) model.show(seen, caret()); }).observe(document.documentElement, { attributes: true, attributeFilter: ['data-colour'] });
  if ('IntersectionObserver' in window) {
    const near = new IntersectionObserver((entries) => { if (entries.some((entry) => entry.isIntersecting)) { near.disconnect(); wake(); } }, { rootMargin: '600px 0px' });
    near.observe(root);
    near.observe(figure);
  } else wake();
  const sectionId = root.closest('section[id]')?.id;
  if (sectionId) {
    const fromAnchor = () => { if (location.hash === '#' + sectionId) wake(); };
    window.addEventListener('hashchange', fromAnchor);
    fromAnchor();
  }
}
