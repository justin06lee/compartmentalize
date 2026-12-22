// <compartment-board>: the whole editor as one element. Put it in a page, or
// in another app's panel, give it a size, and it's a board you can draw on:
// the canvas, the toolbox, layers, dream boxes, undo. Its looks and its
// listeners stay inside it, and go when it's taken out of the page.
//
//   const board = document.createElement('compartment-board');
//   panel.append(board);
//   board.load(bytes, 'Architecture', '/path/to/Architecture.compartment');
//   board.host = { write: (path, bytes) => saveSomehow(path, bytes) };
//   board.addEventListener('change', () => console.log(board.dirty));

import { decodePng, encodePng } from '../core/png';
import { App, TOOL_GROUPS } from './app';
import { Chrome, Commands } from './chrome';
import { Host, OpenedFile, webHost } from './host';
import { exportImage, floatingImage } from './render';
import { CanvasView } from './view';
import css from './style.css' with { type: 'text' };

export interface BoardChange {
	name: string;
	dirty: boolean;			// changed since it was loaded or last saved
	revision: number;		// goes up with every change to the board (and down with undo)
}

const fileName = (name: string) => name.replace(/\.compartment$/i, '');
const toolKeys = new Map(TOOL_GROUPS.flat().map((t) => [t.key.toLowerCase(), t.id]));

let sheet: CSSStyleSheet | null = null;
let registered = false;

export class CompartmentBoard extends HTMLElement {
	static observedAttributes = ['appearance'];

	private built = false;
	private listening: AbortController | null = null;
	private given: Partial<Host> = {};
	private lastChange = '';
	private lastCopied = 0;

	app!: App;
	view!: CanvasView;
	chrome!: Chrome;
	commands!: Commands;

	// ---- What the app showing the board provides ----

	// Files, the clipboard and the window. Give only what you have; the
	// browser stands in for the rest.
	get host(): Host {
		return { ...webHost, ...this.given };
	}

	set host(host: Partial<Host>) {
		this.given = host ?? {};
	}

	// The board is the whole page (the Windows app): the page's keyboard and
	// title are its own. Otherwise keys count only while the board has focus.
	get page(): boolean {
		return this.hasAttribute('page');
	}

	// Inside another app: no New, Open or Save As on its menu
	get embedded(): boolean {
		return this.hasAttribute('embedded');
	}

	// ---- The board ----

	// Open a board from a .compartment file's bytes. Throws (with words worth
	// showing) if they aren't a board.
	load(bytes: Uint8Array, name = 'Untitled', path: string | null = null) {
		this.build();
		this.app.open(bytes, fileName(name), path);
	}

	// The board as a .compartment file
	bytes(): Uint8Array {
		this.build();
		return this.app.save();
	}

	// Tell the board it's been saved (to this path, under this name), when
	// the saving was done outside it
	saved(path: string | null = this.app.path, name: string = this.app.name) {
		this.app.markSaved(path, fileName(name));
	}

	get dirty(): boolean {
		return this.built && this.app.dirty;
	}

	get name(): string {
		return this.built ? this.app.name : 'Untitled';
	}

	// Unsaved work is never dropped without asking. True if it's fine to go on.
	async settle(): Promise<boolean> {
		if (!this.app.dirty) return true;
		const answer = await this.chrome.ask(`Save changes to ${this.app.name}?`, [
			{ label: "Don't Save", value: 'discard' },
			{ label: 'Cancel', value: 'cancel' },
			{ label: 'Save', value: 'save', primary: true },
		]);
		if (answer === 'discard') return true;
		if (answer === 'save') return this.save();
		return false;
	}

	async save(): Promise<boolean> {
		const app = this.app;
		if (!app.path) return this.saveAs();
		try {
			if (await this.host.write(app.path, app.save())) {
				app.markSaved(app.path, app.name);
				return true;
			}
		} catch (e) {
			// fall through to the message
		}
		app.say(this.embedded ? "That didn't save." : "That didn't save. Try Save As.");
		return false;
	}

	async saveAs(): Promise<boolean> {
		const app = this.app;
		let bytes: Uint8Array;
		try {
			bytes = app.save();
		} catch (e) {
			app.say("That didn't save.");
			return false;
		}
		const where = await this.host.saveAs(app.name + '.compartment', bytes, 'board');
		if (!where) return false;
		app.markSaved(where.path, fileName(where.name));
		return true;
	}

