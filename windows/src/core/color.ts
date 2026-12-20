// The Mac app keeps every pixel in the Mac's "Generic RGB" colour space
// (NSCalibratedRGBColorSpace: gamma 1.8, its own primaries), and so does a
// .compartment file. We keep them that way too, so a board comes back from
// Windows with the very bytes it went out with, and turn them into sRGB
// only on the way to the screen (and sRGB into them when a colour is picked).

export type RGBA = [number, number, number, number];

// Columns of the Generic RGB profile's matrix (to XYZ, D50), as 16.16 fixed
const G = [
	[0x744d, 0x5a75, 0x281a],
	[0x3dee, 0xac73, 0x159f],
	[0x03d0, 0x1734, 0xb836],
].map((row) => row.map((v) => v / 65536));
export const GENERIC_GAMMA = 0x01cd / 256;

// sRGB's, likewise (from the sRGB IEC61966-2.1 profile)
const S = [
	[0.4360747, 0.3850649, 0.1430804],
	[0.2225045, 0.7168786, 0.0606169],
	[0.0139322, 0.0971045, 0.7141733],
];

type M3 = number[][];

function invert(m: M3): M3 {
	const [a, b, c] = m[0], [d, e, f] = m[1], [g, h, i] = m[2];
	const A = e * i - f * h, B = -(d * i - f * g), C = d * h - e * g;
	const det = a * A + b * B + c * C;
	return [
		[A / det, -(b * i - c * h) / det, (b * f - c * e) / det],
		[B / det, (a * i - c * g) / det, -(a * f - c * d) / det],
		[C / det, -(a * h - b * g) / det, (a * e - b * d) / det],
	];
}

function multiply(a: M3, b: M3): M3 {
	return a.map((row) => [0, 1, 2].map((j) => row[0] * b[0][j] + row[1] * b[1][j] + row[2] * b[2][j]));
}

const GENERIC_TO_SRGB = multiply(invert(S), G);
const SRGB_TO_GENERIC = multiply(invert(G), S);

const srgbDecode = (v: number) => (v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4));
const srgbEncode = (v: number) => (v <= 0.0031308 ? v * 12.92 : 1.055 * Math.pow(v, 1 / 2.4) - 0.055);
const genericDecode = (v: number) => Math.pow(v, GENERIC_GAMMA);
const genericEncode = (v: number) => Math.pow(v, 1 / GENERIC_GAMMA);

const LUT = 4096;

class Converter {
	private toLinear = new Float32Array(256);
	private fromLinear = new Uint8Array(LUT + 1);
	private m: Float32Array;

	constructor(decode: (v: number) => number, matrix: M3, encode: (v: number) => number) {
		for (let i = 0; i < 256; i++) this.toLinear[i] = decode(i / 255);
		for (let i = 0; i <= LUT; i++) this.fromLinear[i] = Math.round(encode(i / LUT) * 255);
		this.m = new Float32Array(matrix.flat());
	}

	one(r: number, g: number, b: number): [number, number, number] {
		const out = new Uint8ClampedArray([r, g, b, 255]);
		this.run(out, out, 1);
		return [out[0], out[1], out[2]];
	}

	// src and dst are RGBA; alpha is copied. They may be the same array.
	run(src: ArrayLike<number>, dst: Uint8ClampedArray | Uint8Array, pixels: number, srcAt = 0, dstAt = 0) {
		const { toLinear, fromLinear, m } = this;
		let lastKey = -1, lr = 0, lg = 0, lb = 0;
		for (let p = 0; p < pixels; p++) {
			const s = srcAt + p * 4, d = dstAt + p * 4;
			const r = src[s], g = src[s + 1], b = src[s + 2];
			const key = (r << 16) | (g << 8) | b;
			if (key !== lastKey) {
				lastKey = key;
				if (r === g && g === b && (r === 0 || r === 255)) {
					lr = lg = lb = r;		// black and white are the same in both
				} else {
					const x = toLinear[r], y = toLinear[g], z = toLinear[b];
					let R = m[0] * x + m[1] * y + m[2] * z;
					let Gn = m[3] * x + m[4] * y + m[5] * z;
					let B = m[6] * x + m[7] * y + m[8] * z;
					R = R < 0 ? 0 : R > 1 ? 1 : R;
					Gn = Gn < 0 ? 0 : Gn > 1 ? 1 : Gn;
					B = B < 0 ? 0 : B > 1 ? 1 : B;
					lr = fromLinear[(R * LUT + 0.5) | 0];
					lg = fromLinear[(Gn * LUT + 0.5) | 0];
					lb = fromLinear[(B * LUT + 0.5) | 0];
				}
			}
			dst[d] = lr;
			dst[d + 1] = lg;
			dst[d + 2] = lb;
			dst[d + 3] = src[s + 3];
		}
	}
}

export const genericToSrgb = new Converter(genericDecode, GENERIC_TO_SRGB, srgbEncode);
export const srgbToGeneric = new Converter(srgbDecode, SRGB_TO_GENERIC, genericEncode);

