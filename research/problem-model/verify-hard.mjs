// Brute force for the answers of tasks-hard.mjs. Prints what it computes;
// with --check it compares with the file and fails on a difference.
import { hardTasks, expenses, logLines, bigGraph } from './tasks-hard.mjs';
const want = {};

// M7: river, only goat+cabbage is bad, boat takes one item
{ const items = ['w', 'g', 'c']; const bad = (s) => s.has('g') && s.has('c'); const key = (l, s) => [...l].sort().join('') + s;
  const seen = new Set([key(new Set(items), 'L')]); let fr = [[new Set(items), 'L']], d = 0, ans = null;
  while (fr.length && ans === null) { const nx = []; for (const [left, side] of fr) { if (left.size === 0 && side === 'R') { ans = d; break; }
      const here = side === 'L' ? [...left] : items.filter((i) => !left.has(i));
      for (const take of [[], ...here.map((h) => [h])]) { const nl = new Set(left); for (const t of take) side === 'L' ? nl.delete(t) : nl.add(t); const ns = side === 'L' ? 'R' : 'L';
        const alone = ns === 'R' ? nl : new Set(items.filter((i) => !nl.has(i))); if (bad(alone)) continue; const k = key(nl, ns); if (!seen.has(k)) { seen.add(k); nx.push([nl, ns]); } } } fr = nx; d++; } want.M7 = ans; }
// M8: four doors, exact enumeration with weights
{ let win = 0, tot = 0; for (let car = 1; car <= 4; car++) { const goats = [2, 3, 4].filter((d) => d !== car); for (const open of goats) { const rest = [2, 3, 4].filter((d) => d !== open); for (const pick of rest) { const w = (1 / 4) * (1 / goats.length) * (1 / rest.length); tot += w; if (pick === car) win += w; } } } want.M8 = win / tot; }
// M9: circle, 1 leaves first, then every second
{ let ring = Array.from({ length: 100 }, (_, i) => i + 1), i = 0; while (ring.length > 1) { ring.splice(i, 1); i = (i + 1) % ring.length; } want.M9 = ring[0]; }
// M10: Hanoi, moves only between neighbouring pegs: breadth-first search over states
{ const start = '000', goal = '222'; const seen = new Map([[start, 0]]); let fr = [start];
  while (fr.length && !seen.has(goal)) { const nx = []; for (const s of fr) { const pos = [...s].map(Number); // pos[d] = peg of disc d, d = 0 smallest
      for (let d = 0; d < 3; d++) { if (pos.slice(0, d).includes(pos[d])) continue; // a smaller disc lies on it
        for (const to of [pos[d] - 1, pos[d] + 1]) { if (to < 0 || to > 2 || pos.slice(0, d).includes(to)) continue; const np = [...pos]; np[d] = to; const k = np.join(''); if (!seen.has(k)) { seen.set(k, seen.get(s) + 1); nx.push(k); } } } } fr = nx; } want.M10 = seen.get(goal); }
// M11: bridge and torch, up to three at a time: Dijkstra over (set on near side, torch side)
{ const t = [1, 2, 5, 10]; const best = new Map(); const pq = [[0, 15, 0]]; let ans = null;
  while (pq.length) { pq.sort((a, b) => a[0] - b[0]); const [c, near, side] = pq.shift(); const k = near + ',' + side; if (best.has(k)) continue; best.set(k, c); if (near === 0) { ans = c; break; }
    const pool = [0, 1, 2, 3].filter((i) => side === 0 ? (near >> i) & 1 : !((near >> i) & 1));
    for (let m = 1; m < 16; m++) { const grp = [0, 1, 2, 3].filter((i) => (m >> i) & 1); if (grp.length > 3 || !grp.every((i) => pool.includes(i))) continue;
      let nn = near; for (const i of grp) nn = side === 0 ? nn & ~(1 << i) : nn | (1 << i); pq.push([c + Math.max(...grp.map((i) => t[i])), nn, 1 - side]); } } want.M11 = ans; }
// M12: 6x6 without the two top corners: exact cover by dominoes, backtracking
{ const N = 6; const free = Array.from({ length: N }, () => Array(N).fill(true)); free[0][0] = false; free[0][N - 1] = false;
  const solve = () => { for (let r = 0; r < N; r++) for (let c = 0; c < N; c++) if (free[r][c]) { for (const [dr, dc] of [[0, 1], [1, 0]]) { const r2 = r + dr, c2 = c + dc; if (r2 < N && c2 < N && free[r2][c2]) { free[r][c] = free[r2][c2] = false; if (solve()) return true; free[r][c] = free[r2][c2] = true; } } return false; } return true; };
  want.M12 = solve() ? 'yes' : 'no'; }

