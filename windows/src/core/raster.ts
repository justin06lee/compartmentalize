// Drawing into a layer: hard-edged pixels, like the Mac's tools (nothing is
// smoothed). Everything goes through a PixelEdit, so it can be undone, and
// takes world coordinates.

import { Bitmap, newBitmap } from './png';
import { Canvas, Pixel, Portal, Rect, Sheet, newId } from './board';
import { PixelEdit } from './undo';

export type ShapeStyle = 'outline' | 'filled' | 'both';

export class Painter {
	constructor(readonly edit: PixelEdit, public color: Pixel) {}

	// A run of pixels on one row, x0..x1 inclusive. The rectangle must have
	// been touched already.
	private run(y: number, x0: number, x1: number) {
		const f = this.edit.canvas.frame;
		if (y < f.y || y >= f.y + f.h) return;
		if (x0 < f.x) x0 = f.x;
		if (x1 >= f.x + f.w) x1 = f.x + f.w - 1;
		if (x1 < x0) return;
		const d = this.edit.sheet.bitmap.data;
		const [r, g, b, a] = this.color;
		let i = ((y - f.y) * f.w + (x0 - f.x)) * 4;
		for (let x = x0; x <= x1; x++, i += 4) {
			d[i] = r;
			d[i + 1] = g;
			d[i + 2] = b;
			d[i + 3] = a;
		}
	}

	rect(x: number, y: number, w: number, h: number) {
		if (w <= 0 || h <= 0) return;
		this.edit.touch({ x, y, w, h });
		for (let row = y; row < y + h; row++) this.run(row, x, x + w - 1);
	}

	// A round dab of the brush with its middle on pixel (cx, cy)
	dab(cx: number, cy: number, width: number) {
		const spans = dabSpans(width);
		const half = Math.floor(spans.length / 2);
		this.edit.touch({ x: cx - half, y: cy - half, w: spans.length, h: spans.length });
		for (let i = 0; i < spans.length; i++) {
			const [a, b] = spans[i];
			this.run(cy - half + i, cx - half + a, cx - half + b);
		}
	}

	// A brush line from one pixel to another
	line(x0: number, y0: number, x1: number, y1: number, width: number) {
		x0 = Math.round(x0); y0 = Math.round(y0); x1 = Math.round(x1); y1 = Math.round(y1);
		const dx = Math.abs(x1 - x0), dy = Math.abs(y1 - y0);
		const sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1;
		let err = dx - dy;
		for (;;) {
			if (width <= 1) {
				this.edit.touch({ x: x0, y: y0, w: 1, h: 1 });
				this.run(y0, x0, x0);
			} else this.dab(x0, y0, width);
			if (x0 === x1 && y0 === y1) break;
			const e2 = 2 * err;
			if (e2 > -dy) { err -= dy; x0 += sx; }
			if (e2 < dx) { err += dx; y0 += sy; }
		}
	}

	// Shapes are given by two opposite corners (pixels, inclusive)
	box(x0: number, y0: number, x1: number, y1: number, width: number, style: ShapeStyle, fill: Pixel, radius = 0) {
		const r = corners(x0, y0, x1, y1);
		const ink = this.color;
		const t = Math.max(1, Math.round(width));
		const out = Math.floor(t / 2), inn = t - out;		// how far the line goes outside and inside the edge
		const rows = (rect: Rect, rad: number, row: (y: number, a: number, b: number) => void) => {
			for (let y = rect.y; y < rect.y + rect.h; y++) {
				const inset = roundInset(y - rect.y, rect.h, rad);
				row(y, rect.x + inset, rect.x + rect.w - 1 - inset);
			}
		};
		const outer: Rect = { x: r.x - out, y: r.y - out, w: r.w + 2 * out, h: r.h + 2 * out };
		const inner: Rect = { x: r.x + inn, y: r.y + inn, w: r.w - 2 * inn, h: r.h - 2 * inn };
		const hollow = inner.w > 0 && inner.h > 0;
		const outerRad = radius > 0 ? radius + out : 0, innerRad = Math.max(0, radius - inn);

		if (style === 'filled' || !hollow) {
			this.edit.touch(style === 'filled' ? r : outer);
			if (style === 'filled') rows(r, radius, (y, a, b) => this.run(y, a, b));
			else rows(outer, outerRad, (y, a, b) => this.run(y, a, b));
			return;
		}
		if (style === 'both') {
			this.color = fill;
			this.edit.touch(inner);
			rows(inner, innerRad, (y, a, b) => this.run(y, a, b));
			this.color = ink;
		}
		// The outline: each outer row, less the inner row across it
		this.edit.touch({ x: outer.x, y: outer.y, w: outer.w, h: t + outerRad });
		this.edit.touch({ x: outer.x, y: outer.y + outer.h - t - outerRad, w: outer.w, h: t + outerRad });
		this.edit.touch({ x: outer.x, y: outer.y, w: t + outerRad, h: outer.h });
		this.edit.touch({ x: outer.x + outer.w - t - outerRad, y: outer.y, w: t + outerRad, h: outer.h });
		rows(outer, outerRad, (y, a, b) => {
			if (y < inner.y || y >= inner.y + inner.h) return this.run(y, a, b);
			const inset = roundInset(y - inner.y, inner.h, innerRad);
			this.run(y, a, inner.x + inset - 1);
			this.run(y, inner.x + inner.w - inset, b);
		});
	}