export function hexFromRgb(r: number, g: number, b: number): string {
	return '#' + [r, g, b].map((v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0')).join('');
}

export function rgbFromHex(hex: string): [number, number, number] {
	const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex.trim());
	if (!m) return [0, 0, 0];
	return [parseInt(m[1], 16), parseInt(m[2], 16), parseInt(m[3], 16)];
}


// A small colour profile of our own that says exactly what the Mac's Generic
// RGB Profile says (same primaries, white point and gamma), so the Mac reads
// PNGs we write without changing a single value. Checked against all
// 16,777,216 colours on a Mac.
export const PROFILE_NAME = 'kCGColorSpaceGenericRGB';

let profile: Uint8Array | null = null;

export function genericProfile(): Uint8Array {
	if (profile) return profile;
	const enc = new TextEncoder();
	const xyz = (x: number, y: number, z: number) => {
		const b = new Uint8Array(20);
		b.set(enc.encode('XYZ '));
		const v = new DataView(b.buffer);
		v.setInt32(8, x);
		v.setInt32(12, y);
		v.setInt32(16, z);
		return b;
	};
	const descText = enc.encode('Compartmentalize RGB\0');
	const desc = new Uint8Array(12 + descText.length + 78);
	desc.set(enc.encode('desc'));
	new DataView(desc.buffer).setUint32(8, descText.length);
	desc.set(descText, 12);
	const text = enc.encode('text\0\0\0\0No copyright, use freely\0');
	const curve = new Uint8Array(16);
	curve.set(enc.encode('curv'));
	new DataView(curve.buffer).setUint32(8, 1);
	new DataView(curve.buffer).setUint16(12, 0x01cd);

	const tags: [string, Uint8Array][] = [
		['desc', desc],
		['cprt', text],
		['wtpt', xyz(0xf352, 0x10000, 0x116cf)],
		['rXYZ', xyz(0x744d, 0x3dee, 0x03d0)],
		['gXYZ', xyz(0x5a75, 0xac73, 0x1734)],
		['bXYZ', xyz(0x281a, 0x159f, 0xb836)],
		['rTRC', curve],
	];
	const entries = tags.length + 2;		// gTRC and bTRC share rTRC's curve
	let at = 128 + 4 + 12 * entries;
	const where = new Map<string, [number, number]>();
	const parts: [number, Uint8Array][] = [];
	for (const [sig, body] of tags) {
		at = (at + 3) & ~3;
		where.set(sig, [at, body.length]);
		parts.push([at, body]);
		at += body.length;
	}
	const size = (at + 3) & ~3;
	const out = new Uint8Array(size);
	const v = new DataView(out.buffer);
	v.setUint32(0, size);
	v.setUint32(8, 0x02400000);
	out.set(enc.encode('mntrRGB XYZ '), 12);
	v.setUint16(24, 2026);
	v.setUint16(26, 1);
	v.setUint16(28, 1);
	out.set(enc.encode('acsp'), 36);
	v.setInt32(68, 0xf6d6);
	v.setInt32(72, 0x10000);
	v.setInt32(76, 0xd32d);
	v.setUint32(128, entries);
	const list: [string, [number, number]][] = [
		...tags.map(([sig]) => [sig, where.get(sig)!] as [string, [number, number]]),
		['gTRC', where.get('rTRC')!],
		['bTRC', where.get('rTRC')!],
	];
	list.forEach(([sig, [offset, length]], i) => {
		out.set(enc.encode(sig), 132 + i * 12);
		v.setUint32(136 + i * 12, offset);
		v.setUint32(140 + i * 12, length);
	});
	for (const [offset, body] of parts) out.set(body, offset);
	profile = out;
	return out;
}

// Does this embedded profile describe the Mac's Generic RGB? (Its red
// primary and gamma are enough to tell it from sRGB, P3 and the rest.)
export function isGenericProfile(icc: Uint8Array | undefined): boolean {
	if (!icc || icc.length < 132) return false;
	const v = new DataView(icc.buffer, icc.byteOffset, icc.byteLength);
	const count = v.getUint32(128);
	if (count > 100 || 132 + count * 12 > icc.length) return false;
	let red = false, gamma = false;
	for (let i = 0; i < count; i++) {
		const sig = String.fromCharCode(icc[132 + i * 12], icc[133 + i * 12], icc[134 + i * 12], icc[135 + i * 12]);
		const offset = v.getUint32(136 + i * 12);
		if (sig === 'rXYZ' && offset + 20 <= icc.length)
			red = Math.abs(v.getInt32(offset + 8) - 0x744d) < 64 && Math.abs(v.getInt32(offset + 12) - 0x3dee) < 64;
		if (sig === 'rTRC' && offset + 14 <= icc.length)
			gamma = v.getUint32(offset + 8) === 1 && Math.abs(v.getUint16(offset + 12) - 0x01cd) < 8;
	}
	return red && gamma;
}
