// Pictures of a board made without a window: a canvas as you'd see it (its
// layers, the objects placed on it), any part of it, shrunk to what a model
// can take in, as a PNG.

import { Board, Canvas, Pixel, Portal, Rect, clipRect } from '../core/board';
import { genericToSrgb } from '../core/color';
import { Bitmap, encodePng, newBitmap } from '../core/png';
import { eachDot, textSize } from './font';

// ---- What a model can take in ----

// A model sees a picture as squares of 28 pixels; it's charged by the square,
// and a picture over its limits is shrunk before it looks. Shrinking is what
// makes handwriting unreadable, so pictures are made to fit as they are.
export interface Fit {
	maxEdge: number;		// the longest side, in pixels
	maxTokens: number;		// squares
}

export const FITS: Record<string, Fit> = {
	hires: { maxEdge: 2576, maxTokens: 4784 },			// Claude Opus 4.7 and later, Sonnet 5, Fable
	standard: { maxEdge: 1568, maxTokens: 1568 },		// earlier models
};

const PATCH = 28;

export const imageTokens = (w: number, h: number) => Math.ceil(w / PATCH) * Math.ceil(h / PATCH);

// The biggest scale, up to `most`, at which w×h fits
export function fitScale(w: number, h: number, fit: Fit, most = 1): number {
	let s = Math.min(most, fit.maxEdge / Math.max(w, h));
	for (let i = 0; i < 200; i++) {
		const sw = Math.max(1, Math.round(w * s)), sh = Math.max(1, Math.round(h * s));
		if (imageTokens(sw, sh) <= fit.maxTokens && sw <= fit.maxEdge && sh <= fit.maxEdge) return s;
		s = Math.min(s * 0.995, Math.sqrt((fit.maxTokens * PATCH * PATCH) / (w * h)) * (1 - i * 0.002));
	}
	return s;
}

// A rectangle too big to show whole at a scale, cut into the fewest pieces
// that each fit, overlapping so nothing is lost on a seam. Read them left to
// right, top to bottom.
export function pieces(region: Rect, fit: Fit, scale = 1, overlap = 96): Rect[] {
	const fits = (w: number, h: number) => {
		const pw = Math.ceil(w * scale), ph = Math.ceil(h * scale);
		return pw <= fit.maxEdge && ph <= fit.maxEdge && imageTokens(pw, ph) <= fit.maxTokens;
	};
	if (fits(region.w, region.h)) return [{ ...region }];
	const size = (total: number, n: number) => Math.ceil((total + (n - 1) * overlap) / n);
	let best: { nx: number; ny: number } | null = null;
	for (let nx = 1; nx <= 64; nx++) {
		for (let ny = 1; ny <= 64; ny++) {
			if (best && nx * ny >= best.nx * best.ny) break;
			if (!fits(size(region.w, nx), size(region.h, ny))) continue;
			best = { nx, ny };
			break;
		}
	}
	if (!best) return [{ ...region }];
	const w = size(region.w, best.nx), h = size(region.h, best.ny);
	const out: Rect[] = [];
	for (let j = 0; j < best.ny; j++)
		for (let i = 0; i < best.nx; i++) {
			const x = best.nx === 1 ? region.x : region.x + Math.round((i * (region.w - w)) / (best.nx - 1));
			const y = best.ny === 1 ? region.y : region.y + Math.round((j * (region.h - h)) / (best.ny - 1));
			out.push({ x, y, w, h });
		}
	return out;
}


// ---- A canvas as you see it ----

export interface SeeOptions {
	objects?: boolean;		// draw the objects placed on the canvas (default true)
	tint?: boolean;			// wash the dream boxes lavender, as the app does (default false)
}

const TINT: Pixel = [143, 120, 255, 255];
const TINT_ALPHA = 0.13;

