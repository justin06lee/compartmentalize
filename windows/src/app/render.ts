// Drawing a canvas on screen. Each layer is kept as 256-pixel tiles, already
// turned into the screen's colours; a stroke repaints only the part of the
// tiles it touched, and panning and zooming just lay the tiles out again.

import { Canvas, Portal, Rect, Sheet, View } from '../../../lib/src/core/board';
import { genericToSrgb } from '../../../lib/src/core/color';
import { Bitmap } from '../../../lib/src/core/png';
import { Floating } from '../../../lib/src/core/raster';
import { damage } from '../../../lib/src/core/undo';
import type { App, Transition } from './app';

const TILE = 256;
const MAX_TILES = 700;
const REST_TINT = 0.13, HOVER_TINT = 0.26;

interface Tile {
	canvas: HTMLCanvasElement | null;	// null: nothing drawn there
	dirty: Rect | null;
	used: number;
}

const caches = new WeakMap<Sheet, Map<string, Tile>>();
const live: { tiles: Map<string, Tile>; key: string; tile: Tile }[] = [];
let frameNumber = 0;
let scratch: ImageData | null = null;

damage.report = (sheet, rect) => {
	const tiles = caches.get(sheet);
	if (!tiles) return;
	const tx0 = Math.floor(rect.x / TILE), ty0 = Math.floor(rect.y / TILE);
	const tx1 = Math.floor((rect.x + rect.w - 1) / TILE), ty1 = Math.floor((rect.y + rect.h - 1) / TILE);
	if ((tx1 - tx0 + 1) * (ty1 - ty0 + 1) > tiles.size * 2 + 16) {
		// Wider than what's kept: look through what's kept instead
		for (const [key, tile] of tiles) {
			const [tx, ty] = key.split(',').map(Number);
			if (tx < tx0 || tx > tx1 || ty < ty0 || ty > ty1) continue;
			if (!tile.canvas) tiles.delete(key);
			else tile.dirty = union(tile.dirty, rect);
		}
		return;
	}
	for (let ty = ty0; ty <= ty1; ty++)
		for (let tx = tx0; tx <= tx1; tx++) {
			const key = tx + ',' + ty;
			const tile = tiles.get(key);
			if (!tile) continue;
			if (!tile.canvas) tiles.delete(key);
			else tile.dirty = union(tile.dirty, rect);
		}
};

function union(a: Rect | null, b: Rect): Rect {
	if (!a) return { ...b };
	const x = Math.min(a.x, b.x), y = Math.min(a.y, b.y);
	return { x, y, w: Math.max(a.x + a.w, b.x + b.w) - x, h: Math.max(a.y + a.h, b.y + b.h) - y };
}

// Paint part of a layer (a world rectangle inside one tile) onto its tile
function paintTile(canvas: Canvas, sheet: Sheet, tile: HTMLCanvasElement, tx: number, ty: number, part: Rect) {
	const f = canvas.frame;
	const x0 = Math.max(part.x, tx * TILE, f.x), y0 = Math.max(part.y, ty * TILE, f.y);
	const x1 = Math.min(part.x + part.w, tx * TILE + TILE, f.x + f.w), y1 = Math.min(part.y + part.h, ty * TILE + TILE, f.y + f.h);
	if (x1 <= x0 || y1 <= y0) return;
	const w = x1 - x0, h = y1 - y0;
	if (!scratch) scratch = new ImageData(TILE, TILE);
	const src = sheet.bitmap.data;
	for (let y = 0; y < h; y++)
		genericToSrgb.run(src, scratch.data, w, ((y0 - f.y + y) * f.w + (x0 - f.x)) * 4, y * TILE * 4);
	tile.getContext('2d')!.putImageData(scratch, x0 - tx * TILE, y0 - ty * TILE, 0, 0, w, h);
}

