// Seeing a board without a window (outline, pictures, the pack), an agent
// drawing on one, and the tools a harness gets.

import { describe, expect, test } from 'bun:test';
import { mkdtempSync, readFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Board, Canvas, Pixel } from '../src/core/board';
import { decodePng, newBitmap } from '../src/core/png';
import { Painter } from '../src/core/raster';
import { PixelEdit } from '../src/core/undo';
import { Session } from '../src/act/session';
import { answer, callTool } from '../src/mcp';
import { textSize, eachDot } from '../src/see/font';
import { canvasAt, legibleScale, outline, outlineText, survey } from '../src/see/outline';
import { pack } from '../src/see/pack';
import { FITS, contentBounds, fitScale, imageTokens, picture, pieces, see, shrink } from '../src/see/picture';

const WHITE: Pixel = [255, 255, 255, 255], BLACK: Pixel = [0, 0, 0, 255];
const fixture = () => new Uint8Array(readFileSync(join(import.meta.dir, 'fixtures', 'mac.compartment')));

function draw(canvas: Canvas, fn: (p: Painter) => void, color: Pixel = WHITE) {
	const edit = new PixelEdit(canvas, canvas.activeSheet);
	fn(new Painter(edit, color));
	edit.step('test');
}

const at = (b: { width: number; data: Uint8ClampedArray }, x: number, y: number) => [...b.data.subarray((y * b.width + x) * 4, (y * b.width + x) * 4 + 3)];

describe('what a model can take in', () => {
	test('a picture is charged by the 28-pixel square', () => {
		expect(imageTokens(28, 28)).toBe(1);
		expect(imageTokens(29, 28)).toBe(2);
		expect(imageTokens(1932, 1932)).toBe(69 * 69);
	});

	test('fitScale never goes over either limit, and never enlarges', () => {
		for (const fit of Object.values(FITS))
			for (const [w, h] of [[100, 100], [4096, 4096], [7680, 6656], [16000, 300], [300, 16000], [2576, 1456], [2577, 1457]]) {
				const s = fitScale(w, h, fit);
				const pw = Math.max(1, Math.round(w * s)), ph = Math.max(1, Math.round(h * s));
				expect(s).toBeLessThanOrEqual(1);
				expect(Math.max(pw, ph)).toBeLessThanOrEqual(fit.maxEdge);
				expect(imageTokens(pw, ph)).toBeLessThanOrEqual(fit.maxTokens);
			}
		expect(fitScale(800, 600, FITS.hires)).toBe(1);
		// As big as fits: within a few percent of the limit
		const s = fitScale(4096, 4096, FITS.hires);
		expect(imageTokens(Math.round(4096 * s), Math.round(4096 * s))).toBeGreaterThan(FITS.hires.maxTokens * 0.95);
	});

	test('pieces cover the whole rectangle, each fits, and they overlap', () => {
		const region = { x: -500, y: 200, w: 6000, h: 9000 };
		for (const [fit, scale] of [[FITS.hires, 1], [FITS.standard, 1], [FITS.hires, 0.5]] as const) {
			const got = pieces(region, fit, scale);
			expect(got.length).toBeGreaterThan(1);
			let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
			for (const r of got) {
				expect(fitScale(Math.ceil(r.w * scale), Math.ceil(r.h * scale), fit)).toBe(1);
				x0 = Math.min(x0, r.x); y0 = Math.min(y0, r.y);
				x1 = Math.max(x1, r.x + r.w); y1 = Math.max(y1, r.y + r.h);
			}
			expect([x0, y0]).toEqual([region.x, region.y]);
			expect(x1).toBeGreaterThanOrEqual(region.x + region.w);
			expect(y1).toBeGreaterThanOrEqual(region.y + region.h);
			// Neighbours share a strip, so nothing is cut in two on a seam
			const firstRow = got.filter((r) => r.y === got[0].y).sort((a, b) => a.x - b.x);
			for (let i = 1; i < firstRow.length; i++) expect(firstRow[i - 1].x + firstRow[i - 1].w - firstRow[i].x).toBeGreaterThanOrEqual(90);
		}
		expect(pieces({ x: 0, y: 0, w: 800, h: 600 }, FITS.hires)).toEqual([{ x: 0, y: 0, w: 800, h: 600 }]);
	});

	test('shrinking averages, so a thin line fades but is still there', () => {
		const b = newBitmap(40, 40);
		for (let i = 0; i < b.data.length; i += 4) b.data[i + 3] = 255;
		for (let y = 0; y < 40; y++) for (const x of [20]) b.data.set([255, 255, 255, 255], (y * 40 + x) * 4);
		const small = shrink(b, 0.25);
		expect([small.width, small.height]).toEqual([10, 10]);
		expect(at(small, 5, 5)[0]).toBe(64);		// one white column of four
		expect(at(small, 4, 5)[0]).toBe(0);
		expect(shrink(b, 1)).toBe(b);
	});
});