// A rectangle of a canvas, in the board's own colours. Past the canvas's
// bitmaps there's only paper, so any rectangle can be asked for.
export function see(board: Board, canvas: Canvas, region: Rect, options: SeeOptions = {}): Bitmap {
	const r: Rect = { x: Math.floor(region.x), y: Math.floor(region.y), w: Math.max(1, Math.ceil(region.w)), h: Math.max(1, Math.ceil(region.h)) };
	const out = newBitmap(r.w, r.h);
	const dst = out.data;
	const [cr, cg, cb] = canvas.color;
	for (let i = 0; i < dst.length; i += 4) {
		dst[i] = cr;
		dst[i + 1] = cg;
		dst[i + 2] = cb;
		dst[i + 3] = 255;
	}

	const f = canvas.frame;
	const c = clipRect(r, f);
	if (c.w > 0 && c.h > 0) {
		for (const sheet of canvas.sheets) {
			if (!sheet.visible) continue;
			const src = sheet.bitmap.data;
			for (let y = 0; y < c.h; y++) {
				let s = ((c.y - f.y + y) * f.w + (c.x - f.x)) * 4;
				let d = ((c.y - r.y + y) * r.w + (c.x - r.x)) * 4;
				for (let x = 0; x < c.w; x++, s += 4, d += 4) over(dst, d, src[s], src[s + 1], src[s + 2], src[s + 3]);
			}
		}
	}

	if (options.objects !== false) {
		for (const placed of canvas.placed) {
			const bitmap = board.objectWithId(placed.object)?.bitmap;
			if (!bitmap) continue;
			const box = placedBounds(board, placed);
			if (!box) continue;
			const w = bitmap.width * placed.scale, h = bitmap.height * placed.scale;
			const cx = placed.x + w / 2, cy = placed.y + h / 2;
			const cos = Math.cos(placed.rotation), sin = Math.sin(placed.rotation);
			const x0 = Math.max(box.x, r.x), y0 = Math.max(box.y, r.y);
			const x1 = Math.min(box.x + box.w, r.x + r.w), y1 = Math.min(box.y + box.h, r.y + r.h);
			const src = bitmap.data;
			for (let y = y0; y < y1; y++)
				for (let x = x0; x < x1; x++) {
					const dx = x + 0.5 - cx, dy = y + 0.5 - cy;
					const ux = dx * cos + dy * sin + w / 2, uy = -dx * sin + dy * cos + h / 2;
					const px = Math.floor(ux / placed.scale + 1e-9), py = Math.floor(uy / placed.scale + 1e-9);
					if (px < 0 || py < 0 || px >= bitmap.width || py >= bitmap.height) continue;
					const o = (py * bitmap.width + px) * 4;
					over(dst, ((y - r.y) * r.w + (x - r.x)) * 4, src[o], src[o + 1], src[o + 2], src[o + 3]);
				}
		}
	}

	if (options.tint) for (const p of canvas.portals) washPortal(out, r, p, TINT, TINT_ALPHA);
	return out;
}

function over(dst: Uint8ClampedArray, d: number, r: number, g: number, b: number, a: number) {
	if (a === 255) {
		dst[d] = r;
		dst[d + 1] = g;
		dst[d + 2] = b;
	} else if (a !== 0) {
		const k = a / 255;
		dst[d] = Math.round(r * k + dst[d] * (1 - k));
		dst[d + 1] = Math.round(g * k + dst[d + 1] * (1 - k));
		dst[d + 2] = Math.round(b * k + dst[d + 2] * (1 - k));
	}
}

function washPortal(out: Bitmap, r: Rect, p: Portal, color: Pixel, alpha: number) {
	const b = p.bounds;
	const c = clipRect(b, r);
	for (let y = c.y; y < c.y + c.h; y++)
		for (let x = c.x; x < c.x + c.w; x++) {
			if (!p.mask[(y - b.y) * b.w + (x - b.x)]) continue;
			over(out.data, ((y - r.y) * r.w + (x - r.x)) * 4, color[0], color[1], color[2], Math.round(alpha * 255));
		}
}

// The upright rectangle round a placed object, in the canvas's coordinates
export function placedBounds(board: Board, placed: { object: string; x: number; y: number; scale: number; rotation: number }): Rect | null {
	const bitmap = board.objectWithId(placed.object)?.bitmap;
	if (!bitmap) return null;
	const w = bitmap.width * placed.scale, h = bitmap.height * placed.scale;
	const cx = placed.x + w / 2, cy = placed.y + h / 2;
	const cos = Math.abs(Math.cos(placed.rotation)), sin = Math.abs(Math.sin(placed.rotation));
	const bw = w * cos + h * sin, bh = w * sin + h * cos;
	const x = Math.floor(cx - bw / 2), y = Math.floor(cy - bh / 2);
	return { x, y, w: Math.ceil(cx + bw / 2) - x, h: Math.ceil(cy + bh / 2) - y };
}

