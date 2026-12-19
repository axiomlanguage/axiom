// Reading the tour. A phrase beside a text names the lines it is about in `data-lines`
// ("1 5", "6-8": lines of the text as the page was written) and, where a workflow is drawn
// under the text, a kind of node in `data-node`. While its phrase is read, those lines are
// lit and the others stand back. Pointing at a phrase lights its lines at once. A text that
// was changed, or is being written in, is left alone: its lines are no longer the ones the
// phrases name.
//
// Where the window has room, a tour is a deck: it holds still under the bar while the page
// is scrolled, shows one step at a time and goes through the phrases of that step before the
// next step comes. Only when the last step is read does the page move on. Where there is no
// room (a narrow or low window), or motion is not wanted, the steps stand under each other
// and a text is read while it crosses the middle of the window; the phrase is then repeated
// under the text, which stands under its sentences there.

const still = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
/** How far the page is scrolled for one phrase of a deck, and how small a step may be drawn to fit. */
const PACE = 0.34, LEAST = 0.74, WIDE = 900;

/** "1 5" and "6-8" as the set of lines they name, counted from 0. */
const named = (said) => {
  const lines = new Set();
  for (const part of said.split(/\s+/)) {
    const range = /^(\d+)(?:-(\d+))?$/.exec(part);
    if (!range) continue;
    for (let line = Number(range[1]); line <= Number(range[2] || range[1]); line++) lines.add(line - 1);
  }
  return lines;
};

/** One step: its phrases and the text they are about. `at(n)` reads phrase n, -1 none. */
const card = (step) => {
  const beats = [...step.querySelectorAll('.about [data-lines]')];
  const box = step.querySelector('figure[data-play] .edit'), text = box && box.querySelector('textarea');
  if (!beats.length || !text) return { step, box: step.querySelector('figure') || step, count: 0, at: () => {} };
  const first = text.value, drawn = step.querySelector('[data-canvas]'), sets = beats.map((beat) => named(beat.dataset.lines));
  const layer = document.createElement('div');
  layer.className = 'lit'; layer.setAttribute('aria-hidden', 'true');
  layer.innerHTML = first.split('\n').map(() => '<i></i>').join('');
  // Over the colours of the text, under the text one writes in.
  box.insertBefore(layer, text);
  const said = document.createElement('p');
  said.className = 'reading'; said.setAttribute('aria-hidden', 'true');
  box.after(said);
  let shown = -1, pointed = -1, scrolled = -1;
  const show = () => {
    const free = text.value === first && document.activeElement !== text;
    const now = free ? (pointed >= 0 ? pointed : scrolled) : -1;
    if (now === shown) return;
    shown = now;
    layer.toggleAttribute('data-on', now >= 0);
    [...layer.children].forEach((line, index) => line.classList.toggle('on', now >= 0 && sets[now].has(index)));
    beats.forEach((beat, index) => beat.toggleAttribute('data-on', index === now));
    said.textContent = now >= 0 ? beats[now].textContent : '';
    said.toggleAttribute('data-on', now >= 0);
    const node = now >= 0 ? beats[now].dataset.node : '';
    if (!drawn) return;
    if (node) drawn.dataset.lit = node; else delete drawn.dataset.lit;
  };
  beats.forEach((beat, index) => {
    beat.addEventListener('pointerenter', () => { pointed = index; show(); });
    beat.addEventListener('pointerleave', () => { pointed = -1; show(); });
  });
  for (const on of ['input', 'focus', 'blur']) text.addEventListener(on, show);
  // The two buttons over a text and a picked member change the text without a key.
  step.addEventListener('click', () => requestAnimationFrame(show));
  return { step, box, count: beats.length, at: (index) => { scrolled = index; show(); } };
};