want.U7 = expenses.reduce((s, [, v]) => s + v, 0);
{ const xs = [4, 8, 6, 10, 2], n = 4; let total = 0; for (let i = 1; i < n; i++) total += xs[i]; want.U8 = Math.floor(total / n); }
want.U9 = logLines.filter((l) => l.startsWith('ERROR')).length;
want.U10 = 3 + 1;
{ let day = new Date(Date.UTC(2025, 1, 5)), n = 0; if (day.getUTCDay() !== 3) throw new Error('5 Feb 2025 is not a Wednesday'); for (;;) { const wd = day.getUTCDay(); if (wd >= 1 && wd <= 5) n++; if (n === 10) break; day = new Date(day.getTime() + 864e5); } want.U11 = day.getUTCDate(); }

{ const go = (left, last) => left === 0 ? 1 : [1, 2, 3].filter((s) => s !== last && s <= left).reduce((a, s) => a + go(left - s, s), 0); want.A7 = go(15, 0); }
{ const win = [false, false]; for (let n = 2; n <= 60; n++) win[n] = [2, 5, 7].some((m) => n >= m && !win[n - m]); want.A8 = win.slice(1).filter(Boolean).length; }
{ let c = 0; for (let m = 0; m < 65536; m++) if (!m.toString(2).padStart(16, '0').includes('101')) c++; want.A9 = c; }
{ const deg = {}; for (const [a, b] of bigGraph) { deg[a] = (deg[a] || 0) + 1; deg[b] = (deg[b] || 0) + 1; } const allEven = Object.values(deg).every((d) => d % 2 === 0);
  const adj = {}; for (const [a, b] of bigGraph) { (adj[a] ??= []).push(b); (adj[b] ??= []).push(a); } const seen = new Set(['A']); const st = ['A']; while (st.length) for (const y of adj[st.pop()]) if (!seen.has(y)) { seen.add(y); st.push(y); }
  want.A10 = allEven && seen.size === Object.keys(deg).length ? 'yes' : 'no'; want._A10deg = deg; }
{ const go = (left, last1) => left === 0 ? 1 : (!last1 ? go(left - 1, true) : 0) + (left >= 2 ? go(left - 2, false) : 0); want.A11 = go(14, false); }

{ let b = 0; for (let d = 1; d <= 365; d++) { b += d % 7 === 0 ? -50 : 20; if (d % 30 === 0) b += 100; } want.S7 = b; }
{ let x = 0, y = 0, dir = 0; const dx = [0, 1, 0, -1], dy = [1, 0, -1, 0]; const mod = (v) => ((v % 7) + 7) % 7; for (let r = 0; r < 2026; r++) { x = mod(x + 2 * dx[dir]); y = mod(y + 2 * dy[dir]); dir = (dir + 1) % 4; x = mod(x + 3 * dx[dir]); y = mod(y + 3 * dy[dir]); } want.S8 = [x, y]; }
{ let n = 7; const trace = [7]; for (let i = 1; i <= 1000000; i++) { n = n % 3 === 0 ? n / 3 : n % 2 === 0 ? n + 5 : n + 7; if (i <= 30) trace.push(n); } want.S9 = n; want._S9trace = trace.join(' '); }
{ let v = 10, lost = 0; for (let m = 1; m <= 120; m++) { v += 7; if (v > 100) { lost += v - 100; v = 100; } if (v > 30) v -= 4; } want.S10 = lost; }
{ let c = 0; for (let t = 0; t <= 3600; t++) if (t % 6 === 0 && t % 10 === 0) c++; want.S11 = c; }
{ let sols = []; for (let a = 0; a <= 12; a++) for (let b = 0; b <= 8; b++) if (3 * a + 5 * b === 31) sols.push(a + b); want._L8 = sols; sols = []; for (let a = 0; a <= 12; a++) for (let b = 0; b <= 8; b++) if (3 * a + 5 * b === 14) sols.push(a + b); want.D8 = sols.length === 1 ? sols[0] : sols; }
want.D6 = 2; want.D7 = Math.sqrt(149); want.D9 = 20; want.D10 = 0.3 * 0.4;
// L7: SSA with a = 7 opposite 30 degrees, b = 10: two triangles iff b*sin(A) < a < b
want._L7two = 10 * Math.sin(Math.PI / 6) < 7 && 7 < 10;

console.log(JSON.stringify(want, null, 0));
if (process.argv.includes('--check')) { let bad = 0;
  for (const t of hardTasks) { if (!(t.id in want)) continue; const w = want[t.id], a = t.answer;
    const ok = a.kind === 'number' ? a.value !== null && Math.abs(a.value - w) <= (a.tol ?? 1e-9) : a.kind === 'list' ? JSON.stringify(a.value) === JSON.stringify(w) : a.accept !== null && a.accept.test(String(w));
    if (!ok) { bad++; console.log('MISMATCH', t.id, 'file', a.value ?? String(a.accept), 'computed', w); } }
  console.log(bad ? bad + ' mismatches' : 'all computed answers of the hard block agree'); process.exit(bad ? 1 : 0); }