// Is there anything but untouched canvas in this tile of the layer?
function tileHasInk(canvas: Canvas, sheet: Sheet, tx: number, ty: number): boolean {
	const f = canvas.frame;
	const x0 = Math.max(tx * TILE, f.x), y0 = Math.max(ty * TILE, f.y);
	const x1 = Math.min(tx * TILE + TILE, f.x + f.w), y1 = Math.min(ty * TILE + TILE, f.y + f.h);
	if (x1 <= x0 || y1 <= y0) return false;
	const d = sheet.bitmap.data;
	const px = new Uint32Array(d.buffer, d.byteOffset, d.length >> 2);
	const blank = canvas.blank(sheet);
	if (blank[3] === 0) {
		for (let y = y0; y < y1; y++)
			for (let i = (y - f.y) * f.w + (x0 - f.x), end = i + (x1 - x0); i < end; i++) if (px[i] >>> 24) return true;
		return false;
	}
	const want = (((blank[3] << 24) | (blank[2] << 16) | (blank[1] << 8) | blank[0]) >>> 0);
	for (let y = y0; y < y1; y++)
		for (let i = (y - f.y) * f.w + (x0 - f.x), end = i + (x1 - x0); i < end; i++) if (px[i] !== want) return true;
	return false;
}

function tileFor(canvas: Canvas, sheet: Sheet, tx: number, ty: number): Tile {
	let tiles = caches.get(sheet);
	if (!tiles) caches.set(sheet, (tiles = new Map()));
	const key = tx + ',' + ty;
	let tile = tiles.get(key);
	if (!tile) {
		tile = { canvas: null, dirty: null, used: frameNumber };
		if (tileHasInk(canvas, sheet, tx, ty)) {
			const el = document.createElement('canvas');
			el.width = el.height = TILE;
			tile.canvas = el;
			paintTile(canvas, sheet, el, tx, ty, { x: tx * TILE, y: ty * TILE, w: TILE, h: TILE });
			live.push({ tiles, key, tile });
			if (live.length > MAX_TILES) evict();
		}
		tiles.set(key, tile);
	} else if (tile.dirty && tile.canvas) {
		paintTile(canvas, sheet, tile.canvas, tx, ty, tile.dirty);
		tile.dirty = null;
	}
	tile.used = frameNumber;
	return tile;
}

function evict() {
	live.sort((a, b) => a.tile.used - b.tile.used);
	for (const old of live.splice(0, Math.floor(MAX_TILES / 4))) {
		if (old.tile.used === frameNumber) {
			live.push(old);
			continue;
		}
		old.tiles.delete(old.key);
		if (old.tile.canvas) old.tile.canvas.width = old.tile.canvas.height = 0;
	}
}


// A bitmap of ours as something the screen can draw (objects, selections)
const images = new WeakMap<Bitmap, HTMLCanvasElement>();

function imageOf(bitmap: Bitmap): HTMLCanvasElement {
	let el = images.get(bitmap);
	if (!el) {
		el = document.createElement('canvas');
		el.width = bitmap.width;
		el.height = bitmap.height;
		const data = new ImageData(bitmap.width, bitmap.height);
		genericToSrgb.run(bitmap.data, data.data, bitmap.width * bitmap.height);
		el.getContext('2d')!.putImageData(data, 0, 0);
		images.set(bitmap, el);
	}
	return el;
}

const masks = new WeakMap<Portal, HTMLCanvasElement>();

function maskOf(p: Portal): HTMLCanvasElement {
	let el = masks.get(p);
	if (!el) {
		el = document.createElement('canvas');
		el.width = p.bounds.w;
		el.height = p.bounds.h;
		const data = new ImageData(p.bounds.w, p.bounds.h);
		for (let i = 0; i < p.mask.length; i++) {
			if (!p.mask[i]) continue;
			data.data[i * 4] = 143;
			data.data[i * 4 + 1] = 120;
			data.data[i * 4 + 2] = 255;
			data.data[i * 4 + 3] = 255;
		}
		el.getContext('2d')!.putImageData(data, 0, 0);
		masks.set(p, el);
	}
	return el;
}