/** One tour: its steps, and the deck they stand in when there is room. */
const tours = [...document.querySelectorAll('.tour')].map((tour) => {
  const cards = [...tour.querySelectorAll('.step')].map(card);
  const deck = document.createElement('div'), head = document.createElement('div'), stack = document.createElement('div'), rail = document.createElement('div');
  deck.className = 'deck'; head.className = 'deck-head'; stack.className = 'deck-cards'; rail.className = 'deck-rail';
  rail.setAttribute('role', 'group'); rail.setAttribute('aria-label', 'Steps');
  const title = tour.querySelector('h2');
  if (title) head.append(title);
  head.append(rail);
  for (const each of cards) stack.append(each.step);
  deck.append(head, stack);
  tour.append(deck);
  // A step holds for itself first, with every line as bright as the next, then for each phrase.
  const slots = cards.map((each) => Math.max(2, each.count + 1));
  const starts = slots.map((_, index) => slots.slice(0, index).reduce((sum, n) => sum + n, 0));
  const total = slots.reduce((sum, n) => sum + n, 0);
  const made = { tour, deck, stack, cards, slots, starts, total, on: false, pace: 0, here: -1 };
  cards.forEach((each, index) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = (each.step.querySelector('.no') || {}).textContent || String(index + 1);
    button.setAttribute('aria-label', 'Step ' + button.textContent + ': ' + ((each.step.querySelector('h3') || {}).textContent || ''));
    // One past the start of its first slot, so the step is the one shown.
    button.addEventListener('click', () => window.scrollTo({ top: made.tour.getBoundingClientRect().top + window.scrollY - bar() + starts[index] * made.pace + 2 }));
    rail.append(button);
  });
  return made;
});

const bar = () => { const top = document.querySelector('.bar'); return top ? top.offsetHeight : 0; };

/** Whether a tour has room to be a deck, and how small each step is drawn to fit. */
const arrange = () => {
  const wide = window.innerWidth >= WIDE && !still;
  for (const tour of tours) {
    for (const each of tour.cards) each.step.style.zoom = '';
    tour.tour.toggleAttribute('data-deck', wide);
    tour.on = wide;
    if (!wide) { tour.tour.style.height = ''; tour.here = -1; for (const each of tour.cards) { each.step.removeAttribute('data-here'); each.step.removeAttribute('data-passed'); each.step.inert = false; } continue; }
    tour.deck.style.setProperty('--bar', bar() + 'px');
    const room = tour.stack.clientHeight;
    const sizes = tour.cards.map((each) => Math.min(1, room / Math.max(1, each.step.scrollHeight)));
    if (Math.min(...sizes) < LEAST) {
      tour.tour.removeAttribute('data-deck'); tour.tour.style.height = ''; tour.on = false; tour.here = -1;
      for (const each of tour.cards) { each.step.removeAttribute('data-here'); each.step.removeAttribute('data-passed'); each.step.inert = false; }
      continue;
    }
    tour.cards.forEach((each, index) => { each.step.style.zoom = sizes[index] < 1 ? String(Math.floor(sizes[index] * 100) / 100) : ''; });
    tour.pace = Math.round(Math.min(340, window.innerHeight * PACE));
    tour.tour.style.height = tour.deck.offsetHeight + tour.total * tour.pace + 'px';
  }
};

let asked = false;
const read = () => {
  asked = false;
  const tall = window.innerHeight, under = bar();
  for (const tour of tours) {
    if (!tour.on) {
      // A text is read while its middle crosses the middle part of the window.
      for (const each of tour.cards) {
        if (!each.count) continue;
        const place = each.box.getBoundingClientRect(), middle = place.top + place.height / 2;
        const through = (0.84 * tall - middle) / (0.62 * tall);
        each.at(through < 0 || through >= 1 ? -1 : Math.floor(through * each.count));
      }
      continue;
    }
    const gone = under - tour.tour.getBoundingClientRect().top;
    const slot = Math.max(0, Math.min(tour.total - 1, Math.floor(gone / tour.pace)));
    let here = 0;
    while (here + 1 < tour.cards.length && tour.starts[here + 1] <= slot) here++;
    const beat = slot - tour.starts[here] - 1;
    if (here !== tour.here) {
      tour.here = here;
      tour.cards.forEach((each, index) => {
        each.step.toggleAttribute('data-here', index === here);
        each.step.toggleAttribute('data-passed', index < here);
        // A step that is not shown takes no key and no pointer.
        each.step.inert = index !== here;
        each.at(-1);
      });
      [...tour.deck.querySelectorAll('.deck-rail button')].forEach((button, index) => button.setAttribute('aria-current', String(index === here)));
    }
    const shown = tour.cards[here];
    shown.at(shown.count ? Math.min(beat, shown.count - 1) : -1);
  }
};
const ask = () => { if (!asked) { asked = true; requestAnimationFrame(read); } };

if (tours.length) {
  let timer = 0;
  const again = () => { arrange(); read(); };
  addEventListener('scroll', ask, { passive: true });
  addEventListener('resize', () => { clearTimeout(timer); timer = setTimeout(again, 120); });
  // A text grows when it is written in and a picture arrives late: the room is measured again.
  addEventListener('load', again);
  document.addEventListener('axiom-drawn', () => { clearTimeout(timer); timer = setTimeout(again, 120); });
  again();
}
