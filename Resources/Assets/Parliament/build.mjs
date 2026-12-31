import { pathToFileURL } from 'node:url';
import { build } from 'esbuild';
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';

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
const template = await readFile('preview/index.html', 'utf8');
const controls = await readFile('preview/playback.html', 'utf8');
await writeFile(outdir + '/index.html', template.replace('<!-- playback -->', controls));
for (const file of ['gallery.css', 'broadcast.css', 'members.html', 'members.css']) {
  await copyFile('preview/' + file, outdir + '/' + file);
}
await copyFile('node_modules/three/LICENSE', outdir + '/three-LICENSE.txt');

// Ship only the screening player and portable models. No rehearsal, draw,
// sample speeches, model scripts or source maps are served by Vapor.
const publicPath = '/assets/parliament/3d';
const site = '../../../Public' + publicPath;
await mkdir(site, { recursive: true });
for (const name of [...Object.keys(models), 'minister', 'cymbalist']) {
  await copyFile(outdir + '/' + name + '.glb', site + '/' + name + '.glb');
}
await copyFile('node_modules/three/LICENSE', site + '/three-LICENSE.txt');
await build({
  entryPoints: ['site/player.ts'],
  bundle: true,
  minify: true,
  target: 'es2022',
  format: 'iife',
  legalComments: 'inline',
  loader: { '.html': 'text', '.mp3': 'file' },
  assetNames: '[name]',
  publicPath,
  outdir: site,
});
