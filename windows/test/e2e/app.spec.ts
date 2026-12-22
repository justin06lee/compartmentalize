// The app itself, driven the way a person would: the mouse, the keyboard,
// files on disk. Run on Windows by the build (see .github/workflows), and
// anywhere else with `bun run e2e`.

import { test, expect, _electron as electron, ElectronApplication, Page } from '@playwright/test';
import { existsSync, mkdirSync, mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { Board } from '../../../lib/src/core/board';

const root = resolve(__dirname, '..', '..');
const shots = join(root, 'test-results', 'shots');
mkdirSync(shots, { recursive: true });
const work = mkdtempSync(join(tmpdir(), 'compartmentalize-'));
let shotNumber = 0;

const running: ElectronApplication[] = [];
test.afterEach(async () => {
	for (const app of running.splice(0)) await app.close().catch(() => {});
});

async function launch(file?: string): Promise<{ app: ElectronApplication; page: Page }> {
	const profile = mkdtempSync(join(tmpdir(), 'compartmentalize-profile-'));
	const app = await electron.launch({
		args: [root, `--user-data-dir=${profile}`, ...(file ? [file] : [])],
		cwd: root,
		env: { ...process.env } as Record<string, string>,
	});
	running.push(app);
	const page = await app.firstWindow();
	await page.waitForFunction(() => (window as any).compartment?.app, null, { timeout: 30_000 });
	await page.setViewportSize({ width: 1100, height: 740 }).catch(() => {});
	await page.waitForTimeout(300);
	return { app, page };
}

async function shot(page: Page, name: string) {
	await page.waitForTimeout(350);
	await page.screenshot({ path: join(shots, `${String(++shotNumber).padStart(2, '0')}-${name}.png`) });
}

// The colour you see at a point of the window, as the board has it
const seen = (page: Page, x: number, y: number) =>
	page.evaluate(([sx, sy]) => {
		const { app } = (window as any).compartment;
		const w = app.toWorld(sx, sy);
		const b = app.canvas.visibleBitmap({ x: Math.floor(w.x), y: Math.floor(w.y), w: 1, h: 1 });
		return Array.from(b.data.slice(0, 3)) as number[];
	}, [x, y]);

// ...and at a point of the board itself, wherever the window is looking
const seenAt = (page: Page, x: number, y: number) =>
	page.evaluate(([wx, wy]) => {
		const { app } = (window as any).compartment;
		return Array.from(app.canvas.visibleBitmap({ x: wx, y: wy, w: 1, h: 1 }).data.slice(0, 3)) as number[];
	}, [x, y]);
const worldOf = (page: Page, x: number, y: number) =>
	page.evaluate(([sx, sy]) => {
		const w = (window as any).compartment.app.toWorld(sx, sy);
		return [Math.floor(w.x), Math.floor(w.y)] as [number, number];
	}, [x, y]);

const state = (page: Page) =>
	page.evaluate(() => {
		const { app, chrome } = (window as any).compartment;
		const c = app.canvas;
		return {
			name: app.name, dirty: app.dirty, tool: app.tool, depth: c.path.length, canvas: c.name,
			portals: c.portals.map((p: any) => p.name), layers: c.sheets.map((s: any) => s.name), active: c.active,
			selection: !!app.selection, transition: !!app.transition, scale: app.view.scale,
			paper: Array.from(c.color).slice(0, 3), undo: c.undo.depth, toast: app.toast?.text ?? '', open: chrome.isOpen,
		};
	});

async function drag(page: Page, from: [number, number], to: [number, number], options: { button?: 'left' | 'right'; steps?: number } = {}) {
	await page.mouse.move(from[0], from[1]);
	await page.mouse.down({ button: options.button ?? 'left' });
	await page.mouse.move(to[0], to[1], { steps: options.steps ?? 12 });
	await page.mouse.up({ button: options.button ?? 'left' });
}

const settled = (page: Page) => page.waitForFunction(() => !(window as any).compartment.app.transition, null, { timeout: 15_000 });
const BLACK = [0, 0, 0], WHITE = [255, 255, 255];

test.describe.configure({ mode: 'serial' });

test('drawing, boxes, layers, selections, saving and opening', async () => {
	const { app, page } = await launch();
	const saved = join(work, 'First board.compartment');
	let unsavedAt: [number, number] = [0, 0];

	await test.step('opens on a blank dark board, toolbox folded', async () => {
		expect(await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].getTitle())).toBe('Untitled — Compartmentalize');
		const s = await state(page);
		expect(s).toMatchObject({ name: 'Untitled', dirty: false, tool: 'brush', depth: 1, portals: [], layers: ['Background'], open: false, scale: 1 });
		expect(await seen(page, 400, 300)).toEqual(BLACK);
		const notch = await page.locator('.notch').boundingBox();
		expect(Math.round(notch!.height)).toBe(11);
		expect(Math.round(notch!.width)).toBe(120);
		await shot(page, 'blank');
	});

	await test.step('the notch opens into the toolbar on a click, not a hover', async () => {
		await page.mouse.move(550, 5);
		await page.waitForTimeout(400);
		expect((await state(page)).open).toBe(false);
		await page.mouse.click(550, 5);
		await page.waitForTimeout(500);
		expect((await state(page)).open).toBe(true);
		const notch = await page.locator('.notch').boundingBox();
		expect(Math.round(notch!.height)).toBe(42);
		expect(notch!.width).toBeGreaterThan(400);
		expect(Math.abs(notch!.x + notch!.width / 2 - 550)).toBeLessThan(2);
		await expect(page.locator('.bar .tool[data-tool]')).toHaveCount(12);
		await shot(page, 'toolbar-open');
		// It folds when the pointer leaves
		await page.mouse.move(550, 400);
		await page.waitForTimeout(1000);
		expect((await state(page)).open).toBe(false);
	});

	await test.step('the menu, the stroke widths and the colours open under their buttons', async () => {
		await page.locator('.menu-button').click();
		await expect(page.locator('.popover.menu .item')).toHaveCount(8);
		await shot(page, 'menu');
		await page.keyboard.press('Escape');
		await expect(page.locator('.popover')).toHaveCount(0);

		await page.mouse.click(550, 5);
		await page.waitForTimeout(450);
		await page.locator('[data-control="stroke"]').click();
		await expect(page.locator('.popover.strokes .item')).toHaveCount(10);
		await shot(page, 'strokes');
		await page.locator('.popover.strokes [data-width="2"]').click();
		expect(await page.evaluate(() => (window as any).compartment.app.width)).toBe(2);

		await page.locator('[data-control="ink"]').click();
		await expect(page.locator('.popover.show .swatch')).toHaveCount(16);
		await shot(page, 'colours');
		await page.locator('.popover.show .swatch[data-colour="#ff3b30"]').click();
		const ink = await page.evaluate(() => Array.from((window as any).compartment.app.ink) as number[]);
		expect(ink[0]).toBeGreaterThan(200);
		expect(ink[2]).toBeLessThan(90);
		// Back to white ink and the usual width for the rest
		await page.locator('[data-control="ink"]').click();
		await page.locator('.popover.show .swatch[data-colour="#ffffff"]').click();
		await page.keyboard.press('Alt+ArrowUp');
		expect(await page.evaluate(() => (window as any).compartment.app.width)).toBe(4);
		await page.mouse.move(550, 400);
		await page.waitForTimeout(1000);
		expect((await state(page)).open).toBe(false);
	});

	await test.step('the brush draws, and undo and redo take it away and bring it back', async () => {
		await drag(page, [200, 200], [420, 260]);
		expect(await seen(page, 200, 200)).toEqual(WHITE);
		expect(await seen(page, 420, 260)).toEqual(WHITE);
		expect(await seen(page, 300, 400)).toEqual(BLACK);
		expect((await state(page)).dirty).toBe(true);
		await page.keyboard.press('Control+z');
		expect(await seen(page, 200, 200)).toEqual(BLACK);
		await page.keyboard.press('Control+y');
		expect(await seen(page, 200, 200)).toEqual(WHITE);
		expect(await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].getTitle())).toBe('Untitled • — Compartmentalize');
	});

	await test.step('right-drag erases, whatever the tool', async () => {
		await drag(page, [300, 200], [320, 260], { button: 'right' });
		expect(await seen(page, 310, 230)).toEqual(BLACK);
		expect(await seen(page, 200, 200)).toEqual(WHITE);
		await page.keyboard.press('Control+z');
		expect(await seen(page, 310, 230)).toEqual(WHITE);
	});

	await test.step('a rectangle, picked from the toolbar', async () => {
		await page.mouse.click(550, 5);
		await page.waitForTimeout(450);
		await page.locator('.tool[data-tool="rectangle"]').click();
		expect((await state(page)).tool).toBe('rectangle');
		await shot(page, 'toolbar-shape-tool');
		await drag(page, [520, 300], [820, 500]);
		expect(await seen(page, 520, 400)).toEqual(WHITE);
		expect(await seen(page, 820, 400)).toEqual(WHITE);
		expect(await seen(page, 670, 400)).toEqual(BLACK);
	});

	await test.step('the Dream tool refuses open canvas, then makes the rectangle a box', async () => {
		await page.keyboard.press('d');
		expect((await state(page)).tool).toBe('dream');
		await page.mouse.click(900, 600);
		let s = await state(page);
		expect(s.portals).toEqual([]);
		expect(s.toast).toContain("isn't closed");
		await shot(page, 'open-shape-refused');
		await page.mouse.click(670, 400);
		s = await state(page);
		expect(s.portals).toEqual(['Box 1']);
		expect(s.toast).toContain('Box 1 is dreaming');
		await page.mouse.move(660, 410);
		await shot(page, 'dreamed-hover');
	});

	await test.step('clicking the box dives in; drawing inside stays inside', async () => {
		await page.mouse.click(670, 400);
		expect((await state(page)).transition).toBe(true);
		await page.waitForTimeout(250);
		await page.screenshot({ path: join(shots, `${String(++shotNumber).padStart(2, '0')}-diving.png`) });
		await settled(page);
		const s = await state(page);
		expect(s).toMatchObject({ depth: 2, canvas: 'Box 1', portals: [] });
		await expect(page.locator('.crumbs')).toHaveText('Untitled›Box 1');
		await page.keyboard.press('b');
		await drag(page, [300, 300], [700, 450]);
		expect(await seen(page, 300, 300)).toEqual(WHITE);
		await shot(page, 'inside-box');
	});

	await test.step('Ctrl+Up comes back out; the box keeps what is inside', async () => {
		await page.keyboard.press('Control+ArrowUp');
		await settled(page);
		const s = await state(page);
		expect(s).toMatchObject({ depth: 1, canvas: 'Canvas', portals: ['Box 1'] });
		expect(await seen(page, 670, 400)).toEqual(BLACK);
		expect(await seen(page, 200, 200)).toEqual(WHITE);
		await shot(page, 'back-on-top');
	});

	await test.step('Ctrl+click dives in with any tool; the path climbs back', async () => {
		await page.keyboard.down('Control');
		await page.mouse.click(670, 400);
		await page.keyboard.up('Control');
		await settled(page);
		expect((await state(page)).depth).toBe(2);
		expect(await seen(page, 300, 300)).toEqual(WHITE);
		await page.locator('.crumb[data-level="0"]').click();
		await settled(page);
		expect((await state(page)).depth).toBe(1);
	});

	await test.step('layers: a new one takes the drawing, and hiding it hides the drawing', async () => {
		await page.locator('.layers-button').click();
		await expect(page.locator('.popover.layers')).toBeVisible();
		await page.locator('[data-layer-action="plus"]').click();
		let s = await state(page);
		expect(s.layers).toEqual(['Background', 'Layer 1']);
		expect(s.active).toBe(1);
		await shot(page, 'layers-panel');
		await page.mouse.click(200, 620);		// away: closes the panel, and draws nothing
		await expect(page.locator('.popover.layers')).toHaveCount(0);
		expect(await seen(page, 200, 620)).toEqual(BLACK);
		await page.keyboard.press('b');
		await drag(page, [150, 560], [400, 600]);
		expect(await seen(page, 150, 560)).toEqual(WHITE);
		await page.locator('.layers-button').click();
		await page.locator('.layer[data-layer="1"] .eye').click();
		expect(await seen(page, 150, 560)).toEqual(BLACK);
		expect(await seen(page, 200, 200)).toEqual(WHITE);
		await page.locator('.layer[data-layer="1"] .eye').click();
		expect(await seen(page, 150, 560)).toEqual(WHITE);
		await page.keyboard.press('Escape');
		await expect(page.locator('.corner')).toContainText('Layer 1');
	});

	await test.step('a selection moves a drawing, and undo puts it back', async () => {
		await page.keyboard.press('s');
		await drag(page, [130, 540], [420, 620]);
		expect((await state(page)).selection).toBe(true);
		await shot(page, 'selection');
		await drag(page, [270, 580], [270, 660]);
		await page.keyboard.press('Escape');
		expect((await state(page)).selection).toBe(false);
		expect(await seen(page, 150, 560)).toEqual(BLACK);
		expect(await seen(page, 150, 640)).toEqual(WHITE);
		await page.keyboard.press('Control+z');
		expect(await seen(page, 150, 560)).toEqual(WHITE);
		expect(await seen(page, 150, 640)).toEqual(BLACK);
	});

	await test.step('zoom: Ctrl+wheel about the pointer, and a click on the figure for 100%', async () => {
		await page.mouse.move(200, 200);
		await page.keyboard.down('Control');
		for (let i = 0; i < 3; i++) await page.mouse.wheel(0, -100);
		await page.keyboard.up('Control');
		await page.waitForTimeout(200);
		const s = await state(page);
		expect(s.scale).toBeGreaterThan(1.5);
		expect(await seen(page, 200, 200)).toEqual(WHITE);		// what was under the pointer still is
		await shot(page, 'zoomed-in');
		await page.locator('.zoom').click();
		expect((await state(page)).scale).toBe(1);
	});

	await test.step('saving writes a board the file format can read back', async () => {
		await app.evaluate(({ dialog }, path) => {
			dialog.showSaveDialog = async () => ({ canceled: false, filePath: path });
		}, saved);
		await page.keyboard.press('Control+s');
		await expect.poll(() => existsSync(saved)).toBe(true);
		await expect.poll(async () => (await state(page)).dirty).toBe(false);
		expect((await state(page)).name).toBe('First board');
		const board = Board.read(new Uint8Array(readFileSync(saved)));
		expect(board.root.sheets.map((s) => s.name)).toEqual(['Background', 'Layer 1']);
		expect(board.root.portals.map((p) => p.name)).toEqual(['Box 1']);
		expect(board.root.portals[0].child?.inkBounds()).not.toBeNull();
		expect(board.root.color).toEqual([0, 0, 0, 255]);
	});

	await test.step('closing with unsaved work asks first', async () => {
		await page.keyboard.press('b');
		unsavedAt = await worldOf(page, 600, 600);
		await drag(page, [600, 600], [700, 650]);
		expect(await seenAt(page, ...unsavedAt)).toEqual(WHITE);
		expect((await state(page)).dirty).toBe(true);
		const closed = new Promise<void>((done) => app.once('close', () => done()));
		await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows()[0].close());
		await expect(page.locator('.dialog')).toBeVisible();
		await expect(page.locator('.dialog p')).toHaveText('Save changes to First board?');
		await shot(page, 'save-changes');
		// The app quits on this click, sometimes before the click is reported back
		await Promise.all([closed, page.locator('.answer[data-answer="discard"]').click().catch(() => {})]);
	});

	await test.step('the saved board opens again from its file', async () => {
		const again = await launch(saved);
		await expect.poll(async () => (await state(again.page)).name).toBe('First board');
		const s = await state(again.page);
		expect(s).toMatchObject({ dirty: false, portals: ['Box 1'], layers: ['Background', 'Layer 1'], paper: BLACK });
		expect(await seenAt(again.page, 200, 200)).toEqual(WHITE);		// the first stroke
		expect(await seenAt(again.page, ...unsavedAt)).toEqual(BLACK);	// the one that wasn't saved
		expect((await state(again.page)).scale).toBe(1);
		await shot(again.page, 'reopened');
		await again.app.close();
	});
});