describe('seeing a canvas', () => {
	test('layers, hidden layers, and the paper past the bitmaps', () => {
		const board = Board.blank(BLACK, { w: 64, h: 64 });
		draw(board.root, (p) => p.rect(10, 10, 4, 4));
		const seen = see(board, board.root, { x: -8, y: -8, w: 40, h: 40 });
		expect(at(seen, 0, 0)).toEqual([0, 0, 0]);			// beyond the frame: paper
		expect(at(seen, 18, 18)).toEqual([255, 255, 255]);
		expect(at(seen, 22, 22)).toEqual([0, 0, 0]);
	});

	test('placed objects are drawn: where they are, as big and as turned as they are', () => {
		const board = Board.blank(BLACK, { w: 256, h: 256 });
		// A 4×2 object: red on the left half, green on the right
		const bitmap = newBitmap(4, 2);
		for (let y = 0; y < 2; y++)
			for (let x = 0; x < 4; x++) bitmap.data.set(x < 2 ? [255, 0, 0, 255] : [0, 255, 0, 255], (y * 4 + x) * 4);
		board.objects.push({ id: 'O1', name: 'Lamp', bitmap, archive: { id: 'O1', name: 'Lamp' } });
		board.root.placed.push({ id: 'P1', object: 'O1', x: 100, y: 50, scale: 10, rotation: 0, archive: {} });
		board.root.placed.push({ id: 'P2', object: 'O1', x: 100, y: 150, scale: 10, rotation: Math.PI / 2, archive: {} });

		expect(contentBounds(board, board.root)).toEqual({ x: 100, y: 50, w: 40, h: 130 });
		const seen = see(board, board.root, { x: 0, y: 0, w: 256, h: 256 });
		expect(at(seen, 105, 55)).toEqual([255, 0, 0]);
		expect(at(seen, 135, 65)).toEqual([0, 255, 0]);
		expect(at(seen, 141, 60)).toEqual([0, 0, 0]);
		// Turned a quarter clockwise about its middle (120, 160): 20 wide, 40 tall, red on top
		expect(at(seen, 120, 145)).toEqual([255, 0, 0]);
		expect(at(seen, 120, 175)).toEqual([0, 255, 0]);
		expect(at(seen, 105, 160)).toEqual([0, 0, 0]);
		// Left out when asked
		expect(at(see(board, board.root, { x: 0, y: 0, w: 256, h: 256 }, { objects: false }), 105, 55)).toEqual([0, 0, 0]);

		const o = outline(board);
		expect(o.canvases[0].objects.map((p) => [p.name, p.turned])).toEqual([['Lamp', 0], ['Lamp', 90]]);
		expect(o.objects[0].uses).toEqual([{ path: [], count: 2 }]);
		expect(outlineText(o)).toContain('"Lamp" 4×2: top canvas ×2');
	});

	test('a picture is a PNG in screen colours, with its place on the canvas', () => {
		const board = Board.blank(WHITE, { w: 512, h: 512 });
		draw(board.root, (p) => p.rect(100, 100, 200, 100), [128, 0, 0, 255]);
		const shot = picture(board, board.root, { x: 100, y: 100, w: 200, h: 100 }, { scale: 0.5 });
		expect([shot.width, shot.height, shot.tokens]).toEqual([100, 50, 8]);
		expect(shot.region).toEqual({ x: 100, y: 100, w: 200, h: 100 });
		const back = decodePng(shot.png).bitmap;
		expect([back.width, back.height]).toEqual([100, 50]);
		// Generic RGB (128, 0, 0) is a brighter red on a screen
		expect(at(back, 50, 25)[0]).toBeGreaterThan(128);
		expect(at(back, 50, 25)[1]).toBeLessThan(40);
	});
});

