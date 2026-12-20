import { describe, expect, test } from 'bun:test';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseBplist, serializeBplist, PlistDict } from '../../src/core/bplist';
import { genericToSrgb, srgbToGeneric, genericProfile, isGenericProfile } from '../../src/core/color';
import { decodeBoardPng, decodePng, encodeBoardPng, newBitmap } from '../../src/core/png';
import { Board, Canvas, Pixel } from '../../src/core/board';
import { PixelEdit } from '../../src/core/undo';
import { Painter, bucketFill, floatingBounds, lift, makePortal, stamp, visibleColorAt } from '../../src/core/raster';

const fixtures = join(import.meta.dir, '..', 'fixtures');
const BLACK: Pixel = [0, 0, 0, 255];
const WHITE: Pixel = [255, 255, 255, 255];
const RED: Pixel = [200, 30, 40, 255];

const at = (c: Canvas, x: number, y: number, sheet = c.activeSheet): Pixel => {
	const f = c.frame;
	const i = ((y - f.y) * f.w + (x - f.x)) * 4;
	return Array.from(sheet.bitmap.data.subarray(i, i + 4)) as Pixel;
};

describe('property lists', () => {
	test('everything a board holds comes back the same', () => {
		const data = new Uint8Array(70000).map((_, i) => (i * 7) & 255);
		const value: PlistDict = {
			format: 'compartmentalize',
			version: 1,
			frame: [0, -512.5, 2048, 1e9],
			big: 2 ** 40 + 3,
			negative: -17,
			yes: true,
			no: false,
			name: 'Böx 1 — 夢',
			empty: '',
			long: 'x'.repeat(300),
			data,
			list: [[], {}, [1, 'a', [2, 'b']]],
			nested: { a: { b: { c: [0.25, 1 / 3] } } },
		};
		const back = parseBplist(serializeBplist(value)) as PlistDict;
		expect(back).toEqual(value);
		expect(back.data).toBeInstanceOf(Uint8Array);
	});

	test('reads what the Mac app writes, and writes it back value for value', () => {
		const bytes = new Uint8Array(readFileSync(join(fixtures, 'mac.compartment')));
		const file = parseBplist(bytes) as any;
		expect(file.format).toBe('compartmentalize');
		expect(file.version).toBe(1);
		expect(file.root.frame).toEqual([-512, -512, 2048, 1536]);
		expect(file.root.portals[0].name).toBe('Box 1');
		expect(file.root.portals[0].maskCompressed).toBe(true);
		expect(parseBplist(serializeBplist(file))).toEqual(file);
	});

	test('turns away files that are not property lists', () => {
		expect(() => parseBplist(new Uint8Array(100))).toThrow();
		expect(() => Board.read(new TextEncoder().encode('hello, this is not a board at all, not even close'))).toThrow(/isn't a Compartmentalize board/);
	});
});

describe('colour', () => {
	const table = (name: string) =>
		readFileSync(join(fixtures, name), 'utf8').trim().split('\n').map((l) => l.split(' ').map(Number));

	test('Generic RGB to sRGB matches the Mac', () => {
		let worst = 0;
		for (const [r, g, b, R, G, B] of table('generic-to-srgb.txt')) {
			const got = genericToSrgb.one(r, g, b);
			worst = Math.max(worst, Math.abs(got[0] - R), Math.abs(got[1] - G), Math.abs(got[2] - B));
		}
		expect(worst).toBeLessThanOrEqual(2);
	});

	test('sRGB to Generic RGB matches the Mac', () => {
		let worst = 0;
		for (const [r, g, b, R, G, B] of table('srgb-to-generic.txt')) {
			const got = srgbToGeneric.one(r, g, b);
			worst = Math.max(worst, Math.abs(got[0] - R), Math.abs(got[1] - G), Math.abs(got[2] - B));
		}
		expect(worst).toBeLessThanOrEqual(2);
	});

	test('black and white stay exactly black and white', () => {
		expect(genericToSrgb.one(0, 0, 0)).toEqual([0, 0, 0]);
		expect(genericToSrgb.one(255, 255, 255)).toEqual([255, 255, 255]);
		expect(srgbToGeneric.one(255, 255, 255)).toEqual([255, 255, 255]);
	});

	test('our profile is recognised as Generic RGB', () => {
		expect(isGenericProfile(genericProfile())).toBe(true);
		expect(isGenericProfile(new Uint8Array(200))).toBe(false);
	});
});

describe('PNG', () => {
	test('pixels survive, upside down in the file, tagged Generic RGB', () => {
		const b = newBitmap(5, 3);
		for (let i = 0; i < b.data.length; i++) b.data[i] = (i * 37) & 255;
		const png = encodeBoardPng(b);
		const plain = decodePng(png);
		expect(plain.generic).toBe(true);
		// The file's top row is the bitmap's bottom row
		expect(Array.from(plain.bitmap.data.subarray(0, 20))).toEqual(Array.from(b.data.subarray(40, 60)));
		expect(Array.from(decodeBoardPng(png).data)).toEqual(Array.from(b.data));
	});
});

describe('canvas', () => {
	test('grows to cover what is drawn, keeping what was there', () => {
		const c = new Canvas({ x: 0, y: 0, w: 100, h: 100 }, BLACK);
		const edit = new PixelEdit(c, c.activeSheet);
		new Painter(edit, WHITE).rect(10, 10, 5, 5);
		new Painter(edit, WHITE).rect(-700, 300, 4, 4);
		expect(c.frame.x).toBeLessThanOrEqual(-700);
		expect(c.frame.y).toBe(0);
		expect(at(c, 12, 12)).toEqual(WHITE);
		expect(at(c, -699, 301)).toEqual(WHITE);
		expect(at(c, -650, 301)).toEqual(BLACK);
		expect(c.inkBounds()).toEqual({ x: -700, y: 10, w: 715, h: 294 });
	});

	test('a stroke undoes and redoes, even after the canvas has grown', () => {
		const c = new Canvas({ x: 0, y: 0, w: 200, h: 200 }, BLACK);
		const first = new PixelEdit(c, c.activeSheet);
		new Painter(first, WHITE).line(20, 20, 180, 150, 4);
		c.undo.push(first.step('Brush')!);
		const second = new PixelEdit(c, c.activeSheet);
		new Painter(second, RED).line(150, 20, 900, 40, 6);
		c.undo.push(second.step('Brush')!);
		expect(at(c, 100, 85)).toEqual(WHITE);
		expect(at(c, 890, 40)).toEqual(RED);
		c.undo.undo();
		expect(at(c, 890, 40)).toEqual(BLACK);
		expect(at(c, 100, 85)).toEqual(WHITE);
		c.undo.undo();
		expect(c.inkBounds()).toBeNull();
		c.undo.redo();
		c.undo.redo();
		expect(at(c, 100, 85)).toEqual(WHITE);
		expect(at(c, 890, 40)).toEqual(RED);
		expect(c.undo.canRedo).toBe(false);
	});

	test('thirty strokes undo one by one, cheaply', () => {
		const c = new Canvas({ x: 0, y: 0, w: 1024, h: 1024 }, BLACK);
		let bytes = 0;
		for (let i = 0; i < 30; i++) {
			const e = new PixelEdit(c, c.activeSheet);
			new Painter(e, WHITE).line(10 + i * 30, 10, 20 + i * 30, 900, 3);
			const step = e.step('Brush')!;
			bytes += step.bytes!;
			c.undo.push(step);
		}
		expect(bytes).toBeLessThan(1024 * 1024);
		for (let i = 29; i >= 0; i--) {
			expect(at(c, 10 + i * 30, 10)).toEqual(WHITE);
			c.undo.undo();
			expect(at(c, 10 + i * 30, 10)).toEqual(BLACK);
		}
		expect(c.undo.canUndo).toBe(false);
	});

	test('an edit called off leaves nothing behind', () => {
		const c = new Canvas({ x: 0, y: 0, w: 200, h: 200 }, BLACK);
		const e = new PixelEdit(c, c.activeSheet);
		new Painter(e, WHITE).ellipse(20, 20, 150, 120, 4, 'both', RED);
		expect(c.inkBounds()).not.toBeNull();
		e.revert();
		expect(c.inkBounds()).toBeNull();
		expect(e.step('Ellipse')).toBeNull();
	});
});

describe('shapes', () => {
	test('a rectangle outline is hollow; filled is solid; both has the second colour inside', () => {
		const c = new Canvas({ x: 0, y: 0, w: 300, h: 300 }, BLACK);
		const p = new Painter(new PixelEdit(c, c.activeSheet), WHITE);
		p.box(20, 20, 80, 60, 2, 'outline', RED);
		expect(at(c, 20, 20)).toEqual(WHITE);
		expect(at(c, 80, 60)).toEqual(WHITE);
		expect(at(c, 50, 40)).toEqual(BLACK);
		p.box(120, 20, 180, 60, 2, 'filled', RED);
		expect(at(c, 150, 40)).toEqual(WHITE);
		p.box(20, 120, 80, 160, 2, 'both', RED);
		expect(at(c, 50, 140)).toEqual(RED);
		expect(at(c, 20, 140)).toEqual(WHITE);
	});

	test('an ellipse outline closes on itself', () => {
		const c = new Canvas({ x: 0, y: 0, w: 300, h: 300 }, BLACK);
		const p = new Painter(new PixelEdit(c, c.activeSheet), WHITE);
		p.ellipse(40, 40, 200, 160, 1, 'outline', RED);
		expect(at(c, 120, 100)).toEqual(BLACK);
		// Closed: a box can be made inside it
		expect(makePortal(c, 120, 100, { w: 1200, h: 800 })).not.toBeString();
	});
});

describe('the paint bucket', () => {
	test('fills a closed shape and nothing else', () => {
		const c = new Canvas({ x: 0, y: 0, w: 300, h: 300 }, BLACK);
		new Painter(new PixelEdit(c, c.activeSheet), WHITE).box(50, 50, 150, 150, 2, 'outline', WHITE);
		const result = bucketFill(c, 100, 100, RED);
		expect(result.kind).toBe('shape');
		expect(at(c, 100, 100)).toEqual(RED);
		expect(at(c, 10, 10)).toEqual(BLACK);
		expect(c.color).toEqual(BLACK);
	});

	test('poured into open canvas, colours the paper itself, and what grows later', () => {
		const c = new Canvas({ x: 0, y: 0, w: 300, h: 300 }, BLACK);
		new Painter(new PixelEdit(c, c.activeSheet), WHITE).box(50, 50, 150, 150, 2, 'outline', WHITE);
		const result = bucketFill(c, 10, 10, RED);
		expect(result.kind).toBe('canvas');
		expect(c.color).toEqual(RED);
		expect(at(c, 10, 10)).toEqual(RED);
		expect(at(c, 100, 100)).toEqual(BLACK);		// inside the shape: left alone
		c.ensureCovers({ x: 1000, y: 1000, w: 10, h: 10 });
		expect(at(c, 1005, 1005)).toEqual(RED);
	});

	test('goes by what you see across layers, and paints the active one', () => {
		const c = new Canvas({ x: 0, y: 0, w: 300, h: 300 }, BLACK);
		new Painter(new PixelEdit(c, c.sheets[0]), WHITE).box(50, 50, 150, 150, 2, 'outline', WHITE);
		const upper = addLayer(c);
		expect(bucketFill(c, 100, 100, RED).kind).toBe('shape');
		expect(at(c, 100, 100, upper)).toEqual(RED);
		expect(at(c, 100, 100, c.sheets[0])).toEqual(BLACK);
		expect(at(c, 10, 10, upper)).toEqual([0, 0, 0, 0]);
		expect(visibleColorAt(c, 100, 100)).toEqual(RED);
	});
});

function addLayer(c: Canvas) {
	const { Sheet } = require('../../src/core/board');
	const sheet = new Sheet('L1', c.nextLayerName(), newBitmap(c.frame.w, c.frame.h));
	c.sheets.push(sheet);
	c.active = c.sheets.length - 1;
	return sheet;
}

describe('dream boxes', () => {
	const boxed = () => {
		const c = new Canvas({ x: 0, y: 0, w: 400, h: 400 }, BLACK);
		const p = new Painter(new PixelEdit(c, c.activeSheet), WHITE);
		p.box(100, 100, 300, 200, 3, 'outline', WHITE);
		p.rect(180, 140, 20, 10);		// a doodle inside
		return c;
	};

	test('a closed outline becomes a box, doodles inside included', () => {
		const c = boxed();
		const p = makePortal(c, 120, 120, { w: 1200, h: 800 });
		if (typeof p === 'string') throw new Error(p);
		expect(p.bounds).toEqual({ x: 102, y: 102, w: 197, h: 97 });
		expect(p.contains(120, 120)).toBe(true);
		expect(p.contains(185, 145)).toBe(true);		// the doodle belongs to it
		expect(p.contains(90, 90)).toBe(false);
		expect(p.contains(100, 100)).toBe(false);		// the outline doesn't
		// The box shows the part of its canvas that fills the window
		expect(p.home.w / p.home.h).toBeCloseTo(197 / 97, 1);
		expect(p.home.w).toBe(1200);
	});

	test('an open outline, the open canvas, and a speck are turned down', () => {
		const c = boxed();
		expect(makePortal(c, 20, 20, { w: 1200, h: 800 })).toMatch(/isn't closed/);
		new Painter(new PixelEdit(c, c.activeSheet), BLACK).rect(150, 95, 10, 10);		// a gap in the outline
		expect(makePortal(c, 120, 120, { w: 1200, h: 800 })).toMatch(/isn't closed/);
		const tiny = new Canvas({ x: 0, y: 0, w: 100, h: 100 }, BLACK);
		new Painter(new PixelEdit(tiny, tiny.activeSheet), WHITE).box(10, 10, 16, 16, 1, 'outline', WHITE);
		expect(makePortal(tiny, 13, 13, { w: 1200, h: 800 })).toMatch(/too small/);
	});

	test('the smallest box under the pointer wins', () => {
		const c = boxed();
		const outer = makePortal(c, 120, 120, { w: 1200, h: 800 });
		if (typeof outer === 'string') throw new Error(outer);
		c.addPortal(outer);
		new Painter(new PixelEdit(c, c.activeSheet), WHITE).box(220, 120, 260, 160, 1, 'outline', WHITE);
		const inner = makePortal(c, 240, 140, { w: 1200, h: 800 });
		if (typeof inner === 'string') throw new Error(inner);
		c.addPortal(inner);
		expect(c.portalAt(240, 140)).toBe(inner);
		expect(c.portalAt(120, 120)).toBe(outer);
		expect(c.portalAt(20, 20)).toBeNull();
	});
});

describe('selections', () => {
	test('lifting takes the drawing and leaves the paper; putting it down moves it', () => {
		const c = new Canvas({ x: 0, y: 0, w: 300, h: 300 }, BLACK);
		const draw = new PixelEdit(c, c.activeSheet);
		new Painter(draw, WHITE).rect(20, 20, 10, 6);
		const edit = new PixelEdit(c, c.activeSheet);
		const piece = lift(edit, { x: 10, y: 10, w: 40, h: 30 })!;
		expect(at(c, 22, 22)).toEqual(BLACK);
		expect(piece.bitmap.data[3]).toBe(0);		// paper didn't come along
		piece.x += 100;
		piece.y += 50;
		stamp(edit, piece);
		expect(at(c, 122, 72)).toEqual(WHITE);
		expect(at(c, 22, 22)).toEqual(BLACK);
		c.undo.push(edit.step('Move')!);
		c.undo.undo();
		expect(at(c, 22, 22)).toEqual(WHITE);
		expect(at(c, 122, 72)).toEqual(BLACK);
	});

	test('a quarter turn moves the drawing pixel for pixel, and four bring it back', () => {
		const c = new Canvas({ x: 0, y: 0, w: 300, h: 300 }, BLACK);
		const p = new Painter(new PixelEdit(c, c.activeSheet), WHITE);
		p.rect(100, 100, 40, 10);
		p.color = RED;
		p.rect(100, 100, 4, 4);
		const before = c.activeSheet.bitmap.data.slice();
		const edit = new PixelEdit(c, c.activeSheet);
		const piece = lift(edit, { x: 100, y: 100, w: 40, h: 10 })!;
		piece.rotation = Math.PI / 2;
		const b = floatingBounds(piece);
		expect(b.w).toBeLessThanOrEqual(12);
		stamp(edit, piece);
		// Turned clockwise: the red corner is now top right
		expect(at(c, 124, 85)).toEqual(RED);
		expect(at(c, 124, 124)).toEqual(WHITE);
		expect(at(c, 102, 102)).toEqual(BLACK);
		edit.revert();
		expect(Array.from(c.activeSheet.bitmap.data)).toEqual(Array.from(before));

		const again = new PixelEdit(c, c.activeSheet);
		const whole = lift(again, { x: 100, y: 100, w: 40, h: 10 })!;
		whole.rotation = Math.PI * 2;
		stamp(again, whole);
		expect(Array.from(c.activeSheet.bitmap.data)).toEqual(Array.from(before));
	});

	test('twice the size is twice the pixels', () => {
		const c = new Canvas({ x: 0, y: 0, w: 300, h: 300 }, BLACK);
		new Painter(new PixelEdit(c, c.activeSheet), WHITE).rect(10, 10, 4, 4);
		const edit = new PixelEdit(c, c.activeSheet);
		const piece = lift(edit, { x: 10, y: 10, w: 4, h: 4 })!;
		piece.w = 8;
		piece.h = 8;
		piece.x = 100;
		piece.y = 100;
		stamp(edit, piece);
		expect(at(c, 100, 100)).toEqual(WHITE);
		expect(at(c, 107, 107)).toEqual(WHITE);
		expect(at(c, 108, 108)).toEqual(BLACK);
	});
});

describe('boards', () => {
	const sample = () => {
		const board = Board.blank(BLACK, { w: 600, h: 400 });
		const c = board.root;
		const p = new Painter(new PixelEdit(c, c.activeSheet), WHITE);
		p.box(100, 100, 300, 200, 3, 'outline', WHITE);
		const portal = makePortal(c, 150, 150, { w: 1200, h: 800 });
		if (typeof portal === 'string') throw new Error(portal);
		portal.name = c.nextPortalName();
		c.addPortal(portal);
		const child = c.canvasInside(portal, BLACK);
		new Painter(new PixelEdit(child, child.activeSheet), RED).line(-100, -100, 100, 100, 4);
		const upper = addLayer(c);
		upper.name = 'Ink';
		new Painter(new PixelEdit(c, upper), RED).rect(400, 50, 20, 20);
		c.view = { cx: 250.5, cy: 180, scale: 1.5 };
		return board;
	};

	test('a board saves and opens as it was', () => {
		const board = sample();
		const back = Board.read(board.write());
		const a = board.root, b = back.root;
		expect(b.frame).toEqual(a.frame);
		expect(b.color).toEqual(BLACK);
		expect(b.view).toEqual(a.view);
		expect(b.sheets.map((s) => [s.id, s.name, s.visible])).toEqual([['bg', 'Background', true], ['L1', 'Ink', true]]);
		expect(b.active).toBe(1);
		expect(Array.from(b.sheets[0].bitmap.data)).toEqual(Array.from(a.sheets[0].bitmap.data));
		expect(Array.from(b.sheets[1].bitmap.data)).toEqual(Array.from(a.sheets[1].bitmap.data));
		expect(b.portals.length).toBe(1);
		const p = b.portals[0];
		expect(p.name).toBe('Box 1');
		expect(p.id).toBe(a.portals[0].id);
		expect(p.bounds).toEqual(a.portals[0].bounds);
		expect(p.home).toEqual(a.portals[0].home);
		expect(Array.from(p.mask)).toEqual(Array.from(a.portals[0].mask));
		expect(p.child!.parent).toBe(b);
		expect(p.child!.name).toBe('Box 1');
		expect(Array.from(p.child!.sheets[0].bitmap.data)).toEqual(Array.from(a.portals[0].child!.sheets[0].bitmap.data));
		expect(b.nextPortalNumber).toBe(2);
		expect(b.nextPortalName()).toBe('Box 2');
		expect(p.child!.nextPortalName()).toBe('Box 1.1');
	});

	test('what this app does not know about a board is kept when it saves', () => {
		const board = sample();
		const file = parseBplist(board.write()) as any;
		file.somethingNew = { later: [1, 2, 3] };
		file.root.futureKey = 'kept';
		file.root.portals[0].glow = 0.5;
		file.root.portals[0].child.note = new Uint8Array([9, 8, 7]);
		const again = parseBplist(Board.read(serializeBplist(file)).write()) as any;
		expect(again.somethingNew).toEqual({ later: [1, 2, 3] });
		expect(again.root.futureKey).toBe('kept');
		expect(again.root.portals[0].glow).toBe(0.5);
		expect(again.root.portals[0].child.note).toEqual(new Uint8Array([9, 8, 7]));
	});
});

describe('a board made on the Mac', () => {
	const bytes = () => new Uint8Array(readFileSync(join(fixtures, 'mac.compartment')));

	test('opens: three canvases deep, the right way up', () => {
		const board = Board.read(bytes());
		const top = board.root;
		expect(top.frame).toEqual({ x: -512, y: -512, w: 2048, h: 1536 });
		expect(top.color).toEqual(WHITE);
		expect(top.view).toEqual({ cx: 550, cy: 370, scale: 1 });
		expect(top.portals.map((p) => p.name)).toEqual(['Box 1']);
		const box = top.portals[0];
		expect(box.bounds).toEqual({ x: 378, y: 167, w: 250, h: 165 });
		expect(box.home).toEqual({ x: -550, y: -363, w: 1100, h: 726 });
		expect(box.child!.portals.map((p) => p.name)).toEqual(['Box 1.1']);
		expect(box.child!.portals[0].child!.frame.w).toBe(5632);

		// Inside the box the Mac's test draws two wavy lines, the upper one wider
		// (x 419 to 571, y 220 to 239) than the lower (x 439 to 551, y 270 to 289).
		// Read upside down, the wide one would be underneath.
		const darkIn = (x0: number, x1: number, y0: number, y1: number) => {
			let n = 0;
			for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) if (at(top, x, y)[0] < 128) n++;
			return n;
		};
		expect(darkIn(419, 436, 215, 245)).toBeGreaterThan(0);
		expect(darkIn(555, 571, 215, 245)).toBeGreaterThan(0);
		expect(darkIn(419, 436, 262, 295)).toBe(0);
		expect(darkIn(555, 571, 262, 295)).toBe(0);
		expect(box.contains(500, 250)).toBe(true);
		expect(box.contains(370, 250)).toBe(false);
	});

	test('saves with every pixel, box and name as it was', () => {
		const before = Board.read(bytes());
		const after = Board.read(before.write());
		const walk = (a: Canvas, b: Canvas) => {
			expect(b.frame).toEqual(a.frame);
			expect(b.color).toEqual(a.color);
			expect(b.view).toEqual(a.view);
			expect(b.nextPortalNumber).toBe(a.nextPortalNumber);
			expect(Buffer.from(b.sheets[0].bitmap.data.buffer).equals(Buffer.from(a.sheets[0].bitmap.data.buffer))).toBe(true);
			expect(b.portals.length).toBe(a.portals.length);
			a.portals.forEach((p, i) => {
				const q = b.portals[i];
				expect([q.name, q.id, q.bounds, q.home]).toEqual([p.name, p.id, p.bounds, p.home]);
				expect(Buffer.from(q.mask).equals(Buffer.from(p.mask))).toBe(true);
				if (p.child) walk(p.child, q.child!);
			});
		};
		walk(before.root, after.root);
	});

	test('objects made on the Mac or iPhone are kept, placed and all', () => {
		const file = parseBplist(bytes()) as any;
		const drawing = newBitmap(6, 4);
		drawing.data.fill(255);
		const pixels = encodeBoardPng(drawing);
		file.root.objects = [{ id: 'OBJ-1', name: 'Lamp', pixels }];
		file.root.nextObjectNumber = 2;
		file.root.instances = [{ id: 'I-1', object: 'OBJ-1', x: 40, y: 50 }, { id: 'I-2', object: 'OBJ-1', x: 90, y: 50, scale: 2, rotation: 0.5 }];
		file.root.portals[0].child.instances = [{ id: 'I-3', object: 'OBJ-1', x: -10, y: -20, rotation: Math.PI / 2 }];
		const board = Board.read(serializeBplist(file));
		expect(board.objects.map((o) => [o.id, o.name, o.bitmap?.width, o.bitmap?.height])).toEqual([['OBJ-1', 'Lamp', 6, 4]]);
		expect(board.root.placed.map((i) => [i.id, i.x, i.scale, i.rotation])).toEqual([['I-1', 40, 1, 0], ['I-2', 90, 2, 0.5]]);
		const again = parseBplist(board.write()) as any;
		expect(again.root.objects).toEqual(file.root.objects);
		expect(again.root.nextObjectNumber).toBe(2);
		expect(again.root.instances).toEqual(file.root.instances);
		expect(again.root.portals[0].child.instances).toEqual(file.root.portals[0].child.instances);
	});
});
