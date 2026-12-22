// A board: the tree of infinite canvases a .compartment file holds.
//
// World coordinates run right and down. Each canvas keeps its pixels in
// bitmaps that cover a rectangle of the world (the frame) and grow when
// something is drawn outside it. Pixels are RGBA with straight alpha, in the
// Mac's Generic RGB (see color.ts), row 0 at the top of the frame.

import { inflate, inflateRaw, deflateRaw } from 'pako';
import { PlistDict, PlistValue, isDict, parseBplist, serializeBplist } from './bplist';
import { Bitmap, MAX_DIMENSION, MAX_PIXELS, decodeBoardPng, encodeBoardPng, newBitmap, pngSize } from './png';
import { UndoStack } from './undo';

export interface Rect { x: number; y: number; w: number; h: number }
export interface View { cx: number; cy: number; scale: number }
export type Pixel = [number, number, number, number];

export const FORMAT = 'compartmentalize';
export const VERSION = 1;
export const MIN_SCALE = 0.05;
export const MAX_SCALE = 64;
const MAX_DEPTH = 64;
const MAX_LAYERS = 256;
const MAX_PORTALS = 1024;
const GROW_CHUNK = 512;

export const rectsMeet = (a: Rect, b: Rect) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
export const unionRect = (a: Rect, b: Rect): Rect => {
	if (a.w <= 0 || a.h <= 0) return { ...b };
	if (b.w <= 0 || b.h <= 0) return { ...a };
	const x = Math.min(a.x, b.x), y = Math.min(a.y, b.y);
	return { x, y, w: Math.max(a.x + a.w, b.x + b.w) - x, h: Math.max(a.y + a.h, b.y + b.h) - y };
};
export const clipRect = (a: Rect, b: Rect): Rect => {
	const x = Math.max(a.x, b.x), y = Math.max(a.y, b.y);
	return { x, y, w: Math.max(0, Math.min(a.x + a.w, b.x + b.w) - x), h: Math.max(0, Math.min(a.y + a.h, b.y + b.h) - y) };
};

export function newId(): string {
	const c = (globalThis as any).crypto;
	if (c?.randomUUID) return c.randomUUID().toUpperCase();
	return 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, () => ((Math.random() * 16) | 0).toString(16)).toUpperCase();
}

const num = (v: PlistValue | undefined): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : typeof v === 'boolean' ? (v ? 1 : 0) : null);
const str = (v: PlistValue | undefined): string | null => (typeof v === 'string' ? v : null);
const bool = (v: PlistValue | undefined, fallback: boolean): boolean => (typeof v === 'boolean' ? v : typeof v === 'number' ? v !== 0 : fallback);

function rectFrom(v: PlistValue | undefined, positive: boolean, cap: boolean): Rect | null {
	if (!Array.isArray(v) || v.length < 4) return null;
	const [x, y, w, h] = v.slice(0, 4).map(num);
	if (x === null || y === null || w === null || h === null) return null;
	if (Math.abs(x) > 1e9 || Math.abs(y) > 1e9 || w < 0 || h < 0) return null;
	if (positive && (w <= 0 || h <= 0)) return null;
	if (cap && (w > MAX_DIMENSION || h > MAX_DIMENSION)) return null;
	return { x, y, w, h };
}

// The whole-pixel rectangle round a rectangle (NSIntegralRect)
function integral(r: Rect): Rect {
	const x = Math.floor(r.x), y = Math.floor(r.y);
	return { x, y, w: Math.ceil(r.x + r.w) - x, h: Math.ceil(r.y + r.h) - y };
}


// One layer of a canvas. The bottom one (id "bg") is the paper: opaque, and
// the canvas's colour where nothing is drawn. The ones above start clear.
export class Sheet {
	id: string;
	name: string;
	visible = true;
	bitmap: Bitmap;
	rev = 0;		// goes up whenever the pixels change

	constructor(id: string, name: string, bitmap: Bitmap) {
		this.id = id;
		this.name = name;
		this.bitmap = bitmap;
	}
}


