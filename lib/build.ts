// Builds dist/: the library as plain JavaScript another app can import, with
// its types. Nothing in it needs installing: pako and fast-png are inside.
//
//   dist/index.js    the board, seeing it, drawing on it (runs anywhere)
//   dist/editor.js   <compartment-board>, the editor (needs a browser)
//   dist/cli.js      the compartment command (needs bun or node)
import { rmSync } from 'node:fs';

const started = Date.now();
rmSync('dist', { recursive: true, force: true });

const web = await Bun.build({
	entrypoints: ['src/index.ts', 'src/editor/index.ts'],
	outdir: 'dist',
	naming: { entry: '[dir]/[name].js' },
	target: 'browser',
	format: 'esm',
	minify: true,
});
const tool = await Bun.build({
	entrypoints: ['src/cli.ts'],
	outdir: 'dist',
	naming: 'cli.js',
	target: 'node',
	format: 'esm',
	minify: true,
});
for (const result of [web, tool]) {
	if (!result.success) {
		for (const log of result.logs) console.error(log);
		process.exit(1);
	}
}
// src/editor/index.ts comes out as dist/editor/index.js; the package calls it dist/editor.js
const { renameSync, rmdirSync } = await import('node:fs');
renameSync('dist/editor/index.js', 'dist/editor.js');
rmdirSync('dist/editor');

const types = Bun.spawnSync(['bunx', 'tsc', '-p', 'tsconfig.build.json'], { stdout: 'inherit', stderr: 'inherit' });
if (types.exitCode !== 0) process.exit(types.exitCode ?? 1);
console.log(`built dist/ in ${Date.now() - started} ms`);