	ellipse(x0: number, y0: number, x1: number, y1: number, width: number, style: ShapeStyle, fill: Pixel) {
		const r = corners(x0, y0, x1, y1);
		const ink = this.color;
		const t = Math.max(1, Math.round(width));
		const out = Math.floor(t / 2), inn = t - out;
		const outer: Rect = { x: r.x - out, y: r.y - out, w: r.w + 2 * out, h: r.h + 2 * out };
		const inner: Rect = { x: r.x + inn, y: r.y + inn, w: r.w - 2 * inn, h: r.h - 2 * inn };
		const hollow = inner.w > 0 && inner.h > 0;

		if (style === 'filled' || !hollow) {
			const shape = style === 'filled' ? r : outer;
			this.edit.touch(shape);
			for (let y = shape.y; y < shape.y + shape.h; y++) {
				const s = ellipseSpan(shape, y);
				if (s) this.run(y, s[0], s[1]);
			}
			return;
		}
		if (style === 'both') {
			this.color = fill;
			this.edit.touch(inner);
			for (let y = inner.y; y < inner.y + inner.h; y++) {
				const s = ellipseSpan(inner, y);
				if (s) this.run(y, s[0], s[1]);
			}
			this.color = ink;
		}
		for (let y = outer.y; y < outer.y + outer.h; y++) {
			const o = ellipseSpan(outer, y);
			if (!o) continue;
			const i = y >= inner.y && y < inner.y + inner.h ? ellipseSpan(inner, y) : null;
			if (!i) {
				this.edit.touch({ x: o[0], y, w: o[1] - o[0] + 1, h: 1 });
				this.run(y, o[0], o[1]);
			} else {
				this.edit.touch({ x: o[0], y, w: i[0] - o[0], h: 1 });
				this.edit.touch({ x: i[1] + 1, y, w: o[1] - i[1], h: 1 });
				this.run(y, o[0], i[0] - 1);
				this.run(y, i[1] + 1, o[1]);
			}
		}
	}

	// A puff of the airbrush
	spray(cx: number, cy: number, width: number, random: () => number = Math.random) {
		const radius = Math.max(4, width * 2);
		const dots = Math.max(6, Math.round(radius * 1.2));
		this.edit.touch({ x: cx - radius, y: cy - radius, w: radius * 2 + 1, h: radius * 2 + 1 });
		for (let i = 0; i < dots; i++) {
			const angle = random() * Math.PI * 2, far = Math.sqrt(random()) * radius;
			const x = Math.round(cx + Math.cos(angle) * far), y = Math.round(cy + Math.sin(angle) * far);
			this.run(y, x, x);
		}
	}
}

function corners(x0: number, y0: number, x1: number, y1: number): Rect {
	x0 = Math.round(x0); y0 = Math.round(y0); x1 = Math.round(x1); y1 = Math.round(y1);
	const x = Math.min(x0, x1), y = Math.min(y0, y1);
	return { x, y, w: Math.abs(x1 - x0) + 1, h: Math.abs(y1 - y0) + 1 };
}