// A closed region on a canvas that leads into a canvas of its own
export class Portal {
	bounds: Rect;			// on the parent, whole pixels
	home: Rect;				// the part of the child the box shows
	mask: Uint8Array;		// bounds.w * bounds.h, 255 inside; row r is y = bounds.y + r
	name: string;
	id: string;
	child: Canvas | null = null;
	extra: PlistDict = {};

	constructor(bounds: Rect, home: Rect, mask: Uint8Array, name = 'Box', id = newId()) {
		this.bounds = bounds;
		this.home = home;
		this.mask = mask;
		this.name = name;
		this.id = id;
	}

	contains(x: number, y: number): boolean {
		const c = Math.floor(x - this.bounds.x), r = Math.floor(y - this.bounds.y);
		if (c < 0 || r < 0 || c >= this.bounds.w || r >= this.bounds.h) return false;
		return this.mask[r * this.bounds.w + c] !== 0;
	}

	// How much smaller the child is drawn when seen through the box
	get childScale(): number {
		return this.home.w > 0 ? this.bounds.w / this.home.w : 1;
	}
}


// A drawing kept once and placed in many spots (made on the Mac or iPhone;
// here they're shown and kept, not edited)
export interface BoardObject {
	id: string;
	name: string;
	bitmap: Bitmap | null;
	archive: PlistDict;
}

export interface Placed {
	id: string;
	object: string;
	x: number;
	y: number;
	scale: number;
	rotation: number;
	archive: PlistDict;
}


export class Canvas {
	frame: Rect;
	sheets: Sheet[] = [];
	active = 0;
	nextLayerNumber = 1;
	nextPortalNumber = 1;
	color: Pixel;				// what the paper is made of, as a pixel
	view: View | null = null;
	portals: Portal[] = [];
	placed: Placed[] = [];
	parent: Canvas | null = null;
	portal: Portal | null = null;		// the box in the parent that leads here
	extra: PlistDict = {};			// what the file had that we don't know about
	undo = new UndoStack();

	constructor(frame: Rect, color: Pixel) {
		this.frame = integral(frame);
		this.color = color;
		const paper = newBitmap(this.frame.w, this.frame.h);
		fillBitmap(paper, color);
		this.sheets.push(new Sheet('bg', 'Background', paper));
	}

	get activeSheet(): Sheet {
		return this.sheets[Math.max(0, Math.min(this.sheets.length - 1, this.active))];
	}

	get name(): string {
		return this.portal ? this.portal.name || 'Box' : 'Canvas';
	}

	get path(): Canvas[] {
		const out: Canvas[] = [];
		for (let c: Canvas | null = this; c; c = c.parent) out.unshift(c);
		return out;
	}

	// What an untouched pixel is on this sheet
	blank(sheet: Sheet): Pixel {
		return sheet === this.sheets[0] ? this.color : [0, 0, 0, 0];
	}

	sheetWithId(id: string): Sheet | null {
		return this.sheets.find((s) => s.id === id) ?? null;
	}

	// Smallest box wins, so boxes drawn inside bigger boxes stay reachable
	portalAt(x: number, y: number): Portal | null {
		let best: Portal | null = null;
		let bestArea = Infinity;
		for (const p of this.portals) {
			if (!p.contains(x, y)) continue;
			const area = p.bounds.w * p.bounds.h;
			if (area < bestArea) {
				best = p;
				bestArea = area;
			}
		}
		return best;
	}

	addPortal(p: Portal) {
		this.portals.push(p);
		if (p.child) {
			p.child.parent = this;
			p.child.portal = p;
		}
	}

	removePortal(p: Portal) {
		const i = this.portals.indexOf(p);
		if (i >= 0) this.portals.splice(i, 1);
	}

	// "Box 2" on the top canvas, "Box 2.1" inside it, "Box 2.1.3" deeper still
	nextPortalName(): string {
		const n = this.nextPortalNumber++;
		return this.portal?.name ? `${this.portal.name}.${n}` : `Box ${n}`;
	}

	nextLayerName(): string {
		return `Layer ${this.nextLayerNumber++}`;
	}