// The rectangle round everything on a canvas: what's drawn and what's placed
export function contentBounds(board: Board, canvas: Canvas): Rect | null {
	let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
	const add = (r: Rect | null) => {
		if (!r) return;
		x0 = Math.min(x0, r.x);
		y0 = Math.min(y0, r.y);
		x1 = Math.max(x1, r.x + r.w);
		y1 = Math.max(y1, r.y + r.h);
	};
	add(canvas.inkBounds());
	for (const placed of canvas.placed) add(placedBounds(board, placed));
	return x1 > x0 ? { x: x0, y: y0, w: x1 - x0, h: y1 - y0 } : null;
}


// ---- Out to a file ----

// The board's colours as a screen's (sRGB), a copy
export function toScreen(bitmap: Bitmap): Bitmap {
	const out = newBitmap(bitmap.width, bitmap.height);
	genericToSrgb.run(bitmap.data, out.data, bitmap.width * bitmap.height);
	return out;
}

// Smaller, each new pixel the average of the ones it covers (so thin lines
// fade rather than vanish). A scale of 1 or more gives the bitmap back.
export function shrink(bitmap: Bitmap, scale: number): Bitmap {
	if (scale >= 1) return bitmap;
	const sw = bitmap.width, sh = bitmap.height;
	const dw = Math.max(1, Math.round(sw * scale)), dh = Math.max(1, Math.round(sh * scale));
	// Across, then down
	const mid = new Float32Array(dw * sh * 4);
	resample(bitmap.data, sw, sh, mid, dw, 4, sw * 4, 4, dw * 4);
	const out = new Float32Array(dw * dh * 4);
	resample(mid, sh, dw, out, dh, dw * 4, 4, dw * 4, 4);
	const result = newBitmap(dw, dh);
	for (let i = 0; i < out.length; i++) result.data[i] = Math.round(out[i]);
	return result;
}

// One direction of the shrink: `lines` lines of `from` samples each become
// lines of `to` samples. Steps say how far apart samples and lines are.
function resample(src: ArrayLike<number>, from: number, lines: number, dst: Float32Array, to: number, srcStep: number, srcLine: number, dstStep: number, dstLine: number) {
	const ratio = from / to;
	for (let i = 0; i < to; i++) {
		const a = i * ratio, b = (i + 1) * ratio;
		const first = Math.floor(a), last = Math.min(from - 1, Math.ceil(b) - 1);
		for (let line = 0; line < lines; line++) {
			let r = 0, g = 0, bl = 0, al = 0;
			for (let s = first; s <= last; s++) {
				const weight = Math.min(b, s + 1) - Math.max(a, s);
				const at = line * srcLine + s * srcStep;
				r += src[at] * weight;
				g += src[at + 1] * weight;
				bl += src[at + 2] * weight;
				al += src[at + 3] * weight;
			}
			const at = line * dstLine + i * dstStep;
			dst[at] = r / ratio;
			dst[at + 1] = g / ratio;
			dst[at + 2] = bl / ratio;
			dst[at + 3] = al / ratio;
		}
	}
}

export interface Picture {
	png: Uint8Array;
	width: number;
	height: number;
	tokens: number;			// what a model is charged for it
	region: Rect;			// the part of the canvas it shows
	scale: number;			// picture pixels per canvas pixel
}

export interface Mark {
	rect: Rect;				// on the canvas
	label: string;
	mask?: Uint8Array;		// the shape inside rect, if it isn't the whole rectangle
	color?: [number, number, number];
}

export interface PictureOptions extends SeeOptions {
	fit?: Fit;				// default hires
	scale?: number;			// the most to show it at (default 1: never enlarged)
	marks?: Mark[];
}

// A picture of part of a canvas, as big as fits
export function picture(board: Board, canvas: Canvas, region: Rect, options: PictureOptions = {}): Picture {
	const fit = options.fit ?? FITS.hires;
	const full = toScreen(see(board, canvas, region, options));
	const scale = fitScale(full.width, full.height, fit, options.scale ?? 1);
	const small = shrink(full, scale);
	const r: Rect = { x: Math.floor(region.x), y: Math.floor(region.y), w: full.width, h: full.height };
	if (options.marks?.length) drawMarks(small, r, small.width / full.width, options.marks, genericToSrgb.one(canvas.color[0], canvas.color[1], canvas.color[2]));
	return { png: encodePng(small), width: small.width, height: small.height, tokens: imageTokens(small.width, small.height), region: r, scale: small.width / full.width };
}

const MARK: [number, number, number] = [255, 45, 85];