// How far a rounded box's row is pulled in at each end
function roundInset(row: number, height: number, radius: number): number {
	if (radius <= 0) return 0;
	const rad = Math.min(radius, height / 2);
	const fromEdge = Math.min(row, height - 1 - row) + 0.5;
	if (fromEdge >= rad) return 0;
	const dy = rad - fromEdge;
	return Math.max(0, Math.round(rad - Math.sqrt(Math.max(0, rad * rad - dy * dy))));
}

// The pixels of row y that are inside the ellipse fitted in a rectangle
function ellipseSpan(r: Rect, y: number): [number, number] | null {
	const a = r.w / 2, b = r.h / 2;
	const dy = (y + 0.5 - (r.y + b)) / b;
	if (Math.abs(dy) >= 1) return null;
	const half = a * Math.sqrt(1 - dy * dy);
	const cx = r.x + a;
	const from = Math.round(cx - half), to = Math.round(cx + half) - 1;
	return to >= from ? [from, to] : [Math.floor(cx), Math.floor(cx)];
}

const dabs = new Map<number, [number, number][]>();

function dabSpans(width: number): [number, number][] {
	const d = Math.max(1, Math.round(width));
	let spans = dabs.get(d);
	if (spans) return spans;
	spans = [];
	const r = d / 2;
	for (let y = 0; y < d; y++) {
		const dy = y + 0.5 - r;
		const half = Math.sqrt(Math.max(0, r * r - dy * dy));
		const from = Math.max(0, Math.round(r - half)), to = Math.min(d - 1, Math.round(r + half) - 1);
		spans.push(to >= from ? [from, to] : [Math.floor(r), Math.floor(r)]);
	}
	dabs.set(d, spans);
	return spans;
}


// ---- Regions ----

export interface Region {
	bitmap: Bitmap;				// what was looked at (the frame, as seen)
	mask: Uint8Array;			// 1 where the region is, frame-sized
	x0: number; y0: number; x1: number; y1: number;		// its box, in frame pixels, inclusive
	touchesEdge: boolean;
	count: number;
}

// Everything joined to a pixel that looks like it (each channel within
// `tolerance`). x and y are frame pixels. With stopAtEdge, gives up (null) as
// soon as the region reaches the bitmap's edge: on an infinite canvas it
// would go on forever.
export function floodRegion(bitmap: Bitmap, sx: number, sy: number, tolerance: number, stopAtEdge: boolean): Region | null {
	const w = bitmap.width, h = bitmap.height;
	if (sx < 0 || sy < 0 || sx >= w || sy >= h) return null;
	const px = new Uint32Array(bitmap.data.buffer, bitmap.data.byteOffset, w * h);
	const seed = px[sy * w + sx];
	const s0 = seed & 255, s1 = (seed >>> 8) & 255, s2 = (seed >>> 16) & 255, s3 = seed >>> 24;
	const match = tolerance === 0
		? (v: number) => v === seed
		: (v: number) =>
			Math.abs((v & 255) - s0) <= tolerance && Math.abs(((v >>> 8) & 255) - s1) <= tolerance &&
			Math.abs(((v >>> 16) & 255) - s2) <= tolerance && Math.abs((v >>> 24) - s3) <= tolerance;

	const mask = new Uint8Array(w * h);
	const stack: number[] = [sx, sy];
	let x0 = sx, x1 = sx, y0 = sy, y1 = sy, count = 0, touchesEdge = false;

	while (stack.length) {
		const y = stack.pop()!, x = stack.pop()!;
		const row = y * w;
		if (mask[row + x] || !match(px[row + x])) continue;
		let left = x, right = x;
		while (left > 0 && !mask[row + left - 1] && match(px[row + left - 1])) left--;
		while (right < w - 1 && !mask[row + right + 1] && match(px[row + right + 1])) right++;
		if (left === 0 || right === w - 1 || y === 0 || y === h - 1) {
			touchesEdge = true;
			if (stopAtEdge) return null;
		}
		if (left < x0) x0 = left;
		if (right > x1) x1 = right;
		if (y < y0) y0 = y;
		if (y > y1) y1 = y;
		mask.fill(1, row + left, row + right + 1);
		count += right - left + 1;
		for (const ny of [y - 1, y + 1]) {
			if (ny < 0 || ny >= h) continue;
			const nrow = ny * w;
			let inSpan = false;
			for (let i = left; i <= right; i++) {
				const ok = !mask[nrow + i] && match(px[nrow + i]);
				if (ok && !inSpan) {
					stack.push(i, ny);
					inSpan = true;
				} else if (!ok) inSpan = false;
			}
		}
	}
	return { bitmap, mask, x0, y0, x1, y1, touchesEdge, count };
}