describe('the outline', () => {
	test('separate things are told apart, near things are one, and the pen is measured', () => {
		const board = Board.blank(BLACK, { w: 1024, h: 512 });
		draw(board.root, (p) => {
			p.line(100, 100, 300, 100, 4);
			p.line(100, 100, 100, 250, 4);
			p.line(120, 120, 200, 200, 4);		// 16 pixels from the others: the same thing
			p.box(600, 150, 800, 300, 4, 'outline', WHITE);
		});
		const s = survey(board, board.root);
		expect(s.parts.length).toBe(2);
		expect(s.parts[0].rect.x).toBeLessThan(s.parts[1].rect.x);		// reading order
		expect(s.pen).toBe(4);
		expect(legibleScale(4)).toBeCloseTo(0.4);
		expect(legibleScale(1)).toBe(1);
		expect(legibleScale(0)).toBe(1);
		expect(legibleScale(40)).toBe(0.2);
		expect(survey(board, board.root, 2000).parts.length).toBe(1);
		expect(survey(Board.blank(BLACK), Board.blank(BLACK).root)).toEqual({ content: null, parts: [], pen: 0 });
	});

	test('a Mac-made board: every canvas, and how to get to it', () => {
		const board = Board.read(fixture());
		const o = outline(board);
		let canvases = 0;
		board.forEachCanvas(() => canvases++);
		expect(o.canvases.length).toBe(canvases);
		expect(o.canvases[0].path).toEqual([]);
		for (const c of o.canvases) {
			const found = canvasAt(board, c.path);
			expect(typeof found).not.toBe('string');
			expect(c.tokens).toBeLessThanOrEqual(c.fullTokens);
			for (const b of c.boxes) expect(b.inside === 'canvas').toBe(o.canvases.some((x) => x.path.join('/') === [...c.path, b.name].join('/')));
		}
		const text = outlineText(o, 'mac');
		expect(text.startsWith('# mac\n')).toBe(true);
		for (const c of o.canvases) for (const b of c.boxes) expect(text).toContain(`"${b.name}"`);
		expect(canvasAt(board, 'No Such Box')).toContain('no box called "No Such Box"');
	});

	test('the pack: words, and a picture of every canvas that has a drawing', () => {
		const board = Board.read(fixture());
		const packed = pack(board, { title: 'mac' });
		const drawn = packed.outline.canvases.filter((c) => c.content);
		expect(packed.pictures.length).toBe(drawn.reduce((n, c) => n + c.pieces.length, 0));
		expect(packed.pictures.length).toBeGreaterThan(0);
		for (const p of packed.pictures) {
			const { bitmap } = decodePng(p.png);
			expect([bitmap.width, bitmap.height]).toEqual([p.width, p.height]);
			expect(p.tokens).toBeLessThanOrEqual(FITS.hires.maxTokens);
			expect(packed.text).toContain(`Picture ${p.name}:`);
		}
		expect(packed.tokens).toBe(packed.pictures.reduce((n, p) => n + p.tokens, 0));
		expect(new Set(packed.pictures.map((p) => p.name)).size).toBe(packed.pictures.length);
	});

	test('box marks go on the picture without touching the board', () => {
		const s = Session.blank('dark');
		s.act([{ do: 'box', at: [100, 100, 300, 120], label: 'API' }]);
		const before = s.save();
		const plain = decodePng(s.look({ scale: 1, marks: false })!.png).bitmap;
		const marked = decodePng(s.look({ scale: 1 })!.png).bitmap;
		const red = (b: typeof plain) => { let n = 0; for (let i = 0; i < b.data.length; i += 4) if (b.data[i] === 255 && b.data[i + 1] === 45 && b.data[i + 2] === 85) n++; return n; };
		expect(red(plain)).toBe(0);
		expect(red(marked)).toBeGreaterThan(200);
		expect(Buffer.from(s.save()).equals(Buffer.from(before))).toBe(true);
	});
});

describe('the alphabet', () => {
	test('sizes, and every letter has dots', () => {
		expect(textSize('abc', 1)).toEqual({ w: 17, h: 7 });
		expect(textSize('abc\nde', 2)).toEqual({ w: 34, h: 32 });
		for (let code = 0x21; code <= 0x7e; code++) {
			let dots = 0;
			eachDot(String.fromCharCode(code), 0, 0, 1, (x, y) => {
				dots++;
				expect(x).toBeGreaterThanOrEqual(0);
				expect(x).toBeLessThan(5);
				expect(y).toBeLessThan(8);
			});
			expect(dots).toBeGreaterThan(0);
		}
	});
});

