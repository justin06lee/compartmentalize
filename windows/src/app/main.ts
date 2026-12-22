// The page: one board in one window.

import { decodePng, encodePng } from '../../../lib/src/core/png';
import { App, TOOL_GROUPS } from './app';
import { Chrome } from './chrome';
import { OpenedFile, host } from './host';
import { exportImage, floatingImage } from './render';
import { CanvasView } from './view';

const saved = localStorage.getItem('appearance');
const app = new App(saved === 'light' ? 'light' : 'dark');
const view = new CanvasView(app, document.getElementById('canvas') as HTMLCanvasElement);
const root = document.getElementById('chrome')!;

const fileName = (name: string) => name.replace(/\.compartment$/i, '');

// Unsaved work is never dropped without asking. True if it's fine to go on.
async function settle(): Promise<boolean> {
	if (!app.dirty) return true;
	const answer = await chrome.ask(`Save changes to ${app.name}?`, [
		{ label: "Don't Save", value: 'discard' },
		{ label: 'Cancel', value: 'cancel' },
		{ label: 'Save', value: 'save', primary: true },
	]);
	if (answer === 'discard') return true;
	if (answer === 'save') return save();
	return false;
}

async function save(): Promise<boolean> {
	if (!app.path) return saveAs();
	try {
		if (await host.write(app.path, app.save())) {
			app.markSaved(app.path, app.name);
			return true;
		}
	} catch (e) {
		// fall through to the message
	}
	app.say("That didn't save. Try Save As.");
	return false;
}

async function saveAs(): Promise<boolean> {
	let bytes: Uint8Array;
	try {
		bytes = app.save();
	} catch (e) {
		app.say("That didn't save.");
		return false;
	}
	const where = await host.saveAs(app.name + '.compartment', bytes, 'board');
	if (!where) return false;
	app.markSaved(where.path, fileName(where.name));
	return true;
}

async function loadFile(file: OpenedFile) {
	if (/\.(png|jpe?g|gif|bmp|webp)$/i.test(file.name)) {
		const image = await imageFromBytes(file.bytes);
		if (!image) {
			app.say("That image can't be opened.");
			return;
		}
		app.openImage(image, file.name);
		return;
	}
	try {
		app.open(file.bytes, fileName(file.name), file.path);
	} catch (e) {
		app.say(e instanceof Error ? e.message : "That file can't be opened.");
	}
}

async function imageFromBytes(bytes: Uint8Array): Promise<ImageData | null> {
	try {
		const bitmap = await createImageBitmap(new Blob([bytes as BlobPart]), { colorSpaceConversion: 'default' });
		const el = document.createElement('canvas');
		el.width = bitmap.width;
		el.height = bitmap.height;
		const ctx = el.getContext('2d')!;
		ctx.drawImage(bitmap, 0, 0);
		return ctx.getImageData(0, 0, bitmap.width, bitmap.height);
	} catch {
		return null;
	}
}

const commands = {
	async newBoard() {
		if (await settle()) app.newBoard();
	},
	async open() {
		if (!(await settle())) return;
		const file = await host.open();
		if (file) await loadFile(file);
	},
	save: () => void save(),
	saveAs: () => void saveAs(),
	// The current canvas as you see it, cropped to what's drawn on it
	async exportPng() {
		app.dropSelection();
		const ink = app.canvas.inkBounds();
		if (!ink) {
			app.say("There's nothing drawn here to export.");
			return;
		}
		const image = exportImage(app.canvas, ink);
		const png = encodePng({ width: image.width, height: image.height, data: image.data });
		const name = app.canvas.parent ? `${app.name} - ${app.canvas.name}` : app.name;
		await host.saveAs(name + '.png', png, 'png');
	},
};

const chrome = new Chrome(app, root, commands);
if (host.kind === 'app') document.body.classList.add('in-app');

function updateTitle() {
	host.setTitle(`${app.name}${app.dirty ? ' •' : ''} — Compartmentalize`, app.dirty);
}
app.onChange(updateTitle);
updateTitle();

function copy(cut: boolean) {
	const piece = cut ? app.cutSelection() : app.copySelection();
	if (!piece) return;
	const image = floatingImage(piece);
	host.copyImage(encodePng({ width: image.width, height: image.height, data: image.data }));
	lastCopied = Date.now();
}
let lastCopied = 0;

async function paste() {
	// Our own copy, unless something newer is on the clipboard
	const png = await host.pasteImage();
	if (png && (!app.clipboard || !matchesClipboard(png))) {
		const image = await imageFromBytes(png);
		if (image) {
			app.pasteImage(image);
			return;
		}
	}
	app.paste();
}

