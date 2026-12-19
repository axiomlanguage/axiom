// The mark as a body: two bars that cross, the right one in front, in black lacquer under
// studio lights. It turns a little on its own and leans toward the pointer. Drawn with
// three.js (vendor/three.min.js), the one library of this page.
import * as THREE from './vendor/three.min.js';

// The outlines of mark.svg (a 64 by 64 box, y down). Behind: the left bar with the crossbar.
// In front: the right bar. The drawn mark cuts a gap where they cross; here depth does that.
const BEHIND = [[22.67, 55.8], [6.68, 55.8], [6.68, 52.9], [34.11, 8.2], [50.1, 8.2], [50.1, 11.1], [32.52, 39.75], [42.67, 39.75], [42.67, 47.25], [27.92, 47.25]];
const FRONT = [[13.9, 11.1], [13.9, 8.2], [29.89, 8.2], [57.32, 52.9], [57.32, 55.8], [41.33, 55.8]];
const DEPTH = 6.4;
const BEVEL = 1.7;

const canvas = document.querySelector('canvas[data-logo]');
const hero = canvas ? canvas.closest('.hero') : null;
if (canvas && hero) {
  try { start(); } catch (e) { /* no WebGL: the still mark stays */ }
}

function bar(points, z) {
  const outline = new THREE.Shape();
  points.forEach(([x, y], i) => (i ? outline.lineTo(x - 32, 32 - y) : outline.moveTo(x - 32, 32 - y)));
  outline.closePath();
  const body = new THREE.ExtrudeGeometry(outline, {
    depth: DEPTH, bevelEnabled: true, bevelThickness: BEVEL, bevelSize: BEVEL, bevelOffset: -BEVEL, bevelSegments: 8,
  });
  body.translate(0, 0, z);
  return rounded(body, 50);
}

// Extruded bodies come with one normal per triangle. This gives every corner the mean of the
// faces that meet there at less than `degrees`, so a bevel reads as round and an edge stays an edge.
function rounded(body, degrees) {
  const flat = body.index ? body.toNonIndexed() : body;
  flat.computeVertexNormals();
  const at = flat.attributes.position;
  const face = flat.attributes.normal.clone();
  const limit = Math.cos((degrees * Math.PI) / 180);
  const corners = new Map();
  const key = (i) => `${Math.round(at.getX(i) * 1e3)},${Math.round(at.getY(i) * 1e3)},${Math.round(at.getZ(i) * 1e3)}`;
  for (let i = 0; i < at.count; i += 1) {
    const k = key(i);
    if (!corners.has(k)) corners.set(k, []);
    corners.get(k).push(i);
  }
  const own = new THREE.Vector3();
  const other = new THREE.Vector3();
  const sum = new THREE.Vector3();
  const out = flat.attributes.normal;
  for (let i = 0; i < at.count; i += 1) {
    own.fromBufferAttribute(face, i);
    sum.set(0, 0, 0);
    for (const j of corners.get(key(i))) {
      other.fromBufferAttribute(face, j);
      if (own.dot(other) >= limit) sum.add(other);
    }
    sum.normalize();
    out.setXYZ(i, sum.x, sum.y, sum.z);
  }
  return flat;
}

// What the lacquer mirrors: a dark room with a few light boxes, as in a photo studio. With
// colour asked for, the boxes at the sides and behind are lit in the hues of the editor.
function studio(colour) {
  const room = new THREE.Scene();
  room.add(new THREE.Mesh(
    new THREE.BoxGeometry(60, 60, 60),
    new THREE.MeshBasicMaterial({ color: new THREE.Color().setScalar(0.035), side: THREE.BackSide }),
  ));
  const light = (width, height, x, y, z, strength, hue) => {
    const box = new THREE.Mesh(
      new THREE.PlaneGeometry(width, height),
      new THREE.MeshBasicMaterial({ color: new THREE.Color(colour && hue ? hue : 0xffffff).multiplyScalar(strength), side: THREE.DoubleSide }),
    );
    box.position.set(x, y, z);
    box.lookAt(0, 0, 0);
    room.add(box);
  };
  light(20, 6, 0, 15, 8, 18);      // a long box above
  light(1.6, 24, -17, 2, -1.5, 46, 0x58d6f2); // a strip on the left, a little behind: for the edges only
  light(1.2, 20, 17, -1, -1.5, 30, 0xa586ff); // a thinner one on the right
  light(10, 10, 4, 6, -16, 10, 0xff6f94);    // from behind, for the rim
  light(18, 4, 0, -14, 6, 2.5, 0xf0c060);    // a little from the floor
  // The wall behind the viewer, dark in the middle and brighter toward its sides: the flat
  // faces mirror it, so they stay black from the front and a sheen moves over them as the
  // mark turns.
  for (let x = -27; x <= 27; x += 3) light(3.1, 30, x, 0, 20, 0.1 + 1.5 * (Math.abs(x + 2) / 27) ** 2.2);
  return room;
}