export function cssColor(generic: ArrayLike<number>): string {
	const [r, g, b] = genericToSrgb.one(generic[0], generic[1], generic[2]);
	return `rgb(${r},${g},${b})`;
}


// World to device pixels: device = world * scale + (ox, oy)
export interface Lens { scale: number; ox: number; oy: number }

export function lensFor(view: View, width: number, height: number, dpr: number): Lens {
	const scale = view.scale * dpr;
	return { scale, ox: Math.round(width / 2 - view.cx * scale), oy: Math.round(height / 2 - view.cy * scale) };
}

interface DrawOptions {
	hovered?: Portal | null;
	tint?: number;			// how much of the boxes' tint to show, 0 to 1
	skipTintOf?: Portal | null;
}

export function drawCanvas(ctx: CanvasRenderingContext2D, canvas: Canvas, app: App, lens: Lens, width: number, height: number, options: DrawOptions = {}) {
	const { scale, ox, oy } = lens;
	ctx.fillStyle = cssColor(canvas.color);
	ctx.fillRect(0, 0, width, height);

	const f = canvas.frame;
	const wx0 = Math.max(f.x, Math.floor(-ox / scale)), wy0 = Math.max(f.y, Math.floor(-oy / scale));
	const wx1 = Math.min(f.x + f.w, Math.ceil((width - ox) / scale)), wy1 = Math.min(f.y + f.h, Math.ceil((height - oy) / scale));
	ctx.imageSmoothingEnabled = scale < 1;
	ctx.imageSmoothingQuality = 'high';
	if (wx1 > wx0 && wy1 > wy0) {
		const tx0 = Math.floor(wx0 / TILE), ty0 = Math.floor(wy0 / TILE);
		const tx1 = Math.floor((wx1 - 1) / TILE), ty1 = Math.floor((wy1 - 1) / TILE);
		for (const sheet of canvas.sheets) {
			if (!sheet.visible) continue;
			for (let ty = ty0; ty <= ty1; ty++)
				for (let tx = tx0; tx <= tx1; tx++) {
					const tile = tileFor(canvas, sheet, tx, ty);
					if (!tile.canvas) continue;
					const dx = Math.round(tx * TILE * scale + ox), dy = Math.round(ty * TILE * scale + oy);
					const dx1 = Math.round((tx + 1) * TILE * scale + ox), dy1 = Math.round((ty + 1) * TILE * scale + oy);
					ctx.drawImage(tile.canvas, dx, dy, dx1 - dx, dy1 - dy);
				}
		}
	}

	// Placed objects sit over the layers, in the order they were placed
	for (const placed of canvas.placed) {
		const object = app.board.objectWithId(placed.object);
		if (!object?.bitmap) continue;
		const w = object.bitmap.width * placed.scale, h = object.bitmap.height * placed.scale;
		const cx = (placed.x + w / 2) * scale + ox, cy = (placed.y + h / 2) * scale + oy;
		const far = Math.hypot(w, h) * scale;
		if (cx + far < 0 || cy + far < 0 || cx - far > width || cy - far > height) continue;
		const askew = Math.abs(Math.sin(placed.rotation * 2)) > 1e-6;
		ctx.save();
		ctx.imageSmoothingEnabled = placed.scale * scale < 1 || askew;
		ctx.translate(cx, cy);
		if (placed.rotation) ctx.rotate(placed.rotation);
		ctx.drawImage(imageOf(object.bitmap), (-w / 2) * scale, (-h / 2) * scale, w * scale, h * scale);
		ctx.restore();
	}

	// The dream boxes: a lavender wash over each one's inside
	const tint = options.tint ?? 1;
	if (tint > 0) {
		ctx.imageSmoothingEnabled = scale < 1;
		for (const p of canvas.portals) {
			if (p === options.skipTintOf) continue;
			const b = p.bounds;
			const dx = Math.round(b.x * scale + ox), dy = Math.round(b.y * scale + oy);
			const dw = Math.round((b.x + b.w) * scale + ox) - dx, dh = Math.round((b.y + b.h) * scale + oy) - dy;
			if (dx > width || dy > height || dx + dw < 0 || dy + dh < 0) continue;
			ctx.globalAlpha = (p === options.hovered ? HOVER_TINT : REST_TINT) * tint;
			ctx.drawImage(maskOf(p), dx, dy, dw, dh);
		}
		ctx.globalAlpha = 1;
	}
}