// ---- The paint bucket ----

export type FillResult = { kind: 'nothing' } | { kind: 'shape'; edit: PixelEdit } | { kind: 'canvas'; edit: PixelEdit; was: Pixel };

// What you see decides where the paint goes; the active layer takes it. Poured
// into open canvas, it colours the paper itself, everywhere, forever.
export function bucketFill(canvas: Canvas, wx: number, wy: number, color: Pixel): FillResult {
	const f = canvas.frame;
	const x = Math.floor(wx) - f.x, y = Math.floor(wy) - f.y;
	if (x < 0 || y < 0 || x >= f.w || y >= f.h) {
		// Beyond the bitmap there's only paper
		if (sameColor(canvas.color, color)) return { kind: 'nothing' };
		return pourCanvas(canvas, null, color);
	}
	const seen = canvas.visibleBitmap();
	const i = (y * f.w + x) * 4;
	const clicked: Pixel = [seen.data[i], seen.data[i + 1], seen.data[i + 2], 255];
	if (sameColor(clicked, color)) return { kind: 'nothing' };
	const region = floodRegion(seen, x, y, 0, false);
	if (!region) return { kind: 'nothing' };

	if (region.touchesEdge && sameColor(clicked, canvas.color)) return pourCanvas(canvas, region, color);

	const sheet = canvas.activeSheet;
	const edit = new PixelEdit(canvas, sheet);
	edit.touch({ x: f.x + region.x0, y: f.y + region.y0, w: region.x1 - region.x0 + 1, h: region.y1 - region.y0 + 1 });
	paintMask(sheet.bitmap, region, color);
	return { kind: 'shape', edit };
}

function pourCanvas(canvas: Canvas, region: Region | null, color: Pixel): FillResult {
	const paper = canvas.sheets[0];
	const edit = new PixelEdit(canvas, paper);
	const was = canvas.color;
	const solid: Pixel = [color[0], color[1], color[2], 255];
	if (region) {
		const f = canvas.frame;
		edit.touch({ x: f.x + region.x0, y: f.y + region.y0, w: region.x1 - region.x0 + 1, h: region.y1 - region.y0 + 1 });
		paintMask(paper.bitmap, region, solid);
	} else {
		// Out past the bitmap: all the paper that's still paper changes colour
		edit.touch(canvas.frame);
		const d = paper.bitmap.data;
		for (let i = 0; i < d.length; i += 4)
			if (d[i] === was[0] && d[i + 1] === was[1] && d[i + 2] === was[2] && d[i + 3] === 255) {
				d[i] = solid[0];
				d[i + 1] = solid[1];
				d[i + 2] = solid[2];
			}
	}
	canvas.color = solid;
	return { kind: 'canvas', edit, was };
}

function paintMask(target: Bitmap, region: Region, [r, g, b, a]: Pixel) {
	const w = target.width, d = target.data, m = region.mask;
	for (let y = region.y0; y <= region.y1; y++)
		for (let x = region.x0, i = y * w + x; x <= region.x1; x++, i++)
			if (m[i]) {
				d[i * 4] = r;
				d[i * 4 + 1] = g;
				d[i * 4 + 2] = b;
				d[i * 4 + 3] = a;
			}
}

export const sameColor = (a: Pixel, b: Pixel) => a[0] === b[0] && a[1] === b[1] && a[2] === b[2] && a[3] === b[3];

export function visibleColorAt(canvas: Canvas, wx: number, wy: number): Pixel {
	const f = canvas.frame;
	const x = Math.floor(wx), y = Math.floor(wy);
	if (x < f.x || y < f.y || x >= f.x + f.w || y >= f.y + f.h) return canvas.color;
	const one = canvas.visibleBitmap({ x, y, w: 1, h: 1 });
	return [one.data[0], one.data[1], one.data[2], 255];
}


// ---- Dream boxes ----