test('a board made on the Mac opens, dives and saves', async () => {
	const { app, page } = await launch(join(root, '..', 'lib', 'test', 'fixtures', 'mac.compartment'));
	await expect.poll(async () => (await state(page)).name).toBe('mac');
	let s = await state(page);
	expect(s).toMatchObject({ portals: ['Box 1'], paper: WHITE, dirty: false, layers: ['Background'] });
	await shot(page, 'mac-board');

	// Its box is where the Mac drew it: dive in through it, twice
	const box = await page.evaluate(() => {
		const { app } = (window as any).compartment;
		const b = app.canvas.portals[0].bounds;
		return app.toScreen(b.x + b.w / 2, b.y + b.h / 2);
	});
	await page.keyboard.press('d');
	await page.mouse.click(box.x, box.y);
	await settled(page);
	s = await state(page);
	expect(s).toMatchObject({ depth: 2, canvas: 'Box 1', portals: ['Box 1.1'] });
	await shot(page, 'mac-board-inside');
	const inner = await page.evaluate(() => {
		const { app } = (window as any).compartment;
		const b = app.canvas.portals[0].bounds;
		return app.toScreen(b.x + b.w / 2, b.y + b.h / 2);
	});
	await page.mouse.click(inner.x, inner.y);
	await settled(page);
	expect(await state(page)).toMatchObject({ depth: 3, canvas: 'Box 1.1' });
	await shot(page, 'mac-board-two-deep');

	// Saved from here, every pixel the Mac wrote is still there
	const out = join(work, 'from-mac.compartment');
	await app.evaluate(({ dialog }, path) => {
		dialog.showSaveDialog = async () => ({ canceled: false, filePath: path });
	}, out);
	await page.keyboard.press('Control+Shift+s');
	await expect.poll(() => existsSync(out)).toBe(true);
	const before = Board.read(new Uint8Array(readFileSync(join(root, '..', 'lib', 'test', 'fixtures', 'mac.compartment'))));
	const after = Board.read(new Uint8Array(readFileSync(out)));
	const same = (a: Uint8ClampedArray, b: Uint8ClampedArray) => a.length === b.length && a.every((v, i) => v === b[i]);
	expect(same(before.root.sheets[0].bitmap.data, after.root.sheets[0].bitmap.data)).toBe(true);
	const deep = (b: Board) => b.root.portals[0].child!.portals[0].child!;
	expect(same(deep(before).sheets[0].bitmap.data, deep(after).sheets[0].bitmap.data)).toBe(true);
	expect(after.root.portals[0].bounds).toEqual(before.root.portals[0].bounds);
	await app.close();
});