// A selection in hand, with its outline and handles
export function drawSelection(ctx: CanvasRenderingContext2D, piece: Floating, lens: Lens, dpr: number) {
	const { scale, ox, oy } = lens;
	const cx = (piece.x + piece.w / 2) * scale + ox, cy = (piece.y + piece.h / 2) * scale + oy;
	const w = piece.w * scale, h = piece.h * scale;
	ctx.save();
	ctx.translate(cx, cy);
	ctx.rotate(piece.rotation);
	ctx.imageSmoothingEnabled = false;
	ctx.drawImage(imageOf(piece.bitmap), -w / 2, -h / 2, w, h);

	const line = Math.max(1, Math.round(dpr));
	ctx.lineWidth = line;
	ctx.strokeStyle = 'rgba(255,255,255,0.9)';
	ctx.strokeRect(-w / 2 - line / 2, -h / 2 - line / 2, w + line, h + line);
	ctx.strokeStyle = 'rgba(0,0,0,0.85)';
	ctx.setLineDash([4 * dpr, 4 * dpr]);
	ctx.strokeRect(-w / 2 - line / 2, -h / 2 - line / 2, w + line, h + line);
	ctx.setLineDash([]);

	const size = HANDLE * dpr;
	// The turning handle: a round one, on a stalk above the selection
	ctx.strokeStyle = '#555';
	ctx.beginPath();
	ctx.moveTo(0, -h / 2);
	ctx.lineTo(0, -h / 2 - TURN_STALK * dpr);
	ctx.stroke();
	ctx.fillStyle = '#fff';
	ctx.beginPath();
	ctx.arc(0, -h / 2 - TURN_STALK * dpr, size * 0.6, 0, Math.PI * 2);
	ctx.fill();
	ctx.stroke();
	for (const [sx, sy] of [[-1, -1], [1, -1], [1, 1], [-1, 1]]) {
		const x = Math.round((sx * w) / 2 - size / 2), y = Math.round((sy * h) / 2 - size / 2);
		ctx.fillRect(x, y, size, size);
		ctx.strokeRect(x + line / 2, y + line / 2, size - line, size - line);
	}
	ctx.restore();
}

export const HANDLE = 8;
export const TURN_STALK = 22;

// The marquee being dragged out
export function drawMarquee(ctx: CanvasRenderingContext2D, r: Rect, lens: Lens, dpr: number) {
	const x = Math.round(r.x * lens.scale + lens.ox), y = Math.round(r.y * lens.scale + lens.oy);
	const w = Math.round(r.w * lens.scale), h = Math.round(r.h * lens.scale);
	const line = Math.max(1, Math.round(dpr));
	ctx.lineWidth = line;
	ctx.strokeStyle = 'rgba(255,255,255,0.9)';
	ctx.strokeRect(x + line / 2, y + line / 2, w, h);
	ctx.strokeStyle = 'rgba(0,0,0,0.85)';
	ctx.setLineDash([4 * dpr, 4 * dpr]);
	ctx.strokeRect(x + line / 2, y + line / 2, w, h);
	ctx.setLineDash([]);
}


