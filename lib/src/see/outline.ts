// What a board holds, in words: every canvas, how big its drawing is, the
// boxes that lead further in, the objects placed on it, and the separate
// things drawn on it. This is what a model reads first, before any picture:
// it says what there is and where, so it knows where to look.

import { Board, Canvas, Portal, Rect } from '../core/board';
import { FITS, Fit, contentBounds, imageTokens, pieces, placedBounds, see } from './picture';

export interface Part {
	rect: Rect;			// on the canvas, tight round the drawing
	ink: number;		// how many pixels of it are drawn on
}

export interface Survey {
	content: Rect | null;	// round everything on the canvas
	parts: Part[];			// the separate things on it, in reading order
	pen: number;			// how wide its lines are, in pixels (0 when it's bare)
}

// How small a picture can be and still be read: its lines have to stay about
// a pixel and a half wide. (Measured on handwritten boards: writing was read
// without a mistake down to lines of 1.1 to 1.4 pixels, and misread below.)
const LEGIBLE_LINE = 1.6;

export function legibleScale(pen: number): number {
	if (!(pen > 0)) return 1;
	return Math.min(1, Math.max(0.2, LEGIBLE_LINE / pen));
}

// The separate things on a canvas: drawing that's joined, or closer together
// than `gap` pixels, counts as one.
export function parts(board: Board, canvas: Canvas, gap = 32): Part[] {
	return survey(board, canvas, gap).parts;
}

export function survey(board: Board, canvas: Canvas, gap = 32): Survey {
	const bounds = contentBounds(board, canvas);
	if (!bounds) return { content: null, parts: [], pen: 0 };
	const seen = see(board, canvas, bounds);
	const w = seen.width, h = seen.height, d = seen.data;
	const [pr, pg, pb] = canvas.color;
	const CELL = 8;
	const gw = Math.ceil(w / CELL), gh = Math.ceil(h / CELL);
	const drawn = new Uint32Array(gw * gh);
	// The pen's width is the usual length of a short run of drawn pixels,
	// across or down: a line crossed is as long as the pen is wide
	const RUNS = 64;
	const runs = new Uint32Array(RUNS + 1);
	const down = new Uint16Array(w);
	for (let y = 0; y < h; y++) {
		const row = Math.floor(y / CELL) * gw;
		let run = 0;
		for (let x = 0, i = y * w * 4; x < w; x++, i += 4) {
			if (d[i] !== pr || d[i + 1] !== pg || d[i + 2] !== pb) {
				drawn[row + Math.floor(x / CELL)]++;
				run++;
				if (down[x] < 65535) down[x]++;
			} else {
				if (run) runs[Math.min(RUNS, run)]++;
				if (down[x]) runs[Math.min(RUNS, down[x])]++;
				run = 0;
				down[x] = 0;
			}
		}
		if (run) runs[Math.min(RUNS, run)]++;
	}
	for (let x = 0; x < w; x++) if (down[x]) runs[Math.min(RUNS, down[x])]++;
	let total = 0;
	for (let n = 1; n <= RUNS; n++) total += runs[n];
	let pen = 0;
	for (let n = 1, sum = 0; n <= RUNS && total; n++) {
		sum += runs[n];
		if (sum >= total * 0.3) {
			pen = n;
			break;
		}
	}
	// Spread each drawn cell half the gap each way, so near things touch
	const reach = Math.max(0, Math.ceil(gap / 2 / CELL));
	const spread = new Uint8Array(gw * gh);
	for (let y = 0; y < gh; y++)
		for (let x = 0; x < gw; x++) {
			if (!drawn[y * gw + x]) continue;
			for (let j = Math.max(0, y - reach); j <= Math.min(gh - 1, y + reach); j++)
				spread.fill(1, j * gw + Math.max(0, x - reach), j * gw + Math.min(gw - 1, x + reach) + 1);
		}
	const out: Part[] = [];
	const stack: number[] = [];
	for (let start = 0; start < spread.length; start++) {
		if (spread[start] !== 1) continue;
		let x0 = Infinity, y0 = Infinity, x1 = -1, y1 = -1, ink = 0;
		spread[start] = 2;
		stack.push(start);
		while (stack.length) {
			const at = stack.pop()!;
			const cx = at % gw, cy = (at - cx) / gw;
			if (drawn[at]) {
				ink += drawn[at];
				if (cx < x0) x0 = cx;
				if (cx > x1) x1 = cx;
				if (cy < y0) y0 = cy;
				if (cy > y1) y1 = cy;
			}
			for (let j = Math.max(0, cy - 1); j <= Math.min(gh - 1, cy + 1); j++)
				for (let i = Math.max(0, cx - 1); i <= Math.min(gw - 1, cx + 1); i++) {
					const n = j * gw + i;
					if (spread[n] === 1) {
						spread[n] = 2;
						stack.push(n);
					}
				}
		}
		if (x1 < 0) continue;
		const rect: Rect = { x: bounds.x + x0 * CELL, y: bounds.y + y0 * CELL, w: 0, h: 0 };
		rect.w = Math.min(bounds.x + w, bounds.x + (x1 + 1) * CELL) - rect.x;
		rect.h = Math.min(bounds.y + h, bounds.y + (y1 + 1) * CELL) - rect.y;
		out.push({ rect, ink });
	}
	// Reading order: rows of things, top to bottom; within a row, left to right
	out.sort((a, b) => a.rect.y - b.rect.y);
	const rows: Part[][] = [];
	for (const part of out) {
		const row = rows[rows.length - 1];
		const middle = part.rect.y + part.rect.h / 2;
		// In the row when its top is above the middle of something already there
		if (row && row.some((p) => part.rect.y < p.rect.y + p.rect.h / 2 || middle < p.rect.y + p.rect.h)) row.push(part);
		else rows.push([part]);
	}
	return { content: bounds, parts: rows.flatMap((row) => row.sort((a, b) => a.rect.x - b.rect.x)), pen };
}