// The closed region round a point becomes a box: holes and all, so writing
// or doodles inside the outline belong to it. Returns why not, otherwise.
export function makePortal(canvas: Canvas, wx: number, wy: number, viewport: { w: number; h: number }): Portal | string {
	const f = canvas.frame;
	const sx = Math.floor(wx) - f.x, sy = Math.floor(wy) - f.y;
	const open = "That shape isn't closed. Close the outline, then click inside it.";
	if (sx < 0 || sy < 0 || sx >= f.w || sy >= f.h) return open;
	const region = floodRegion(canvas.visibleBitmap(), sx, sy, 48, true);
	if (!region) return open;
	const { x0, y0, x1, y1, mask: inside } = region;
	const bw = x1 - x0 + 1, bh = y1 - y0 + 1;
	if (bw < 8 || bh < 8) return 'That shape is too small to be a dream box.';

	// Fill in the holes: whatever can't be reached from outside the shape
	const ew = bw + 2, eh = bh + 2, ex = x0 - 1, ey = y0 - 1;
	const outside = new Uint8Array(ew * eh);
	const stack: number[] = [];
	const isRegion = (lx: number, ly: number) => inside[(ly + ey) * f.w + (lx + ex)] === 1;
	const seedAt = (lx: number, ly: number) => {
		const i = ly * ew + lx;
		if (!outside[i] && !isRegion(lx, ly)) {
			outside[i] = 1;
			stack.push(lx, ly);
		}
	};
	for (let i = 0; i < ew; i++) { seedAt(i, 0); seedAt(i, eh - 1); }
	for (let j = 1; j < eh - 1; j++) { seedAt(0, j); seedAt(ew - 1, j); }
	while (stack.length) {
		const ly = stack.pop()!, lx = stack.pop()!;
		if (lx + 1 < ew) seedAt(lx + 1, ly);
		if (lx > 0) seedAt(lx - 1, ly);
		if (ly + 1 < eh) seedAt(lx, ly + 1);
		if (ly > 0) seedAt(lx, ly - 1);
	}
	const mask = new Uint8Array(bw * bh);
	for (let r = 0; r < bh; r++)
		for (let c = 0; c < bw; c++) mask[r * bw + c] = outside[(r + 1) * ew + (c + 1)] ? 0 : 255;

	// The child canvas is centred on its own origin; the box shows the part
	// of it that will fill the window when you dive in
	let k = Math.min(viewport.w / bw, viewport.h / bh);
	if (!Number.isFinite(k) || k <= 0) k = 1;
	const hw = Math.max(1, Math.round(bw * k)), hh = Math.max(1, Math.round(bh * k));
	const home: Rect = { x: -Math.round(hw / 2), y: -Math.round(hh / 2), w: hw, h: hh };
	return new Portal({ x: f.x + x0, y: f.y + y0, w: bw, h: bh }, home, mask, 'Box', newId());
}


// ---- Selections ----

// A piece of a layer lifted off it, to be moved, resized or turned
export interface Floating {
	bitmap: Bitmap;			// its own pixels, as lifted (clear where there's nothing)
	x: number; y: number;	// where its top-left corner sits now, before turning
	w: number; h: number;	// how big it's shown
	rotation: number;		// radians, clockwise, about its middle
}

// Take a rectangle (or a shape inside it: mask, 1 = take) off a layer. What
// is paper in it stays behind, so only the drawing comes away.
export function lift(edit: PixelEdit, r: Rect, mask?: Uint8Array): Floating | null {
	const canvas = edit.canvas, sheet = edit.sheet;
	const f = canvas.frame;
	const x0 = Math.max(r.x, f.x), y0 = Math.max(r.y, f.y);
	const x1 = Math.min(r.x + r.w, f.x + f.w), y1 = Math.min(r.y + r.h, f.y + f.h);
	if (x1 <= x0 || y1 <= y0) return null;
	const w = x1 - x0, h = y1 - y0;
	const out = newBitmap(w, h);
	const blank = canvas.blank(sheet);
	edit.touch({ x: x0, y: y0, w, h });
	const d = sheet.bitmap.data;
	let any = false;
	for (let y = 0; y < h; y++) {
		let s = ((y0 - f.y + y) * f.w + (x0 - f.x)) * 4;
		let o = y * w * 4;
		for (let x = 0; x < w; x++, s += 4, o += 4) {
			if (mask && !mask[(y0 - r.y + y) * r.w + (x0 - r.x + x)]) continue;
			const isBlank = blank[3] === 0 ? d[s + 3] === 0 : d[s] === blank[0] && d[s + 1] === blank[1] && d[s + 2] === blank[2] && d[s + 3] === blank[3];
			if (isBlank) continue;
			out.data[o] = d[s];
			out.data[o + 1] = d[s + 1];
			out.data[o + 2] = d[s + 2];
			out.data[o + 3] = d[s + 3];
			d[s] = blank[0];
			d[s + 1] = blank[1];
			d[s + 2] = blank[2];
			d[s + 3] = blank[3];
			any = true;
		}
	}
	if (!any) return null;
	sheet.rev++;
	return { bitmap: out, x: x0, y: y0, w, h, rotation: 0 };
}