// The editor is the library's <compartment-board> element. Here it's put in
// a panel of a page that has things of its own, the way another app shows it.
test('the same board as a part of another app: a panel, its own keys, its own menu', async () => {
	const { app, page } = await launch();
	await page.evaluate(() => {
		// The app's own board steps aside; the page becomes a pretend app
		document.querySelector('compartment-board')!.remove();
		const field = document.createElement('input');
		field.id = 'field';
		field.style.cssText = 'position:fixed;left:20px;top:20px;width:160px';
		const panel = document.createElement('div');
		panel.id = 'panel';
		panel.style.cssText = 'position:fixed;left:240px;top:90px;width:700px;height:500px';
		const board = document.createElement('compartment-board') as any;
		board.setAttribute('embedded', '');
		board.style.cssText = 'position:relative;inset:auto';		// (this page pins its own board to the window)
		panel.append(board);
		document.body.append(field, panel);
		(window as any).writes = [];
		(window as any).changes = [];
		board.host = { write: async (path: string, bytes: Uint8Array) => { (window as any).writes.push([path, bytes.length]); return true; } };
		board.addEventListener('change', (e: CustomEvent) => (window as any).changes.push(e.detail));
		(window as any).embedded = board;
	});
	await page.waitForTimeout(300);
	const info = () => page.evaluate(() => {
		const b = (window as any).embedded;
		return { tool: b.app.tool, dirty: b.dirty, name: b.name, undo: b.app.canvas.undo.depth, ink: b.app.canvas.inkBounds(), writes: (window as any).writes, changes: (window as any).changes.length, field: (document.getElementById('field') as HTMLInputElement).value };
	});

	// It fills its panel, and a stroke lands where the pointer is
	const canvas = await page.locator('#panel #canvas').boundingBox();
	expect(canvas).toEqual({ x: 240, y: 90, width: 700, height: 500 });
	const notch = await page.locator('.notch').boundingBox();
	expect(Math.abs(notch!.x + notch!.width / 2 - 590)).toBeLessThan(1);
	expect(notch!.y).toBe(90);
	await drag(page, [400, 300], [600, 380]);
	let s = await info();
	const start = await page.evaluate(() => (window as any).embedded.app.toWorld(400 - 240, 300 - 90));
	expect(s.undo).toBe(1);
	expect(Math.abs(s.ink.x - Math.floor(start.x))).toBeLessThanOrEqual(3);
	expect(Math.abs(s.ink.y - Math.floor(start.y))).toBeLessThanOrEqual(3);
	expect(s.dirty).toBe(true);
	expect(s.changes).toBeGreaterThan(0);

	// Its menu has no New, Open or Save As, and opens inside the panel
	await page.locator('.menu-button').click();
	await expect(page.locator('.popover.menu .item')).toHaveCount(5);
	await expect(page.locator('.popover.menu .item').first()).toHaveText(/^Save/);
	const menu = await page.locator('.popover.menu').boundingBox();
	expect(menu!.x).toBeGreaterThanOrEqual(240);
	expect(menu!.y).toBeGreaterThan(90);
	await shot(page, 'embedded-menu');
	await page.keyboard.press('Escape');
	await expect(page.locator('.popover')).toHaveCount(0);

	// Typing in the app's own field is the app's business
	await page.locator('#field').click();
	await page.keyboard.type('e z d');
	s = await info();
	expect(s.field).toBe('e z d');
	expect(s.tool).toBe('brush');
	await page.keyboard.press('Control+z');
	expect((await info()).undo).toBe(1);

	// A press on the board gives it the keyboard
	await page.mouse.click(700, 500);
	await page.keyboard.press('e');
	expect((await info()).tool).toBe('eraser');
	await page.keyboard.press('b');
	await page.keyboard.press('Control+z');
	await page.keyboard.press('Control+z');
	expect((await info()).undo).toBe(0);
	await page.keyboard.press('Control+y');

	// Loaded from the app's bytes, saved through the app's own writing
	const bytes = readFileSync(join(root, '..', 'lib', 'test', 'fixtures', 'mac.compartment')).toString('base64');
	await page.evaluate((b64) => {
		const raw = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
		(window as any).embedded.load(raw, 'mac.compartment', '/somewhere/mac.compartment');
	}, bytes);
	s = await info();
	expect(s).toMatchObject({ name: 'mac', dirty: false });
	await drag(page, [400, 450], [500, 480]);
	expect((await info()).dirty).toBe(true);
	await page.keyboard.press('Control+s');
	await expect.poll(async () => (await info()).writes.length).toBe(1);
	s = await info();
	expect(s.writes[0][0]).toBe('/somewhere/mac.compartment');
	expect(s.writes[0][1]).toBeGreaterThan(100_000);
	expect(s.dirty).toBe(false);
	await shot(page, 'embedded');

	// Taken out of the page it lets go of the keyboard; put back, it carries on
	await page.evaluate(() => (window as any).embedded.remove());
	await page.keyboard.press('e');
	expect((await info()).tool).toBe('brush');
	await page.evaluate(() => document.getElementById('panel')!.append((window as any).embedded));
	await page.waitForTimeout(200);
	await drag(page, [300, 200], [360, 220]);
	expect((await info()).dirty).toBe(true);
	await page.evaluate(() => (window as any).embedded.saved());
	await app.close();
});