	// First visit: the box becomes a whole new canvas
	canvasInside(p: Portal, color: Pixel): Canvas {
		if (!p.child) {
			const child = new Canvas({ x: p.home.x - 256, y: p.home.y - 256, w: p.home.w + 512, h: p.home.h + 512 }, color);
			p.child = child;
		}
		p.child.parent = this;
		p.child.portal = p;
		return p.child;
	}

	// Make sure the bitmaps cover a world rectangle, growing them in generous
	// chunks. Returns false when the canvas is as big as it can get and the
	// rectangle still isn't all inside (drawing is clipped then).
	ensureCovers(r: Rect): boolean {
		const f = this.frame;
		const want = integral(r);
		if (want.w <= 0 || want.h <= 0) return true;
		if (want.x >= f.x && want.y >= f.y && want.x + want.w <= f.x + f.w && want.y + want.h <= f.y + f.h) return true;

		let x0 = Math.min(f.x, Math.floor((want.x - GROW_CHUNK / 2) / GROW_CHUNK) * GROW_CHUNK);
		let y0 = Math.min(f.y, Math.floor((want.y - GROW_CHUNK / 2) / GROW_CHUNK) * GROW_CHUNK);
		let x1 = Math.max(f.x + f.w, Math.ceil((want.x + want.w + GROW_CHUNK / 2) / GROW_CHUNK) * GROW_CHUNK);
		let y1 = Math.max(f.y + f.h, Math.ceil((want.y + want.h + GROW_CHUNK / 2) / GROW_CHUNK) * GROW_CHUNK);

		const fits = (w: number, h: number) => w <= MAX_DIMENSION && h <= MAX_DIMENSION && w * h <= MAX_PIXELS;
		let whole = true;
		if (!fits(x1 - x0, y1 - y0)) {
			// Just what was asked for, without the generous margin
			x0 = Math.min(f.x, want.x);
			y0 = Math.min(f.y, want.y);
			x1 = Math.max(f.x + f.w, want.x + want.w);
			y1 = Math.max(f.y + f.h, want.y + want.h);
			if (!fits(x1 - x0, y1 - y0)) {
				// As far towards it as there's room for
				whole = false;
				const maxW = Math.min(MAX_DIMENSION, Math.floor(MAX_PIXELS / Math.max(1, f.h)));
				if (x1 - x0 > maxW) {
					if (x0 < f.x) x0 = Math.max(x0, x1 - maxW);
					x1 = Math.min(x1, x0 + maxW);
					if (x0 > f.x) x0 = f.x;
					if (x1 < f.x + f.w) x1 = f.x + f.w;
				}
				const maxH = Math.min(MAX_DIMENSION, Math.floor(MAX_PIXELS / Math.max(1, x1 - x0)));
				if (y1 - y0 > maxH) {
					if (y0 < f.y) y0 = Math.max(y0, y1 - maxH);
					y1 = Math.min(y1, y0 + maxH);
					if (y0 > f.y) y0 = f.y;
					if (y1 < f.y + f.h) y1 = f.y + f.h;
				}
				if (!fits(x1 - x0, y1 - y0)) return false;
			}
		}
		if (x0 === f.x && y0 === f.y && x1 === f.x + f.w && y1 === f.y + f.h) return whole;

		const next: Rect = { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
		for (const sheet of this.sheets) {
			const grown = newBitmap(next.w, next.h);
			if (sheet === this.sheets[0]) fillBitmap(grown, this.color);
			const dx = f.x - next.x, dy = f.y - next.y;
			const rowBytes = f.w * 4;
			for (let row = 0; row < f.h; row++)
				grown.data.set(sheet.bitmap.data.subarray(row * rowBytes, row * rowBytes + rowBytes), ((row + dy) * next.w + dx) * 4);
			sheet.bitmap = grown;
			sheet.rev++;
		}
		this.frame = next;
		return whole;
	}

	// The canvas as you see it: its colour with the visible layers over it
	visibleBitmap(region?: Rect): Bitmap {
		const f = this.frame;
		const r = region ? clipRect(region, f) : f;
		const out = newBitmap(Math.max(1, r.w), Math.max(1, r.h));
		const dst = out.data;
		const ox = r.x - f.x, oy = r.y - f.y;
		const [cr, cg, cb] = this.color;
		for (let i = 0; i < dst.length; i += 4) {
			dst[i] = cr;
			dst[i + 1] = cg;
			dst[i + 2] = cb;
			dst[i + 3] = 255;
		}
		for (const sheet of this.sheets) {
			if (!sheet.visible) continue;
			const src = sheet.bitmap.data;
			for (let y = 0; y < r.h; y++) {
				let s = ((y + oy) * f.w + ox) * 4;
				let d = y * r.w * 4;
				for (let x = 0; x < r.w; x++, s += 4, d += 4) {
					const a = src[s + 3];
					if (a === 255) {
						dst[d] = src[s];
						dst[d + 1] = src[s + 1];
						dst[d + 2] = src[s + 2];
					} else if (a !== 0) {
						const k = a / 255;
						dst[d] = Math.round(src[s] * k + dst[d] * (1 - k));
						dst[d + 1] = Math.round(src[s + 1] * k + dst[d + 1] * (1 - k));
						dst[d + 2] = Math.round(src[s + 2] * k + dst[d + 2] * (1 - k));
					}
				}
			}
		}
		return out;
	}

	// The rectangle round everything that isn't blank, or null when it's bare
	inkBounds(): Rect | null {
		const f = this.frame;
		let x0 = f.w, y0 = f.h, x1 = -1, y1 = -1;
		for (const sheet of this.sheets) {
			if (!sheet.visible) continue;
			const [br, bg, bb, ba] = this.blank(sheet);
			const d = sheet.bitmap.data;
			for (let y = 0; y < f.h; y++) {
				let i = y * f.w * 4;
				for (let x = 0; x < f.w; x++, i += 4) {
					if (ba === 0 ? d[i + 3] === 0 : d[i] === br && d[i + 1] === bg && d[i + 2] === bb && d[i + 3] === ba) continue;
					if (x < x0) x0 = x;
					if (x > x1) x1 = x;
					if (y < y0) y0 = y;
					if (y > y1) y1 = y;
				}
			}
		}
		if (x1 < 0) return null;
		return { x: f.x + x0, y: f.y + y0, w: x1 - x0 + 1, h: y1 - y0 + 1 };
	}
}


export function fillBitmap(b: Bitmap, [r, g, bl, a]: Pixel) {
	const d = b.data;
	if (r === g && g === bl && bl === a) {
		d.fill(r);
		return;
	}
	for (let i = 0; i < d.length; i += 4) {
		d[i] = r;
		d[i + 1] = g;
		d[i + 2] = bl;
		d[i + 3] = a;
	}
}


export class Board {
	root: Canvas;
	objects: BoardObject[] = [];
	nextObjectNumber = 1;
	extra: PlistDict = {};