export interface CanvasOutline {
	path: string[];				// the boxes you go through to get here; empty for the top canvas
	name: string;
	content: Rect | null;		// round everything on it; null when it's bare
	layers: { name: string; visible: boolean }[];
	boxes: { name: string; id: string; rect: Rect; inside: 'canvas' | 'empty' }[];
	objects: { name: string; rect: Rect; scale: number; turned: number }[];
	parts: Part[];
	pen: number;				// how wide its lines are
	scale: number;				// the smallest it can be shown and still be read
	pieces: Rect[];				// the rectangles that show all of it at that scale
	tokens: number;				// what those pictures cost a model
	fullTokens: number;			// ...and what full size would cost
}

export interface BoardOutline {
	canvases: CanvasOutline[];		// the top canvas first, then each box's, depth first
	objects: { name: string; id: string; size: { w: number; h: number }; uses: { path: string[]; count: number }[] }[];
	deepest: number;
	tokens: number;					// to show every canvas, readable
	fullTokens: number;				// ...and at full size
}

export function pathOf(canvas: Canvas): string[] {
	return canvas.path.slice(1).map((c) => c.name);
}

// Find a canvas by the boxes you go through to reach it: names, or ids (or
// the start of one). Returns why not, otherwise.
export function canvasAt(board: Board, path: string[] | string | undefined): Canvas | string {
	const steps = (typeof path === 'string' ? path.split('/') : path ?? []).map((s) => s.trim()).filter((s) => s && s.toLowerCase() !== 'canvas');
	let canvas = board.root;
	for (const step of steps) {
		const wanted = step.toLowerCase();
		const box: Portal | undefined =
			canvas.portals.find((p) => p.name.toLowerCase() === wanted) ??
			canvas.portals.find((p) => p.id.toLowerCase() === wanted) ??
			canvas.portals.find((p) => wanted.length >= 6 && p.id.toLowerCase().startsWith(wanted));
		if (!box) {
			const names = canvas.portals.map((p) => `"${p.name}"`).join(', ');
			return `There's no box called "${step}" on ${pathOf(canvas).join(' / ') || 'the top canvas'}. ${names ? 'Its boxes: ' + names + '.' : 'It has no boxes.'}`;
		}
		if (!box.child) return `Nobody has been inside "${box.name}" yet: it has no canvas of its own.`;
		box.child.parent = canvas;
		box.child.portal = box;
		canvas = box.child;
	}
	return canvas;
}

export interface OutlineOptions {
	fit?: Fit;
	gap?: number;				// see parts()
	scale?: number | 'legible';	// how big pictures are to be (default: as small as still reads)
}

const cost = (rects: Rect[], scale: number) =>
	rects.reduce((sum, r) => sum + imageTokens(Math.max(1, Math.round(r.w * scale)), Math.max(1, Math.round(r.h * scale))), 0);

