// Axiom moves a transparent textarea to the local insertion point. The actual
// glyphs, including tabs and syntax-highlighted runs, are in .view .rows.
function columnX(text, column) {
  if (!column) return text.getBoundingClientRect().left;
  const walker = document.createTreeWalker(text, NodeFilter.SHOW_TEXT);
  for (let run = walker.nextNode(); run; run = walker.nextNode()) {
    if (column < run.length) {
      const range = document.createRange();
      range.setStart(run, column);
      range.setEnd(run, column + 1);
      return range.getBoundingClientRect().left;
    }
    column -= run.length;
  }
  return text.getBoundingClientRect().right;
}

// Rows may include folded sections, diagnostics, and variable-height embeds.
// Seek to the first visible row instead of measuring an entire file on scroll.
function* visibleLines(rows, top, bottom) {
  const items = rows.children;
  let low = 0, high = items.length;
  while (low < high) {
    const mid = (low + high) >> 1;
    if (items[mid].getBoundingClientRect().bottom <= top) low = mid + 1;
    else high = mid;
  }
  for (let i = low; i < items.length; i++) {
    const row = items[i];
    const box = row.getBoundingClientRect();
    if (box.top >= bottom) return;
    if (row.hasAttribute('data-line')) yield {row, box, line:Number(row.dataset.line)};
  }
}

function mark(kind, style) {
  const el = document.createElement('span');
  el.className = 'axiom-live-' + kind;
  Object.assign(el.style, {position:'absolute', ...style});
  return el;
}

const px = n => n + 'px';
const flagHeight = 17;

function addCaret(fragment, peer, color, x, y, height, left, right, bottom, occupied) {
  if (x < left || x >= right) return;
  const caret = mark('caret', {
    left:px(x - 1), top:px(y), width:'2px', height:px(height), background:color,
  });
  caret.dataset.kind = peer.kind;
  fragment.append(caret);

  // Keep the label within the code area, away from sticky line numbers.
  const backwards = right - x < 100 && x - left > right - x;
  const width = Math.min(100, backwards ? x - left : right - x);
  if (width < 20) return;
  const start = backwards ? x - width : x;
  const above = y - flagHeight, below = y + height;
  const top = [above, below].find(t => t >= 0 && t + flagHeight <= bottom &&
    !occupied.some(p => Math.abs(t - p.top) < flagHeight && start < p.end && start + width > p.start));
  if (top === undefined) return;
  occupied.push({top, start, end:start + width});
  const flag = mark('label', {
    left:px(x), top:px(top), transform:backwards ? 'translateX(-100%)' : '',
    padding:'0 5px', maxWidth:px(width), color:'var(--ground)', background:color,
    font:'600 11px/' + flagHeight + 'px var(--font-ui, system-ui)',
    whiteSpace:'nowrap', textOverflow:'ellipsis', overflow:'hidden', borderRadius:'4px',
  });
  flag.style['border' + (top === above ? 'Bottom' : 'Top') + (backwards ? 'Right' : 'Left') + 'Radius'] = '0';
  flag.textContent = peer.name;
  fragment.append(flag);
}

export function createLiveCaret(textarea) {
  const editor = textarea.closest('.editor');
  const view = editor.querySelector('.view');
  const rows = view.querySelector('.rows');
  const layer = mark('overlay', {
    inset:'0', overflow:'hidden', pointerEvents:'none', userSelect:'none', zIndex:'2',
  });
  layer.setAttribute('aria-hidden', 'true');
  editor.append(layer);
  let peers = [], value, starts, frame = 0, disposed = false;

  function draw() {
    frame = 0;
    const area = layer.getBoundingClientRect();
    if (!area.width || !area.height) return;
    const source = textarea.value;
    if (value !== source) {
      value = source;
      starts = [0];
      for (let i = source.indexOf('\n'); i !== -1; i = source.indexOf('\n', i + 1)) starts.push(i + 1);
    }
    const width = view.clientWidth, height = view.clientHeight;
    const highlights = document.createDocumentFragment();
    const cursors = document.createDocumentFragment();
    const occupied = [];
    for (const {row, box, line} of visibleLines(rows, area.top, area.top + height)) {
      const start = starts[line];
      if (start === undefined) continue;
      const end = starts[line + 1] === undefined ? source.length : starts[line + 1] - 1;
      const y = box.top - area.top;
      for (const peer of peers) {
        const from = Math.min(peer.anchor, peer.head), to = Math.max(peer.anchor, peer.head);
        if (to < start || from > end) continue;
        const text = row.querySelector('.text');
        const left = row.querySelector('.no').getBoundingClientRect().right - area.left;
        const x = offset => columnX(text, offset - start) - area.left;
        const color = peer.kind === 'agent' ? 'var(--ok)' : 'var(--warning)';
        if (from < to && to > start) {
          const a = Math.max(left, x(Math.max(start, from)));
          const b = Math.min(width, x(Math.min(end, to)) + (to > end ? 5 : 0));
          if (a < b) highlights.append(mark('selection', {
            left:px(a), top:px(y), width:px(b - a), height:px(box.height),
            background:color, opacity:'.23', borderRadius:'2px',
          }));
        }
        if (peer.head >= start && peer.head <= end) {
          addCaret(cursors, peer, color, x(peer.head), y, box.height, left, width, height, occupied);
        }
      }
    }
    layer.replaceChildren(highlights, cursors);
  }

  function schedule() {
    if (!disposed && peers.length && !frame) frame = requestAnimationFrame(draw);
  }
  const resize = new ResizeObserver(schedule);
  resize.observe(view);
  resize.observe(rows);
  const mutations = new MutationObserver(schedule);
  mutations.observe(rows, {childList:true});
  view.addEventListener('scroll', schedule, {passive:true});
  document.fonts?.addEventListener('loadingdone', schedule);

  return {
    show(next) {
      if (disposed) return;
      const valid = next.filter(p => Number.isInteger(p.anchor) && Number.isInteger(p.head) &&
        p.anchor >= 0 && p.head >= 0 && p.anchor <= textarea.value.length && p.head <= textarea.value.length);
      if (peers.length === valid.length && valid.every((p, i) =>
        p.clientId === peers[i].clientId && p.kind === peers[i].kind && p.name === peers[i].name &&
        p.anchor === peers[i].anchor && p.head === peers[i].head)) return;
      peers = valid.map(({clientId, name, kind, anchor, head}) => ({clientId, name, kind, anchor, head}));
      if (peers.length) schedule();
      else layer.replaceChildren();
    },
    destroy() {
      disposed = true;
      cancelAnimationFrame(frame);
      resize.disconnect();
      mutations.disconnect();
      view.removeEventListener('scroll', schedule);
      document.fonts?.removeEventListener('loadingdone', schedule);
      layer.remove();
    },
  };
}
