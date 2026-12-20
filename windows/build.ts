// Builds the app into dist/: the page (app.js, style.css, index.html) and
// Electron's two scripts.
import { cpSync, mkdirSync, rmSync } from 'node:fs';

const started = Date.now();
rmSync('dist', { recursive: true, force: true });
mkdirSync('dist', { recursive: true });

const page = await Bun.build({
	entrypoints: ['src/app/main.ts'],
	outdir: 'dist',
	naming: 'app.js',
	target: 'browser',
	format: 'iife',
	minify: process.argv.includes('--dev') ? false : true,
	sourcemap: 'none',
});
const shell = await Bun.build({
	entrypoints: ['src/electron/main.ts', 'src/electron/preload.ts'],
	outdir: 'dist',
	naming: '[name].cjs',
	target: 'node',
	format: 'cjs',
	external: ['electron'],
});
for (const result of [page, shell]) {
	if (!result.success) {
		for (const log of result.logs) console.error(log);
		process.exit(1);
	}
}
cpSync('src/app/index.html', 'dist/index.html');
cpSync('src/app/style.css', 'dist/style.css');
console.log(`built dist/ in ${Date.now() - started} ms`);
