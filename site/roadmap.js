import { deltas, loadCore } from './core.js';

const plain = (value) => String(value).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
const statuses = { done: 'Done', next: 'Next', later: 'Waiting' };

function targetsHtml(targets) {
  return '<ul>' + targets.map((target) => {
    const state = Object.hasOwn(statuses, target.state) ? target.state : 'later';
    return '<li><div class="roadmap-row"><span>' + plain(target.name) + '</span>'
      + '<span class="roadmap-status" data-state="' + state + '">' + statuses[state] + '</span></div>'
      + (target.after.length ? '<p class="roadmap-after">After ' + target.after.map(plain).join(', ') + '</p>' : '')
      + (target.parts.length ? targetsHtml(target.parts) : '') + '</li>';
  }).join('') + '</ul>';
}

export function roadmapHtml({ targets }) {
  return targets.length ? targetsHtml(targets) : '<p>No target found. Add a target to see the plan.</p>';
}

if (typeof document !== 'undefined') {
  const core = new URL('./axiom_core.wasm', import.meta.url).href;
  for (const panel of document.querySelectorAll('[data-roadmap]')) {
    const text = panel.previousElementSibling?.querySelector('textarea');
    const output = panel.querySelector('[data-roadmap-steps]');
    if (!text || !output) continue;
    const file = panel.previousElementSibling.dataset.file;
    let timer;
    let generation = 0;
    const draw = async (current) => {
      try {
        await loadCore(core);
        if (current !== generation) return;
        const html = roadmapHtml(deltas(text.value, file));
        if (output.innerHTML !== html) output.innerHTML = html;
      } catch {
        if (current === generation) output.textContent = 'Could not read the roadmap.';
      }
    };
    text.addEventListener('input', () => {
      const current = ++generation;
      clearTimeout(timer);
      timer = setTimeout(() => draw(current), 160);
    });
  }
}
