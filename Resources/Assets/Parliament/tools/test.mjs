import { execFileSync } from 'node:child_process';
import { build } from 'esbuild';

// Run only the suites built from this checkout. Other branches can leave
// obsolete bundles in the shared runtime directory.
const { metafile } = await build({
  entryPoints: ['tests/*.test.mjs'],
  outdir: '../../../runtime/parliament-tests',
  outExtension: { '.js': '.mjs' },
  bundle: true,
  platform: 'node',
  format: 'esm',
  metafile: true,
});
execFileSync(process.execPath, ['--test', ...Object.keys(metafile.outputs)], { stdio: 'inherit' });