// The upright rectangle round a floating piece as it's turned
export function floatingBounds(s: Floating): Rect {
	if (!s.rotation) return { x: s.x, y: s.y, w: s.w, h: s.h };
	const cx = s.x + s.w / 2, cy = s.y + s.h / 2;
	const cos = Math.abs(Math.cos(s.rotation)), sin = Math.abs(Math.sin(s.rotation));
	const w = s.w * cos + s.h * sin, h = s.w * sin + s.h * cos;
	return { x: Math.floor(cx - w / 2), y: Math.floor(cy - h / 2), w: Math.ceil(w) + 1, h: Math.ceil(h) + 1 };
}

// Put a floating piece down on a layer, where it is, as big and as turned as
// it is. Each pixel takes the nearest one of the piece, so nothing blurs,
// and a quarter turn moves the drawing pixel for pixel.
export function stamp(edit: PixelEdit, s: Floating) {
	const canvas = edit.canvas;
	const b = floatingBounds(s);
	edit.touch(b);
	const f = canvas.frame;
	const d = edit.sheet.bitmap.data;
	const src = s.bitmap.data, sw = s.bitmap.width, sh = s.bitmap.height;
	const cx = s.x + s.w / 2, cy = s.y + s.h / 2;
	const quarter = Math.round(s.rotation / (Math.PI / 2));
	const exact = Math.abs(s.rotation - quarter * (Math.PI / 2)) < 1e-9;
	const cos = exact ? [1, 0, -1, 0][((quarter % 4) + 4) % 4] : Math.cos(s.rotation);
	const sin = exact ? [0, 1, 0, -1][((quarter % 4) + 4) % 4] : Math.sin(s.rotation);
	const kx = sw / s.w, ky = sh / s.h;
	const x0 = Math.max(b.x, f.x), y0 = Math.max(b.y, f.y);
	const x1 = Math.min(b.x + b.w, f.x + f.w), y1 = Math.min(b.y + b.h, f.y + f.h);
	for (let y = y0; y < y1; y++) {
		for (let x = x0; x < x1; x++) {
			// Back from the world to the piece, undoing the turn
			const dx = x + 0.5 - cx, dy = y + 0.5 - cy;
			const ux = dx * cos + dy * sin + s.w / 2, uy = -dx * sin + dy * cos + s.h / 2;
			const px = Math.floor(ux * kx + 1e-9), py = Math.floor(uy * ky + 1e-9);
			if (px < 0 || py < 0 || px >= sw || py >= sh) continue;
			const o = (py * sw + px) * 4;
			const a = src[o + 3];
			if (a === 0) continue;
			const i = ((y - f.y) * f.w + (x - f.x)) * 4;
			if (a === 255) {
				d[i] = src[o];
				d[i + 1] = src[o + 1];
				d[i + 2] = src[o + 2];
				d[i + 3] = 255;
			} else {
				const k = a / 255, under = d[i + 3] / 255;
				const outA = k + under * (1 - k);
				d[i] = Math.round((src[o] * k + d[i] * under * (1 - k)) / outA);
				d[i + 1] = Math.round((src[o + 1] * k + d[i + 1] * under * (1 - k)) / outA);
				d[i + 2] = Math.round((src[o + 2] * k + d[i + 2] * under * (1 - k)) / outA);
				d[i + 3] = Math.round(outA * 255);
			}
		}
	}
	edit.sheet.rev++;
}

export type { Sheet };