// An outline round each thing and its label on a tag beside it, drawn on the
// finished picture so they stay sharp however much it was shrunk. A tag goes
// wherever round its thing it hides the least drawing.
function drawMarks(bitmap: Bitmap, region: Rect, scale: number, marks: Mark[], paper: [number, number, number]) {
	const W = bitmap.width, H = bitmap.height, data = bitmap.data;
	const set = (x: number, y: number, c: [number, number, number]) => {
		if (x < 0 || y < 0 || x >= W || y >= H) return;
		const i = (y * W + x) * 4;
		data[i] = c[0];
		data[i + 1] = c[1];
		data[i + 2] = c[2];
		data[i + 3] = 255;
	};
	const boxes = marks.map((mark) => ({
		mark,
		x0: Math.round((mark.rect.x - region.x) * scale),
		y0: Math.round((mark.rect.y - region.y) * scale),
		x1: Math.round((mark.rect.x + mark.rect.w - region.x) * scale) - 1,
		y1: Math.round((mark.rect.y + mark.rect.h - region.y) * scale) - 1,
	})).filter((b) => b.x1 >= 0 && b.y1 >= 0 && b.x0 < W && b.y0 < H);

	const thick = 2;
	for (const { mark, x0, y0, x1, y1 } of boxes) {
		const color = mark.color ?? MARK;
		if (mark.mask) {
			// The edge of the shape: inside it, next to something outside it
			const w = mark.rect.w, h = mark.rect.h, m = mark.mask;
			const inside = (px: number, py: number) => {
				const cx = Math.floor(px / scale), cy = Math.floor(py / scale);
				return cx >= 0 && cy >= 0 && cx < w && cy < h && m[cy * w + cx] !== 0;
			};
			for (let y = 0; y <= y1 - y0; y++)
				for (let x = 0; x <= x1 - x0; x++) {
					if (!inside(x, y)) continue;
					if (!inside(x - thick, y) || !inside(x + thick, y) || !inside(x, y - thick) || !inside(x, y + thick)) set(x0 + x, y0 + y, color);
				}
		} else {
			for (let t = 0; t < thick; t++) {
				for (let x = x0; x <= x1; x++) { set(x, y0 + t, color); set(x, y1 - t, color); }
				for (let y = y0; y <= y1; y++) { set(x0 + t, y, color); set(x1 - t, y, color); }
			}
		}
	}

	const size = 2, pad = 3, gap = 7;		// clear of the line the box is drawn with
	const placed: Rect[] = [];
	for (const { mark, x0, y0, x1, y1 } of boxes) {
		const color = mark.color ?? MARK;
		const text = textSize(mark.label, size);
		const tw = text.w + pad * 2, th = text.h + pad * 2;
		const spots: [number, number][] = [
			[x0, y0 - th - gap], [x0, y1 + gap + 1], [x1 - tw + 1, y0 - th - gap], [x1 - tw + 1, y1 + gap + 1],
			[x0 - tw - gap, y0], [x1 + gap + 1, y0], [x0 - tw - gap, y1 - th + 1], [x1 + gap + 1, y1 - th + 1],
		];
		let best: [number, number] = [x0, y0], bestCost = Infinity;
		for (const [sx, sy] of spots) {
			const tx = Math.max(0, Math.min(W - tw, sx)), ty = Math.max(0, Math.min(H - th, sy));
			// What it would hide: drawing, another tag, or (pushed back in by the edge) its own box
			let cost = (Math.abs(tx - sx) + Math.abs(ty - sy)) * 4;
			for (const other of placed)
				if (tx < other.x + other.w && other.x < tx + tw && ty < other.y + other.h && other.y < ty + th) cost += 100000;
			for (let y = ty; y < ty + th; y++)
				for (let x = tx, i = (y * W + tx) * 4; x < tx + tw; x++, i += 4)
					if (Math.abs(data[i] - paper[0]) + Math.abs(data[i + 1] - paper[1]) + Math.abs(data[i + 2] - paper[2]) > 60) cost++;
			if (cost < bestCost) {
				bestCost = cost;
				best = [tx, ty];
			}
		}
		const [tx, ty] = best;
		placed.push({ x: tx, y: ty, w: tw, h: th });
		for (let y = ty; y < ty + th; y++) for (let x = tx; x < tx + tw; x++) set(x, y, color);
		eachDot(mark.label, tx + pad, ty + pad, size, (dx, dy, side) => {
			for (let y = dy; y < dy + side; y++) for (let x = dx; x < dx + side; x++) set(x, y, [255, 255, 255]);
		});
	}
}