describe('an agent draws', () => {
	test('a diagram with boxes, a canvas inside one, saved and opened again', () => {
		const s = Session.blank('dark');
		const results = s.act([
			{ do: 'text', at: [80, 40], text: 'Checkout', size: 4 },
			{ do: 'box', at: [80, 140, 260, 110], label: 'Web app' },
			{ do: 'box', at: [480, 140, 260, 110], label: 'API', name: 'The API' },
			{ do: 'arrow', from: [344, 195], to: [472, 195] },
			{ do: 'ellipse', at: [500, 330, 220, 120], color: '#4db8ff', fill: '#001020' },
			{ do: 'enter', box: 'the api' },
			{ do: 'text', at: [-200, -100], text: 'inside' },
			{ do: 'box', at: [-200, 0, 200, 90], label: 'validate' },
			{ do: 'leave' },
		]);
		expect(results.every((r) => r.ok)).toBe(true);
		expect(results.length).toBe(9);
		expect(s.path).toEqual([]);

		const again = Session.open(s.save());
		const o = again.outline();
		expect(o.canvases.map((c) => c.path.join('/'))).toEqual(['', 'The API']);
		expect(o.canvases[0].boxes.map((b) => [b.name, b.inside])).toEqual([['Web app', 'empty'], ['The API', 'canvas']]);
		expect(o.canvases[1].boxes.map((b) => b.name)).toEqual(['validate']);
		// The box is the inside of the rectangle that was drawn
		expect(o.canvases[0].boxes[0].rect).toEqual({ x: 82, y: 142, w: 256, h: 106 });
		expect(again.goto('The API / validate')).toContain('Nobody has been inside');
		expect(again.goto('The API')).toBeNull();
		expect(again.look()).not.toBeNull();
	});

	test('colours are what a screen shows; ink and paper follow the canvas', () => {
		const dark = Session.blank('dark'), light = Session.blank('light');
		for (const s of [dark, light]) s.act([{ do: 'rect', at: [10, 10, 40, 40], fill: '#ff8000' }, { do: 'line', from: [100, 10], to: [100, 60] }]);
		const shot = (s: Session) => decodePng(s.look({ at: { x: 0, y: 0, w: 128, h: 64 }, marks: false })!.png).bitmap;
		const d = shot(dark), l = shot(light);
		for (const b of [d, l]) {
			const [r, g, bl] = at(b, 30, 30);
			expect(Math.abs(r - 255) + Math.abs(g - 128) + Math.abs(bl)).toBeLessThanOrEqual(3);		// there and back through Generic RGB
		}
		expect(at(d, 100, 30)).toEqual([255, 255, 255]);
		expect(at(l, 100, 30)).toEqual([0, 0, 0]);
		expect(at(d, 10, 10)).toEqual([255, 255, 255]);		// the outline, in ink
		expect(dark.act([{ do: 'line', from: [0, 0], to: [5, 5], color: 'mauve' }])[0]).toEqual({ ok: false, said: `"mauve" isn't a colour. Use "#rrggbb", "ink" or "paper".` });
	});

	test('it stops at the first step that fails, says why, and keeps what came before', () => {
		const s = Session.blank('dark');
		const results = s.act([
			{ do: 'rect', at: [0, 0, 100, 100] },
			{ do: 'box', at: [500, 500] },						// open canvas: not a closed shape
			{ do: 'rect', at: [200, 0, 100, 100] },
		]);
		expect(results.map((r) => r.ok)).toEqual([true, false]);
		expect(results[1].said).toContain("isn't closed");
		expect(s.canvas.inkBounds()).toEqual({ x: -2, y: -2, w: 104, h: 104 });
		expect(s.act([{ do: 'box', at: [50, 50, 40, 40], label: 'a label far too long for it' }])[0].said).toContain("doesn't fit");
		expect(s.canvas.portals.length).toBe(0);
		expect(s.act([{ do: 'enter', box: 'nope' }])[0].said).toContain('It has no boxes.');
		expect(s.act([{ do: 'wobble' } as any])[0].said).toContain("no step called \"wobble\"");
		expect(s.act([{ do: 'line', from: [0, 'x'], to: [1, 1] } as any])[0].ok).toBe(false);
	});

	test('everything can be undone, a box and its drawing in one go', () => {
		const s = Session.blank('dark');
		const bare = Buffer.from(s.canvas.sheets[0].bitmap.data.slice());
		s.act([{ do: 'box', at: [100, 100, 300, 120], label: 'API' }, { do: 'fill', at: [120, 110], color: '#203040' }, { do: 'rename', box: 'API', name: 'Service' }, { do: 'layer', name: 'Notes' }, { do: 'text', at: [100, 300], text: 'note' }]);
		expect(s.canvas.sheets.length).toBe(2);
		expect(s.canvas.portals[0].name).toBe('Service');
		const undone = s.act([{ do: 'undo' }, { do: 'undo' }, { do: 'undo' }, { do: 'undo' }, { do: 'undo' }]);
		expect(undone.map((r) => r.said)).toEqual(['Undid: Text.', 'Undid: New Layer.', 'Undid: Rename.', 'Undid: Fill.', 'Undid: Box.']);
		expect(s.canvas.portals.length).toBe(0);
		expect(s.canvas.sheets.length).toBe(1);
		const f = s.canvas.frame;
		expect(Buffer.from(s.canvas.sheets[0].bitmap.data).equals(bare) || (f.w === 2048 && s.canvas.inkBounds() === null)).toBe(true);
		expect(s.act([{ do: 'undo' }])[0]).toEqual({ ok: false, said: 'Nothing to undo on this canvas.' });
		s.act([{ do: 'redo' }, { do: 'redo' }, { do: 'redo' }]);
		expect(s.canvas.portals[0].name).toBe('Service');
	});
});

