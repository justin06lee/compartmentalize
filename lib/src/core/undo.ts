// Undo, as far back as you like. A step keeps only what it changed: the
// 64-pixel tiles of a layer that a stroke touched, packed.

import { deflateRaw, inflateRaw } from 'pako';
import type { Canvas, Pixel, Rect, Sheet } from './board';

export interface UndoStep {
	name: string;
	undo(): void;
	redo(): void;
	bytes?: number;
}

export class UndoStack {
	private done: UndoStep[] = [];
	private undone: UndoStep[] = [];
	changes = 0;		// steps away from the last save; see Document

	push(step: UndoStep) {
		this.done.push(step);
		this.undone.length = 0;
		this.changes++;
	}

	get canUndo() { return this.done.length > 0; }
	get canRedo() { return this.undone.length > 0; }
	get undoName() { return this.done[this.done.length - 1]?.name ?? ''; }
	get redoName() { return this.undone[this.undone.length - 1]?.name ?? ''; }
	get depth() { return this.done.length; }

	undo(): UndoStep | null {
		const step = this.done.pop();
		if (!step) return null;
		step.undo();
		this.undone.push(step);
		this.changes--;
		return step;
	}

	redo(): UndoStep | null {
		const step = this.undone.pop();
		if (!step) return null;
		step.redo();
		this.done.push(step);
		this.changes++;
		return step;
	}

	clear() {
		this.done.length = 0;
		this.undone.length = 0;
	}
}

export function joinSteps(name: string, steps: (UndoStep | null)[]): UndoStep | null {
	const real = steps.filter((s): s is UndoStep => s !== null);
	if (!real.length) return null;
	if (real.length === 1) return { ...real[0], name };
	return {
		name,
		undo: () => { for (let i = real.length - 1; i >= 0; i--) real[i].undo(); },
		redo: () => { for (const s of real) s.redo(); },
	};
}


const TILE = 64;
const TILE_BYTES = TILE * TILE * 4;
const PACK_OVER = 4;		// tiles; smaller steps aren't worth packing

// Told whenever a layer's pixels change, so whoever draws it can catch up
const watching = new Set<(sheet: Sheet, rect: Rect) => void>();
export const damage = {
	report(sheet: Sheet, rect: Rect) {
		for (const fn of watching) fn(sheet, rect);
	},
	// Returns a way to stop listening
	listen(fn: (sheet: Sheet, rect: Rect) => void): () => void {
		watching.add(fn);
		return () => watching.delete(fn);
	},
};

// Changing a layer's pixels so the change can be undone. Call touch() with
// the world rectangle you're about to write in (it grows the canvas to
// cover it and remembers what was there), write, and take step() at the end.
export class PixelEdit {
	private before = new Map<string, Uint8Array>();
	private keys: [number, number][] = [];
	private lastTx = NaN;
	private lastTy = NaN;
	dirty: Rect | null = null;			// everything touched since the edit began
	private pending: Rect | null = null;	// ...and since the last flush()

	constructor(readonly canvas: Canvas, readonly sheet: Sheet) {}

	touch(r: Rect) {
		const x0 = Math.floor(r.x), y0 = Math.floor(r.y);
		const x1 = Math.ceil(r.x + r.w), y1 = Math.ceil(r.y + r.h);
		if (x1 <= x0 || y1 <= y0) return;
		const tx0 = Math.floor(x0 / TILE), ty0 = Math.floor(y0 / TILE);
		const tx1 = Math.floor((x1 - 1) / TILE), ty1 = Math.floor((y1 - 1) / TILE);
		// The same tile as last time (a line going along pixel by pixel)
		const again = tx0 === tx1 && ty0 === ty1 && tx0 === this.lastTx && ty0 === this.lastTy;
		if (!again) {
			this.canvas.ensureCovers({ x: x0, y: y0, w: x1 - x0, h: y1 - y0 });
			for (let ty = ty0; ty <= ty1; ty++)
				for (let tx = tx0; tx <= tx1; tx++) {
					const key = tx + ',' + ty;
					if (this.before.has(key)) continue;
					this.before.set(key, readTile(this.canvas, this.sheet, tx, ty));
					this.keys.push([tx, ty]);
				}
			this.lastTx = tx0 === tx1 ? tx0 : NaN;
			this.lastTy = ty0 === ty1 ? ty0 : NaN;
		}
		this.dirty = grow(this.dirty, x0, y0, x1, y1);
		this.pending = grow(this.pending, x0, y0, x1, y1);
	}

	// Tell whoever draws the layer about what's been written since last time
	flush() {
		if (!this.pending) return;
		this.sheet.rev++;
		damage.report(this.sheet, this.pending);
		this.pending = null;
	}

	get touched(): boolean {
		return this.keys.length > 0;
	}

	// Put everything back as it was before this edit (a drag called off)
	revert() {
		for (const [tx, ty] of this.keys) writeTile(this.canvas, this.sheet, tx, ty, this.before.get(tx + ',' + ty)!);
		if (this.dirty) {
			this.sheet.rev++;
			damage.report(this.sheet, this.dirty);
		}
		this.before.clear();
		this.keys = [];
		this.dirty = null;
		this.pending = null;
		this.lastTx = this.lastTy = NaN;
	}