	constructor(root: Canvas) {
		this.root = root;
	}

	static blank(color: Pixel, size = { w: 2048, h: 1536 }): Board {
		return new Board(new Canvas({ x: 0, y: 0, w: size.w, h: size.h }, color));
	}

	objectWithId(id: string): BoardObject | null {
		return this.objects.find((o) => o.id === id) ?? null;
	}

	forEachCanvas(fn: (c: Canvas) => void, from: Canvas = this.root) {
		fn(from);
		for (const p of from.portals) if (p.child) this.forEachCanvas(fn, p.child);
	}

	// ---- Reading ----

	static read(bytes: Uint8Array): Board {
		let file: PlistValue;
		try {
			file = parseBplist(bytes);
		} catch (e) {
			throw new Error("This file isn't a Compartmentalize board.");
		}
		if (!isDict(file) || file.format !== FORMAT || typeof file.version !== 'number')
			throw new Error("This file isn't a Compartmentalize board.");
		if (file.version < 1 || file.version > VERSION)
			throw new Error('This board was made with a newer version of Compartmentalize.');
		const root = readCanvas(file.root, 0);
		if (!root) throw new Error("This board is damaged and can't be opened.");
		const board = new Board(root);
		for (const key of Object.keys(file)) if (!['format', 'version', 'root'].includes(key)) board.extra[key] = file[key];

		const rootDict = file.root as PlistDict;
		if (Array.isArray(rootDict.objects)) {
			for (const item of rootDict.objects) {
				if (!isDict(item)) continue;
				const id = str(item.id);
				if (!id) continue;
				let bitmap: Bitmap | null = null;
				try {
					if (item.pixels instanceof Uint8Array) bitmap = decodeBoardPng(item.pixels);
				} catch {
					bitmap = null;
				}
				board.objects.push({ id, name: str(item.name) ?? '', bitmap, archive: item });
			}
		}
		const next = num(rootDict.nextObjectNumber);
		if (next !== null) board.nextObjectNumber = Math.max(1, Math.round(next));
		return board;
	}