	// A file from outside: a board, or a picture (which becomes a new board)
	async loadFile(file: OpenedFile) {
		const app = this.app;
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

	// ---- Being an element ----

	connectedCallback() {
		this.build();
		this.listen();
		this.view.queue();
	}

	disconnectedCallback() {
		this.listening?.abort();
		this.listening = null;
		this.view.setSpace(false);
	}

	attributeChangedCallback(name: string, _was: string | null, now: string | null) {
		if (name === 'appearance' && this.built && (now === 'dark' || now === 'light') && now !== this.app.appearance) {
			this.app.setAppearance(now);
			if (this.app.untouched) this.app.newBoard();
		}
	}

	private recall(key: string): string | null {
		try {
			// (the second is where the Windows app kept these before it was an element)
			return localStorage.getItem('compartment.' + key) ?? localStorage.getItem(key);
		} catch {
			return null;
		}
	}

	private remember(key: string, value: string) {
		try {
			localStorage.setItem('compartment.' + key, value);
		} catch {
			// nowhere to keep it; it lasts as long as the page
		}
	}

	private build() {
		if (this.built) return;
		this.built = true;

		if (!registered) {
			registered = true;
			try {
				// So the notch's flared corners can ease open (a rule inside an element can't say this)
				CSS.registerProperty({ name: '--cmp-flare', syntax: '<length>', inherits: true, initialValue: '6px' });
			} catch {
				// said already, or not understood: the corners snap instead
			}
		}
		const root = this.attachShadow({ mode: 'open' });
		try {
			if (!sheet) {
				sheet = new CSSStyleSheet();
				sheet.replaceSync(css);
			}
			root.adoptedStyleSheets = [sheet];
		} catch {
			const style = document.createElement('style');
			style.textContent = css;
			root.append(style);
		}
		const canvas = document.createElement('canvas');
		canvas.id = 'canvas';
		canvas.setAttribute('aria-label', 'Canvas');
		const controls = document.createElement('div');
		controls.id = 'chrome';
		root.append(canvas, controls);
		if (!this.page) canvas.tabIndex = 0;		// so the board can hold the keyboard

		const wanted = this.getAttribute('appearance') ?? this.recall('appearance');
		const app = (this.app = new App(wanted === 'light' ? 'light' : 'dark'));
		this.view = new CanvasView(app, canvas);

		const commands: Commands = {
			save: () => void this.save(),
			// The current canvas as you see it, cropped to what's drawn on it
			exportPng: async () => {
				app.dropSelection();
				const ink = app.canvas.inkBounds();
				if (!ink) {
					app.say("There's nothing drawn here to export.");
					return;
				}
				const image = exportImage(app.canvas, ink);
				const png = encodePng({ width: image.width, height: image.height, data: image.data });
				const name = app.canvas.parent ? `${app.name} - ${app.canvas.name}` : app.name;
				await this.host.saveAs(name + '.png', png, 'png');
			},
		};
		if (!this.embedded) {
			commands.newBoard = async () => {
				if (await this.settle()) app.newBoard();
			};
			commands.open = async () => {
				if (!(await this.settle())) return;
				const file = await this.host.open();
				if (file) await this.loadFile(file);
			};
			commands.saveAs = () => void this.saveAs();
		}
		this.commands = commands;

		this.chrome = new Chrome(app, controls, commands, {
			owner: this,
			canvas,
			host: () => this.host,
			page: this.page,
			recall: (key) => this.recall(key),
			remember: (key, value) => this.remember(key, value),
		});

		app.onChange(() => this.announce());
		app.view = app.initialView(app.canvas);
		app.changed();
		if (!this.recall('welcomed')) {
			this.remember('welcomed', '1');
			app.say('Click the notch for tools  ·  space-drag to pan');
		}
	}

	// Tell whoever's showing the board that it changed
	private announce() {
		const app = this.app;
		const detail: BoardChange = { name: app.name, dirty: app.dirty, revision: app.revision };
		const key = `${detail.name}\u0000${detail.dirty}\u0000${detail.revision}`;
		if (key === this.lastChange) return;
		this.lastChange = key;
		if (this.page) this.host.setTitle(`${app.name}${app.dirty ? ' •' : ''} — Compartmentalize`, app.dirty);
		this.dispatchEvent(new CustomEvent<BoardChange>('change', { detail }));
	}

	// ---- The keyboard, and files dropped in ----

	private listen() {
		if (this.listening) return;
		const signal = (this.listening = new AbortController()).signal;
		this.chrome.attach(signal);

		// As the whole page, every key is the board's. Inside another app, only
		// the keys pressed while the board has focus.
		const keys: Document | HTMLElement = this.page ? document : this;
		keys.addEventListener('keydown', (e) => this.key(e as KeyboardEvent), { signal });
		keys.addEventListener('keyup', (e) => {
			if ((e as KeyboardEvent).key === ' ') this.view.setSpace(false);
		}, { signal });
		window.addEventListener('blur', () => this.view.setSpace(false), { signal });
		if (!this.page) {
			// A press on the board takes the keyboard (but not from a box being typed in)
			this.addEventListener('pointerdown', (e) => {
				const target = e.composedPath()[0] as HTMLElement;
				if (target.tagName !== 'INPUT') (this.shadowRoot!.getElementById('canvas') as HTMLElement).focus({ preventScroll: true });
			}, { capture: true, signal });
			this.addEventListener('focusout', () => this.view.setSpace(false), { signal });
		}

		const drops: Document | HTMLElement = this.page ? document : this;
		drops.addEventListener('dragover', (e) => e.preventDefault(), { signal });
		drops.addEventListener('drop', (e) => void this.drop(e as DragEvent), { signal });
	}

	private async drop(e: DragEvent) {
		e.preventDefault();
		const file = e.dataTransfer?.files?.[0];
		if (!file) return;
		const bytes = new Uint8Array(await file.arrayBuffer());
		if (/\.compartment$/i.test(file.name)) {
			if (this.embedded) {
				this.app.say('This board stays open here.');
				return;
			}
			if (await this.settle()) await this.loadFile({ name: file.name, path: null, bytes });
			return;
		}
		// An image lands where it's dropped, as a selection you can move or resize
		const image = await imageFromBytes(bytes);
		if (!image) return;
		const box = this.view.el.getBoundingClientRect();
		this.app.pasteImage(image, this.app.toWorld(e.clientX - box.left, e.clientY - box.top));
	}

	private copy(cut: boolean) {
		const piece = cut ? this.app.cutSelection() : this.app.copySelection();
		if (!piece) return;
		const image = floatingImage(piece);
		this.host.copyImage(encodePng({ width: image.width, height: image.height, data: image.data }));
		this.lastCopied = Date.now();
	}

	private async paste() {
		const app = this.app;
		// Our own copy, unless something newer is on the clipboard
		const png = await this.host.pasteImage();
		if (png && (!app.clipboard || !this.matchesClipboard(png))) {
			const image = await imageFromBytes(png);
			if (image) {
				app.pasteImage(image);
				return;
			}
		}
		app.paste();
	}

	private matchesClipboard(png: Uint8Array): boolean {
		const mine = this.app.clipboard;
		if (!mine) return false;
		try {
			const { bitmap } = decodePng(png);
			return bitmap.width === mine.bitmap.width && bitmap.height === mine.bitmap.height;
		} catch {
			return false;
		}
	}

	private key(e: KeyboardEvent) {
		const { app, view, chrome, commands } = this;
		const target = (e.composedPath()[0] ?? e.target) as HTMLElement;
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
			else if (key === 's') {
				stop();
				if (e.shiftKey && commands.saveAs) commands.saveAs();
				else commands.save?.();
			}
			else if (key === 'o' && commands.open) { stop(); commands.open(); }
			else if (key === 'n' && commands.newBoard) { stop(); commands.newBoard(); }
			else if (key === 'e' && e.shiftKey) { stop(); commands.exportPng?.(); }
			else if (key === 'e') { stop(); app.mergeDown(); }
			else if (key === 'j') { stop(); app.duplicateLayer(); }
			else if (key === 'a') { stop(); app.selectAll(); }
			else if (key === 'c') { stop(); this.copy(false); }
			else if (key === 'x') { stop(); this.copy(true); }
			else if (key === 'v') { stop(); void this.paste(); }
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

// Makes <compartment-board> mean this. Safe to call more than once.
export function defineCompartmentBoard(tag = 'compartment-board') {
	if (!customElements.get(tag)) customElements.define(tag, CompartmentBoard);
}

declare global {
	interface HTMLElementTagNameMap {
		'compartment-board': CompartmentBoard;
	}
}
