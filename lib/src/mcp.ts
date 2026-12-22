// The board as tools for an agent harness: a Model Context Protocol server
// on stdin and stdout (`compartment mcp`). A harness that speaks MCP (Claude
// Code, ruri, any other) gets to read a board, look at any part of it, and
// draw on it.

import { existsSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { basename, resolve } from 'node:path';
import { Session, Step } from './act/session';
import { FITS, Fit } from './see/picture';

type Content = { type: 'text'; text: string } | { type: 'image'; data: string; mimeType: string };

const STEPS = `Steps, done in order (it stops at the first that can't be done):
{"do":"text","at":[x,y],"text":"…","size":3}  block letters; size 3 is 21 px tall
{"do":"line"|"arrow","from":[x,y],"to":[x,y]}
{"do":"path","points":[[x,y],…]}
{"do":"rect"|"ellipse","at":[x,y,w,h],"fill":"#rrggbb"}  fill is optional; rect takes "round": radius
{"do":"box","at":[x,y,w,h],"label":"…"}  draws a rectangle with the label in it and makes it a box: a shape that leads into a canvas of its own
{"do":"box","at":[x,y]}  the closed shape already drawn round that point becomes a box
{"do":"enter","box":"name"}  go inside a box, to draw there   {"do":"leave"}  back out
{"do":"rename","box":"name","name":"new name"}
{"do":"fill","at":[x,y],"color":"#rrggbb"}  the bucket   {"do":"erase","at":[x,y,w,h]}
{"do":"layer","name":"…"}  a new layer   {"do":"undo"}
Any drawing step takes "color" ("#rrggbb"; default "ink": white on dark paper, black on light) and "width" (the pen, default 4).
Places are canvas pixels, x right and y down; each canvas has its own, and a new box's canvas is centred on (0, 0).`;

const TOOLS = [
	{
		name: 'board_outline',
		description:
			"Read a Compartmentalize board (.compartment file) in words: every canvas, the boxes that lead into further canvases, the objects placed on it by name, where each thing is, and how many tokens of pictures it takes to see. Start here; it's cheap. Then board_see for the whole board or board_look for one part.",
		inputSchema: {
			type: 'object',
			properties: { file: { type: 'string', description: 'Path to the .compartment file' } },
			required: ['file'],
		},
	},
	{
		name: 'board_see',
		description:
			"See a whole board at once: the outline in words, then a picture of every canvas, each as small as its writing still reads (usually a few thousand tokens for everything). Boxes are outlined in red and named on the pictures; what's inside a box is its own picture. The writing is meant to be read from these as they are; use board_look afterwards only for what you can't make out, such as where a long thin arrow ends.",
		inputSchema: {
			type: 'object',
			properties: {
				file: { type: 'string', description: 'Path to the .compartment file' },
				scale: { type: 'number', description: 'Show every canvas at this scale instead (1 is full size)' },
			},
			required: ['file'],
		},
	},
	{
		name: 'board_look',
		description:
			'Look at one canvas of a board, or at a rectangle of it. A whole canvas comes as small as still reads; a rectangle comes at full size (give "at" to read small writing, or to check a detail). The reply says how picture points map to canvas pixels.',
		inputSchema: {
			type: 'object',
			properties: {
				file: { type: 'string', description: 'Path to the .compartment file' },
				in: { type: 'string', description: 'Which canvas: the boxes to go through from the top, like "Box 1/Box 1.2". Leave out for the top canvas.' },
				at: { type: 'array', items: { type: 'number' }, minItems: 4, maxItems: 4, description: '[x, y, w, h] in canvas pixels; leave out for all of the drawing' },
				scale: { type: 'number', description: 'Picture pixels per canvas pixel, at most (1 is full size)' },
			},
			required: ['file'],
		},
	},
	{
		name: 'board_draw',
		description: `Draw on a board and save it. Makes the file if it isn't there. Replies with what each step did and a picture of the canvas afterwards.\n${STEPS}`,
		inputSchema: {
			type: 'object',
			properties: {
				file: { type: 'string', description: 'Path to the .compartment file (made if missing)' },
				in: { type: 'string', description: 'Which canvas to start on, like "Box 1/Box 1.2". Leave out for the top canvas.' },
				steps: { type: 'array', items: { type: 'object' }, description: 'The steps, in order' },
				paper: { type: 'string', enum: ['dark', 'light'], description: 'For a new board: black paper (default) or white' },
			},
			required: ['file', 'steps'],
		},
	},
];

export interface ServerOptions {
	fit?: Fit;
	root?: string;		// relative paths are from here (default: the working directory)
}

const text = (t: string): Content => ({ type: 'text', text: t });
const image = (png: Uint8Array): Content => ({ type: 'image', data: Buffer.from(png).toString('base64'), mimeType: 'image/png' });

// One tool call. Throws with something worth reading when it can't be done.
export function callTool(name: string, args: Record<string, unknown>, options: ServerOptions = {}): Content[] {
	const fit = options.fit ?? FITS.hires;
	if (typeof args.file !== 'string' || !args.file) throw new Error('file has to be the path of a .compartment file.');
	const file = resolve(options.root ?? process.cwd(), args.file);
	const title = basename(file).replace(/\.compartment$/i, '');
	const open = (): Session => {
		if (!existsSync(file)) throw new Error(`There's no file at ${file}.`);
		return Session.open(new Uint8Array(readFileSync(file)));
	};
	const scale = typeof args.scale === 'number' && args.scale > 0 ? args.scale : undefined;

	if (name === 'board_outline') return [text(open().outlineText(title, { fit }))];

	if (name === 'board_see') {
		const packed = open().pack({ fit, title, scale });
		const out: Content[] = [text(packed.text)];
		for (const p of packed.pictures) out.push(text(`${p.name}: ${p.path.join(' / ') || 'top canvas'}`), image(p.png));
		return out;
	}

	if (name === 'board_look') {
		const session = open();
		const problem = session.goto(typeof args.in === 'string' ? args.in : '');
		if (problem) throw new Error(problem);
		let at;
		if (args.at !== undefined) {
			const a = args.at as number[];
			if (!Array.isArray(a) || a.length !== 4 || !a.every((n) => typeof n === 'number' && Number.isFinite(n)) || a[2] <= 0 || a[3] <= 0)
				throw new Error('at has to be [x, y, w, h] in canvas pixels.');
			at = { x: a[0], y: a[1], w: a[2], h: a[3] };
		}
		const shot = session.look({ at, scale, fit });
		if (!shot) return [text(`Nothing is drawn on ${session.where}.`)];
		const s = +shot.scale.toFixed(3);
		return [
			text(`${session.where}: ${shot.region.w}×${shot.region.h} at (${shot.region.x}, ${shot.region.y}), shown ×${s} (${shot.width}×${shot.height}). A point (px, py) in the picture is (${shot.region.x} + px/${s}, ${shot.region.y} + py/${s}) on the canvas.`),
			image(shot.png),
		];
	}

	if (name === 'board_draw') {
		if (!Array.isArray(args.steps) || !args.steps.length) throw new Error('steps has to be a list of steps.');
		const made = !existsSync(file);
		const session = made ? Session.blank(args.paper === 'light' ? 'light' : 'dark') : open();
		const problem = session.goto(typeof args.in === 'string' ? args.in : '');
		if (problem) throw new Error(problem);
		const results = session.act(args.steps as Step[]);
		const failed = results.find((r) => !r.ok);
		const lines = results.map((r, i) => `${i + 1}. ${r.ok ? '' : "COULDN'T: "}${r.said}`);
		if (failed && results.length < (args.steps as unknown[]).length) lines.push(`Stopped there: ${(args.steps as unknown[]).length - results.length} step(s) not done.`);
		const did = results.filter((r) => r.ok).length;
		if (did) {
			// Written beside the file first, so a crash can't leave half a board
			const temp = `${file}.${process.pid}.tmp`;
			writeFileSync(temp, session.save());
			renameSync(temp, file);
			lines.push(`${made ? 'Made' : 'Saved'} ${file}. Now on ${session.where}.`);
		} else lines.push('Nothing was changed.');
		const out: Content[] = [text(lines.join('\n'))];
		const shot = did ? session.look({ fit }) : null;
		if (shot) out.push(image(shot.png));
		return out;
	}

	throw new Error(`There's no tool called ${name}.`);
}

const VERSIONS = ['2025-06-18', '2025-03-26', '2024-11-05'];

// Answers one JSON-RPC message; null when it needs no answer
export function answer(message: any, options: ServerOptions = {}): object | null {
	const { id, method, params } = message ?? {};
	const reply = (result: object) => ({ jsonrpc: '2.0', id, result });
	if (method === 'initialize') {
		const asked = params?.protocolVersion;
		return reply({
			protocolVersion: VERSIONS.includes(asked) ? asked : VERSIONS[0],
			capabilities: { tools: {} },
			serverInfo: { name: 'compartmentalize', version: '0.1.0' },
			instructions: 'Compartmentalize boards: drawings on an infinite canvas where any closed shape can be a box leading into a canvas of its own. board_outline first, then board_see or board_look; board_draw to draw.',
		});
	}
	if (method === 'ping') return reply({});
	if (method === 'tools/list') return reply({ tools: TOOLS });
	if (method === 'tools/call') {
		try {
			return reply({ content: callTool(params?.name, params?.arguments ?? {}, options) });
		} catch (e) {
			return reply({ content: [text((e as Error).message)], isError: true });
		}
	}
	if (id === undefined) return null;		// a notification
	return { jsonrpc: '2.0', id, error: { code: -32601, message: `Method not found: ${method}` } };
}

// Serve on stdin and stdout, a message a line, until stdin closes
export async function serve(options: ServerOptions = {}) {
	const decoder = new TextDecoder();
	let pending = '';
	for await (const chunk of process.stdin as AsyncIterable<Uint8Array>) {
		pending += decoder.decode(chunk, { stream: true });
		for (;;) {
			const end = pending.indexOf('\n');
			if (end < 0) break;
			const line = pending.slice(0, end).trim();
			pending = pending.slice(end + 1);
			if (!line) continue;
			let out: object | null;
			try {
				out = answer(JSON.parse(line), options);
			} catch {
				out = { jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } };
			}
			if (out) process.stdout.write(JSON.stringify(out) + '\n');
		}
	}
}