function matchesClipboard(png: Uint8Array): boolean {
	const mine = app.clipboard;
	if (!mine) return false;
	try {
		const { bitmap } = decodePng(png);
		return bitmap.width === mine.bitmap.width && bitmap.height === mine.bitmap.height;
	} catch {
		return false;
	}
}

// ---- The keyboard ----

const toolKeys = new Map(TOOL_GROUPS.flat().map((t) => [t.key.toLowerCase(), t.id]));

document.addEventListener('keydown', (e) => {
	const target = e.target as HTMLElement;
	if (target.tagName === 'INPUT' && (target as HTMLInputElement).type !== 'color') return;
	const key = e.key.length === 1 ? e.key.toLowerCase() : e.key;
	const ctrl = e.ctrlKey || e.metaKey;
	const stop = () => e.preventDefault();

	if (ctrl) {
		if (key === 'l' && e.altKey) { stop(); chrome.toggleLayers(); }
		else if (key === 'n' && e.altKey) { stop(); app.addLayer(); }
		else if (key === 't' && e.altKey) { stop(); chrome.togglePinned(); }
		else if (key === 'z') { stop(); e.shiftKey ? app.redo() : app.undo(); }
		else if (key === 'y') { stop(); app.redo(); }
		else if (key === 's') { stop(); e.shiftKey ? commands.saveAs() : commands.save(); }
		else if (key === 'o') { stop(); void commands.open(); }
		else if (key === 'n') { stop(); void commands.newBoard(); }
		else if (key === 'e' && e.shiftKey) { stop(); void commands.exportPng(); }
		else if (key === 'e') { stop(); app.mergeDown(); }
		else if (key === 'j') { stop(); app.duplicateLayer(); }
		else if (key === 'a') { stop(); app.selectAll(); }
		else if (key === 'c') { stop(); copy(false); }
		else if (key === 'x') { stop(); copy(true); }
		else if (key === 'v') { stop(); void paste(); }
		else if (key === '=' || key === '+') { stop(); app.zoomStep(1); }
		else if (key === '-') { stop(); app.zoomStep(-1); }
		else if (key === '0' || key === '1') { stop(); app.zoomTo(1); }
		else if (key === 'ArrowUp') { stop(); e.shiftKey ? app.jumpTo(app.board.root) : app.goUp(); }
		return;
	}

	if (e.altKey) {
		if (key === 'ArrowUp') { stop(); app.widthDisplay = Math.min(10, app.widthDisplay + 1); app.changed(); }
		else if (key === 'ArrowDown') { stop(); app.widthDisplay = Math.max(1, app.widthDisplay - 1); app.changed(); }
		return;
	}

	if (key === ' ') {
		stop();
		view.setSpace(true);
	} else if (key === 'Escape') {
		if (view.cancelDrag()) return;
		if (chrome.escape()) return;
		if (app.selection) app.dropSelection();
	} else if (key === 'Delete' || key === 'Backspace') {
		stop();
		if (app.selection) app.deleteSelection();
		else if (app.tool === 'dream' && app.hovered) app.unmakePortal(app.hovered, true);
	} else if (key === 'x') {
		app.swapColours();
	} else if (toolKeys.has(key) && !view.busy) {
		app.setTool(toolKeys.get(key)!);
	}
});

document.addEventListener('keyup', (e) => {
	if (e.key === ' ') view.setSpace(false);
});
window.addEventListener('blur', () => view.setSpace(false));

// ---- Files arriving from outside ----

document.addEventListener('dragover', (e) => e.preventDefault());
document.addEventListener('drop', async (e) => {
	e.preventDefault();
	const file = e.dataTransfer?.files?.[0];
	if (!file) return;
	const bytes = new Uint8Array(await file.arrayBuffer());
	if (/\.compartment$/i.test(file.name)) {
		if (await settle()) await loadFile({ name: file.name, path: null, bytes });
		return;
	}
	// An image lands where it's dropped, as a selection you can move or resize
	const image = await imageFromBytes(bytes);
	if (!image) return;
	const box = view.el.getBoundingClientRect();
	app.pasteImage(image, app.toWorld(e.clientX - box.left, e.clientY - box.top));
});

host.onOpenFile(async (file) => {
	if (app.untouched || (await settle())) await loadFile(file);
});

host.onCloseRequest(async () => {
	if (await settle()) host.close();
});

app.view = app.initialView(app.canvas);
app.changed();
if (!localStorage.getItem('welcomed')) {
	localStorage.setItem('welcomed', '1');
	app.say('Click the notch for tools  ·  space-drag to pan');
}
host.ready();

// For the tests, and for poking at it from the console
(window as any).compartment = { app, view, chrome, commands, loadFile };
