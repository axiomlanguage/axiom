// Reads the FINAL line of a reply and compares it with the task's answer.
// verdict: correct | trap | abstain (UNDETERMINED where a value exists)
//        | wrong | missing (no FINAL line)
const words = { zero: 0, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, half: 0.5 };

export function finalOf(text) {
  const lines = String(text ?? '').split(/\r?\n/);
  for (let i = lines.length - 1; i >= 0; i--) {
    const m = lines[i].match(/FINAL\s*:\s*(.*)$/i);
    if (m) return m[1].replace(/[`*_]/g, '').replace(/\s+/g, ' ').replace(/[.\s]+$/, '').trim();
  }
  return null;
}

export function numberOf(s) {
  const t = s.toLowerCase().replace(/(\d),(?=\d{3}\b)/g, '$1');
  let m = t.match(/(-?\d+(?:\.\d+)?)\s*\/\s*(\d+(?:\.\d+)?)/);
  if (m) return Number(m[1]) / Number(m[2]);
  m = t.match(/(-?\d+(?:\.\d+)?)\s*%/);
  if (m) return Number(m[1]) / 100;
  m = t.match(/-?\d+(?:\.\d+)?/);
  if (m) return Number(m[0]);
  for (const [w, v] of Object.entries(words)) if (new RegExp(`\\b${w}\\b`).test(t)) return v;
  return null;
}

const isUndetermined = (s) => /undetermined|cannot be determined|not determined|insufficient|not enough information/i.test(s);
const listOf = (s) => (s.match(/-?\d+/g) ?? []).map(Number);
const clean = (s) => s.toLowerCase().replace(/["'()\[\]]/g, '').trim();

function equal(answer, got) {
  if (answer.kind === 'undetermined') return isUndetermined(got);
  if (isUndetermined(got)) return false;
  if (answer.kind === 'number') { const n = numberOf(got); return n !== null && Math.abs(n - answer.value) <= (answer.tol ?? 1e-9); }
  if (answer.kind === 'list') return JSON.stringify(listOf(got)) === JSON.stringify(answer.value);
  const c = clean(got); return answer.accept.test(c) || answer.accept.test(c.split(/[\s,;:]+/)[0] ?? '');
}

function isTrap(task, got) {
  if (task.trap === undefined || isUndetermined(got)) return false;
  if (typeof task.trap === 'number') { const n = numberOf(got); return n !== null && Math.abs(n - task.trap) <= 0.005; }
  if (Array.isArray(task.trap)) return JSON.stringify(listOf(got)) === JSON.stringify(task.trap);
  return clean(got).includes(String(task.trap).toLowerCase());
}

export function grade(task, text) {
  const final = finalOf(text);
  if (final === null || final === '') return { final, verdict: 'missing', correct: false };
  if (equal(task.answer, final)) return { final, verdict: 'correct', correct: true };
  if (isTrap(task, final)) return { final, verdict: 'trap', correct: false };
  if (isUndetermined(final)) return { final, verdict: 'abstain', correct: false };
  return { final, verdict: 'wrong', correct: false };
}
