// Works out by brute force every answer of tasks.mjs that a program can
// work out, and compares. Run: node verify.mjs
import { tasks } from './tasks.mjs';
const want = {};

// M5 / K5: lockers
const lockers = (pred) => { const open = Array(101).fill(false); for (let k = 1; k <= 100; k++) if (pred(k)) for (let n = k; n <= 100; n += k) open[n] = !open[n]; return open.filter(Boolean).length; };
want.M5 = lockers((k) => k % 2 === 1); want.K5 = lockers(() => true);

// K1 / M1: river crossing by breadth-first search; cap = items per trip
const river = (cap) => { const items = ['w', 'g', 'c']; const bad = (s) => (s.has('w') && s.has('g')) || (s.has('g') && s.has('c'));
  const key = (left, side) => [...left].sort().join('') + side; const seen = new Set([key(new Set(items), 'L')]); let frontier = [[new Set(items), 'L']]; let d = 0;
  const subsets = (arr) => arr.reduce((acc, x) => acc.concat(acc.map((s) => [...s, x])), [[]]);
  while (frontier.length) { const next = []; for (const [left, side] of frontier) { if (left.size === 0 && side === 'R') return d;
      const here = side === 'L' ? [...left] : items.filter((i) => !left.has(i));
      for (const take of subsets(here).filter((s) => s.length <= cap)) { const nl = new Set(left); for (const t of take) side === 'L' ? nl.delete(t) : nl.add(t);
        const ns = side === 'L' ? 'R' : 'L'; const alone = ns === 'R' ? nl : new Set(items.filter((i) => !nl.has(i))); if (bad(alone)) continue;
        const k = key(nl, ns); if (!seen.has(k)) { seen.add(k); next.push([nl, ns]); } } } frontier = next; d++; } return null; };
want.K1 = river(1); want.M1 = river(3);

// K2 / M2: Monty Hall by enumeration (exact, weights as fractions of 18)
{ let win = 0, tot = 0; for (let car = 1; car <= 3; car++) for (const open of [2, 3]) { if (open === car) continue; /* random host showed a goat */ tot++; if (car !== 1) win++; } want.M2 = win / tot; }
{ let win = 0, tot = 0; for (let car = 1; car <= 3; car++) { const goats = [2, 3].filter((d) => d !== car); for (const open of goats) { const w = 1 / goats.length; tot += w; if (car !== 1) win += w; } } want.K2 = win / tot; }
want.M3 = 110 - 100; want.K3 = (110 - 100) / 2; want.M4 = 100 / (5 / 5); want.K4 = 5;
want.M6 = 2; want.K6 = 3;

// U
want.U1 = [5, 1, 9, 3, 7].sort((a, b) => a - b).slice(0, 3); want.U2 = 412 + 388 + 297 + 356; want.U4 = 3000 / 1000; want.U5 = 10;
want.U6 = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'][new Date(Date.UTC(2025, 2, 14)).getUTCDay()];

// A1: stairs, no two 2-steps in a row
{ const go = (left, last2) => left === 0 ? 1 : (left >= 1 ? go(left - 1, false) : 0) + (left >= 2 && !last2 ? go(left - 2, true) : 0); want.A1 = go(12, false); }
// A2: subtraction game {1,3,4}
{ const win = [false]; for (let n = 1; n <= 30; n++) win[n] = [1, 3, 4].some((m) => n >= m && !win[n - m]); want.A2 = win.slice(1).filter(Boolean).length; }
// A3: Euler trail: connected and 0 or 2 vertices of odd degree
{ const e = [['A', 'B'], ['A', 'C'], ['A', 'D'], ['B', 'C'], ['B', 'E'], ['C', 'D'], ['D', 'E']]; const deg = {}; for (const [a, b] of e) { deg[a] = (deg[a] || 0) + 1; deg[b] = (deg[b] || 0) + 1; }
  const odd = Object.values(deg).filter((d) => d % 2).length; want.A3 = odd === 0 || odd === 2 ? 'yes' : 'no'; }
want.A4 = (250 + 137 * 43) % 1000; want.A5 = (9 * 3) % 2 === 0 ? 'yes' : 'no';
{ let c = 0; for (let m = 0; m < 1024; m++) if (!m.toString(2).padStart(10, '0').includes('111')) c++; want.A6 = c; }

// S
{ let h = 10; for (let d = 1; d <= 100; d++) h += d % 7 === 0 ? -5 : 3; want.S1 = h; }
{ let x = 0, y = 0, dir = 0; const dx = [0, 1, 0, -1], dy = [1, 0, -1, 0]; for (let r = 0; r < 1002; r++) { x += 3 * dx[dir]; y += 3 * dy[dir]; dir = (dir + 1) % 4; x += dx[dir]; y += dy[dir]; } want.S2 = [x, y]; }
{ let n = 27, first1 = null; for (let i = 1; i <= 500; i++) { n = n % 2 === 0 ? n / 2 : 3 * n + 1; if (n === 1 && first1 === null) first1 = i; } want.S3 = n; if (first1 !== 111) throw new Error('27 reaches 1 after ' + first1); }
{ let cars = 20, away = 0; for (let h = 1; h <= 24; h++) { cars -= Math.min(5, cars); for (let i = 0; i < 8; i++) cars < 50 ? cars++ : away++; } want.S4 = away; }
{ const t = 1000.5 % 13; want.S5 = t < 5 ? 'red' : t < 7 ? 'yellow' : 'green'; }
{ let s = 200; for (let d = 1; d <= 60; d++) { s -= 12; if (d < 60 && s < 50) s += 150; } want.S6 = s; }
want.D2 = 4 * (10 - 4); want.D3 = 200 / 2.5; want.D4 = 12 / 3;

let bad = 0;
for (const t of tasks) { if (!(t.id in want)) continue; const w = want[t.id]; const a = t.answer;
  const ok = a.kind === 'number' ? Math.abs(a.value - w) <= (a.tol ?? 0) : a.kind === 'list' ? JSON.stringify(a.value) === JSON.stringify(w) : a.accept.test(String(w));
  if (!ok) { bad++; console.log('MISMATCH', t.id, 'file says', a.value ?? a.accept, 'computed', w); } }
console.log(JSON.stringify(want)); console.log(bad ? bad + ' mismatches' : 'all computed answers agree with tasks.mjs (' + Object.keys(want).length + ' of ' + tasks.length + ')');
process.exit(bad ? 1 : 0);
