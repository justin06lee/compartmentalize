// Apple's binary property list ("bplist00"), which is what a .compartment
// file is. Reads and writes dictionaries, arrays, strings, numbers, booleans
// and data: everything the Mac app puts in one.
//
// Numbers lose nothing on the way through: a real that happens to be whole
// (a frame's 512.0) is read as PlistReal only when asked for; plain use
// gets a JS number, and whole numbers are written back as integers, which
// the Mac reads the same way (NSNumber doesn't mind).

export type PlistValue =
	| null
	| boolean
	| number
	| string
	| Uint8Array
	| Date
	| PlistValue[]
	| { [key: string]: PlistValue };

export type PlistDict = { [key: string]: PlistValue };

const MAX_OBJECTS = 4_000_000;
const MAX_DEPTH = 512;

export function isDict(v: unknown): v is PlistDict {
	return typeof v === 'object' && v !== null && !Array.isArray(v) && !(v instanceof Uint8Array) && !(v instanceof Date);
}

export function parseBplist(bytes: Uint8Array): PlistValue {
	if (bytes.length < 40) throw new Error('not a property list');
	const magic = String.fromCharCode(...bytes.subarray(0, 6));
	if (magic !== 'bplist') throw new Error('not a binary property list');

	const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
	const trailer = bytes.length - 32;
	const offsetSize = view.getUint8(trailer + 6);
	const refSize = view.getUint8(trailer + 7);
	const count = Number(view.getBigUint64(trailer + 8));
	const top = Number(view.getBigUint64(trailer + 16));
	const tableAt = Number(view.getBigUint64(trailer + 24));
	if (count < 1 || count > MAX_OBJECTS || top >= count || offsetSize < 1 || offsetSize > 8 || refSize < 1 || refSize > 8)
		throw new Error('damaged property list');
	if (tableAt + count * offsetSize > trailer) throw new Error('damaged property list');

	const uint = (at: number, size: number): number => {
		if (at < 0 || at + size > bytes.length) throw new Error('damaged property list');
		let v = 0;
		for (let i = 0; i < size; i++) v = v * 256 + bytes[at + i];
		return v;
	};
	const offsetOf = (index: number): number => {
		if (index >= count) throw new Error('damaged property list');
		return uint(tableAt + index * offsetSize, offsetSize);
	};

	// A length is in the marker's low nibble, or (0xF) in an integer after it
	const lengthAt = (at: number): [number, number] => {
		const low = bytes[at] & 0x0f;
		if (low !== 0x0f) return [low, at + 1];
		const intMarker = bytes[at + 1];
		if ((intMarker & 0xf0) !== 0x10) throw new Error('damaged property list');
		const size = 1 << (intMarker & 0x0f);
		return [uint(at + 2, size), at + 2 + size];
	};

	const done = new Map<number, PlistValue>();
	const open = new Set<number>();

	const read = (index: number, depth: number): PlistValue => {
		if (depth > MAX_DEPTH) throw new Error('property list nested too deep');
		if (done.has(index)) return done.get(index)!;
		if (open.has(index)) throw new Error('property list refers to itself');
		const at = offsetOf(index);
		if (at >= trailer) throw new Error('damaged property list');
		const marker = bytes[at];
		const kind = marker & 0xf0;
		let value: PlistValue;

		if (marker === 0x00) value = null;
		else if (marker === 0x08) value = false;
		else if (marker === 0x09) value = true;
		else if (kind === 0x10) {
			const size = 1 << (marker & 0x0f);
			if (size === 8) value = Number(view.getBigInt64(at + 1));
			else if (size === 16) value = Number(view.getBigInt64(at + 9));
			else value = uint(at + 1, size);
		} else if (kind === 0x20) {
			const size = 1 << (marker & 0x0f);
			if (size === 4) value = view.getFloat32(at + 1);
			else if (size === 8) value = view.getFloat64(at + 1);
			else throw new Error('damaged property list');
		} else if (marker === 0x33) {
			// Seconds since 2001-01-01
			value = new Date((view.getFloat64(at + 1) + 978307200) * 1000);
		} else if (kind === 0x40) {
			const [len, start] = lengthAt(at);
			if (start + len > trailer) throw new Error('damaged property list');
			value = bytes.subarray(start, start + len);
		} else if (kind === 0x50) {
			const [len, start] = lengthAt(at);
			if (start + len > trailer) throw new Error('damaged property list');
			let s = '';
			for (let i = 0; i < len; i += 8192)
				s += String.fromCharCode(...bytes.subarray(start + i, Math.min(start + len, start + i + 8192)));
			value = s;
		} else if (kind === 0x60) {
			const [len, start] = lengthAt(at);
			if (start + len * 2 > trailer) throw new Error('damaged property list');
			let s = '';
			for (let i = 0; i < len; i++) s += String.fromCharCode(view.getUint16(start + i * 2));
			value = s;
		} else if (kind === 0x80) {
			value = uint(at + 1, (marker & 0x0f) + 1);
		} else if (kind === 0xa0) {
			const [len, start] = lengthAt(at);
			open.add(index);
			const list: PlistValue[] = [];
			for (let i = 0; i < len; i++) list.push(read(uint(start + i * refSize, refSize), depth + 1));
			open.delete(index);
			value = list;
		} else if (kind === 0xd0) {
			const [len, start] = lengthAt(at);
			open.add(index);
			const dict: PlistDict = {};
			for (let i = 0; i < len; i++) {
				const key = read(uint(start + i * refSize, refSize), depth + 1);
				const item = read(uint(start + (len + i) * refSize, refSize), depth + 1);
				if (typeof key === 'string' && key !== '__proto__') dict[key] = item;
			}
			open.delete(index);
			value = dict;
		} else {
			throw new Error('property list has a kind of value this app does not know');
		}

		// Containers are never shared between two places in our files, and
		// sharing one here would let an edit to one change the other
		if (typeof value !== 'object' || value === null) done.set(index, value);
		return value;
	};

	return read(top, 0);
}


