// Every value of a text, one row each under the text, drawn as its type says: what the
// editor shows while the pointer rests on a name (docs/sketch/56-hover.axiom). They are
// read from the text by the core (core.js, `pictures`) on every change; nothing is kept. The
// first part holds no element and is also used by scripts/build-site.mjs, which writes the
// first rows into the page; the second part is the page. A function drawn as its workflow is
// the editor's own canvas (nodes.js).
import { loadCore, ready, pictures } from './core.js';

const plain = (s) => String(s).replace(/[&<>"]/g, (c) => (c === '&' ? '&amp;' : c === '<' ? '&lt;' : c === '>' ? '&gt;' : '&quot;'));
const COLOUR = /^#(?:[0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$/i;

/** The values of a text, one row each: the members of a set to pick from, a colour as a swatch, anything else as it is written. */
export const embedHtml = (embeds) => {
  if (!embeds.length) return '<p class="none">No value here: nothing to show.</p>';
  return embeds.map((embed, index) => {
    const value = embed.value === null ? '' : embed.value;
    let shown;
    if (embed.svg) {
      const url = plain('data:image/svg+xml,' + encodeURIComponent(embed.svg));
      shown = '<span class="svg-embed"><img width="72" height="72" src="' + url + '" alt="' + plain(embed.name) + '"><a download="icon.svg" href="' + url + '">Download SVG</a></span>';
    } else if (embed.choices.length) {
      shown = '<span class="pick" role="group" aria-label="' + plain(embed.name) + '">' + embed.choices.map((choice) =>
        '<button type="button" data-put="' + plain(choice) + '" data-of="' + index + '" aria-pressed="' + (choice === value) + '">' + plain(choice) + '</button>').join('') + '</span>';
    } else if (COLOUR.test(value)) {
      // The value is a colour and nothing else (COLOUR), so it can stand in a style.
      shown = '<span class="swatch" style="background:' + value + '"></span><span class="value">' + plain(value) + '</span>';
    } else shown = '<span class="value">' + plain(value || 'no value') + '</span>';
    return '<div class="row"><span class="name">' + plain(embed.name) + '</span><span class="type">' + plain(embed.type) + '</span>' + shown + '</div>'
      + embed.notes.map((note) => '<p class="noted">' + plain(note) + '</p>').join('');
  }).join('');
};

if (typeof document !== 'undefined') {
  const CORE = new URL('./axiom_core.wasm', import.meta.url).href;

  for (const view of document.querySelectorAll('[data-drawn="shown"]')) {
    const figure = view.closest('figure'), text = figure && figure.querySelector('textarea');
    if (!text) continue;
    const file = figure.dataset.file || 'play.axiom';
    let timer = 0, last = [];
    const draw = () => {
      if (!ready()) return;
      let seen;
      // A text that does not read keeps the last rows: the checker says why under the text.
      try { seen = pictures(text.value, file); } catch (error) { return; }
      last = seen.embeds;
      const html = embedHtml(seen.embeds);
      if (view.innerHTML !== html) view.innerHTML = html;
    };
    const wake = () => loadCore(CORE).then(draw, () => {});
    text.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(wake, 160); });
    text.addEventListener('focus', wake);
    // Picking a member writes it where the value stands: one place of the text, nothing else.
    view.addEventListener('click', async (event) => {
      const button = event.target.closest('button[data-put]');
      if (!button) return;
      const put = button.dataset.put, of = Number(button.dataset.of);
      await wake();
      const embed = last[of];
      if (!embed || !embed.value_at) return;
      text.setRangeText(put, embed.value_at.start, embed.value_at.end, 'preserve');
      text.dispatchEvent(new Event('input', { bubbles: true }));
      clearTimeout(timer); draw();
    });
    if ('IntersectionObserver' in window) {
      const near = new IntersectionObserver((entries) => { if (entries.some((entry) => entry.isIntersecting)) { near.disconnect(); wake(); } }, { rootMargin: '600px 0px' });
      near.observe(view);
    } else wake();
  }
}