describe('the tools a harness gets', () => {
	const dir = mkdtempSync(join(tmpdir(), 'compartment-'));
	const file = join(dir, 'made.compartment');
	const call = (name: string, args: object) => (answer({ jsonrpc: '2.0', id: 7, method: 'tools/call', params: { name, arguments: args } }) as any).result;

	test('the handshake and the list', () => {
		const hello = answer({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-03-26' } }) as any;
		expect(hello.result.protocolVersion).toBe('2025-03-26');
		expect(hello.result.capabilities).toEqual({ tools: {} });
		expect((answer({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '1999-01-01' } }) as any).result.protocolVersion).toBe('2025-06-18');
		expect(answer({ jsonrpc: '2.0', method: 'notifications/initialized' })).toBeNull();
		const list = answer({ jsonrpc: '2.0', id: 2, method: 'tools/list' }) as any;
		expect(list.result.tools.map((t: any) => t.name)).toEqual(['board_outline', 'board_see', 'board_look', 'board_draw']);
		for (const t of list.result.tools) expect(t.inputSchema.required).toContain('file');
		expect((answer({ jsonrpc: '2.0', id: 3, method: 'nope' }) as any).error.code).toBe(-32601);
	});

	test('draw makes the file, then outline, look and see read it', () => {
		expect(existsSync(file)).toBe(false);
		const drew = call('board_draw', { file, steps: [{ do: 'box', at: [0, 0, 240, 100], label: 'API' }, { do: 'enter', box: 'API' }, { do: 'text', at: [-100, -20], text: 'hello' }] });
		expect(drew.isError).toBeUndefined();
		expect(drew.content[0].text).toContain('3. Wrote "hello"');
		expect(drew.content[0].text).toContain('Made ' + file);
		expect(drew.content[1].type).toBe('image');
		expect(existsSync(file)).toBe(true);

		// More on the same board, starting inside the box
		const more = call('board_draw', { file, in: 'API', steps: [{ do: 'box', at: [-100, 40, 200, 80], label: 'db' }] });
		expect(more.content[0].text).toContain('Saved ' + file);

		expect(call('board_outline', { file }).content[0].text).toContain('## API');
		const look = call('board_look', { file, in: 'API', at: [-100, -20, 100, 30] });
		expect(look.content[0].text).toContain('shown ×1 (100×30)');
		expect(decodePng(new Uint8Array(Buffer.from(look.content[1].data, 'base64'))).bitmap.width).toBe(100);
		const seen = call('board_see', { file });
		expect(seen.content.filter((c: any) => c.type === 'image').length).toBe(2);
		expect(seen.content[0].text).toContain('"db"');
	});

	test('what goes wrong comes back as words, and a failed draw changes nothing', () => {
		const before = readFileSync(file);
		const bad = call('board_draw', { file, steps: [{ do: 'box', at: [5000, 5000] }] });
		expect(bad.content[0].text).toContain("COULDN'T");
		expect(bad.content[0].text).toContain('Nothing was changed.');
		expect(readFileSync(file).equals(before)).toBe(true);
		expect(call('board_look', { file: join(dir, 'missing.compartment') })).toEqual({ content: [{ type: 'text', text: `There's no file at ${join(dir, 'missing.compartment')}.` }], isError: true });
		expect(call('board_look', { file, in: 'Nowhere' }).isError).toBe(true);
		expect(call('board_nope', { file }).isError).toBe(true);
		expect(() => callTool('board_outline', {})).toThrow('file has to be');
	});
});