export function outline(board: Board, options: OutlineOptions = {}): BoardOutline {
	const fit = options.fit ?? FITS.hires;
	const canvases: CanvasOutline[] = [];
	const uses = new Map<string, Map<string, { path: string[]; count: number }>>();
	let deepest = 0;

	const walk = (canvas: Canvas, path: string[]) => {
		deepest = Math.max(deepest, path.length);
		const { content, parts: things, pen } = survey(board, canvas, options.gap);
		const scale = typeof options.scale === 'number' ? Math.min(1, options.scale) : legibleScale(pen);
		const shots = content ? pieces(content, fit, scale, Math.round(96 / scale)) : [];
		const full = content ? pieces(content, fit) : [];
		const entry: CanvasOutline = {
			path,
			name: canvas.name,
			content,
			layers: canvas.sheets.map((s) => ({ name: s.name, visible: s.visible })),
			boxes: canvas.portals.map((p) => ({ name: p.name, id: p.id, rect: { ...p.bounds }, inside: p.child ? 'canvas' : 'empty' })),
			objects: [],
			parts: things,
			pen,
			scale,
			pieces: shots,
			tokens: cost(shots, scale),
			fullTokens: cost(full, 1),
		};
		for (const placed of canvas.placed) {
			const object = board.objectWithId(placed.object);
			const rect = placedBounds(board, placed);
			if (!object || !rect) continue;
			entry.objects.push({ name: object.name, rect, scale: placed.scale, turned: Math.round((placed.rotation * 180) / Math.PI) });
			const where = uses.get(object.id) ?? new Map();
			const key = path.join('\u0000');
			const use = where.get(key) ?? { path, count: 0 };
			use.count++;
			where.set(key, use);
			uses.set(object.id, where);
		}
		canvases.push(entry);
		for (const p of canvas.portals)
			if (p.child) {
				p.child.parent = canvas;
				p.child.portal = p;
				walk(p.child, [...path, p.name]);
			}
	};
	walk(board.root, []);

	return {
		canvases,
		objects: board.objects.map((o) => ({
			name: o.name,
			id: o.id,
			size: { w: o.bitmap?.width ?? 0, h: o.bitmap?.height ?? 0 },
			uses: [...(uses.get(o.id)?.values() ?? [])],
		})),
		deepest,
		tokens: canvases.reduce((sum, c) => sum + c.tokens, 0),
		fullTokens: canvases.reduce((sum, c) => sum + c.fullTokens, 0),
	};
}

const at = (r: Rect) => `${r.w}×${r.h} at (${r.x}, ${r.y})`;
const where = (path: string[]) => (path.length ? path.join(' / ') : 'top canvas');

// The outline as a page of text. Sizes and places are in canvas pixels, the
// numbers a picture of a rectangle is asked for with.
export function outlineText(o: BoardOutline, title = 'Board', pictures?: (canvas: CanvasOutline, index: number) => string[]): string {
	const lines: string[] = [];
	const n = o.canvases.length;
	lines.push(`# ${title}`);
	lines.push(`${n} canvas${n === 1 ? '' : 'es'}, ${o.deepest} deep; ${o.objects.length} object${o.objects.length === 1 ? '' : 's'}. Pictures of every canvas, small but readable: about ${o.tokens} tokens (${o.fullTokens} at full size).`);
	lines.push(`A box is a closed shape that leads into a canvas of its own; what's inside a box can't be seen from outside it. Places are x, y in canvas pixels (x right, y down), each canvas with its own.`);
	o.canvases.forEach((c, index) => {
		lines.push('');
		lines.push(`## ${where(c.path)}`);
		if (!c.content) {
			lines.push('Nothing drawn.');
		} else {
			lines.push(`Drawing: ${at(c.content)}, lines about ${c.pen} px wide. Readable at ×${+c.scale.toFixed(2)}: ${c.pieces.length} picture${c.pieces.length === 1 ? '' : 's'}, ${c.tokens} tokens (full size: ${c.fullTokens}).`);
		}
		const layers = c.layers.filter((l, i) => i > 0 || !l.visible);
		if (layers.length) lines.push(`Layers: ${c.layers.map((l) => l.name + (l.visible ? '' : ' (hidden)')).join(', ')}.`);
		if (c.boxes.length) {
			lines.push(`Boxes (${c.boxes.length}):`);
			for (const b of c.boxes) lines.push(`- "${b.name}" ${at(b.rect)}${b.inside === 'canvas' ? ' → has a canvas inside' : ' → never opened'}`);
		}
		if (c.objects.length) {
			lines.push(`Objects placed (${c.objects.length}):`);
			for (const p of c.objects)
				lines.push(`- "${p.name}" ${at(p.rect)}${p.scale !== 1 ? `, ×${+p.scale.toFixed(2)}` : ''}${p.turned ? `, turned ${p.turned}°` : ''}`);
		}
		if (c.parts.length > 1) {
			lines.push(`Separate things drawn (${c.parts.length}), in reading order:`);
			c.parts.forEach((p, i) => lines.push(`- ${i + 1}: ${at(p.rect)}`));
		}
		if (pictures) lines.push(...pictures(c, index));
	});
	if (o.objects.length) {
		lines.push('');
		lines.push('## Objects');
		lines.push('An object is one drawing placed in many spots; change it and every copy changes.');
		for (const x of o.objects) {
			const spots = x.uses.map((u) => `${where(u.path)}${u.count > 1 ? ` ×${u.count}` : ''}`).join('; ');
			lines.push(`- "${x.name}" ${x.size.w}×${x.size.h}: ${spots || 'not placed anywhere'}`);
		}
	}
	return lines.join('\n') + '\n';
}
