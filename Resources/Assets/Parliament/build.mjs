import { build } from 'esbuild';
import { copyFile, mkdir } from 'node:fs/promises';

// A self-contained preview can be opened offline without registering application routes.
const outdir = '../../../runtime/parliament-3d';
await mkdir(outdir, { recursive: true });
await build({
  entryPoints: ['preview/gallery.ts'],
  outdir,
  bundle: true,
  minify: true,
  target: 'es2022',
  format: 'iife',
  legalComments: 'inline',
});
for (const file of ['index.html', 'gallery.css']) {
  await copyFile('preview/' + file, outdir + '/' + file);
}
await copyFile('node_modules/three/LICENSE', outdir + '/three-LICENSE.txt');