function start() {
  const still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: 'high-performance' });
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.05;

  const scene = new THREE.Scene();
  const mirror = new THREE.PMREMGenerator(renderer);
  const rooms = [mirror.fromScene(studio(false), 0.015).texture, mirror.fromScene(studio(true), 0.015).texture];
  mirror.dispose();
  const page = document.documentElement;
  scene.environment = rooms[page.hasAttribute('data-colour') ? 1 : 0];

  const lacquer = new THREE.MeshPhysicalMaterial({
    color: 0x040405, roughness: 0.2, metalness: 0.35, clearcoat: 1, clearcoatRoughness: 0.03,
  });
  const whole = DEPTH + 2 * BEVEL;
  const mark = new THREE.Group();
  mark.add(new THREE.Mesh(bar(BEHIND, -whole + BEVEL * 2), lacquer));
  mark.add(new THREE.Mesh(bar(FRONT, 0), lacquer));
  mark.scale.setScalar(1 / 32);
  const turning = new THREE.Group();
  turning.add(mark);
  scene.add(turning);

  const key = new THREE.DirectionalLight(0xffffff, 2.2);
  key.position.set(-4, 6, 7);
  scene.add(key);

  const camera = new THREE.PerspectiveCamera(26, 1, 0.1, 60);
  camera.position.set(0, 0, 7);

  const fit = () => {
    const width = hero.clientWidth;
    const height = hero.clientHeight;
    if (!width || !height) return;
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    renderer.setSize(width, height, false);
    camera.aspect = width / height;
    camera.updateProjectionMatrix();
    // The mark is about 1.6 wide and 1.5 high: most of the height, never wider than the window.
    const seenHeight = 2 * camera.position.z * Math.tan((camera.fov * Math.PI) / 360);
    turning.scale.setScalar(Math.min((0.66 * seenHeight) / 1.5, (0.8 * seenHeight * camera.aspect) / 1.6));
  };

  const pointer = { x: 0, y: 0 };
  const lean = { x: 0, y: 0 };
  window.addEventListener('pointermove', (event) => {
    pointer.x = (event.clientX / window.innerWidth) * 2 - 1;
    pointer.y = (event.clientY / window.innerHeight) * 2 - 1;
  }, { passive: true });

  const draw = (seconds) => {
    lean.x += (pointer.x - lean.x) * 0.05;
    lean.y += (pointer.y - lean.y) * 0.05;
    turning.rotation.y = Math.sin(seconds * 0.42) * 0.52 + lean.x * 0.26;
    turning.rotation.x = Math.sin(seconds * 0.31 + 1.2) * 0.1 - 0.06 + lean.y * 0.22;
    turning.position.y = Math.sin(seconds * 0.7) * 0.025;
    renderer.render(scene, camera);
  };

  let seen = true;
  let frame = 0;
  const tick = (now) => {
    frame = 0;
    draw(now / 1000);
    if (seen && !document.hidden) frame = requestAnimationFrame(tick);
  };
  const wake = () => { if (!still && !frame && seen && !document.hidden) frame = requestAnimationFrame(tick); };

  fit();
  new ResizeObserver(() => { fit(); if (still) draw(-1.1); }).observe(hero);
  if (still) {
    draw(-1.1); // one view, a little turned
  } else {
    new IntersectionObserver(([entry]) => { seen = entry.isIntersecting; wake(); }).observe(hero);
    document.addEventListener('visibilitychange', wake);
    wake();
  }
  // The switch for colour in the bar (site.js) changes the room the lacquer mirrors.
  new MutationObserver(() => {
    scene.environment = rooms[page.hasAttribute('data-colour') ? 1 : 0];
    if (still) draw(-1.1);
  }).observe(page, { attributes: true, attributeFilter: ['data-colour'] });
  hero.setAttribute('data-live', '');
}