const ease = (t: number) => (t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
let spare: HTMLCanvasElement | null = null;

// Diving into a box, or coming back out: the parent zooms until the box
// fills the window, the child showing through the box's shape all the way.
// Returns false once it's over.
export function drawTransition(ctx: CanvasRenderingContext2D, t: Transition, app: App, width: number, height: number, dpr: number, now: number): boolean {
	const raw = Math.min(1, Math.max(0, (now - t.start) / t.duration));
	const e = t.entering ? ease(raw) : 1 - ease(raw);
	const p = t.portal, b = p.bounds, k = p.childScale;

	// Where the parent is at the start, and where it is when the child is at its view
	const from = lensFor(t.parentView, width, height, dpr);
	const childLens = lensFor(t.childView, width, height, dpr);
	const toScale = childLens.scale / k;
	// A parent point p is the child point home + (p - bounds) / k
	const to: Lens = {
		scale: toScale,
		ox: childLens.ox + (p.home.x - b.x / k) * childLens.scale,
		oy: childLens.oy + (p.home.y - b.y / k) * childLens.scale,
	};
	const ax = b.x + b.w / 2, ay = b.y + b.h / 2;
	const scale = Math.exp(Math.log(from.scale) + (Math.log(to.scale) - Math.log(from.scale)) * e);
	const sx = (ax * from.scale + from.ox) + ((ax * to.scale + to.ox) - (ax * from.scale + from.ox)) * e;
	const sy = (ay * from.scale + from.oy) + ((ay * to.scale + to.oy) - (ay * from.scale + from.oy)) * e;
	const parentLens: Lens = { scale, ox: sx - ax * scale, oy: sy - ay * scale };
	const insideLens: Lens = {
		scale: scale * k,
		ox: parentLens.ox + (b.x - p.home.x * k) * scale,
		oy: parentLens.oy + (b.y - p.home.y * k) * scale,
	};

	drawCanvas(ctx, t.parent, app, parentLens, width, height, { tint: 1, skipTintOf: p });
	// This box's own tint thins out as you go in
	ctx.globalAlpha = REST_TINT * (1 - e);
	ctx.imageSmoothingEnabled = parentLens.scale < 1;
	ctx.drawImage(maskOf(p), b.x * scale + parentLens.ox, b.y * scale + parentLens.oy, b.w * scale, b.h * scale);
	ctx.globalAlpha = 1;

	if (!spare) spare = document.createElement('canvas');
	if (spare.width !== width || spare.height !== height) {
		spare.width = width;
		spare.height = height;
	}
	const inner = spare.getContext('2d')!;
	inner.globalCompositeOperation = 'source-over';
	inner.globalAlpha = 1;
	drawCanvas(inner, t.child, app, insideLens, width, height, { tint: 1 });

	// Through the box's shape first, then (near the end) everywhere
	const everywhere = Math.min(1, Math.max(0, (e - 0.72) / 0.28));
	if (everywhere > 0) {
		ctx.globalAlpha = everywhere;
		ctx.drawImage(spare, 0, 0);
		ctx.globalAlpha = 1;
	}
	if (everywhere < 1) {
		inner.globalCompositeOperation = 'destination-in';
		inner.imageSmoothingEnabled = parentLens.scale < 1;
		inner.drawImage(maskOf(p), b.x * scale + parentLens.ox, b.y * scale + parentLens.oy, b.w * scale, b.h * scale);
		inner.globalCompositeOperation = 'source-over';
		ctx.globalAlpha = Math.min(1, e * 2.2);
		ctx.drawImage(spare, 0, 0);
		ctx.globalAlpha = 1;
	}
	return raw < 1;
}

export function nextFrame() {
	frameNumber++;
}

// The visible part of a canvas as an upright sRGB image (for Export)
export function exportImage(canvas: Canvas, region: Rect): ImageData {
	const seen = canvas.visibleBitmap(region);
	const out = new ImageData(seen.width, seen.height);
	genericToSrgb.run(seen.data, out.data, seen.width * seen.height);
	return out;
}

export function floatingImage(piece: Floating): ImageData {
	const out = new ImageData(piece.bitmap.width, piece.bitmap.height);
	genericToSrgb.run(piece.bitmap.data, out.data, piece.bitmap.width * piece.bitmap.height);
	return out;
}
