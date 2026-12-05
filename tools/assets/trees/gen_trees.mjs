// Generates tree meshes with EZ-Tree (https://github.com/dgreenheck/ez-tree, MIT)
// without a browser: geometry goes to GLB, the look (bark/leaf type, tints,
// texture scale) to a JSON sidecar that tools/assets/trees/finish_trees.py
// turns into textured, scaled, game-ready models.
//   cd tools/assets/trees && npm install && node gen_trees.mjs
import fs from 'fs';
import path from 'path';

// Minimal DOM stand-ins: EZ-Tree loads its textures through three's loaders.
class FakeImage { constructor() { this.width = 1; this.height = 1; } addEventListener(t, f) { if (t === 'load') setTimeout(f, 0); } removeEventListener() {} set src(v) { this._src = v; } get src() { return this._src; } }
globalThis.self = globalThis;
globalThis.Image = FakeImage;
globalThis.document = { createElementNS: (_n, tag) => (tag === 'img' ? new FakeImage() : { getContext: () => null, style: {} }), createElement: (tag) => (tag === 'img' ? new FakeImage() : { getContext: () => null, style: {} }) };
globalThis.FileReader = class { readAsArrayBuffer(b) { b.arrayBuffer().then((r) => { this.result = r; this.onloadend && this.onloadend(); }); } };

const { GLTFExporter } = await import('three/examples/jsm/exporters/GLTFExporter.js');
const { Tree } = await import('@dgreenheck/ez-tree');

const OUT = path.resolve('../../../assets/third_party/eztree');
// id: [preset, seed, target height (m)]
const TREES = {
  oak_a: ['Oak Medium', 11, 11.0],
  oak_b: ['Oak Medium', 23, 9.5],
  ash_a: ['Ash Medium', 5, 12.0],
  aspen_a: ['Aspen Medium', 7, 13.0],
  pine_a: ['Pine Medium', 3, 12.0],
  pine_b: ['Pine Medium', 19, 10.0],
  pine_c: ['Pine Large', 8, 16.0],
  bush_a: ['Bush 1', 4, 1.6],
};

fs.mkdirSync(OUT, { recursive: true });
for (const [id, [preset, seed, height]] of Object.entries(TREES)) {
  const tree = new Tree();
  tree.loadPreset(preset);
  tree.options.seed = seed;
  tree.generate();
  tree.branchesMesh.name = 'bark';
  tree.leavesMesh.name = 'leaves';
  for (const mesh of [tree.branchesMesh, tree.leavesMesh]) {
    mesh.material.map = mesh.material.normalMap = mesh.material.aoMap = mesh.material.roughnessMap = null;
  }
  const o = tree.options;
  const look = {
    preset, seed, height,
    bark: { type: o.bark.type, tint: o.bark.tint, textureScale: o.bark.textureScale },
    leaves: { type: o.leaves.type, tint: o.leaves.tint, alphaTest: o.leaves.alphaTest },
  };
  const glb = await new GLTFExporter().parseAsync(tree, { binary: true });
  fs.writeFileSync(path.join(OUT, `${id}.glb`), Buffer.from(glb));
  fs.writeFileSync(path.join(OUT, `${id}.json`), JSON.stringify(look, null, 2));
  console.log(id, preset, 'seed', seed);
}
// Bark and leaf textures ship with EZ-Tree (MIT).
const assets = path.resolve('node_modules/@dgreenheck/ez-tree/src/lib/assets');
for (const sub of ['bark', 'leaves']) {
  fs.mkdirSync(path.join(OUT, 'textures', sub), { recursive: true });
  for (const f of fs.readdirSync(path.join(assets, sub))) fs.copyFileSync(path.join(assets, sub, f), path.join(OUT, 'textures', sub, f));
}