	// ---- Writing ----

	write(): Uint8Array {
		const root = writeCanvas(this.root, 0)!;
		if (this.objects.length) {
			root.objects = this.objects.map((o) => o.archive);
			root.nextObjectNumber = this.nextObjectNumber;
		}
		return serializeBplist({ ...this.extra, format: FORMAT, version: VERSION, root });
	}
}


const CANVAS_KEYS = ['pixels', 'layers', 'backgroundName', 'backgroundVisible', 'activeLayer', 'nextLayerNumber', 'frame',
	'canvasColor', 'nextPortalNumber', 'view', 'portals', 'instances', 'objects', 'nextObjectNumber'];
const PORTAL_KEYS = ['bounds', 'home', 'mask', 'maskCompressed', 'name', 'id', 'child'];

function readCanvas(value: PlistValue | undefined, depth: number): Canvas | null {
	if (depth > MAX_DEPTH || !isDict(value)) return null;
	const dict = value;

	let frame = rectFrom(dict.frame, false, true);
	if (frame) {
		frame = integral(frame);
		if (frame.w > MAX_DIMENSION || frame.h > MAX_DIMENSION || frame.w * frame.h > MAX_PIXELS) frame = null;
	}

	// Files from before canvases had colours were always white
	let color: Pixel = [255, 255, 255, 255];
	if (Array.isArray(dict.canvasColor) && dict.canvasColor.length === 4) {
		const parts = dict.canvasColor.map(num);
		if (parts.every((p) => p !== null))
			color = parts.map((p) => Math.round(Math.min(1, Math.max(0, p!)) * 255)) as Pixel;
	}
	color[3] = 255;

	let paper: Bitmap | null = null;
	if (dict.pixels !== undefined) {
		if (!(dict.pixels instanceof Uint8Array)) return null;
		try {
			paper = decodeBoardPng(dict.pixels);
		} catch {
			return null;
		}
	}

	let canvas: Canvas;
	if (paper) {
		const origin = frame ?? { x: 0, y: 0, w: 0, h: 0 };
		canvas = new Canvas({ x: origin.x, y: origin.y, w: 1, h: 1 }, color);
		canvas.frame = { x: origin.x, y: origin.y, w: paper.width, h: paper.height };
		canvas.sheets[0].bitmap = paper;
		// The paper is whatever the Mac made of that colour; go by the bitmap
		// when its corners agree, so open canvas and paper never differ by a shade
		canvas.color = paperColor(paper, color);
	} else {
		canvas = new Canvas(frame && frame.w > 0 && frame.h > 0 ? frame : { x: 0, y: 0, w: 512, h: 512 }, color);
	}

	const background = canvas.sheets[0];
	const bgName = str(dict.backgroundName);
	if (bgName) background.name = bgName;
	background.visible = bool(dict.backgroundVisible, true);

	if (Array.isArray(dict.layers)) {
		for (const item of dict.layers) {
			if (canvas.sheets.length >= MAX_LAYERS) break;
			if (!isDict(item)) continue;
			const bitmap = newBitmap(canvas.frame.w, canvas.frame.h);
			if (item.pixels instanceof Uint8Array) {
				try {
					const size = pngSize(item.pixels);
					if (size && size.width === bitmap.width && size.height === bitmap.height) {
						bitmap.data = decodeBoardPng(item.pixels).data;
					} else if (size) {
						// Not the canvas's size: its bottom-left corner goes at the canvas's, as on the Mac
						const odd = decodeBoardPng(item.pixels);
						const rows = Math.min(odd.height, bitmap.height), cols = Math.min(odd.width, bitmap.width);
						for (let r = 0; r < rows; r++) {
							const from = (odd.height - 1 - r) * odd.width * 4;
							bitmap.data.set(odd.data.subarray(from, from + cols * 4), (bitmap.height - 1 - r) * bitmap.width * 4);
						}
					}
				} catch {
					// a layer whose pixels can't be read stays clear
				}
			}
			let id = str(item.id);
			if (!id || id.length > 64 || canvas.sheetWithId(id)) id = newId();
			const sheet = new Sheet(id, str(item.name) ?? '', bitmap);
			sheet.visible = bool(item.visible, true);
			canvas.sheets.push(sheet);
		}
	}

	const active = num(dict.activeLayer);
	if (active !== null) canvas.active = Math.max(0, Math.min(canvas.sheets.length - 1, Math.round(active)));
	const nextLayer = num(dict.nextLayerNumber);
	canvas.nextLayerNumber = nextLayer !== null ? Math.max(1, Math.round(nextLayer)) : canvas.sheets.length;
	const nextPortal = num(dict.nextPortalNumber);
	if (nextPortal !== null) canvas.nextPortalNumber = Math.max(1, Math.round(nextPortal));

	if (Array.isArray(dict.view) && dict.view.length === 3) {
		const [cx, cy, scale] = dict.view.map(num);
		if (cx !== null && cy !== null && scale !== null && scale > 0)
			canvas.view = { cx, cy, scale: Math.min(MAX_SCALE, Math.max(MIN_SCALE, scale)) };
	}

	if (Array.isArray(dict.portals)) {
		for (const item of dict.portals) {
			if (canvas.portals.length >= MAX_PORTALS) break;
			const p = readPortal(item, depth + 1);
			if (p) canvas.addPortal(p);
		}
	}

	if (Array.isArray(dict.instances)) {
		for (const item of dict.instances) {
			if (!isDict(item)) continue;
			const id = str(item.id), object = str(item.object), x = num(item.x), y = num(item.y);
			if (!id || !object || x === null || y === null || Math.abs(x) > 1e7 || Math.abs(y) > 1e7) continue;
			const scale = num(item.scale), rotation = num(item.rotation);
			canvas.placed.push({
				id, object, x, y,
				scale: scale !== null && scale > 0 ? Math.min(64, Math.max(0.02, scale)) : 1,
				rotation: rotation ?? 0,
				archive: item,
			});
		}
	}

	for (const key of Object.keys(dict)) if (!CANVAS_KEYS.includes(key)) canvas.extra[key] = dict[key];
	return canvas;
}

function paperColor(paper: Bitmap, said: Pixel): Pixel {
	const d = paper.data, w = paper.width, h = paper.height;
	const corners = [0, (w - 1) * 4, (h - 1) * w * 4, ((h - 1) * w + w - 1) * 4];
	const counts = new Map<number, number>();
	for (const c of corners) {
		if (d[c + 3] !== 255) continue;
		const key = (d[c] << 16) | (d[c + 1] << 8) | d[c + 2];
		counts.set(key, (counts.get(key) ?? 0) + 1);
	}
	for (const [key, n] of counts) {
		const r = key >> 16, g = (key >> 8) & 255, b = key & 255;
		if (n >= 3 && Math.abs(r - said[0]) <= 3 && Math.abs(g - said[1]) <= 3 && Math.abs(b - said[2]) <= 3) return [r, g, b, 255];
	}
	return said;
}

function readPortal(value: PlistValue, depth: number): Portal | null {
	if (depth > MAX_DEPTH || !isDict(value)) return null;
	let bounds = rectFrom(value.bounds, true, true);
	if (!bounds) return null;
	bounds = integral(bounds);
	if (bounds.w < 1 || bounds.h < 1 || bounds.w > MAX_DIMENSION || bounds.h > MAX_DIMENSION) return null;
	const expected = bounds.w * bounds.h;
	if (expected > MAX_PIXELS) return null;
	const home = rectFrom(value.home, true, false);
	if (!home || home.w > 1e7 || home.h > 1e7) return null;
	if (!(value.mask instanceof Uint8Array)) return null;

	let raw: Uint8Array | null = null;
	const packed = value.mask;
	const compressed = value.maskCompressed === undefined ? packed.length !== expected : bool(value.maskCompressed, true);
	if (!compressed) raw = packed;
	else {
		// Raw deflate is what the Mac writes; a zlib wrapper is accepted too
		for (const unpack of [inflateRaw, inflate]) {
			try {
				const got = unpack(packed);
				if (got && got.length === expected) {
					raw = got;
					break;
				}
			} catch {
				// try the other
			}
		}
	}
	if (!raw || raw.length !== expected) return null;

	const id = str(value.id);
	const p = new Portal(bounds, home, raw.slice(), str(value.name) ?? 'Box', id && id.length <= 64 ? id : newId());
	if (isDict(value.child)) {
		const child = readCanvas(value.child, depth);
		if (child) p.child = child;
	}
	for (const key of Object.keys(value)) if (!PORTAL_KEYS.includes(key)) p.extra[key] = value[key];
	return p;
}

function writeCanvas(canvas: Canvas, depth: number): PlistDict | null {
	if (depth > MAX_DEPTH) return null;
	const f = canvas.frame;
	const dict: PlistDict = { ...canvas.extra };
	const background = canvas.sheets[0];
	dict.pixels = encodeBoardPng(background.bitmap);
	dict.backgroundName = background.name;
	dict.backgroundVisible = background.visible;
	if (canvas.sheets.length > 1)
		dict.layers = canvas.sheets.slice(1).map((s) => ({
			pixels: encodeBoardPng(s.bitmap),
			name: s.name,
			id: s.id,
			visible: s.visible,
		}));
	dict.activeLayer = canvas.active;
	dict.nextLayerNumber = canvas.nextLayerNumber;
	dict.frame = [f.x, f.y, f.w, f.h];
	dict.canvasColor = [canvas.color[0] / 255, canvas.color[1] / 255, canvas.color[2] / 255, 1];
	dict.nextPortalNumber = canvas.nextPortalNumber;
	if (canvas.view) dict.view = [canvas.view.cx, canvas.view.cy, canvas.view.scale];
	dict.portals = canvas.portals.map((p) => writePortal(p, depth + 1)).filter((p): p is PlistDict => p !== null);
	if (canvas.placed.length)
		dict.instances = canvas.placed.map((i) => {
			const d: PlistDict = { ...i.archive, id: i.id, object: i.object, x: i.x, y: i.y };
			if (i.scale !== 1) d.scale = i.scale;
			else delete d.scale;
			if (i.rotation !== 0) d.rotation = i.rotation;
			else delete d.rotation;
			return d;
		});
	return dict;
}

function writePortal(p: Portal, depth: number): PlistDict | null {
	if (depth > MAX_DEPTH) return null;
	const dict: PlistDict = { ...p.extra };
	dict.bounds = [p.bounds.x, p.bounds.y, p.bounds.w, p.bounds.h];
	dict.home = [p.home.x, p.home.y, p.home.w, p.home.h];
	const packed = deflateRaw(p.mask);
	if (packed.length < p.mask.length) {
		dict.mask = packed;
		dict.maskCompressed = true;
	} else {
		dict.mask = p.mask;
		dict.maskCompressed = false;
	}
	dict.name = p.name;
	dict.id = p.id;
	if (p.child) {
		const child = writeCanvas(p.child, depth);
		if (child) dict.child = child;
	}
	return dict;
}
