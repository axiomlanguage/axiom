const { mkdirSync, copyFileSync } = require('node:fs');
const { resolve } = require('node:path');
const { buildArtifact } = require('./cargo-artifact.cjs');

const root = resolve(__dirname, '..');
const artifact = buildArtifact({ wasm: true });
mkdirSync(resolve(root, 'out/src'), { recursive: true });
copyFileSync(artifact, resolve(root, 'out/src/axiom_core.wasm'));