	// The undo step for everything written since the edit began, or null when
	// nothing actually changed
	step(name: string): UndoStep | null {
		const canvas = this.canvas, sheet = this.sheet;
		const changed: [number, number][] = [];
		const befores: Uint8Array[] = [];
		const afters: Uint8Array[] = [];
		for (const [tx, ty] of this.keys) {
			const was = this.before.get(tx + ',' + ty)!;
			const now = readTile(canvas, sheet, tx, ty);
			if (same(was, now)) continue;
			changed.push([tx, ty]);
			befores.push(was);
			afters.push(now);
		}
		this.flush();
		this.before.clear();
		this.keys = [];
		this.lastTx = this.lastTy = NaN;
		if (!changed.length) return null;

		const pack = changed.length > PACK_OVER;
		const beforeData = pack ? deflateRaw(concat(befores), { level: 1 }) : concat(befores);
		const afterData = pack ? deflateRaw(concat(afters), { level: 1 }) : concat(afters);
		let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
		for (const [tx, ty] of changed) {
			x0 = Math.min(x0, tx * TILE);
			y0 = Math.min(y0, ty * TILE);
			x1 = Math.max(x1, tx * TILE + TILE);
			y1 = Math.max(y1, ty * TILE + TILE);
		}
		const rect: Rect = { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };

		const put = (data: Uint8Array) => {
			const raw = pack ? inflateRaw(data) : data;
			canvas.ensureCovers(rect);
			changed.forEach(([tx, ty], i) => writeTile(canvas, sheet, tx, ty, raw.subarray(i * TILE_BYTES, (i + 1) * TILE_BYTES)));
			sheet.rev++;
			damage.report(sheet, rect);
		};
		return {
			name,
			undo: () => put(beforeData),
			redo: () => put(afterData),
			bytes: beforeData.length + afterData.length,
		};
	}
}

function grow(r: Rect | null, x0: number, y0: number, x1: number, y1: number): Rect {
	if (!r) return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
	if (x0 >= r.x && y0 >= r.y && x1 <= r.x + r.w && y1 <= r.y + r.h) return r;
	const nx = Math.min(r.x, x0), ny = Math.min(r.y, y0);
	return { x: nx, y: ny, w: Math.max(r.x + r.w, x1) - nx, h: Math.max(r.y + r.h, y1) - ny };
}

function same(a: Uint8Array, b: Uint8Array): boolean {
	const a32 = new Uint32Array(a.buffer, a.byteOffset, a.length >> 2);
	const b32 = new Uint32Array(b.buffer, b.byteOffset, b.length >> 2);
	for (let i = 0; i < a32.length; i++) if (a32[i] !== b32[i]) return false;
	return true;
}

function concat(parts: Uint8Array[]): Uint8Array {
	const out = new Uint8Array(parts.length * TILE_BYTES);
	parts.forEach((p, i) => out.set(p, i * TILE_BYTES));
	return out;
}

// A tile of a layer, whole: where the bitmap doesn't reach, it's blank
function readTile(canvas: Canvas, sheet: Sheet, tx: number, ty: number): Uint8Array {
	const out = new Uint8Array(TILE_BYTES);
	const blank: Pixel = canvas.blank(sheet);
	if (blank[3] !== 0) {
		for (let i = 0; i < TILE_BYTES; i += 4) {
			out[i] = blank[0];
			out[i + 1] = blank[1];
			out[i + 2] = blank[2];
			out[i + 3] = blank[3];
		}
	}
	const f = canvas.frame;
	const wx = tx * TILE, wy = ty * TILE;
	const x0 = Math.max(wx, f.x), x1 = Math.min(wx + TILE, f.x + f.w);
	const y0 = Math.max(wy, f.y), y1 = Math.min(wy + TILE, f.y + f.h);
	if (x1 <= x0 || y1 <= y0) return out;
	const src = sheet.bitmap.data;
	for (let y = y0; y < y1; y++) {
		const from = ((y - f.y) * f.w + (x0 - f.x)) * 4;
		out.set(src.subarray(from, from + (x1 - x0) * 4), ((y - wy) * TILE + (x0 - wx)) * 4);
	}
	return out;
}

function writeTile(canvas: Canvas, sheet: Sheet, tx: number, ty: number, tile: Uint8Array) {
	const f = canvas.frame;
	const wx = tx * TILE, wy = ty * TILE;
	const x0 = Math.max(wx, f.x), x1 = Math.min(wx + TILE, f.x + f.w);
	const y0 = Math.max(wy, f.y), y1 = Math.min(wy + TILE, f.y + f.h);
	if (x1 <= x0 || y1 <= y0) return;
	const dst = sheet.bitmap.data;
	for (let y = y0; y < y1; y++) {
		const from = ((y - wy) * TILE + (x0 - wx)) * 4;
		dst.set(tile.subarray(from, from + (x1 - x0) * 4), ((y - f.y) * f.w + (x0 - f.x)) * 4);
	}
}
