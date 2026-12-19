// Particle field: soft points that drift as mist, gather into turning objects and move from one
// object straight into the next.
// Plain WebGL 1, no library. `run(canvas, o)` returns a function that stops it.
// o: { n, mist, rest, scale, cx, cy, sources, pick, once, done, tick, mark, name, meter, code, bend }
//    pick   names of the built-in objects to show, in that order (gears, cube, sphere, frames,
//           axiom); left out, the first four
//    once   the last object stays and `done()` is called once it has stood for `rest`
//    tick   called every frame with the object's text as compiled and the seconds since it began
// The function returned stops the field. It also carries: `set(text)` reads a new text for the
// object shown (a text that does not read leaves the object standing as a sketch and is
// returned with its last line saying why); `go(i)` shows object i; `hold(yes)` keeps the
// object shown; `pause(yes)` stops drawing; `toApp(rects, then)` sends the points to the
// outlines of rectangles given in CSS pixels of the canvas, then calls `then`; `tint(yes)`
// gives the water a hue (it is gray without).
// A point of an object is dust first, then part of a loose, dim sketch from the line that
// defines the first word it comes through, and firm and bright from the line that names it;
// what has just become firm glows and the glow dies away. The pointer pushes points aside and
// bends the picture a little around it; the whole is seen as through moving water.
//    n      count of points          mist   share that stays mist
//    rest   seconds an object stands once it is built (4.5)
//    scale  size of the objects      cx, cy centre of the objects in clip space
//    sources  the objects, each `{ text, tilt, spin }` with `text` in Axiom; see `compile`
//           below. Left out, the four built in are used
//    mark, name  selectors of the mark and of the name under it. The mark is drawn here as a
//           slab of clear glass that sways slowly: the points show through it, larger and
//           brighter, bent at its edges. It replaces the flat mark on the page. The picture
//           behind the mark and the name also bends a little (optional)
//    bend   how far that is, as a share of the mark's height (0.03)
//    meter  selector of the element that shows how far the object is built through `--p`,
//           from 0 to 1 (optional)
//    code, file, path  selectors for the object's text as it is written, for the name of that
//           text and for what is being built right now (optional); `app` goes before the name
function run(canvas, o) {
  const gl = canvas.getContext('webgl', { antialias: false, alpha: false });
  if (!gl) return () => {};
  const N = o.n, M = Math.floor(N * o.mist), K = N - M, TAU = Math.PI * 2, S = o.scale;
  const pos = new Float32Array(N * 3), vel = new Float32Array(N * 3), tl = new Float32Array(N * 3);
  const att = new Float32Array(N * 2), grp = new Uint8Array(N), wait = new Float32Array(N), glow = new Float32Array(N), DIM = 0.16;
  // `sk` counts down to the moment a point joins the sketch, `wait` to the moment it is firm;
  // `lit` is the glow of what is new, from 1 down to 0.
  const sk = new Float32Array(N), lit = new Float32Array(N), SKETCH = 0.4;
  let sd = 7;
  const rnd = () => { sd = (Math.imul(sd, 1664525) + 1013904223) >>> 0; return sd / 4294967296; };
  const BX = 3.0, BY = 1.7, BZ0 = -2.4, BZ1 = 1.2;

  // Even but not regular: many candidates are thrown on a surface by chance, and one is kept only
  // if no kept point is nearer than d. Chance alone leaves clumps and holes, a lattice shows its
  // rows; this leaves neither. Edges come first, with points closer together, so they read stronger.
  const HN = 1 << 19, head = new Int32Array(HN), cap = Math.ceil(K * 1.25) + 64, nxt = new Int32Array(cap), P = new Float32Array(cap * 4), PT = new Uint8Array(cap);
  let d = 0.02, cnt = 0;
  const put = (x, y, z, g, rad, pt) => {
    if (cnt >= cap) return;
    const hx = x + g * 9, q = 1 / d, ix = Math.floor(hx * q), iy = Math.floor(y * q), iz = Math.floor(z * q), r2 = rad * rad;
    for (let a = -1; a <= 1; a++) for (let b = -1; b <= 1; b++) for (let c = -1; c <= 1; c++) {
      for (let k = head[(((ix + a) * 73856093) ^ ((iy + b) * 19349663) ^ ((iz + c) * 83492791)) & (HN - 1)]; k >= 0; k = nxt[k]) {
        const ex = P[k * 4] + P[k * 4 + 3] * 9 - hx, ey = P[k * 4 + 1] - y, ez = P[k * 4 + 2] - z;
        if (ex * ex + ey * ey + ez * ez < r2) return;
      }
    }
    const h = ((ix * 73856093) ^ (iy * 19349663) ^ (iz * 83492791)) & (HN - 1);
    P[cnt * 4] = x; P[cnt * 4 + 1] = y; P[cnt * 4 + 2] = z; P[cnt * 4 + 3] = g; PT[cnt] = pt; nxt[cnt] = head[h]; head[h] = cnt++;
  };
  const THROWS = 4, EDGE = 0.6;
  // An object is a list of pieces; a piece names its surfaces and edges as jobs, which the cover
  // below works through. A patch is w by h; `map(u, v)` gives the point in space, or nothing
  // where the patch has a hole. A line is `w` long.
  let jobs = [];
  const jp = (w, h, map) => ({ w, h, map, line: false }), jl = (len, map) => ({ w: len, h: 0, map, line: true });
  const jr = (r, f) => jl(TAU * r, (s) => f(Math.cos(s / r) * r, Math.sin(s / r) * r));
  const rad = (deg) => deg * Math.PI / 180;
  // The outline of a gear wheel with T teeth of size m: its length, the point at a distance
  // along it, and how far it reaches in a direction.
  const cogCurve = (T, m) => {
    const rp = m * T / 2, ra = rp + m, rf = rp - 1.25 * m, pt = TAU / T;
    const R = (th) => { let u = th * T / TAU; u = Math.abs(u - Math.round(u)); return u < 0.13 ? ra : u < 0.27 ? ra + (rf - ra) * (u - 0.13) / 0.14 : rf; };
    const V = [];
    for (let k = 0; k < T; k++) for (const [r, u0, u1] of [[ra, -0.13, 0.13], [rf, 0.27, 0.73]]) {
      const n = Math.max(2, Math.ceil((u1 - u0) * pt * r / 0.008));
      for (let i = 0; i <= n; i++) { const a = (k + u0 + (u1 - u0) * i / n) * pt; V.push([Math.cos(a) * r, Math.sin(a) * r]); }
    }
    const cum = [0];
    for (let i = 0; i < V.length; i++) { const a = V[i], b = V[(i + 1) % V.length]; cum.push(cum[i] + Math.hypot(b[0] - a[0], b[1] - a[1])); }
    const at = (s) => {
      let lo = 0, hi = V.length - 1;
      while (lo < hi) { const mid = (lo + hi + 1) >> 1; if (cum[mid] <= s) lo = mid; else hi = mid - 1; }
      const a = V[lo], b = V[(lo + 1) % V.length], f = (s - cum[lo]) / Math.max(1e-9, cum[lo + 1] - cum[lo]);
      return [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f];
    };
    return { T, m, L: cum[V.length], at, R, ra };
  };
  // How long writing a line of text takes.
  const lineTime = (s) => Math.min(0.36, 0.06 + s.length * 0.009);

  // The objects are not built in code: each is a short text in Axiom, and `compile` works out
  // the pieces from it. The same text is shown on the page while the object forms. What the
  // reader understands, statement by statement (`;` or a new line ends one, `//` starts a remark):
  //   name = value            a number, a set `{a, b}`, a shape; later lines use the name
  //   name(a, b) = value      a word of the text's own: the value is worked out anew, with the
  //                           inputs in place, wherever the word is used. Words build on words,
  //                           down to the ground words listed below
  //   name: Set -> Result     a contract: from here on the word's input must be in that set
  //                           (`{field: Set, field: Set}` for several inputs)
  //   a <-> b at 22           wheel b meshes with wheel a, 22 degrees around it
  //   word(inputs)            a call on its own line, as `turn(wheel, speed)`
  // Values: numbers with + - * /; `a | b` joins two shapes or two sets; `plate \ disc` cuts a
  // round hole; `Set -> word(more)` is `word(element, more)` for every element, joined (a shape
  // on the left gives its pieces one by one); `Point where norm = r` is the sphere of radius r.
  // Ground words. Flat things lie in the plane of x and y, around the middle:
  //   circle(r)  disc(r)  Rect(w, h, z)  cog(teeth, size): the outline of a gear wheel
  //   plate(outline): what the outline encloses      wall(outline, h): the outline drawn out to h
  //   tube(r, h): the wall of a cylinder             rod(axis, u, v, half): a line along an axis
  //   pane(at, axis, half): a square across an axis  split(rect, n): reads pad and rise and cuts
  //   the longer side into n uneven strips, each inset by pad and raised by rise
  //   slant(w, h, lean, thick): a leaning stroke      shift(shape, x, y): moved in the plane
  //   lift(shape, z)  both(shape, z): at z and at -z  tilt(shape, degrees): about x
  //   spin(shape, degrees): about z                   cos, sin: of degrees
  // The object is the last shape that is named. Every piece knows the line that names it first
  // and the words it came through (`path`); pieces come into being one after another, in that
  // order. A text that does not read gives no object and says why in its last line.
  const compile = (src, view) => {
    const lines = src.split('\n'), env = new Map(), syms = new Set(), rules = new Map(), defs = new Map(), named = new Map(), meshes = [], scopes = [], trail = [];
    const head = /^\/\/\s*(\w+)\.axiom/.exec(lines[0]), file = head ? head[1] + '.axiom' : 'object.axiom';
    let at = 0, last = null, toks = [], i = 0, seq = 0;
    const fail = (msg) => { throw new Error(msg); };
    const lex = (s) => {
      const out = [], re = /^(<->|->|\d+\.\d+|\d+|[A-Za-z_]\w*|[=:|\\{}(),<>*\/+-])/; let rest = s.trim();
      while (rest) { const m = re.exec(rest); if (!m) fail('cannot read ' + rest[0]); out.push(m[1]); rest = rest.slice(m[1].length).trim(); }
      return out;
    };
    const shape = (pieces) => ({ pieces });
    const piece = (js, more) => shape([Object.assign({ jobs: js, line: -1, g: 0, seq: seq++, path: trail.slice() }, more)]);
    const num = (v, what) => typeof v === 'number' && v === v ? v : fail(what + ' must be a number');
    const need = (word) => env.has(word) ? num(env.get(word), word) : fail(word + ' is not set');
    const one = (v, key, what) => v && v.pieces && v.pieces.length === 1 && v.pieces[0][key] ? v.pieces[0] : fail(what);
    const same = (a, b) => a === b || (a && b && a.sym !== undefined && a.sym === b.sym);
    const show = (v) => typeof v === 'number' ? String(Math.round(v * 1000) / 1000) : v && v.sym ? v.sym : '';
    const join = (a, b) => a && b && a.pieces && b.pieces ? shape(a.pieces.concat(b.pieces.filter((p) => !a.pieces.includes(p))))
      : a && b && a.set && b.set ? { set: a.set.concat(b.set.filter((v) => !a.set.some((u) => same(u, v)))) } : fail('| needs two shapes or two sets');
    // A shape in another place: the same pieces, so they keep the line and the path they have.
    const moved = (a, f, fresh) => a && a.pieces ? shape(a.pieces.map((p) => ({ line: p.line, g: 0, seq: fresh ? seq++ : p.seq, path: p.path, cog: p.cog,
      jobs: p.jobs.map((j) => Object.assign({}, j, { map: (u, v) => { const q = j.map(u, v); return q && f(q); } })) }))) : fail('this needs a shape');
    const rectPiece = (x0, y0, x1, y1, z) => piece([jp(x1 - x0, y1 - y0, (u, v) => [x0 + u, y0 + v, z]),
      jl(x1 - x0, (s) => [x0 + s, y0, z]), jl(x1 - x0, (s) => [x0 + s, y1, z]), jl(y1 - y0, (s) => [x0, y0 + s, z]), jl(y1 - y0, (s) => [x1, y0 + s, z])], { rect: [x0, y0, x1, y1, z] });
    // A flat piece around the middle that reaches `reach(direction)` far, with round holes.
    const flat = (reach, most, holes, more) => piece([jp(2 * most, 2 * most, (u, v) => { const x = u - most, y = v - most, q = Math.hypot(x, y); return q > reach(Math.atan2(y, x)) || holes.some((h) => q < h) ? null : [x, y, 0]; })]
      .concat(holes.map((h) => jr(h, (x, y) => [x, y, 0]))), Object.assign({ flat: [reach, most, holes] }, more));
    // What an outline of straight sides encloses: flat, or with `thick` a slab with a front,
    // a back and a wall along every side.
    const sided = (pts, thick) => {
      let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9; for (const p of pts) { x0 = Math.min(x0, p[0]); y0 = Math.min(y0, p[1]); x1 = Math.max(x1, p[0]); y1 = Math.max(y1, p[1]); }
      const inside = (x, y) => { let c = false; for (let a = 0, b = pts.length - 1; a < pts.length; b = a++) { const p = pts[a], q = pts[b]; if ((p[1] > y) !== (q[1] > y) && x < (q[0] - p[0]) * (y - p[1]) / (q[1] - p[1]) + p[0]) c = !c; } return c; };
      const js = [];
      for (const z of thick ? [thick / 2, -thick / 2] : [0]) {
        js.push(jp(x1 - x0, y1 - y0, (u, v) => inside(x0 + u, y0 + v) ? [x0 + u, y0 + v, z] : null));
        pts.forEach((p, k) => { const q = pts[(k + 1) % pts.length], len = Math.hypot(q[0] - p[0], q[1] - p[1]); if (len > 1e-6) js.push(jl(len, (t) => [p[0] + (q[0] - p[0]) * t / len, p[1] + (q[1] - p[1]) * t / len, z])); });
      }
      if (thick) pts.forEach((p, k) => { const q = pts[(k + 1) % pts.length], len = Math.hypot(q[0] - p[0], q[1] - p[1]); if (len > 1e-6) js.push(jp(len, thick, (u, v) => [p[0] + (q[0] - p[0]) * u / len, p[1] + (q[1] - p[1]) * u / len, v - thick / 2])); });
      return piece(js);
    };
    const AX = { x: 0, y: 1, z: 2 };
    const axis = (v) => v && AX[v.sym] !== undefined ? AX[v.sym] : fail('an axis must be x, y or z');
    const fns = {
      cos: (d) => Math.cos(rad(num(d, 'the angle'))), sin: (d) => Math.sin(rad(num(d, 'the angle'))),
      circle: (r) => num(r, 'the radius') > 1e-3 ? piece([jr(r, (x, y) => [x, y, 0])]) : fail('a circle needs a radius'),
      disc: (r) => { num(r, 'the radius'); const p = flat(() => r, r, [], { round: r }); p.pieces[0].jobs.push(jr(r, (x, y) => [x, y, 0])); return p; },
      cog: (T, m) => num(T, 'the count of teeth') >= 6 && T === Math.floor(T) ? { cog: cogCurve(T, num(m, 'the size of a tooth')) } : fail('a wheel needs 6 teeth or more'),
      plate: (c) => { const g = (c && c.cog) || fail('plate needs an outline'); return flat(g.R, g.ra, [], { cog: g }); },
      wall: (c, h) => { const g = (c && c.cog) || fail('wall needs an outline'); num(h, 'the height');
        return piece([jp(g.L, h, (u, v) => { const p = g.at(u); return [p[0], p[1], v - h / 2]; }), jl(g.L, (s) => { const p = g.at(s); return [p[0], p[1], h / 2]; }), jl(g.L, (s) => { const p = g.at(s); return [p[0], p[1], -h / 2]; })], { cog: g }); },
      tube: (r, h) => { num(r, 'the radius'); num(h, 'the height'); return piece([jp(TAU * r, h, (u, v) => [Math.cos(u / r) * r, Math.sin(u / r) * r, v - h / 2]), jr(r, (x, y) => [x, y, h / 2]), jr(r, (x, y) => [x, y, -h / 2])]); },
      rod: (a, u, v, half) => { const k = axis(a); num(u, 'a place'); num(v, 'a place'); num(half, 'the half length');
        return piece([jl(2 * half, (s) => { const p = [0, 0, 0]; p[k] = s - half; p[(k + 1) % 3] = u; p[(k + 2) % 3] = v; return p; })]); },
      pane: (off, a, half) => { const k = axis(a); num(off, 'the place'); num(half, 'the half width');
        return piece([jp(2 * half, 2 * half, (u, v) => { const p = [0, 0, 0]; p[k] = off; p[(k + 1) % 3] = u - half; p[(k + 2) % 3] = v - half; return p; })]); },
      sphere: (r) => piece([jp(TAU * num(r, 'the radius'), 2 * r, (u, v) => { const y = v - r, q = Math.sqrt(Math.max(0, r * r - y * y)); return [Math.cos(u / r) * q, y, Math.sin(u / r) * q]; })]),
      lift: (a, z) => { num(z, 'the height'); return moved(a, (q) => [q[0], q[1], q[2] + z]); },
      both: (a, z) => { num(z, 'the height'); return join(moved(a, (q) => [q[0], q[1], q[2] + z]), moved(a, (q) => [q[0], q[1], q[2] - z], true)); },
      tilt: (a, deg) => { const co = Math.cos(rad(num(deg, 'the angle'))), si = Math.sin(rad(deg)); return moved(a, (q) => [q[0], q[1] * co - q[2] * si, q[1] * si + q[2] * co]); },
      spin: (a, deg) => { const co = Math.cos(rad(num(deg, 'the angle'))), si = Math.sin(rad(deg)); return moved(a, (q) => [q[0] * co - q[1] * si, q[0] * si + q[1] * co, q[2]]); },
      // A stroke of the mark: w wide, h high, leaning by `lean` to the right as it rises (to the
      // left if negative), its two tips cut off upright; with a thickness it is a slab.
      slant: (w, h, lean, thick) => { num(w, 'the width'); num(h, 'the height'); num(lean, 'the lean'); if (thick !== undefined) num(thick, 'the thickness');
        const X = (w + Math.abs(lean)) / 2, c = 0.061 * h, m = lean < 0 ? -1 : 1;
        return sided([[-X + w, -h / 2], [-X, -h / 2], [-X, -h / 2 + c], [X - w, h / 2], [X, h / 2], [X, h / 2 - c]].map((p) => [p[0] * m, p[1]]), thick); },
      shift: (a, x, y) => { num(x, 'the way right'); num(y, 'the way up'); return moved(a, (q) => [q[0] + x, q[1] + y, q[2]]); },
      Rect: (w, h, z) => rectPiece(-num(w, 'the width') / 2, -num(h, 'the height') / 2, w / 2, h / 2, z === undefined ? 0 : num(z, 'the depth')),
      split: (a, n) => {
        const [x0, y0, x1, y1, z] = one(a, 'rect', 'split needs one rectangle').rect, pad = need('pad'), rise = need('rise');
        if (num(n, 'the count') < 1 || n !== Math.floor(n)) fail('split needs a whole count');
        const wide = x1 - x0 > y1 - y0, cuts = [], out = []; let sum = 0, acc = 0;
        for (let k = 0; k < n; k++) { cuts.push(0.6 + rnd()); sum += cuts[k]; }
        for (let k = 0; k < n; k++) {
          const f0 = acc / sum, f1 = (acc + cuts[k]) / sum, lo = k ? pad / 2 : 0, hi = k < n - 1 ? pad / 2 : 0; acc += cuts[k];
          out.push(wide ? rectPiece(x0 + pad + (x1 - x0 - 2 * pad) * f0 + lo, y0 + pad, x0 + pad + (x1 - x0 - 2 * pad) * f1 - hi, y1 - pad, z + rise)
            : rectPiece(x0 + pad, y0 + pad + (y1 - y0 - 2 * pad) * f0 + lo, x1 - pad, y0 + pad + (y1 - y0 - 2 * pad) * f1 - hi, z + rise));
        }
        return out.reduce(join);
      },
      turn: (a, w) => { body(a).w = num(w, 'the speed'); },
    };
    // What turns as one: a shape that is meshed or turned gets a middle, a speed and a phase.
    const body = (v) => {
      if (!v || !v.pieces || !v.pieces.length) fail('this needs a wheel');
      if (v.pieces[0].body) return v.pieces[0].body;
      const cg = v.pieces.find((p) => p.cog), b = { c: [0, 0, 0], w: 0, ph: 0, T: cg ? cg.cog.T : 0, m: cg ? cg.cog.m : 0 };
      v.pieces.forEach((p) => { p.body = b; }); return b;
    };
    const peek = () => toks[i], eat = (t) => toks[i] === t ? i++ : fail('expected ' + t + (toks[i] ? ' before ' + toks[i] : ''));
    const call = (word, ins, label) => {
      const rule = rules.get(word), d = defs.get(word);
      if (rule) ins.forEach((v, k) => { const r = rule[k]; if (r && !r.set.some((u) => same(u, v))) fail((show(v) || 'this value') + ' is not in ' + r.name); });
      if (!d && !fns[word]) fail(word + ' is not known');
      if (scopes.length > 40) fail(word + ' goes too deep');
      const keep = [toks, i]; trail.push(label || word);
      try {
        if (!d) return fns[word](...ins);
        if (ins.length !== d.params.length) fail(word + ' takes ' + d.params.length + (d.params.length === 1 ? ' input' : ' inputs'));
        scopes.push(new Map(d.params.map((p, k) => [p, ins[k]]))); toks = d.body; i = 0;
        try { const v = union(); if (i < toks.length) fail('unexpected ' + toks[i]); return v; } finally { scopes.pop(); }
      } finally { trail.pop(); toks = keep[0]; i = keep[1]; }
    };
    const inputs = () => { const out = []; eat('('); if (peek() !== ')') { out.push(union()); while (peek() === ',') { i++; out.push(union()); } } eat(')'); return out; };
    const local = () => scopes.length ? scopes[scopes.length - 1] : null;
    const bound = (n) => (local() && local().has(n)) || env.has(n);
    const prim = () => {
      const t = toks[i++];
      if (t === undefined) fail('the line ends too early');
      if (/^\d/.test(t)) return parseFloat(t);
      if (t === '-') return -num(prim(), 'what follows -');
      if (t === '(') { const v = union(); eat(')'); return v; }
      if (t === '{') {
        // A word in a set that names nothing yet is a name of its own, as x in {x, y, z}.
        const set = [];
        if (peek() !== '}') for (;;) {
          const n = peek();
          if (n !== undefined && /^[A-Za-z_]/.test(n) && (toks[i + 1] === ',' || toks[i + 1] === '}') && !bound(n)) { i++; syms.add(n); set.push({ sym: n }); } else set.push(union());
          if (peek() !== ',') break; i++;
        }
        eat('}'); return { set };
      }
      if (!/^[A-Za-z_]/.test(t)) fail('unexpected ' + t);
      if (t === 'Point' && peek() === 'where') { i++; eat('norm'); eat('='); trail.push('sphere'); try { return fns.sphere(prim()); } finally { trail.pop(); } }
      if (peek() === '(') return call(t, inputs());
      return local() && local().has(t) ? local().get(t) : env.has(t) ? env.get(t) : syms.has(t) ? { sym: t } : fail(t + ' is not known');
    };
    const times = () => { let a = prim(); while (peek() === '*' || peek() === '/') { const op = toks[i++], b = prim(); a = op === '*' ? num(a, 'what stands before *') * num(b, 'what follows *') : num(a, 'what stands before /') / num(b, 'what follows /'); } return a; };
    const plus = () => { let a = times(); while (peek() === '+' || peek() === '-') { const op = toks[i++], b = times(); a = op === '+' ? num(a, 'what stands before +') + num(b, 'what follows +') : num(a, 'what stands before -') - num(b, 'what follows -'); } return a; };
    const mapped = () => {
      let a = plus();
      while (peek() === '->') {
        i++; const word = toks[i++], more = peek() === '(' ? inputs() : [];
        const els = a && a.set ? a.set : a && a.pieces ? a.pieces.map((p) => shape([p])) : fail('-> needs a set or a shape on its left');
        if (!els.length) fail('-> needs something on its left');
        a = els.map((el) => call(word, [el].concat(more), show(el) ? word + ' ' + show(el) : word)).reduce(join);
      }
      return a;
    };
    const minus = (a, b) => { const p = one(a, 'flat', '\\ needs a plate or a disc on its left'), q = one(b, 'round', '\\ needs a disc on its right'); return flat(p.flat[0], p.flat[1], p.flat[2].concat([q.round]), { cog: p.cog, round: p.round, rim: true }); };
    const union = () => { let a = mapped(); while (peek() === '|' || peek() === '\\') { const op = toks[i++], b = mapped(); a = op === '|' ? join(a, b) : minus(a, b); } return a; };
    // A type in a contract: a set written out, or a name; only a name that stands for a set binds.
    const kind = () => {
      if (peek() === '{') { const d = prim(); d.name = 'the set'; return d; }
      const n = toks[i++], v = env.get(n); return v && v.set ? { set: v.set, name: n } : null;
    };
    const statement = () => {
      const word = toks[0]; trail.length = 0;
      if (toks[1] === ':') {
        i = 2; let rule;
        if (peek() === '{' && toks[i + 2] === ':') { i++; rule = []; for (;;) { i += 2; rule.push(kind()); if (peek() !== ',') break; i++; } eat('}'); }
        else rule = [kind()];
        eat('->'); rules.set(word, rule); return;
      }
      const close = toks.indexOf(')');
      if (toks[1] === '(' && close > 0 && toks[close + 1] === '=' && toks.slice(2, close).every((q, k) => k % 2 ? q === ',' : /^[A-Za-z_]/.test(q))) {
        if (!named.has(word)) named.set(word, at);
        defs.set(word, { params: toks.slice(2, close).filter((q) => q !== ','), body: toks.slice(close + 2) }); return;
      }
      if (toks[1] === '=') {
        i = 2; trail.push(word); const v = union(); if (i < toks.length) fail('unexpected ' + toks[i]); if (v === undefined) fail('nothing to name');
        env.set(word, v); if (!named.has(word)) named.set(word, at); if (v.pieces) { v.pieces.forEach((p) => { if (p.line < 0) p.line = at; }); last = v; }
        return;
      }
      if (toks[1] === '<->') {
        const a = body(env.get(word)), b = body(env.get(toks[2])); if (!a.T || !b.T) fail('only wheels mesh');
        i = 3; eat('at'); const deg = num(union(), 'the angle'); if (i < toks.length) fail('unexpected ' + toks[i]);
        meshes.push([a, b, rad(deg)]); return;
      }
      i = 0; union(); if (i < toks.length) fail('unexpected ' + toks[i]);
    };
    const groups = [{ c: [0, 0, 0], w: view.spin || 0, ph: 0 }];
    let pieces = [], shown = lines;
    try {
      lines.forEach((ln, n) => { at = n; const c = ln.indexOf('//'); (c >= 0 ? ln.slice(0, c) : ln).split(';').forEach((st) => { toks = lex(st); if (toks.length) statement(); }); });
      rules.forEach((r, word) => { if (!defs.has(word) && !fns[word]) fail(word + ' has a contract but is not known'); });
      if (!last) fail('no shape is named');
      // Meshing: the second wheel sits where the pitch circles touch, turns the other way by the
      // ratio of the teeth, and stands so that a gap meets the tooth that points at it.
      for (const [a, b, ang] of meshes) {
        const dist = (a.T * a.m + b.T * b.m) / 2;
        b.c = [a.c[0] + Math.cos(ang) * dist, a.c[1] + Math.sin(ang) * dist, 0]; b.w = -a.w * a.T / b.T;
        b.ph = ang + Math.PI - (0.5 - (ang - a.ph) * a.T / TAU) * TAU / b.T;
      }
      pieces = last.pieces.slice().sort((a, b) => a.line - b.line || a.seq - b.seq);
      // The line a piece is first sketched at: where the earliest word on its way is defined.
      for (const p of pieces) { p.first = p.line; for (const w of p.path) { const n = named.get(String(w).split(' ')[0]); if (n !== undefined && n < p.first) p.first = n; } }
    } catch (e) {
      shown = lines.slice(0, at + 1).concat(['// line ' + (at + 1) + ': ' + e.message]);
    }
    // The steps, in order: pieces with the same line and number form together. Then the clock:
    // a line is written, then its pieces form one after another, then the next line starts.
    const steps = [], bodies = [];
    for (const p of pieces) {
      const prev = steps[steps.length - 1];
      if (!prev || prev.line !== p.line || prev.seq !== p.seq) steps.push({ line: p.line, seq: p.seq, path: p.path, first: p.first, due: 0, sketch: 0 });
      p.step = steps.length - 1;
      if (p.body) { if (!bodies.includes(p.body)) { bodies.push(p.body); groups.push(p.body); } p.g = 1 + bodies.indexOf(p.body); }
    }
    const startOf = []; let clock = 0.5;
    shown.forEach((s, n) => {
      startOf[n] = clock; clock += lineTime(s) + 0.12;
      const mine = steps.filter((st) => st.line === n), gap = Math.min(0.85, Math.max(0.24, 2.8 / Math.max(1, mine.length)));
      mine.forEach((st) => { st.due = clock; clock += gap; });
    });
    steps.forEach((st) => { st.sketch = Math.min(st.due, startOf[st.first] + lineTime(shown[st.first]) * 0.7); });
    return { file, groups, tilt: view.tilt, pieces, lines: shown, startOf, steps, built: clock, error: pieces.length ? '' : shown[shown.length - 1] };
  };
  // The four objects. `tilt` and `spin` are how an object is shown, not what it is.
  const SOURCES = o.sources || [
    { tilt: (t) => [-0.5, 0.3 * Math.sin(t * 0.2)], text: ['// gears.axiom', 'pitch = 0.085; thick = 0.16; half = thick / 2', 'Teeth = {9, 12, 18}', 'bore(n) = 0.235 * pitch * n',
      'outline(n) = cog(n, pitch)', 'hub(n) = tube(bore(n), thick)', 'rim(n) = wall(outline(n), thick)', 'face(n) = plate(outline(n)) \\ disc(bore(n))', 'sides(n) = both(face(n), half)',
      'gear: Teeth -> Solid', 'gear(n) = hub(n) | rim(n) | sides(n)', 'drive = gear(18)', 'idler = gear(9)', 'output = gear(12)', 'drive <-> idler at 22', 'drive <-> output at 206',
      'turn(drive, 0.3)', 'Gears = drive | idler | output'] },
    { tilt: (t) => [0.95, 0.25 * t], spin: 0.25, text: ['// cube.axiom', 'h = 0.62', 'Axis = {x, y, z}', 'Side = {-h, h}', 'edge: {side: Side, axis: Axis} -> Lines',
      'edge(s, a) = rod(a, s, -h, h) | rod(a, s, h, h)', 'edges(a) = Side -> edge(a)', 'faces(a) = Side -> pane(a, h)', 'frame = Axis -> edges', 'skin = Axis -> faces', 'Cube = frame | skin'] },
    { tilt: (t) => [0.42 - Math.PI / 2, 0.28 * t], text: ['// sphere.axiom', 'r = 0.78', 'Latitude = {-60, -30, 0, 30, 60}', 'Longitude = {0, 45, 90, 135}', 'parallel: Latitude -> Circle',
      'parallel(a) = lift(circle(r * cos(a)), r * sin(a))', 'meridian: Longitude -> Circle', 'meridian(a) = spin(tilt(circle(r), 90), a)', 'lats = Latitude -> parallel', 'longs = Longitude -> meridian',
      'skin = Point where norm = r', 'ring = tilt(disc(1.34) \\ disc(1.10), 8)', 'Sphere = lats | longs | skin | ring'] },
    { tilt: (t) => [-0.42, 0.5 * Math.sin(t * 0.3)], text: ['// frames.axiom', 'pad = 0.07; rise = 0.16', 'split: {rect: Rect, parts: {2, 3}' + '} -> List(Rect)', 'root = Rect(2.5, 1.44, -0.24)',
      'thirds = split(root, 3)', 'halves = thirds -> split(2)', 'leaves = halves -> split(2)', 'Frames = root | thirds | halves | leaves'] },
    { tilt: (t) => [0.1 * Math.sin(t * 0.33 + 1) - 0.08, 0.5 * Math.sin(t * 0.4)], text: ['// axiom.axiom', 'h = 1.1; w = 0.37; lean = 0.63; thick = 0.14', 'Way = {-1, 1}', 'stroke: Way -> Slab',
      'stroke(way) = shift(slant(w, h, lean * way, thick), -0.08 * way, 0)', 'rise = stroke(1)', 'bar = shift(slant(0.49, 0.17, 0, thick), 0, -0.265)', 'fall = lift(stroke(-1), thick)', 'Axiom = rise | bar | fall'] },
  ].filter((q, k) => o.sources || (o.pick ? o.pick.includes(/(\w+)\.axiom/.exec(q.text[0])[1]) : k < 4));
  if (o.pick && !o.sources) SOURCES.sort((a, b) => o.pick.indexOf(/(\w+)\.axiom/.exec(a.text[0])[1]) - o.pick.indexOf(/(\w+)\.axiom/.exec(b.text[0])[1]));
  const shapes = SOURCES.map((q) => compile(Array.isArray(q.text) ? q.text.join('\n') : q.text, q));

  // The cover of an object for the points at hand: the distance that uses them all, but never
  // closer than `tight`; points left over stay mist. The order is shuffled so that a point's place
  // in one object says nothing about its place in the next.
  // Throwing takes a moment, so it runs in slices between frames; only the first object is
  // covered at once.
  const tight = 0.0075 / S, FILL = 0.62, covers = [];
  let job = null;
  const FAR = 1.4;
  const begin = (i) => {
    jobs = [];
    for (const p of shapes[i].pieces) for (const j of p.jobs) jobs.push({ w: j.w, h: j.h, map: j.map, line: j.line, g: p.g, part: p.step });
    if (!jobs.length) { covers[i] = { p: new Float32Array(0), g: new Uint8Array(0), t: new Uint8Array(0), n: 0, k: 1 }; job = null; return; }
    let area = 0, edge = 0;
    for (const q of jobs) {
      if (q.line) { edge += q.w; continue; }
      let ok = 0; for (let k = 0; k < 256; k++) if (q.map(rnd() * q.w, rnd() * q.h)) ok++;
      area += q.w * q.h * ok / 256;
    }
    const a = FILL * area, b = edge / EDGE;
    d = Math.max(tight, 2 * a / (-b + Math.sqrt(b * b + 4 * a * K * 0.97)));
    job = { i, jobs, at: 0, left: -1, pass: 0 };
    head.fill(-1); cnt = 0;
    for (const q of jobs) if (q.line) {
      const n = Math.max(1, Math.round(q.w / (EDGE * d)));
      for (let k = 0; k < n; k++) { const p = q.map((k + 0.15 + 0.7 * rnd()) / n * q.w); put(p[0], p[1], p[2], q.g, d * 0.25, q.part); }
    }
  };
  const work = (ms, until) => {
    const end = performance.now() + ms;
    while (job) {
      if (job.at >= job.jobs.length) {
        if (job.pass === 0 && d > tight && (cnt < K * 0.93 || cnt > K * 1.01)) {
          // Missed the count: once more with the distance that fits.
          d = Math.max(tight, d * Math.sqrt(cnt / (K * 0.97))); job.at = 0; job.left = -1; job.pass = 1; head.fill(-1); cnt = 0;
          for (const q of job.jobs) if (q.line) {
            const n = Math.max(1, Math.round(q.w / (EDGE * d)));
            for (let k = 0; k < n; k++) { const p = q.map((k + 0.15 + 0.7 * rnd()) / n * q.w); put(p[0], p[1], p[2], q.g, d * 0.25, q.part); }
          }
          continue;
        }
        const idx = new Uint32Array(cnt);
        for (let i = 0; i < cnt; i++) idx[i] = i;
        for (let i = cnt - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)), y = idx[i]; idx[i] = idx[j]; idx[j] = y; }
        const n = Math.min(cnt, K), p = new Float32Array(n * 3), g = new Uint8Array(n), pt = new Uint8Array(n);
        // An object that reaches further than FAR from the middle is drawn smaller, so it stays in view.
        let far = 0; for (let i = 0; i < cnt; i++) { const j = i * 4; far = Math.max(far, P[j] * P[j] + P[j + 1] * P[j + 1] + P[j + 2] * P[j + 2]); }
        const k = Math.min(1, FAR / Math.sqrt(far || 1)), kS = S * k;
        for (let i = 0; i < n; i++) { const j = idx[i] * 4; p[i * 3] = P[j] * kS; p[i * 3 + 1] = P[j + 1] * kS; p[i * 3 + 2] = P[j + 2] * kS; g[i] = P[j + 3]; pt[i] = PT[idx[i]]; }
        covers[job.i] = { p, g, n, t: pt, k }; job = null;
        const job_done = (u) => (u !== undefined && covers[u] ? u : NaN);
        const next = shapes.findIndex((s, i) => !covers[i]);
        if (until === job_done(until) || performance.now() > end) return;
        if (next >= 0) begin(next);
        continue;
      }
      const q = job.jobs[job.at];
      if (q.line) { job.at++; continue; }
      if (job.left < 0) job.left = Math.ceil(THROWS * q.w * q.h / (d * d));
      for (let k = Math.min(job.left, 3000); k > 0; k--) { const p = q.map(rnd() * q.w, rnd() * q.h); if (p) put(p[0], p[1], p[2], q.g, d, q.part); }
      job.left -= 3000;
      if (job.left <= 0) { job.at++; job.left = -1; }
      if (performance.now() > end) return;
    }
  };
  const ready = (i) => { while (!covers[i]) { if (!job) begin(i); work(1e9, i); } return covers[i]; };
  // A point of the object is dim dust, adrift, until the step it belongs to comes; then it
  // lights up and goes to its place. Points the object has no use for stay dust.
  let cur = 0, G = shapes[0].groups, built = 0, stale = false;
  const take = (first) => {
    const cv = ready(cur), sh = shapes[cur]; G = sh.groups; built = sh.built;
    for (let k = 0; k < K; k++) {
      const i = M + k, j = i * 3;
      att[i * 2 + 1] = glow[i] * DIM;
      if (k < cv.n) {
        tl[j] = cv.p[k * 3]; tl[j + 1] = cv.p[k * 3 + 1]; tl[j + 2] = cv.p[k * 3 + 2]; grp[i] = cv.g[k]; wait[i] = sh.steps[cv.t[k]].due + rnd() * 0.3; sk[i] = sh.steps[cv.t[k]].sketch + rnd() * 0.45; lit[i] = 0;
        if (!first) { vel[j] += (rnd() - 0.5) * 0.5; vel[j + 1] += (rnd() - 0.5) * 0.5; vel[j + 2] += (rnd() - 0.5) * 0.5; }
      } else wait[i] = 1e9;
    }
    stale = true;
  };

  // The start: mist by chance, but one point per cell of a grid that fills the box.
  const cell = Math.cbrt(2 * BX * 2 * BY * (BZ1 - BZ0) / Math.max(1, M));
  const gx = Math.max(1, Math.floor(2 * BX / cell)), gy = Math.max(1, Math.floor(2 * BY / cell)), gz = Math.max(1, Math.floor((BZ1 - BZ0) / cell));
  for (let i = 0; i < N; i++) {
    const j = i * 3;
    if (i < gx * gy * gz && i < M) {
      const a = i % gx, b = Math.floor(i / gx) % gy, c = Math.floor(i / (gx * gy));
      pos[j] = -BX + (a + rnd()) / gx * 2 * BX; pos[j + 1] = -BY + (b + rnd()) / gy * 2 * BY; pos[j + 2] = BZ0 + (c + rnd()) / gz * (BZ1 - BZ0);
    } else { pos[j] = (rnd() * 2 - 1) * BX; pos[j + 1] = (rnd() * 2 - 1) * BY; pos[j + 2] = BZ0 + rnd() * (BZ1 - BZ0); }
    if (i < M) { const z = rnd(), big = 0.15 + 2.6 * z * z * z * z; att[i * 2] = big; att[i * 2 + 1] = 0.06 + 0.3 / (1 + 2.2 * big) * (0.6 + 0.8 * rnd()); }
    else { const big = rnd() > 0.88 ? 0.9 * rnd() : 0; att[i * 2] = 0.22 + rnd() * 0.3 + big; att[i * 2 + 1] = (0.3 + rnd() * 0.3) / (1 + 1.2 * big); }
    glow[i] = att[i * 2 + 1];
  }
  take(true);

  const sh = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
  const prog = (vs, fs, names) => {
    const p = gl.createProgram(); gl.attachShader(p, sh(gl.VERTEX_SHADER, vs)); gl.attachShader(p, sh(gl.FRAGMENT_SHADER, fs));
    names.forEach((n, i) => gl.bindAttribLocation(p, i, n)); gl.linkProgram(p);
    return gl.getProgramParameter(p, gl.LINK_STATUS) ? p : null;
  };
  const HI = '#ifdef GL_FRAGMENT_PRECISION_HIGH\nprecision highp float;\n#else\nprecision mediump float;\n#endif\n';
  // Points as flakes: a bright core in a wide faint glow, added up. Each has a number of its own
  // (`sd`) that makes it sharp or fluffy and lets its light breathe. `z` is size, light and time;
  // `e` scales the light, see the trail below.
  const pr = prog(`
attribute vec3 p; attribute vec2 s; uniform vec2 r; uniform vec2 c; uniform float q; uniform vec3 z; varying float a; varying float k;
void main(){ float w=4.-p.z; vec2 n=p.xy*3.2/w; n.x*=r.y/r.x; gl_Position=vec4(n+c,0.,1.);
  float sd=fract(s.x*91.7+s.y*37.3); k=mix(9.,3.2,sd*sd);
  gl_PointSize=clamp((3.+5.4*s.x)*q*4./w*z.x,3.,220.);
  a=s.y*z.y*smoothstep(7.,3.,w)*sqrt(k/9.)*(.9+.15*sin(z.z*(.3+sd)+sd*40.)); }`, HI + `
varying float a; varying float k; uniform float e;
void main(){ float d=min(1.,length(gl_PointCoord-.5)*2.); float f=exp(-k*d*d)*(1.-smoothstep(.8,1.,d))+.16*(1.-d)*(1.-d); gl_FragColor=vec4(vec3(a*f*e),1.); }`, ['p', 's']);
  // One triangle over the whole picture, for fading the trail and for showing it.
  const VS = 'attribute vec2 p; varying vec2 uv; void main(){ uv=p*.5+.5; gl_Position=vec4(p,0.,1.); }';
  const fade = prog(VS, HI + 'uniform float e; varying vec2 uv; void main(){ gl_FragColor=vec4(0.,0.,0.,e); }', ['p']);
  // The picture seen through the mark. `mp` is high where the mark and the name stand and falls
  // off softly around them; a ray is bent a little up that slope. The mark itself is a slab of
  // clear glass: `bd` holds, for the square `br` around it, which way its surface faces and how
  // close to an edge a spot is. Light passes through; it is bent by the facing (`k.y` pixels at
  // most), so the flat front only shifts what is behind it and the edges bend it hard; seen
  // through the front the picture is clearly larger and brighter, as through a lens. The glass
  // lays a white veil over what is behind it, lighter toward its top; its edge gets a line of
  // light, brighter where it faces the lamp at the upper left, and just outside the edge the
  // picture is darkened to a seam, so the mark stands off whatever is behind it. `bl` is the picture
  // blurred wide, the haze.
  const show = prog(VS, HI + `
uniform sampler2D tx, mp, bl, bd; uniform vec2 r, px; uniform vec3 k, ms; uniform vec4 br; uniform float tn; varying vec2 uv;
float cover(vec2 u){ return texture2D(bd,clamp(u,0.,1.)).a; }
vec4 tap(vec2 u){ vec2 d=vec2(br.w); return (texture2D(bd,u+d)+texture2D(bd,u-d)+texture2D(bd,u+vec2(d.x,-d.y))+texture2D(bd,u+vec2(-d.x,d.y)))*.25; }
void main(){
  vec2 g=vec2(texture2D(mp,uv+vec2(px.x,0.)).r-texture2D(mp,uv-vec2(px.x,0.)).r, texture2D(mp,uv+vec2(0.,px.y)).r-texture2D(mp,uv-vec2(0.,px.y)).r);
  vec2 src=uv+g*k.x/r, u=vec2(0.); vec4 b=vec4(0.); float seam=0.;
  src+=vec2(sin(uv.y*11.+k.z*.7)+.4*sin(uv.y*23.-k.z*.9), cos(uv.x*9.+k.z*.6))*.0015;
  vec2 dm=(uv-ms.xy)*vec2(r.x/r.y,1.); src-=(uv-ms.xy)*ms.z*.32*exp(-dot(dm,dm)/.02);
  if(br.z>0.){ u=(gl_FragCoord.xy-br.xy)/br.z;
    if(u.x>0.&&u.x<1.&&u.y>0.&&u.y<1.){ b=tap(u); float a=.032, c=.016;
      seam=(cover(u+vec2(a,0.))+cover(u-vec2(a,0.))+cover(u+vec2(0.,a))+cover(u-vec2(0.,a))+cover(u+vec2(c,c))+cover(u-vec2(c,c))+cover(u+vec2(c,-c))+cover(u+vec2(-c,c)))*.125; } }
  vec3 n=vec3(0.,0.,1.); float rim=0.;
  if(b.a>.004){ vec3 e=b.rgb/b.a; n.xy=e.rg*2.-1.; n.z=sqrt(max(0.,1.-dot(n.xy,n.xy))); rim=e.b; src-=n.xy*k.y*b.a/r; vec2 c=(br.xy+br.z*.5)/r; src=mix(src,c+(src-c)*.64,b.a*(1.-rim)); }
  vec3 col=texture2D(tx,src).rgb+texture2D(bl,src).rgb*.8;
  float ray=sin(uv.x*13.+uv.y*2.6+k.z*.23)*.5+sin(uv.x*29.-uv.y*4.4-k.z*.16)*.5; ray=pow(max(0.,ray),3.)*smoothstep(.1,1.,uv.y);
  col+=vec3(ray*.045+.014*uv.y*uv.y);
  col=1.-exp(-col*1.15);
  col*=1.-.6*smoothstep(0.,.75,seam)*(1.-b.a);
  if(b.a>.004){ vec3 L=normalize(vec3(-.5,.62,.6));
    float lit=max(0.,dot(n,L)), sp=pow(max(0.,dot(reflect(vec3(0.,0.,-1.),n),L)),24.), line=smoothstep(.62,1.,rim);
    vec3 gc=col*(1.6-.4*rim*max(0.,-dot(n.xy,normalize(L.xy))))+mix(.13,.3,u.y)*(1.-.4*rim)+line*(.6+.4*lit)+.5*sp*rim;
    col=mix(col,gc,b.a); }
  // With colour asked for (tn), the water has a hue: violet in the deep, cyan toward the
  // surface; what is bright stays white.
  if(tn>0.){ float l=dot(col,vec3(.3,.59,.11)); vec3 g=mix(vec3(.6,.5,1.35),vec3(.46,1.06,1.22),smoothstep(-.1,.9,uv.y)); col=mix(col,col*mix(g,vec3(1.),smoothstep(.5,1.,l)),tn); }
  gl_FragColor=vec4(col,1.); }`, ['p']);
  // A blur along one direction, nine samples under a bell curve.
  const smear = prog(VS, HI + `
uniform sampler2D tx; uniform vec2 d; varying vec2 uv;
void main(){ vec3 c=texture2D(tx,uv).rgb*.227;
  c+=(texture2D(tx,uv+d).rgb+texture2D(tx,uv-d).rgb)*.194; c+=(texture2D(tx,uv+d*2.).rgb+texture2D(tx,uv-d*2.).rgb)*.122;
  c+=(texture2D(tx,uv+d*3.).rgb+texture2D(tx,uv-d*3.).rgb)*.054; c+=(texture2D(tx,uv+d*4.).rgb+texture2D(tx,uv-d*4.).rgb)*.016;
  gl_FragColor=vec4(c,1.); }`, ['p']);
  // The mark as a slab, turned and seen in perspective. Nothing is coloured here: every spot
  // writes which way its surface faces (to the side and up, as seen on the screen) and how
  // close it is to an edge. `E` holds the edges of the pieces (outward direction, offset,
  // piece); from them the front knows how far it is from the outline and leans outward over its
  // last `ch`, most at the rim. A wall counts as a little less than an edge.
  const body = prog(`
attribute vec3 p; attribute vec3 n; uniform vec4 rt; uniform float ex; varying vec3 nl, pl;
vec3 turn(vec3 v){ v=vec3(v.x*rt.x+v.z*rt.y, v.y, -v.x*rt.y+v.z*rt.x); return vec3(v.x, v.y*rt.z-v.z*rt.w, v.y*rt.w+v.z*rt.z); }
void main(){ vec3 q=turn(p); nl=n; pl=p; gl_Position=vec4(q.xy*3./(3.-q.z)/ex, -q.z*.5, 1.); }`, HI + `
varying vec3 nl, pl; uniform vec4 rt; uniform vec4 E[24]; uniform float ch;
vec3 turn(vec3 v){ v=vec3(v.x*rt.x+v.z*rt.y, v.y, -v.x*rt.y+v.z*rt.x); return vec3(v.x, v.y*rt.z-v.z*rt.w, v.y*rt.w+v.z*rt.z); }
void main(){ vec3 n=nl; float rim=.6;
  if(nl.z>.5){ float best=-1e3, m=1e3, id=E[0].w; vec2 bn=vec2(0.), mn=vec2(0.);
    for(int i=0;i<24;i++){ vec4 e=E[i]; if(e.w!=id){ if(m>best){ best=m; bn=mn; } m=1e3; id=e.w; } float dd=e.z-dot(e.xy,pl.xy); if(dd<m){ m=dd; mn=e.xy; } }
    if(m>best){ best=m; bn=mn; }
    rim=clamp(1.-best/ch,0.,1.); n=normalize(vec3(bn*rim*rim*1.7,1.)); }
  vec3 N=turn(n);
  gl_FragColor=vec4(N.xy*.5+.5, rim, 1.); }`, ['p', 'n']);
  // `down` shows a picture smaller by averaging four samples; the haze starts from it.
  const down = prog('attribute vec2 p; uniform vec4 m; varying vec2 uv; void main(){ uv=p*.5+.5; gl_Position=vec4(m.xy+p*m.zw,0.,1.); }', HI + `
uniform sampler2D tx; uniform vec2 d, g; varying vec2 uv;
float hash(float v){ return fract(sin(v)*43758.5453); }
vec4 tap(vec2 u){ return (texture2D(tx,u+d)+texture2D(tx,u-d)+texture2D(tx,u+vec2(d.x,-d.y))+texture2D(tx,u+vec2(-d.x,d.y)))*.25; }
void main(){ if(g.x<=0.){ gl_FragColor=tap(uv); return; }
  float row=floor(uv.y*26.), off=g.x*step(.7,hash(row*7.3+g.y))*(hash(row*3.1+g.y*1.7)-.5)*.2;
  vec2 u=uv+vec2(off,0.); float sp=g.x*.02+abs(off)*.3;
  vec4 c=tap(u), a=tap(u+vec2(sp,0.)), b=tap(u-vec2(sp,0.));
  gl_FragColor=max(c,(a+b)*.3); }`, ['p']);
  if (!pr || !fade || !show || !smear || !body || !down) return () => {};
  const bs = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, bs); gl.bufferData(gl.ARRAY_BUFFER, att, gl.STATIC_DRAW);
  const bp = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, bp); gl.bufferData(gl.ARRAY_BUFFER, pos, gl.DYNAMIC_DRAW);
  const bq = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, bq); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const U = (p, name) => gl.getUniformLocation(p, name);

  // The trail: the picture is kept between frames in a texture that fades, so a moving point
  // draws a streak. It needs a texture of half floats; without one every frame starts black.
  const hf = gl.getExtension('OES_texture_half_float'), lin = gl.getExtension('OES_texture_half_float_linear');
  gl.getExtension('EXT_color_buffer_half_float'); gl.getExtension('WEBGL_color_buffer_float');
  const tex = gl.createTexture(), fbo = gl.createFramebuffer();
  let tw = 0, th = 0, soft = !!hf, hw = 1, hh = 1;
  const haze = [0, 1].map(() => ({ t: gl.createTexture(), f: gl.createFramebuffer() }));
  // Every fortieth point of the mist is also drawn as a wide, faint bank of fog.
  const fogI = []; for (let i = 0; i < M && i < 65536; i += 40) fogI.push(i);
  const bf = gl.createBuffer(); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, bf); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(fogI), gl.STATIC_DRAW);
  const size = (w, h) => {
    if (w === tw && h === th) return;
    tw = w; th = h; canvas.width = w; canvas.height = h;
    gl.bindTexture(gl.TEXTURE_2D, tex);
    const f = soft && lin ? gl.LINEAR : soft ? gl.NEAREST : gl.LINEAR;
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, f); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, f);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, w, h, 0, gl.RGBA, soft ? hf.HALF_FLOAT_OES : gl.UNSIGNED_BYTE, null);
    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    if (soft && gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) { soft = false; tw = 0; size(w, h); return; }
    gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT);
    // Two small pictures for the haze, a quarter as wide and high.
    hw = Math.max(1, Math.ceil(w / 4)); hh = Math.max(1, Math.ceil(h / 4));
    haze.forEach((q, i) => {
      gl.activeTexture(gl.TEXTURE3 + i); gl.bindTexture(gl.TEXTURE_2D, q.t);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, hw, hh, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      gl.bindFramebuffer(gl.FRAMEBUFFER, q.f); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, q.t, 0);
    });
    gl.activeTexture(gl.TEXTURE0);
  };

  const markEl = o.mark ? document.querySelector(o.mark) : null, nameEl = o.name ? document.querySelector(o.name) : null;
  const meterEl = o.meter ? document.querySelector(o.meter) : null;
  // The relief: the mark and the name drawn small in white on black, then blurred. It is drawn
  // again only when one of them moved or changed size.
  // The mark in its own 64 by 64 square: one stroke over the other, which is cut where it passes
  // under, and the bar. Every piece is convex.
  const cut = (poly, a, b, sg) => {
    const side = (q) => ((b[0] - a[0]) * (q[1] - a[1]) - (b[1] - a[1]) * (q[0] - a[0])) * sg, out = [];
    for (let i = 0; i < poly.length; i++) {
      const u = poly[i], v = poly[(i + 1) % poly.length], su = side(u), sv = side(v);
      if (su >= 0) out.push(u);
      if ((su >= 0) !== (sv >= 0)) { const f = su / (su - sv); out.push([u[0] + (v[0] - u[0]) * f, u[1] + (v[1] - u[1]) * f]); }
    }
    return out;
  };
  const OVER = [[13.9, 11.1], [13.9, 8.2], [29.89, 8.2], [57.32, 52.9], [57.32, 55.8], [41.33, 55.8]];
  const UNDER = [[22.67, 55.8], [6.68, 55.8], [6.68, 52.9], [34.11, 8.2], [50.1, 8.2], [50.1, 11.1]], BAR = [[21.33, 39.75], [42.67, 39.75], [42.67, 47.25], [21.33, 47.25]];
  const G1 = [[-62.95, -109.89], [117.52, 184.11]], G2 = [[-46.3, -120.11], [134.17, 173.89]];
  const MARK = [OVER, cut(UNDER, G1[0], G1[1], 1), cut(UNDER, G2[0], G2[1], -1), cut(BAR, G1[0], G1[1], 1), cut(BAR, G2[0], G2[1], -1)].filter((q) => q.length > 2);
  // The slab, in a square of side 1 around the middle of the mark: each piece as a front face
  // and a wall along every edge. Walls inside the body are hidden by a front, so the pieces
  // need not be joined. `edges`: outward direction, offset, piece.
  const DEEP = 0.2, CH = 0.06, slab = [], walls = [], edges = [];
  MARK.forEach((poly, id) => {
    let q = poly.map((v) => [(v[0] - 32) / 64, (32 - v[1]) / 64]);
    q = q.filter((v, i) => { const u = q[(i + q.length - 1) % q.length]; return Math.hypot(v[0] - u[0], v[1] - u[1]) > 1e-4; });
    let ar = 0; for (let i = 0; i < q.length; i++) { const u = q[i], v = q[(i + 1) % q.length]; ar += u[0] * v[1] - v[0] * u[1]; }
    if (ar < 0) q.reverse();
    const n = q.length, z = DEEP / 2;
    for (let i = 1; i + 1 < n; i++) for (const v of [q[0], q[i], q[i + 1]]) slab.push(v[0], v[1], z, 0, 0, 1);
    for (let i = 0; i < n; i++) {
      const u = q[i], v = q[(i + 1) % n], len = Math.hypot(v[0] - u[0], v[1] - u[1]), nx = (v[1] - u[1]) / len, ny = (u[0] - v[0]) / len;
      edges.push(nx, ny, nx * u[0] + ny * u[1], id);
      for (const [w, zz] of [[u, z], [v, z], [v, -z], [u, z], [v, -z], [u, -z]]) walls.push(w[0], w[1], zz, nx, ny, 0);
    }
  });
  while (edges.length < 96) edges.push(0, 0, 1e3, MARK.length - 1);
  // Fronts first, walls after them and a hair deeper, so a wall that ends inside another piece's
  // front never shows as a line on it.
  const fronts = slab.length / 6; for (const v of walls) slab.push(v);
  const bb = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, bb); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(slab), gl.STATIC_DRAW);
  // Where the body is drawn before it is brought down: a square with its own depth.
  const bodyT = gl.createTexture(), bodyD = gl.createRenderbuffer(), bodyF = gl.createFramebuffer(), TOP = Math.min(4096, gl.getParameter(gl.MAX_TEXTURE_SIZE));
  let bs0 = 0;
  const stage = (px) => {
    if (px === bs0) return;
    bs0 = px;
    gl.activeTexture(gl.TEXTURE2); gl.bindTexture(gl.TEXTURE_2D, bodyT);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, px, px, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindRenderbuffer(gl.RENDERBUFFER, bodyD); gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH_COMPONENT16, px, px);
    gl.bindFramebuffer(gl.FRAMEBUFFER, bodyF);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, bodyT, 0);
    gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, bodyD);
  };
  stage(2);
  const mapC = document.createElement('canvas'), mctx = mapC.getContext('2d', { willReadFrequently: true }), mapT = gl.createTexture();
  let mapKey = '', mw = 1, mh = 1, sig = 1;
  gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, mapT);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, 1, 1, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, new Uint8Array([0]));
  gl.activeTexture(gl.TEXTURE0);
  const relief = (box, m, nm) => {
    const key = [box.width, box.height, m.left - box.left, m.top - box.top, m.width, nm ? nm.left - box.left : 0, nm ? nm.top - box.top : 0, nm ? nm.width : 0, nameEl ? nameEl.textContent : ''].map((v) => typeof v === 'number' ? Math.round(v * 2) : v).join(' ');
    if (key === mapKey || !mctx) return;
    mapKey = key;
    mw = 512; mh = Math.max(2, Math.round(mw * box.height / box.width)); mapC.width = mw; mapC.height = mh;
    const k = mw / box.width;
    mctx.setTransform(1, 0, 0, 1, 0, 0); mctx.fillStyle = '#000'; mctx.fillRect(0, 0, mw, mh); mctx.fillStyle = mctx.strokeStyle = '#fff';
    const q = m.width / 64 * k;
    mctx.setTransform(q, 0, 0, q, (m.left - box.left) * k, (m.top - box.top) * k);
    for (const poly of MARK) { mctx.beginPath(); poly.forEach((p, i) => i ? mctx.lineTo(p[0], p[1]) : mctx.moveTo(p[0], p[1])); mctx.closePath(); mctx.fill(); }
    if (nameEl && nm && nameEl.offsetWidth) {
      // Letter by letter, so the spacing of the page is kept; a little fatter than written.
      const cs = getComputedStyle(nameEl), z = nm.width / nameEl.offsetWidth * k, fs = parseFloat(cs.fontSize) || 16, ls = parseFloat(cs.letterSpacing) || 0;
      mctx.setTransform(z, 0, 0, z, (nm.left - box.left) * k, (nm.top - box.top) * k);
      mctx.font = cs.fontWeight + ' ' + fs + 'px ' + cs.fontFamily; mctx.textBaseline = 'middle'; mctx.lineJoin = 'round'; mctx.lineWidth = fs * 0.34;
      let x = parseFloat(cs.paddingLeft) || 0; const y = nameEl.offsetHeight / 2;
      for (const ch of nameEl.textContent) { mctx.strokeText(ch, x, y); mctx.fillText(ch, x, y); x += mctx.measureText(ch).width + ls; }
    }
    // Three box blurs come close to a bell curve.
    const src = mctx.getImageData(0, 0, mw, mh).data, a = new Float32Array(mw * mh), b = new Float32Array(mw * mh);
    for (let i = 0; i < mw * mh; i++) a[i] = src[i * 4] / 255;
    const rb = Math.max(1, Math.round(0.085 * m.height * k)); sig = Math.sqrt(rb * (rb + 1));
    const pass = (f, t, n, stride, lines, lstride) => {
      for (let l = 0; l < lines; l++) {
        const o0 = l * lstride; let sum = 0;
        for (let i = -rb; i <= rb; i++) sum += f[o0 + Math.min(n - 1, Math.max(0, i)) * stride];
        for (let i = 0; i < n; i++) { t[o0 + i * stride] = sum / (2 * rb + 1); sum += f[o0 + Math.min(n - 1, i + rb + 1) * stride] - f[o0 + Math.max(0, i - rb) * stride]; }
      }
    };
    for (let n = 0; n < 3; n++) { pass(a, b, mw, 1, mh, mw); pass(b, a, mh, mw, mw, 1); }
    const out = new Uint8Array(mw * mh);
    for (let y = 0; y < mh; y++) for (let x = 0; x < mw; x++) out[(mh - 1 - y) * mw + x] = Math.min(255, Math.round(a[y * mw + x] * 255));
    gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, mapT);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, mw, mh, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, out);
    gl.activeTexture(gl.TEXTURE0);
  };
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(() => { mapKey = ''; });
  // The object's text, written as the object forms: the lines so far (the last `rows` of them),
  // the line being written brightest with a cursor while it is written, signs, numbers and
  // words of the language in shades of their own. `file` gets the name of the text, `path`
  // what is being built right now, as the words it came through.
  const pick = (q) => q ? document.querySelector(q) : null;
  const codeEl = pick(o.code), liveEl = pick(o.live); let codeShown = '', liveShown = '', rows = 5, rowsKey = '', feed = null, feedOf = -1, onShown = -1, sinceShown = 0;
  // The feed is the text and the build in one order of time: a line as it is written, and
  // under it one row for every piece that line brings up, at the moment the piece lights.
  const feedFor = (sh) => { const f = []; sh.lines.forEach((v, n) => { f.push({ at: sh.startOf[n], text: v }); sh.steps.forEach((st) => { if (st.line === n) f.push({ at: st.due, path: st.path }); }); }); return f; };
  const esc = (v) => v.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const shade = (v) => {
    const c = v.indexOf('//'), code = c >= 0 ? v.slice(0, c) : v, note = c >= 0 ? v.slice(c) : '';
    return code.split(/(<->|->|[{}()=|:,;\\<>*\/+-]|\b\d+(?:\.\d+)?\b|\b(?:where|at)\b)/).map((p, k) => { if (!(k % 2)) return esc(p); const tag = /^\d/.test(p) ? 'b' : /^[a-z]/.test(p) ? 'u' : 'i'; return '<' + tag + '>' + esc(p) + '</' + tag + '>'; }).join('') + (note ? '<s>' + esc(note) + '</s>' : '');
  };
  const codeTick = (box) => {
    if (!codeEl || flat) return;
    const sh = shapes[cur];
    if (feedOf !== cur || since < sinceShown) { feedOf = cur; feed = feedFor(sh); onShown = -1; }
    sinceShown = since;
    const key = box.width + ' ' + box.height;
    if (key !== rowsKey) { rowsKey = key; rows = Math.max(2, Math.round(codeEl.parentNode.clientHeight / (parseFloat(getComputedStyle(codeEl).lineHeight) || 18))); }
    let on = -1, html = ''; for (let n = 0; n < feed.length && since >= feed[n].at; n++) on = n;
    // The row being written stands flat and bright under the rows before it, which lean away.
    const row = (n) => {
      const r = feed[n], live = n === on && since < sh.built;
      if (r.path) return '<div class="tr' + (live ? ' on' : '') + '">' + esc('› ' + (r.path.length > 1 ? r.path.slice(1) : r.path).join(' › ')) + '</div>';
      const v = r.text, c = Math.min(v.length, Math.floor((since - r.at) / lineTime(v) * v.length) + 1);
      return '<div' + (live ? ' class="on"' : '') + '>' + shade(v.slice(0, c)) + (c < v.length ? '<q>█</q><span>' + esc(v.slice(c)) + '</span>' : '') + '</div>';
    };
    const top = liveEl ? on - 1 : on;
    for (let n = Math.max(0, top - rows); n <= top; n++) html += row(n);
    if (html !== codeShown) codeEl.innerHTML = codeShown = html;
    if (liveEl) { const lv = on >= 0 ? row(on) : ''; if (lv !== liveShown) liveEl.innerHTML = liveShown = lv; }
    if (on !== onShown) {
      if (on > onShown && onShown >= 0 && codeEl.animate) codeEl.animate([{ transform: 'translateY(1.7em)' }, { transform: 'none' }], { duration: 180, easing: 'cubic-bezier(.2,.7,.3,1)' });
      onShown = on;
    }
  };
  let raf = 0, last = 0, t = 0, since = 0, alive = true, fit = 1, blur = 0;
  // The pointer, in the picture's own measure (-1 to 1 both ways); `s` is how much it counts.
  const ptr = { x: 0, y: 0, tx: 0, ty: 0, s: 0, on: 0 };
  const onMove = (e) => { const b = canvas.getBoundingClientRect(); if (!b.width) return; ptr.tx = (e.clientX - b.left) / b.width * 2 - 1; ptr.ty = 1 - (e.clientY - b.top) / b.height * 2; ptr.on = Math.abs(ptr.tx) <= 1 && Math.abs(ptr.ty) <= 1 ? 1 : 0; };
  const onLeave = () => { ptr.on = 0; };
  // A finger pushes only while it is down; a mouse pushes wherever it rests.
  const onUp = (e) => { if (e.pointerType !== 'mouse') ptr.on = 0; };
  window.addEventListener('pointermove', onMove, { passive: true }); window.addEventListener('pointerdown', onMove, { passive: true });
  window.addEventListener('pointerup', onUp, { passive: true }); window.addEventListener('pointercancel', onUp, { passive: true });
  document.addEventListener('pointerleave', onLeave); window.addEventListener('blur', onLeave);
  let asp = 1, doubt = 0, held = false, flat = false, ended = false, paused = false, tint = 0;
  const step = (dt) => {
    t += dt; since += dt;
    if (!held && !flat && since > built + (o.rest === undefined ? 4.5 : o.rest)) {
      if (o.once && cur === shapes.length - 1) { if (!ended) { ended = true; if (o.done) o.done(); } }
      else { since = 0; cur = (cur + 1) % shapes.length; take(false); }
    }
    ptr.s += (ptr.on - ptr.s) * Math.min(1, dt * 5); ptr.x += (ptr.tx - ptr.x) * Math.min(1, dt * 16); ptr.y += (ptr.ty - ptr.y) * Math.min(1, dt * 16);
    const push = ptr.s > 0.02, R2 = 0.045;
    const tilt = shapes[cur].tilt(t), cx = Math.cos(tilt[0]), sx = Math.sin(tilt[0]), cy = Math.cos(tilt[1]), sy = Math.sin(tilt[1]);
    const gk = S * (covers[cur] ? covers[cur].k : 1);
    const gs = G.map((g) => ({ x: g.c[0] * gk, y: g.c[1] * gk, z: g.c[2] * gk, co: Math.cos(g.ph + g.w * t), si: Math.sin(g.ph + g.w * t) }));
    for (let i = 0; i < N; i++) {
      const j = i * 3, own = i >= M && wait[i] < 1e8; let px = pos[j], py = pos[j + 1], pz = pos[j + 2], vx = vel[j], vy = vel[j + 1], vz = vel[j + 2];
      if (own && wait[i] > 0) {
        if (sk[i] > 0) { sk[i] -= dt; if (sk[i] <= 0) lit[i] = 0.55; }
        if (!doubt) { wait[i] -= dt; if (wait[i] <= 0) { sk[i] = 0; lit[i] = 1; } }
      }
      const firm = own && sk[i] <= 0;
      if (!firm) {
        // The drift has no sources and no sinks, so an even mist stays even. It swells to and
        // fro and rises a little, as what floats in water does.
        const fx = Math.sin(py * 1.3 + t * 0.21) + 0.5 * Math.sin(pz * 2.1 - t * 0.17) + 0.8 * Math.sin(t * 0.37 + py * 0.5);
        const fy = 0.6 * Math.sin(px * 1.1 - t * 0.19) + 0.3 * Math.cos(pz * 1.7 + t * 0.13) + 0.3 + 0.35 * Math.sin(t * 0.29 + px * 0.7);
        const fz = 0.5 * Math.sin(px * 0.9 + py * 1.2 + t * 0.11);
        const k = i < M ? 2 : 1.2, sp = i < M ? 0.05 : 0.1;
        vx += (fx * sp - vx) * k * dt; vy += (fy * sp - vy) * k * dt; vz += (fz * sp - vz) * k * dt;
      } else {
        let ax = tl[j], ay = tl[j + 1], az = tl[j + 2];
        if (!flat) {
          const g = gs[grp[i]], x = g.x + ax * g.co - ay * g.si, y0 = g.y + ax * g.si + ay * g.co, z0 = g.z + az;
          const y = y0 * cx - z0 * sx, z1 = y0 * sx + z0 * cx;
          ax = (x * cy + z1 * sy) * fit; ay = y * fit; az = (-x * sy + z1 * cy) * fit;
        }
        if (wait[i] > 0 || doubt) {
          // A sketch: near its place, loosely held and never quite still.
          const q = i * 0.731 + t * 1.1, a = 0.055 * fit;
          ax += a * Math.sin(q); ay += a * Math.sin(q * 1.31 + 2); az += a * Math.sin(q * 0.77 + 4);
          vx += ((ax - px) * 5 - vx * 3) * dt; vy += ((ay - py) * 5 - vy * 3) * dt; vz += ((az - pz) * 5 - vz * 3) * dt;
        } else { vx += ((ax - px) * 26 - vx * 9) * dt; vy += ((ay - py) * 26 - vy * 9) * dt; vz += ((az - pz) * 26 - vz * 9) * dt; }
      }
      if (push) {
        // Away from the pointer, as seen on the screen: firm points give way and spring back.
        const w = 4 - pz, ex = px * 3.2 / w + (o.cx - ptr.x) / asp, ey = py * 3.2 / w + o.cy - ptr.y, d2 = ex * ex + ey * ey;
        if (d2 < R2 * 6) { const f = ptr.s * (firm ? 5.5 : 1.3) * Math.exp(-d2 / R2) / Math.sqrt(d2 + 1e-4) * dt; vx += ex * f; vy += ey * f; }
      }
      px += vx * dt; py += vy * dt; pz += vz * dt;
      if (!firm) { if (px > BX) px -= 2 * BX; else if (px < -BX) px += 2 * BX; if (py > BY) py -= 2 * BY; else if (py < -BY) py += 2 * BY; if (pz > BZ1) pz = BZ0; else if (pz < BZ0) pz = BZ1; }
      pos[j] = px; pos[j + 1] = py; pos[j + 2] = pz; vel[j] = vx; vel[j + 1] = vy; vel[j + 2] = vz;
      if (own) {
        if (lit[i] > 0) lit[i] = Math.max(0, lit[i] - dt / 1.6);
        att[i * 2 + 1] = sk[i] > 0 ? glow[i] * DIM : wait[i] > 0 || doubt ? glow[i] * (SKETCH + 0.9 * lit[i]) : glow[i] * (1 + 2.6 * lit[i] * lit[i]);
      }
    }
    stale = true;
  };
  // A new text for the object shown. One that reads replaces the object at once; one that does
  // not leaves what stands, as a sketch, until the text reads again.
  const set = (text) => {
    const sh = compile(text, SOURCES[cur]);
    if (!sh.pieces.length) { doubt = 1; return sh; }
    shapes[cur] = sh; covers[cur] = undefined; if (job && job.i === cur) job = null; doubt = 0; feedOf = -1;
    take(false); since = sh.built;
    for (let i = M; i < N; i++) if (wait[i] < 1e8) { sk[i] = 0; wait[i] = 0.05 + rnd() * 0.5; }
    return sh;
  };
  const go = (i) => { cur = ((i % shapes.length) + shapes.length) % shapes.length; since = 0; doubt = 0; flat = false; ended = false; take(false); };
  // The points leave the object for the outlines of rectangles on the page (CSS pixels of the
  // canvas), most along the sides and a few inside: the frame of what comes next.
  const toApp = (rects, then) => {
    const b = canvas.getBoundingClientRect(); if (!b.width || !rects.length) { if (then) then(); return; }
    const a = b.height / b.width, at = (x, y) => [((x / b.width * 2 - 1) - o.cx) / a * 1.25, ((1 - y / b.height * 2) - o.cy) * 1.25];
    let around = 0; for (const r of rects) around += 2 * (r.w + r.h);
    flat = true; doubt = 0; since = 0; built = 1.8;
    for (let k = 0; k < K; k++) {
      const i = M + k, j = i * 3; let s = rnd() * around, r = rects[0];
      for (const q of rects) { r = q; const len = 2 * (q.w + q.h); if (s < len) break; s -= len; }
      let x, y;
      if (k % 7 === 0) { x = r.x + rnd() * r.w; y = r.y + rnd() * r.h; }
      else if (s < r.w) { x = r.x + s; y = r.y; } else if (s < r.w + r.h) { x = r.x + r.w; y = r.y + s - r.w; }
      else if (s < 2 * r.w + r.h) { x = r.x + s - r.w - r.h; y = r.y + r.h; } else { x = r.x; y = r.y + s - 2 * r.w - r.h; }
      const p = at(x, y); tl[j] = p[0]; tl[j + 1] = p[1]; tl[j + 2] = 0; grp[i] = 0; sk[i] = 0; wait[i] = 0.05 + rnd() * 0.9; lit[i] = 0;
    }
    if (then) setTimeout(then, 2400);
  };
  const draw = (now) => {
    if (!alive) return;
    if (paused) { last = 0; raf = requestAnimationFrame(draw); return; }
    const dt = Math.min(0.033, last ? (now - last) / 1000 : 0.016); last = now;
    const dpr = Math.min(2, window.devicePixelRatio || 1), box = canvas.getBoundingClientRect();
    const w = Math.max(1, Math.round(box.width * dpr)), h = Math.max(1, Math.round(box.height * dpr));
    size(w, h);
    // In a narrow window the objects shrink so they stay whole; the mist keeps its size.
    fit = Math.max(0.35, Math.min(1, (w / h) / 1.5)); asp = h / w;
    let bend = 0, mk = null;
    if (markEl && box.width > 0) {
      const m = mk = markEl.getBoundingClientRect();
      relief(box, m, nameEl ? nameEl.getBoundingClientRect() : null);
      bend = (o.bend === undefined ? 0.03 : o.bend) * m.height * sig * w / box.width;
    }
    step(dt);
    if (job) work(4);
    // Streaks only while the points travel into the object; a standing object is drawn fresh
    // every frame, so it stays sharp.
    const moving = since < built + 0.8 ? 1 : 0;
    blur += (moving - blur) * Math.min(1, dt * 6);
    const tc = 0.04 * blur * blur, keep = soft && tc > 2e-4 ? Math.exp(-dt / tc) : 0;

    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo); gl.viewport(0, 0, w, h); gl.enable(gl.BLEND);
    gl.useProgram(fade); gl.bindBuffer(gl.ARRAY_BUFFER, bq); gl.enableVertexAttribArray(0); gl.disableVertexAttribArray(1);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.blendFunc(gl.ZERO, gl.ONE_MINUS_SRC_ALPHA); gl.uniform1f(U(fade, 'e'), 1 - keep); gl.drawArrays(gl.TRIANGLES, 0, 3);
    gl.useProgram(pr); gl.blendFunc(gl.ONE, gl.ONE);
    gl.bindBuffer(gl.ARRAY_BUFFER, bs); gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 0, 0);
    if (stale) { stale = false; gl.bufferSubData(gl.ARRAY_BUFFER, M * 8, att.subarray(M * 2)); }
    gl.bindBuffer(gl.ARRAY_BUFFER, bp); gl.bufferSubData(gl.ARRAY_BUFFER, 0, pos); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 0, 0);
    gl.uniform2f(U(pr, 'r'), w, h); gl.uniform2f(U(pr, 'c'), o.cx, o.cy); gl.uniform1f(U(pr, 'q'), h / 800 * Math.max(0.6, fit)); gl.uniform1f(U(pr, 'e'), 1 - keep); gl.uniform3f(U(pr, 'z'), 1, 0.74, t);
    gl.drawArrays(gl.POINTS, M, N - M);
    // The haze: the picture made small, then blurred twice, the second time wider.
    gl.disable(gl.BLEND); gl.bindBuffer(gl.ARRAY_BUFFER, bq); gl.disableVertexAttribArray(1); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.viewport(0, 0, hw, hh);
    gl.bindFramebuffer(gl.FRAMEBUFFER, haze[0].f); gl.useProgram(down); gl.uniform1i(U(down, 'tx'), 0); gl.uniform4f(U(down, 'm'), 0, 0, 1, 1); gl.uniform2f(U(down, 'd'), 1 / w, 1 / h); gl.uniform2f(U(down, 'g'), 0, 0); gl.drawArrays(gl.TRIANGLES, 0, 3);
    gl.useProgram(smear);
    for (const wide of [1.5, 3.6]) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, haze[1].f); gl.uniform1i(U(smear, 'tx'), 3); gl.uniform2f(U(smear, 'd'), wide / hw, 0); gl.drawArrays(gl.TRIANGLES, 0, 3);
      gl.bindFramebuffer(gl.FRAMEBUFFER, haze[0].f); gl.uniform1i(U(smear, 'tx'), 4); gl.uniform2f(U(smear, 'd'), 0, wide / hh); gl.drawArrays(gl.TRIANGLES, 0, 3);
    }

    // The mark: which way its surface faces, drawn into a square of whole pixels around it,
    // four times as wide and high as shown (less, if that would be too large).
    let bx = 0, by = 0, bq0 = 0, btap = 0, refr = 0;
    if (mk) {
      const yaw = 0.3 * Math.sin(t * 0.3), pit = 0.1 * Math.sin(t * 0.23 + 1);
      const mh0 = mk.height * h / box.height, Q = Math.max(2, Math.round(1.4 * mh0));
      let ss = 4; while (ss > 1 && Q * ss > TOP) ss /= 2;
      bx = Math.round((mk.left + mk.width / 2 - box.left) * w / box.width - Q / 2); by = Math.round(h - (mk.top + mk.height / 2 - box.top) * h / box.height - Q / 2);
      bq0 = Q; btap = ss / 4 / (Q * ss); refr = 0.28 * mh0;
      stage(Q * ss);
      gl.bindFramebuffer(gl.FRAMEBUFFER, bodyF); gl.viewport(0, 0, Q * ss, Q * ss);
      gl.disable(gl.BLEND); gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LESS); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.useProgram(body); gl.bindBuffer(gl.ARRAY_BUFFER, bb); gl.enableVertexAttribArray(1);
      gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 24, 0); gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 24, 12);
      gl.uniform4f(U(body, 'rt'), Math.cos(yaw), Math.sin(yaw), Math.cos(pit), Math.sin(pit)); gl.uniform1f(U(body, 'ex'), Q / (2 * mh0)); gl.uniform1f(U(body, 'ch'), CH); gl.uniform4fv(U(body, 'E[0]'), edges.slice(0, 96));
      gl.drawArrays(gl.TRIANGLES, 0, fronts);
      gl.enable(gl.POLYGON_OFFSET_FILL); gl.polygonOffset(2, 4); gl.drawArrays(gl.TRIANGLES, fronts, slab.length / 6 - fronts); gl.disable(gl.POLYGON_OFFSET_FILL);
      gl.disable(gl.DEPTH_TEST);
      if (markEl.style.opacity !== '0') markEl.style.opacity = '0';
    }

    gl.bindFramebuffer(gl.FRAMEBUFFER, null); gl.viewport(0, 0, w, h); gl.disable(gl.BLEND);
    gl.useProgram(show); gl.bindBuffer(gl.ARRAY_BUFFER, bq); gl.disableVertexAttribArray(1); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.bindTexture(gl.TEXTURE_2D, tex); gl.uniform1i(U(show, 'tx'), 0); gl.uniform1i(U(show, 'mp'), 1); gl.uniform1i(U(show, 'bd'), 2); gl.uniform1i(U(show, 'bl'), 3);
    gl.uniform2f(U(show, 'r'), w, h); gl.uniform2f(U(show, 'px'), 1 / mw, 1 / mh); gl.uniform3f(U(show, 'k'), bend, refr, t); gl.uniform3f(U(show, 'ms'), ptr.x * 0.5 + 0.5, ptr.y * 0.5 + 0.5, ptr.s);
    gl.uniform4f(U(show, 'br'), bx, by, bq0, btap); gl.uniform1f(U(show, 'tn'), tint);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    // The mist goes on top at full sharpness: no streaks, no bending.
    gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE); gl.useProgram(pr); gl.uniform1f(U(pr, 'e'), 1); gl.uniform3f(U(pr, 'z'), 1, 0.62, t);
    gl.bindBuffer(gl.ARRAY_BUFFER, bs); gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 0, 0);
    gl.bindBuffer(gl.ARRAY_BUFFER, bp); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 0, 0);
    gl.drawArrays(gl.POINTS, 0, M);
    gl.uniform3f(U(pr, 'z'), 7, 0.5, t); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, bf); gl.drawElements(gl.POINTS, fogI.length, gl.UNSIGNED_SHORT, 0);
    const part = Math.min(1, since / Math.max(0.1, built));
    if (meterEl) meterEl.style.setProperty('--p', (flat ? 1 : o.once ? (cur + part) / shapes.length : part).toFixed(4));
    if (o.tick) o.tick(shapes[cur], since, flat);
    codeTick(box);
    canvas.style.opacity = '1';
    raf = requestAnimationFrame(draw);
  };
  raf = requestAnimationFrame(draw);
  const stop = () => { alive = false; cancelAnimationFrame(raf); window.removeEventListener('pointermove', onMove); window.removeEventListener('pointerdown', onMove); window.removeEventListener('pointerup', onUp); window.removeEventListener('pointercancel', onUp); document.removeEventListener('pointerleave', onLeave); window.removeEventListener('blur', onLeave); };
  stop.set = set; stop.go = go; stop.toApp = toApp; stop.count = shapes.length; stop.at = () => cur;
  stop.hold = (yes) => { held = yes !== false; }; stop.pause = (yes) => { paused = yes !== false; };
  stop.tint = (yes) => { tint = yes ? 1 : 0; };
  return stop;
}
