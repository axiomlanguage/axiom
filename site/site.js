// What moves on the page besides the mark (logo.js), the field of points (engine.js) and the
// playground (play.js): the colours of code, the switch for colour, the buttons made of
// points, the stage and the one click that copies the install command.
(() => {
  const root = document.documentElement;
  const still = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  // The kinds of a text, for its colours. A small reader of its own: it tells words apart
  // by their shape and is not the checker.
  const WORDS = new Set(('project component config namespace module service type effect uses import from doc todo at let var match if else for while return pass in rule property example').split(' '));
  const TOKEN = /(\/\/[^\n]*)|("""[\s\S]*?(?:"""|$)|"(?:[^"\\\n]|\\.)*"?)|(@[A-Za-z]\w*)|(\d{4}-\d\d-\d\dT[\d:]+Z?|\d[\d_]*(?:\.\d+)?)|(->|=>|→|[=|&\\!^<>+*\/-])|([A-Za-z_]\w*)/g;
  const plain = (s) => s.replace(/[&<>]/g, (c) => (c === '&' ? '&amp;' : c === '<' ? '&lt;' : '&gt;'));
  const colours = (src) => {
    let out = '', last = 0, m;
    TOKEN.lastIndex = 0;
    while ((m = TOKEN.exec(src))) {
      out += plain(src.slice(last, m.index)); last = TOKEN.lastIndex;
      let kind = m[1] ? 'comment' : m[2] ? 'string' : m[3] ? 'stamp' : m[4] ? 'number' : m[5] ? 'operator' : '';
      if (m[6]) {
        const word = m[6], after = src.slice(last, last + 120);
        if (WORDS.has(word)) kind = 'keyword';
        else if (after[0] === '(') kind = 'function';
        else if (/^[A-Z]/.test(word)) kind = 'set';
        // The name of a contract: first on its line, then `: In -> Out`.
        else if (/^:[^\n]*->/.test(after) && /(^|\n)[ \t]*$/.test(src.slice(Math.max(0, m.index - 80), m.index))) kind = 'function';
      }
      out += kind ? '<span class="c-' + kind + '">' + plain(m[0]) + '</span>' : plain(m[0]);
    }
    return out + plain(src.slice(last));
  };
  for (const pre of document.querySelectorAll('pre[data-code]')) pre.innerHTML = colours(pre.textContent);

  // A text that can be changed keeps its colours: the same text stands behind it, and the
  // one in front is only the caret and the selection. `marks`, when given, says for each
  // line what the checker found there (error, warning, information, open): the whole line
  // is tinted.
  const editable = (box, marks) => {
    const text = box.querySelector('textarea'), back = box.querySelector('pre');
    let lines = null;
    if (marks) { lines = document.createElement('div'); lines.className = 'marks'; lines.setAttribute('aria-hidden', 'true'); box.prepend(lines); }
    const follow = () => { back.scrollTop = text.scrollTop; back.scrollLeft = text.scrollLeft; if (lines) lines.scrollTop = text.scrollTop; };
    const draw = () => {
      // A pre ends a last empty line only when something stands on it: the space after the
      // newline gives the back one line of room, so it can follow the text as far as the text
      // scrolls (a scrollbar under the text takes height from it).
      back.innerHTML = colours(text.value) + '\n ';
      if (lines) { const kinds = marks(), n = text.value.split('\n').length; let html = ''; for (let i = 0; i < n; i++) html += kinds[i] ? '<i class="' + kinds[i] + '"></i>' : '<i></i>'; lines.innerHTML = html; }
      follow();
    };
    text.addEventListener('input', draw);
    text.addEventListener('scroll', follow, { passive: true });
    box.setAttribute('data-painted', '');
    draw();
    return draw;
  };

  // The stage: a text and the object it says, drawn by engine.js.
  const stage = document.querySelector('.stage');
  const fog = stage && stage.querySelector('canvas[data-fog]');
  let field = null;
  if (fog) {
    const text = stage.querySelector('[data-text]'), file = stage.querySelector('[data-file]'), says = stage.querySelector('[data-says]');
    const draw = editable(stage.querySelector('.edit'));
    const HINT = 'Change the text: the object follows.';
    let mine = false, shown = '', now = null, timer = 0;
    // While nobody has touched it, the text is written line by line, as the object forms.
    const tick = (sh, since) => {
      now = sh;
      if (mine) return;
      let n = -1; for (let k = 0; k < sh.lines.length && since >= sh.startOf[k]; k++) n = k;
      const line = n < 0 ? '' : sh.lines[n], time = Math.min(0.36, 0.06 + line.length * 0.009);
      const c = n < 0 ? 0 : Math.min(line.length, Math.floor((since - sh.startOf[n]) / time * line.length) + 1);
      let step = null; for (const q of sh.steps) if (since >= q.due) step = q;
      const key = sh.file + ' ' + n + ' ' + c + ' ' + (step ? step.seq : -1) + (since >= sh.built);
      if (key === shown) return;
      shown = key;
      text.value = sh.lines.slice(0, Math.max(0, n)).concat(n < 0 ? [] : [line.slice(0, c)]).join('\n');
      text.scrollTop = text.scrollHeight;
      draw();
      file.textContent = sh.file;
      says.textContent = since >= sh.built ? HINT : step ? '› ' + (step.path.length > 1 ? step.path.slice(1) : step.path).join(' › ') : '';
    };
    const wide = window.innerWidth >= 900;
    // Nothing moves for someone who asked for less motion: the text stands still, without the field.
    if (!still && typeof run === 'function') try {
      field = run(fog, Object.assign({ tick, rest: 5, mist: wide ? 0.3 : 0.42 }, wide ? { n: 70000, scale: 0.78, cx: 0.4, cy: 0 } : { n: 30000, scale: 0.62, cx: 0, cy: -0.4 }));
    } catch (e) { field = null; }
    if (field && field.set) {
      // From the first touch the text is the visitor's: it stands whole and is read as it changes.
      const take = (typed) => { if (mine || !now) return; mine = true; field.hold(); if (!typed) { text.value = now.lines.join('\n'); draw(); } says.textContent = HINT; };
      text.addEventListener('focus', () => take(false));
      text.addEventListener('input', () => {
        take(true); clearTimeout(timer);
        timer = setTimeout(() => { const sh = field.set(text.value); says.textContent = sh.error ? sh.error.replace(/^\/\/\s*/, '') : ''; stage.toggleAttribute('data-doubt', !!sh.error); }, 240);
      });
      stage.querySelector('[data-next]').addEventListener('click', () => {
        mine = false; shown = ''; stage.removeAttribute('data-doubt'); text.blur(); field.hold(false); field.go(field.at() + 1);
      });
      if ('IntersectionObserver' in window) new IntersectionObserver(([entry]) => field.pause(!entry.isIntersecting)).observe(stage);
    } else {
      field = null;
      fog.remove(); stage.querySelector('[data-next]').remove(); stage.setAttribute('data-plain', '');
      text.value = ['// gears.axiom', 'pitch = 0.085; thick = 0.16', 'Teeth = {9, 12, 18}', 'gear: Teeth -> Solid', 'gear(n) = hub(n) | rim(n) | sides(n)', 'drive = gear(18)', 'idler = gear(9)', 'Gears = drive | idler'].join('\n');
      text.readOnly = true;
      draw();
    }
  }

  // Colour. Gray is how the page starts; the switch in the bar turns the hues on, and the
  // choice is kept. The coloured page opens as a circle from the switch.
  const toggle = document.querySelector('[data-colour-toggle]');
  const colour = (on, keep) => {
    root.toggleAttribute('data-colour', on);
    if (toggle) toggle.setAttribute('aria-pressed', String(on));
    if (field && field.tint) field.tint(on);
    if (keep) try { localStorage.setItem('axiom-colour', on ? 'on' : 'off'); } catch (e) { /* private mode */ }
  };
  colour(root.hasAttribute('data-colour'), false);
  if (toggle) toggle.addEventListener('click', () => {
    const on = !root.hasAttribute('data-colour');
    if (still || !document.startViewTransition) return colour(on, true);
    const box = toggle.getBoundingClientRect(), x = box.left + box.width / 2, y = box.top + box.height / 2;
    const far = Math.hypot(Math.max(x, window.innerWidth - x), Math.max(y, window.innerHeight - y));
    const change = document.startViewTransition(() => colour(on, true));
    change.ready.then(() => root.animate(
      { clipPath: ['circle(0px at ' + x + 'px ' + y + 'px)', 'circle(' + far + 'px at ' + x + 'px ' + y + 'px)'] },
      { duration: 1100, easing: 'cubic-bezier(0.45, 0, 0.2, 1)', pseudoElement: '::view-transition-new(root)' },
    )).catch(() => {});
  });

  // The bar is clear over the opening and solid after it.
  const bar = document.querySelector('[data-bar]'), hero = document.querySelector('.hero');
  if (bar && hero && 'IntersectionObserver' in window) {
    new IntersectionObserver(([entry]) => bar.toggleAttribute('data-solid', !entry.isIntersecting), { rootMargin: '-72px 0px 0px 0px' }).observe(hero);
  }

  // Buttons made of points. At rest the points stand in a line around the button, its frame.
  // Under the pointer (or the focus, or while the button is on) they fly to their places in
  // a grid and grow until they touch: a white ground, on which the label reads black. Near
  // the pointer the ground comes a little apart again. A press scatters them for a moment.
  const HUES = ['#86d9ea', '#b9a4ff', '#ff7a98', '#f3a877', '#ecd08a', '#8fdcae', '#86b9f2'].map((h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16)));
  const lively = [];
  const points = (el) => {
    const canvas = document.createElement('canvas'), ctx = canvas.getContext('2d');
    if (!ctx) return;
    canvas.setAttribute('aria-hidden', 'true');
    el.prepend(canvas); el.setAttribute('data-live', '');
    const EDGE = 8, CELL = 4, TIME = 0.34;
    let w = 0, h = 0, cw = 0, ch = 0, ratio = 1, parts = [], frame = 0, last = 0, goal = 0, since = 0, kick = 0, push = 0, over = false;
    const ptr = { x: 0, y: 0 };
    const build = () => {
      w = el.offsetWidth; h = el.offsetHeight;
      if (!w || !h) return;
      ratio = Math.min(window.devicePixelRatio || 1, 2);
      canvas.width = Math.round((w + 2 * EDGE) * ratio); canvas.height = Math.round((h + 2 * EDGE) * ratio);
      const cols = Math.max(1, Math.round(w / CELL)), rows = Math.max(1, Math.round(h / CELL));
      cw = w / cols; ch = h / rows;
      const angle = (x, y) => Math.atan2((y - h / 2) / h, (x - w / 2) / w);
      const cells = [], rim = [], n = cols * rows, around = 2 * (w + h);
      for (let r = 0; r < rows; r++) for (let c = 0; c < cols; c++) { const x = (c + 0.5) * cw, y = (r + 0.5) * ch; cells.push({ x, y, a: angle(x, y) }); }
      for (let i = 0; i < n; i++) {
        const d = (i + 0.5) / n * around;
        const [x, y] = d < w ? [d, 0.5] : d < w + h ? [w - 0.5, d - w] : d < 2 * w + h ? [w - (d - w - h), h - 0.5] : [0.5, h - (d - 2 * w - h)];
        rim.push({ x, y, a: angle(x, y) });
      }
      cells.sort((p, q) => p.a - q.a); rim.sort((p, q) => p.a - q.a);
      const was = parts.length === n ? parts : null;
      parts = cells.map((c, i) => {
        const turn = Math.random() * 6.283, hue = (rim[i].a / 6.283 + 0.5) * HUES.length, a = HUES[Math.floor(hue) % HUES.length], b = HUES[(Math.floor(hue) + 1) % HUES.length], f = hue - Math.floor(hue);
        return { cx: c.x, cy: c.y, ex: rim[i].x + (Math.random() - 0.5) * 0.9, ey: rim[i].y + (Math.random() - 0.5) * 0.9, p: was ? was[i].p : goal, wait: 0,
          sx: Math.cos(turn), sy: Math.sin(turn), bend: 2 + Math.random() * 6, hue: a.map((v, k) => v + (b[k] - v) * f) };
      });
    };
    const draw = (now) => {
      frame = 0;
      const dt = Math.min(0.05, (now - last) / 1000 || 0); last = now;
      const tinted = root.hasAttribute('data-colour');
      let busy = false;
      kick = Math.max(0, kick - dt * 3.4);
      push += ((over ? 1 : 0) - push) * Math.min(1, dt * 12);
      if (kick > 0 || (push > 0.01 && push < 0.99)) busy = true;
      ctx.setTransform(ratio, 0, 0, ratio, EDGE * ratio, EDGE * ratio);
      ctx.clearRect(-EDGE, -EDGE, w + 2 * EDGE, h + 2 * EDGE);
      for (const q of parts) {
        if (q.p !== goal && now - since >= q.wait) q.p = goal > q.p ? Math.min(goal, q.p + dt / TIME) : Math.max(goal, q.p - dt / TIME);
        if (q.p !== goal) busy = true;
        const e = q.p * q.p * (3 - 2 * q.p), arc = Math.sin(Math.PI * q.p) * q.bend;
        let x = q.ex + (q.cx - q.ex) * e + q.sx * arc, y = q.ey + (q.cy - q.ey) * e + q.sy * arc;
        let sw = 1.2 + (cw + 0.7 - 1.2) * e * e, sh = 1.2 + (ch + 0.7 - 1.2) * e * e;
        if (push > 0.01 && e > 0) {
          const dx = x - ptr.x, dy = y - ptr.y, d = Math.hypot(dx, dy) || 1, f = Math.exp(-(d * d) / 300) * push * e;
          x += dx / d * f * 2.2; y += dy / d * f * 2.2; sw *= 1 - 0.3 * f; sh *= 1 - 0.3 * f;
        }
        if (kick > 0) { const k = kick * kick * (6 + q.bend); x += q.sx * k; y += q.sy * k; sw *= 1 - 0.5 * kick; sh *= 1 - 0.5 * kick; }
        const from = tinted ? q.hue : [150, 150, 150];
        ctx.fillStyle = e >= 1 ? '#f4f4f4' : 'rgb(' + Math.round(from[0] + (244 - from[0]) * e) + ',' + Math.round(from[1] + (244 - from[1]) * e) + ',' + Math.round(from[2] + (244 - from[2]) * e) + ')';
        ctx.fillRect(x - sw / 2, y - sh / 2, sw, sh);
      }
      if (busy) frame = requestAnimationFrame(draw);
    };
    const wake = () => { if (!frame) { last = performance.now(); frame = requestAnimationFrame(draw); } };
    // The points nearest to where the pointer came in (or left) go first.
    const aim = () => {
      const want = over || el.matches(':focus-visible') || el.getAttribute('aria-pressed') === 'true' || el.hasAttribute('data-done') ? 1 : 0;
      if (want === goal) return;
      goal = want; since = performance.now();
      for (const q of parts) q.wait = Math.hypot(q.cx - ptr.x, q.cy - ptr.y) * 0.9 + Math.random() * 50;
      wake();
    };
    const at = (event) => { const box = el.getBoundingClientRect(); ptr.x = event.clientX - box.left; ptr.y = event.clientY - box.top; };
    el.addEventListener('pointerenter', (event) => { at(event); over = true; aim(); wake(); });
    el.addEventListener('pointermove', (event) => { at(event); if (goal) wake(); });
    el.addEventListener('pointerleave', (event) => { at(event); over = false; aim(); wake(); });
    el.addEventListener('pointercancel', () => { over = false; aim(); wake(); });
    el.addEventListener('pointerdown', () => { kick = 1; wake(); });
    el.addEventListener('focus', () => { ptr.x = w / 2; ptr.y = h / 2; aim(); });
    el.addEventListener('blur', aim);
    new MutationObserver(aim).observe(el, { attributes: true, attributeFilter: ['aria-pressed', 'data-done'] });
    if ('ResizeObserver' in window) new ResizeObserver(() => { build(); wake(); }).observe(el);
    build();
    goal = el.getAttribute('aria-pressed') === 'true' ? 1 : 0;
    for (const q of parts) q.p = goal;
    wake();
    lively.push(wake);
  };
  if (!still) for (const el of document.querySelectorAll('.pb')) points(el);
  // For play.js: the colours of a text, and buttons it makes itself.
  window.axiom = { editable, points: still ? null : points };
  new MutationObserver(() => { for (const wake of lively) wake(); }).observe(root, { attributes: true, attributeFilter: ['data-colour'] });

  const copy = async (text) => {
    try { await navigator.clipboard.writeText(text); return true; } catch (e) { /* older browsers, plain http */ }
    const box = document.createElement('textarea');
    box.value = text; box.setAttribute('readonly', ''); box.style.cssText = 'position:fixed;left:-99em;top:0';
    document.body.appendChild(box); box.select();
    let ok = false; try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
    box.remove(); return ok;
  };
  for (const button of document.querySelectorAll('button[data-copy]')) {
    const word = button.querySelector('[data-word]'), label = word.textContent; let timer = 0;
    const press = async () => {
      const ok = await copy(button.dataset.copy);
      word.textContent = ok ? 'Copied' : 'Select it';
      if (ok) button.setAttribute('data-done', ''); else getSelection().selectAllChildren(button.parentNode.querySelector('code'));
      clearTimeout(timer);
      timer = setTimeout(() => { word.textContent = label; button.removeAttribute('data-done'); }, 1800);
    };
    button.addEventListener('click', press);
    const code = button.parentNode.querySelector('code');
    if (code) code.addEventListener('click', () => { if (String(getSelection()) === '') press(); });
  }
})();
