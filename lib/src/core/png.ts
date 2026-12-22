// PNG in and out, without going through a browser canvas (which would
// premultiply and round the pixels on the way).

import { decode, encode } from 'fast-png';
import { deflate } from 'pako';
import { PROFILE_NAME, genericProfile, isGenericProfile, srgbToGeneric } from './color';

export const MAX_DIMENSION = 16384;
export const MAX_PIXELS = 64 * 1024 * 1024;

export interface Bitmap {
	width: number;
	height: number;
	data: Uint8ClampedArray;	// RGBA, straight alpha, row 0 at the top
}

export function newBitmap(width: number, height: number): Bitmap {
	return { width, height, data: new Uint8ClampedArray(width * height * 4) };
}

export function pngSize(bytes: Uint8Array): { width: number; height: number } | null {
	if (bytes.length < 33 || bytes[0] !== 0x89 || bytes[1] !== 0x50 || bytes[2] !== 0x4e || bytes[3] !== 0x47) return null;
	const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
	return { width: v.getUint32(16), height: v.getUint32(20) };
}

// A PNG's pixels as RGBA, and whether they came tagged as Generic RGB
export function decodePng(bytes: Uint8Array): { bitmap: Bitmap; generic: boolean } {
	const size = pngSize(bytes);
	if (!size || size.width < 1 || size.height < 1 || size.width > MAX_DIMENSION || size.height > MAX_DIMENSION ||
		size.width * size.height > MAX_PIXELS)
		throw new Error('image is missing or too large');

	const png = decode(bytes);
	const { width, height, channels, depth } = png;
	const src = png.data;
	const out = newBitmap(width, height);
	const dst = out.data;
	const n = width * height;
	const shift = depth === 16 ? 8 : 0;
	const scale = depth < 8 ? 255 / ((1 << depth) - 1) : 1;
	const at = (i: number) => (shift ? src[i] >> shift : scale !== 1 ? Math.round(src[i] * scale) : src[i]);

	if (png.palette) {
		const pal = png.palette;
		for (let i = 0; i < n; i++) {
			const entry = pal[src[i]] ?? [0, 0, 0, 255];
			dst[i * 4] = entry[0];
			dst[i * 4 + 1] = entry[1];
			dst[i * 4 + 2] = entry[2];
			dst[i * 4 + 3] = entry.length > 3 ? entry[3] : 255;
		}
	} else if (channels === 4) {
		if (depth === 8) dst.set(src as Uint8Array);
		else for (let i = 0; i < n * 4; i++) dst[i] = at(i);
	} else if (channels === 3) {
		for (let i = 0; i < n; i++) {
			dst[i * 4] = at(i * 3);
			dst[i * 4 + 1] = at(i * 3 + 1);
			dst[i * 4 + 2] = at(i * 3 + 2);
			dst[i * 4 + 3] = 255;
		}
	} else if (channels === 2) {
		for (let i = 0; i < n; i++) {
			const v = at(i * 2);
			dst[i * 4] = dst[i * 4 + 1] = dst[i * 4 + 2] = v;
			dst[i * 4 + 3] = at(i * 2 + 1);
		}
	} else {
		for (let i = 0; i < n; i++) {
			const v = at(i);
			dst[i * 4] = dst[i * 4 + 1] = dst[i * 4 + 2] = v;
			dst[i * 4 + 3] = 255;
		}
	}
	return { bitmap: out, generic: isGenericProfile(png.iccEmbeddedProfile?.profile) };
}

// A board's pixels: Generic RGB, stored upside down (the Mac keeps its
// bitmaps with the bottom row first, and writes them as they are)
export function decodeBoardPng(bytes: Uint8Array): Bitmap {
	const { bitmap, generic } = decodePng(bytes);
	if (!generic) srgbToGeneric.run(bitmap.data, bitmap.data, bitmap.width * bitmap.height);
	flipRows(bitmap);
	return bitmap;
}

export function encodeBoardPng(bitmap: Bitmap): Uint8Array {
	const flipped: Bitmap = { width: bitmap.width, height: bitmap.height, data: bitmap.data.slice() };
	flipRows(flipped);
	return tagGeneric(encodePng(flipped));
}

export function encodePng(bitmap: Bitmap): Uint8Array {
	return encode(
		{ width: bitmap.width, height: bitmap.height, data: bitmap.data, channels: 4, depth: 8 },
		{ zlib: { level: 3 } },
	);
}

export function flipRows(bitmap: Bitmap) {
	const { width, height, data } = bitmap;
	const row = width * 4;
	const hold = new Uint8ClampedArray(row);
	for (let top = 0, bottom = height - 1; top < bottom; top++, bottom--) {
		hold.set(data.subarray(top * row, top * row + row));
		data.copyWithin(top * row, bottom * row, bottom * row + row);
		data.set(hold, bottom * row);
	}
}


let crcTable: Uint32Array | null = null;

function crc32(bytes: Uint8Array): number {
	if (!crcTable) {
		crcTable = new Uint32Array(256);
		for (let n = 0; n < 256; n++) {
			let c = n;
			for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
			crcTable[n] = c >>> 0;
		}
	}
	let c = 0xffffffff;
	for (let i = 0; i < bytes.length; i++) c = crcTable[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
	return (c ^ 0xffffffff) >>> 0;
}

let iccChunk: Uint8Array | null = null;

// Put our Generic RGB profile into a PNG, right after its header
function tagGeneric(png: Uint8Array): Uint8Array {
	if (!iccChunk) {
		const name = new TextEncoder().encode(PROFILE_NAME);
		const packed = deflate(genericProfile());
		const body = new Uint8Array(4 + name.length + 2 + packed.length);
		body.set(new TextEncoder().encode('iCCP'));
		body.set(name, 4);
		body.set(packed, 4 + name.length + 2);
		const chunk = new Uint8Array(4 + body.length + 4);
		const v = new DataView(chunk.buffer);
		v.setUint32(0, body.length - 4);
		chunk.set(body, 4);
		v.setUint32(4 + body.length, crc32(body));
		iccChunk = chunk;
	}
	const headerEnd = 8 + 25;
	const out = new Uint8Array(png.length + iccChunk.length);
	out.set(png.subarray(0, headerEnd));
	out.set(iccChunk, headerEnd);
	out.set(png.subarray(headerEnd), headerEnd + iccChunk.length);
	return out;
}
