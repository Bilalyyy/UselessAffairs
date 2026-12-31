import { pathToFileURL } from 'node:url';
import { build } from 'esbuild';
import { copyFile, mkdir, writeFile } from 'node:fs/promises';

// A self-contained preview can be opened offline without registering application routes.
const outdir = '../../../runtime/parliament-3d';
await mkdir(outdir + '/portraits', { recursive: true });
const exporter = '../../../runtime/parliament-tools/export.mjs';
await build({
  entryPoints: ['tools/export.mjs'],
  bundle: true,
  platform: 'node',
  format: 'esm',
  outfile: exporter,
});
const { exportMember, exportMinister, exportCymbalist, models } = await import(pathToFileURL(exporter).href);
await writeFile(outdir + '/minister.glb', await exportMinister());
await writeFile(outdir + '/cymbalist.glb', await exportCymbalist());
for (const [name, model] of Object.entries(models)) {
  const bytes = await exportMember(model);
  await writeFile(outdir + '/' + name + '.glb', bytes);
  // Offline viewers can load one local script at a time without a file server.
  await writeFile(
    outdir + '/portraits/' + name + '.js',
    `document.currentScript.model="${Buffer.from(bytes).toString('base64')}";`,
  );
}

await build({
  bundle: true,
  minify: true,
  target: 'es2022',
  format: 'iife',
  legalComments: 'inline',

  loader: { '.glb': 'binary', '.mp3': 'dataurl' },
  entryPoints: { gallery: 'preview/example.ts', members: 'preview/members.ts' },
  outdir,
});
for (const file of ['index.html', 'gallery.css', 'broadcast.css', 'members.html', 'members.css']) {
  await copyFile('preview/' + file, outdir + '/' + file);
}
await copyFile('node_modules/three/LICENSE', outdir + '/three-LICENSE.txt');