class Out {
	private buf = new Uint8Array(1 << 16);
	length = 0;

	private room(n: number) {
		if (this.length + n <= this.buf.length) return;
		let size = this.buf.length * 2;
		while (size < this.length + n) size *= 2;
		const grown = new Uint8Array(size);
		grown.set(this.buf.subarray(0, this.length));
		this.buf = grown;
	}
	byte(b: number) {
		this.room(1);
		this.buf[this.length++] = b;
	}
	bytes(b: Uint8Array) {
		this.room(b.length);
		this.buf.set(b, this.length);
		this.length += b.length;
	}
	uint(v: number, size: number) {
		this.room(size);
		for (let i = size - 1; i >= 0; i--) {
			this.buf[this.length + i] = v % 256;
			v = Math.floor(v / 256);
		}
		this.length += size;
	}
	float64(v: number) {
		this.room(8);
		new DataView(this.buf.buffer).setFloat64(this.length, v);
		this.length += 8;
	}
	int64(v: number) {
		this.room(8);
		new DataView(this.buf.buffer).setBigInt64(this.length, BigInt(v));
		this.length += 8;
	}
	done(): Uint8Array {
		return this.buf.slice(0, this.length);
	}
}

function bytesFor(v: number): number {
	return v < 0x100 ? 1 : v < 0x10000 ? 2 : v < 0x100000000 ? 4 : 8;
}

export function serializeBplist(root: PlistValue): Uint8Array {
	// Flatten: every value gets a number; strings and plain numbers are
	// shared, the way Apple's writer does it
	const objects: PlistValue[] = [];
	const refs: (number[] | null)[] = [];
	const shared = new Map<string, number>();

	const add = (v: PlistValue, depth: number): number => {
		if (depth > MAX_DEPTH) throw new Error('too deeply nested to save');
		if (v === undefined) v = null;
		const key = typeof v === 'string' ? 's' + v : typeof v === 'number' ? 'n' + v : typeof v === 'boolean' ? 'b' + v : null;
		if (key !== null && shared.has(key)) return shared.get(key)!;
		const index = objects.length;
		objects.push(v);
		refs.push(null);
		if (key !== null) shared.set(key, index);
		if (Array.isArray(v)) {
			const r: number[] = [];
			refs[index] = r;
			for (const item of v) r.push(add(item, depth + 1));
		} else if (isDict(v)) {
			const r: number[] = [];
			refs[index] = r;
			const keys = Object.keys(v).filter((k) => v[k] !== undefined);
			for (const k of keys) r.push(add(k, depth + 1));
			for (const k of keys) r.push(add(v[k], depth + 1));
		}
		return index;
	};
	add(root, 0);

	const refSize = bytesFor(objects.length);
	const out = new Out();
	out.bytes(new TextEncoder().encode('bplist00'));
	const offsets: number[] = [];

	const marker = (kind: number, len: number) => {
		if (len < 15) out.byte(kind | len);
		else {
			out.byte(kind | 0x0f);
			const size = bytesFor(len);
			out.byte(0x10 | Math.log2(size));
			out.uint(len, size);
		}
	};

	for (let i = 0; i < objects.length; i++) {
		offsets.push(out.length);
		const v = objects[i];
		if (v === null) out.byte(0x00);
		else if (v === false) out.byte(0x08);
		else if (v === true) out.byte(0x09);
		else if (typeof v === 'number') {
			if (Number.isInteger(v) && Math.abs(v) <= Number.MAX_SAFE_INTEGER) {
				if (v < 0) {
					out.byte(0x13);
					out.int64(v);
				} else {
					const size = bytesFor(v);
					out.byte(0x10 | Math.log2(size));
					if (size === 8) out.int64(v);
					else out.uint(v, size);
				}
			} else {
				out.byte(0x23);
				out.float64(v);
			}
		} else if (typeof v === 'string') {
			let ascii = true;
			for (let c = 0; c < v.length; c++)
				if (v.charCodeAt(c) > 0x7f) {
					ascii = false;
					break;
				}
			if (ascii) {
				marker(0x50, v.length);
				const b = new Uint8Array(v.length);
				for (let c = 0; c < v.length; c++) b[c] = v.charCodeAt(c);
				out.bytes(b);
			} else {
				marker(0x60, v.length);
				for (let c = 0; c < v.length; c++) out.uint(v.charCodeAt(c), 2);
			}
		} else if (v instanceof Uint8Array) {
			marker(0x40, v.length);
			out.bytes(v);
		} else if (v instanceof Date) {
			out.byte(0x33);
			out.float64(v.getTime() / 1000 - 978307200);
		} else if (Array.isArray(v)) {
			const r = refs[i]!;
			marker(0xa0, r.length);
			for (const ref of r) out.uint(ref, refSize);
		} else {
			const r = refs[i]!;
			marker(0xd0, r.length / 2);
			for (const ref of r) out.uint(ref, refSize);
		}
	}

	const tableAt = out.length;
	const offsetSize = bytesFor(tableAt);
	for (const o of offsets) out.uint(o, offsetSize);
	out.uint(0, 6);
	out.byte(offsetSize);
	out.byte(refSize);
	out.uint(objects.length, 8);
	out.uint(0, 8);
	out.uint(tableAt, 8);
	return out.done();
}
