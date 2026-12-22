#!/usr/bin/env bun
// compartment: a board from the command line.
//
//   compartment outline <board>                    what's on it, in words
//   compartment look <board> -o picture.png        a picture of a canvas, or part of one
//   compartment pack <board> -o folder             the whole board, ready to hand to a model
//   compartment draw <board> steps.json            draw on it (and make it, if it isn't there)
//   compartment mcp                                the same as tools for an agent harness

import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, join } from 'node:path';
import { Board, Rect } from './core/board';
import { canvasAt, legibleScale, outline, outlineText, survey } from './see/outline';
import { boxMarks, pack } from './see/pack';
import { FITS, Fit, contentBounds, picture } from './see/picture';
import { callTool, serve } from './mcp';

const HELP = `compartment: Compartmentalize boards from the command line

  compartment outline <board> [--json]
      What the board holds, in words: every canvas, its boxes, the objects
      placed on it, and how many pictures it takes to show.

  compartment look <board> -o <picture.png> [--in "Box 1/Box 1.2"] [--at x,y,w,h]
                   [--scale 1|legible|0.5] [--no-marks]
      A picture of one canvas (the top one unless --in names another), or of
      a rectangle of it. Shrunk to fit what a model takes in if it has to be.

  compartment pack <board> -o <folder> [--scale legible|1|0.5] [--no-marks]
      The whole board for a model: board.md and a picture of every canvas.

  compartment draw <board> <steps.json | -> [--in "Box 1"] [--paper dark|light]
      Draw on a board and save it; the board is made if it isn't there. The
      steps are a JSON list, from a file or from stdin (-), like
      [{"do":"box","at":[0,0,240,100],"label":"API"},{"do":"enter","box":"API"}]

  compartment mcp
      Serve the board as tools (outline, see, look, draw) to an agent harness
      over the Model Context Protocol, on stdin and stdout.

  Everywhere: --fit hires|standard   which models the pictures are for
              (hires: Claude Opus 4.7 and later; standard: earlier ones)
`;

function fail(message: string): never {
	console.error(message);
	process.exit(1);
}

const args = process.argv.slice(2);
const flags = new Map<string, string>();
const words: string[] = [];
const SWITCHES = ['json', 'no-marks', 'help'];
for (let i = 0; i < args.length; i++) {
	const a = args[i];
	if (a === '-o') flags.set('o', args[++i] ?? '');
	else if (a === '-h') flags.set('help', '');
	else if (a.startsWith('--')) {
		const [key, value] = a.slice(2).split('=', 2);
		if (value !== undefined) flags.set(key, value);
		else if (SWITCHES.includes(key)) flags.set(key, '');
		else flags.set(key, args[++i] ?? '');
	} else words.push(a);
}

const [command, file] = words;
if (!command || flags.has('help') || command === 'help') {
	console.log(HELP);
	process.exit(command || flags.has('help') ? 0 : 1);
}
const fitName = flags.get('fit') ?? 'hires';
if (!FITS[fitName]) fail(`--fit is hires or standard, not "${fitName}".`);
if (command === 'mcp') {
	await serve({ fit: FITS[fitName] });
	process.exit(0);
}
if (!file) fail(`Which board? Give a .compartment file.\n\n${HELP}`);
if (command === 'draw') {
	const from = words[2] || fail('Which steps? Give a JSON file, or - to read them from stdin.');
	let steps: unknown;
	try {
		steps = JSON.parse(from === '-' ? await Bun.stdin.text() : readFileSync(from, 'utf8'));
	} catch (e) {
		fail(`The steps aren't JSON: ${(e as Error).message}`);
	}
	try {
		const said = callTool('board_draw', { file, steps, in: flags.get('in'), paper: flags.get('paper') }, { fit: FITS[fitName] });
		for (const part of said) if (part.type === 'text') console.log(part.text);
		process.exit(said.some((p) => p.type === 'text' && p.text.includes("COULDN'T")) ? 1 : 0);
	} catch (e) {
		fail((e as Error).message);
	}
}

let board: Board;
try {
	board = Board.read(new Uint8Array(readFileSync(file)));
} catch (e) {
	fail(`${file}: ${(e as Error).message}`);
}
const title = basename(file).replace(/\.compartment$/i, '');
const fit: Fit = FITS[fitName];
const scaleFlag = flags.get('scale');
const scale: number | 'legible' | undefined =
	scaleFlag === undefined ? undefined : scaleFlag === 'legible' ? 'legible' : Number(scaleFlag) > 0 ? Number(scaleFlag) : fail(`--scale is a number like 0.5, or "legible", not "${scaleFlag}".`);

if (command === 'outline') {
	const o = outline(board, { fit, scale });
	console.log(flags.has('json') ? JSON.stringify(o, null, '\t') : outlineText(o, title));
} else if (command === 'look') {
	const out = flags.get('o') || fail('Where should the picture go? Add -o picture.png');
	const canvas = canvasAt(board, flags.get('in'));
	if (typeof canvas === 'string') fail(canvas);
	let region: Rect | null;
	if (flags.has('at')) {
		const [x, y, w, h] = (flags.get('at') ?? '').split(',').map(Number);
		if (![x, y, w, h].every(Number.isFinite) || w <= 0 || h <= 0) fail('--at is x,y,w,h in canvas pixels, like --at 0,0,800,600');
		region = { x, y, w, h };
	} else region = contentBounds(board, canvas);
	if (!region) fail('Nothing is drawn on that canvas.');
	// A named rectangle is shown as big as fits; a whole canvas, as small as still reads
	const most = scale === 'legible' || (scale === undefined && !flags.has('at')) ? legibleScale(survey(board, canvas).pen) : scale ?? 1;
	const path = canvas.path.slice(1).map((c) => c.name);
	const shot = picture(board, canvas, region, { fit, scale: most, marks: flags.has('no-marks') ? undefined : boxMarks(board, path) });
	writeFileSync(out, shot.png);
	const s = +shot.scale.toFixed(3);
	console.log(`${out}: ${shot.width}×${shot.height}, ${shot.tokens} tokens. Shows ${shot.region.w}×${shot.region.h} at (${shot.region.x}, ${shot.region.y}) of ${path.join(' / ') || 'the top canvas'}, ×${s}.`);
	console.log(`A point (px, py) in it is (${shot.region.x} + px/${s}, ${shot.region.y} + py/${s}) on the canvas.`);
} else if (command === 'pack') {
	const out = flags.get('o') || fail('Where should it go? Add -o folder');
	const packed = pack(board, { fit, scale, title, marks: !flags.has('no-marks') });
	mkdirSync(out, { recursive: true });
	writeFileSync(join(out, 'board.md'), packed.text);
	for (const p of packed.pictures) writeFileSync(join(out, p.name), p.png);
	console.log(`${out}: board.md and ${packed.pictures.length} picture${packed.pictures.length === 1 ? '' : 's'}, about ${packed.tokens} tokens of pictures and ${Math.round(packed.text.length / 3.5)} of words.`);
} else fail(`There's no "${command}" command.\n\n${HELP}`);
