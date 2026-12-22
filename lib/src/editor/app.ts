// The open board and everything you can do to it. The window (view.ts) and
// the controls (chrome.ts) both talk to this and repaint when it changes.

import { Board, Canvas, MAX_SCALE, MIN_SCALE, Pixel, Portal, Rect, Sheet, View, newId } from '../core/board';
import { srgbToGeneric } from '../core/color';
import { newBitmap } from '../core/png';
import { Floating, ShapeStyle, bucketFill, floatingBounds, lift, makePortal, stamp, visibleColorAt } from '../core/raster';
import { PixelEdit, UndoStep, damage, joinSteps } from '../core/undo';

export type ToolId =
	| 'select' | 'brush' | 'eraser' | 'airbrush' | 'fill' | 'eyedropper'
	| 'line' | 'rectangle' | 'rounded' | 'ellipse' | 'zoom' | 'dream';

export const TOOL_GROUPS: { id: ToolId; name: string; key: string }[][] = [
	[
		{ id: 'select', name: 'Selection', key: 'S' },
		{ id: 'brush', name: 'Brush', key: 'B' },
		{ id: 'eraser', name: 'Eraser', key: 'E' },
		{ id: 'airbrush', name: 'Airbrush', key: 'A' },
		{ id: 'fill', name: 'Fill', key: 'G' },
		{ id: 'eyedropper', name: 'Eyedropper', key: 'I' },
	],
	[
		{ id: 'line', name: 'Line', key: 'L' },
		{ id: 'rectangle', name: 'Rectangle', key: 'R' },
		{ id: 'rounded', name: 'Rounded Rectangle', key: 'U' },
		{ id: 'ellipse', name: 'Ellipse', key: 'O' },
	],
	[
		{ id: 'zoom', name: 'Zoom', key: 'Z' },
		{ id: 'dream', name: 'Dream', key: 'D' },
	],
];

// The Mac's sixteen swatches (sRGB)
export const SWATCHES: [number, number, number][] = [
	[0, 0, 0], [0.33, 0.33, 0.35], [0.62, 0.62, 0.64], [1, 1, 1],
	[0.55, 0.36, 0.22], [1.0, 0.23, 0.19], [1.0, 0.58, 0.0], [1.0, 0.8, 0.0],
	[0.2, 0.78, 0.35], [0.0, 0.78, 0.75], [0.2, 0.68, 0.9], [0.0, 0.48, 1.0],
	[0.35, 0.34, 0.84], [0.69, 0.32, 0.87], [1.0, 0.18, 0.33], [0.098, 0.098, 0.11],
].map(([r, g, b]) => [Math.round(r * 255), Math.round(g * 255), Math.round(b * 255)]);

export type Appearance = 'dark' | 'light';

export interface Transition {
	parent: Canvas;
	child: Canvas;
	portal: Portal;
	parentView: View;		// where the parent is (entering) or ends up (leaving)
	childView: View;
	entering: boolean;
	start: number;
	duration: number;
	done: () => void;
}

// A selection in hand: a piece lifted off a layer (or pasted in), with the
// edit that will put it down
export interface Selection {
	piece: Floating;
	edit: PixelEdit;
	pasted: boolean;
}

type Listener = () => void;

export class App {
	board: Board;
	canvas: Canvas;
	view: View = { cx: 0, cy: 0, scale: 1 };
	viewport = { w: 1200, h: 800 };		// the window's drawing area, CSS pixels
	name = 'Untitled';
	path: string | null = null;
	appearance: Appearance = 'dark';

	tool: ToolId = 'brush';
	ink: Pixel = [255, 255, 255, 255];		// Generic RGB, like the pixels
	back: Pixel = [0, 0, 0, 255];
	widthDisplay = 3;						// 1 to 10, as the Mac's stroke menu
	shapeStyle: ShapeStyle = 'outline';
	selection: Selection | null = null;
	hovered: Portal | null = null;
	transition: Transition | null = null;
	clipboard: Floating | null = null;
	toast: { text: string; at: number } | null = null;

	private listeners = new Set<Listener>();
	private repaints = new Set<Listener>();
	private savedMarker = 0;
	private edits = 0;		// goes up with every change, back down with undo

	constructor(appearance: Appearance = 'dark') {
		this.appearance = appearance;
		this.board = Board.blank(this.paperFor(appearance));
		this.canvas = this.board.root;
		this.useAppearanceColours();
	}

	// ---- Telling the window ----

	onChange(fn: Listener) { this.listeners.add(fn); }
	onRepaint(fn: Listener) { this.repaints.add(fn); }
	changed() { for (const fn of this.listeners) fn(); this.repaint(); }
	repaint() { for (const fn of this.repaints) fn(); }

	say(text: string) {
		this.toast = { text, at: Date.now() };
		this.changed();
	}

	// ---- Colours and widths ----

	paperFor(appearance: Appearance): Pixel {
		return appearance === 'dark' ? [0, 0, 0, 255] : [255, 255, 255, 255];
	}

	private useAppearanceColours() {
		const dark = this.appearance === 'dark';
		this.ink = dark ? [255, 255, 255, 255] : [0, 0, 0, 255];
		this.back = dark ? [0, 0, 0, 255] : [255, 255, 255, 255];
	}

	setAppearance(appearance: Appearance) {
		this.appearance = appearance;
		this.changed();
	}

	// The brush's width in pixels: 1, 2, 4, 6 … as on the Mac
	get width(): number {
		return Math.max(1, 2 * this.widthDisplay - 2);
	}

	setInkFromSrgb(r: number, g: number, b: number, which: 'ink' | 'back' = 'ink') {
		const [gr, gg, gb] = srgbToGeneric.one(r, g, b);
		if (which === 'ink') this.ink = [gr, gg, gb, 255];
		else this.back = [gr, gg, gb, 255];
		this.changed();
	}

	swapColours() {
		[this.ink, this.back] = [this.back, this.ink];
		this.changed();
	}

	setTool(tool: ToolId) {
		if (this.tool === tool) return;
		this.dropSelection();
		this.tool = tool;
		this.hovered = null;
		this.changed();
	}

	// ---- The board ----

	// Goes up with every change to the board, and back down with undo
	get revision(): number {
		return this.edits;
	}

	get dirty(): boolean {
		return this.edits !== this.savedMarker;
	}

	// Nothing drawn anywhere and never saved: a new window's blank board
	get untouched(): boolean {
		return !this.path && !this.dirty && this.board.root.portals.length === 0 && this.board.root.inkBounds() === null;
	}

	markSaved(path: string | null, name: string) {
		this.path = path;
		this.name = name;
		this.savedMarker = this.edits;
		this.changed();
	}

	newBoard() {
		this.selection = null;
		this.board = Board.blank(this.paperFor(this.appearance));
		this.canvas = this.board.root;
		this.name = 'Untitled';
		this.path = null;
		this.edits = this.savedMarker = 0;
		this.useAppearanceColours();
		this.view = this.initialView(this.canvas);
		this.changed();
	}

	open(bytes: Uint8Array, name: string, path: string | null) {
		const board = Board.read(bytes);		// throws with words for the user
		this.selection = null;
		this.transition = null;
		this.board = board;
		this.canvas = board.root;
		this.name = name;
		this.path = path;
		this.edits = this.savedMarker = 0;
		// Ink that shows on this board's paper
		const c = this.canvas.color;
		const light = c[0] * 0.3 + c[1] * 0.59 + c[2] * 0.11 > 127;
		this.ink = light ? [0, 0, 0, 255] : [255, 255, 255, 255];
		this.back = [c[0], c[1], c[2], 255];
		this.view = this.initialView(this.canvas);
		this.changed();
	}

	// A plain image becomes the corner of a fresh infinite canvas
	openImage(bitmap: { width: number; height: number; data: Uint8ClampedArray }, name: string) {
		const generic = newBitmap(bitmap.width, bitmap.height);
		srgbToGeneric.run(bitmap.data, generic.data, bitmap.width * bitmap.height);
		const paper = this.paperFor(this.appearance);
		const canvas = new Canvas({ x: 0, y: 0, w: bitmap.width, h: bitmap.height }, paper);
		const d = canvas.sheets[0].bitmap.data;
		// Over the paper, as the Mac does
		for (let i = 0; i < d.length; i += 4) {
			const a = generic.data[i + 3] / 255;
			d[i] = Math.round(generic.data[i] * a + paper[0] * (1 - a));
			d[i + 1] = Math.round(generic.data[i + 1] * a + paper[1] * (1 - a));
			d[i + 2] = Math.round(generic.data[i + 2] * a + paper[2] * (1 - a));
			d[i + 3] = 255;
		}
		this.selection = null;
		this.board = new Board(canvas);
		this.canvas = canvas;
		this.name = name.replace(/\.[^.]+$/, '');
		this.path = null;
		this.edits = 1;
		this.savedMarker = 0;
		this.view = this.initialView(canvas);
		this.changed();
	}

	save(): Uint8Array {
		this.dropSelection();
		this.canvas.view = { ...this.view };
		return this.board.write();
	}

	// ---- Looking around ----

	fit(r: Rect): View {
		const scale = Math.min(this.viewport.w / Math.max(1, r.w), this.viewport.h / Math.max(1, r.h));
		return { cx: r.x + r.w / 2, cy: r.y + r.h / 2, scale: Math.min(MAX_SCALE, Math.max(MIN_SCALE, scale)) };
	}

	initialView(canvas: Canvas): View {
		if (canvas.view) return { ...canvas.view };
		// Top-left of the bitmap in the top-left of the window, unless it's an
		// image too big to see, which gets fitted
		const f = canvas.frame;
		if (canvas.portal) return this.fit(canvas.portal.home);
		// (a blank board is just paper: nothing to fit)
		if ((f.w > this.viewport.w || f.h > this.viewport.h) && canvas.inkBounds()) {
			const v = this.fit({ x: f.x - 24, y: f.y - 24, w: f.w + 48, h: f.h + 48 });
			v.scale = Math.min(1, v.scale);
			return v;
		}
		return { cx: f.x + this.viewport.w / 2, cy: f.y + this.viewport.h / 2, scale: 1 };
	}

	toWorld(sx: number, sy: number, view: View = this.view): { x: number; y: number } {
		return {
			x: view.cx + (sx - this.viewport.w / 2) / view.scale,
			y: view.cy + (sy - this.viewport.h / 2) / view.scale,
		};
	}

	toScreen(wx: number, wy: number, view: View = this.view): { x: number; y: number } {
		return {
			x: (wx - view.cx) * view.scale + this.viewport.w / 2,
			y: (wy - view.cy) * view.scale + this.viewport.h / 2,
		};
	}

	panBy(dx: number, dy: number) {
		this.view.cx -= dx / this.view.scale;
		this.view.cy -= dy / this.view.scale;
		this.repaint();
	}

	// Zoom keeping the world point under (sx, sy) where it is
	zoomTo(scale: number, sx = this.viewport.w / 2, sy = this.viewport.h / 2) {
		scale = Math.min(MAX_SCALE, Math.max(MIN_SCALE, scale));
		const before = this.toWorld(sx, sy);
		this.view.scale = scale;
		const after = this.toWorld(sx, sy);
		this.view.cx += before.x - after.x;
		this.view.cy += before.y - after.y;
		this.changed();
	}

	zoomStep(direction: 1 | -1, sx?: number, sy?: number) {
		const steps = [0.05, 0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64];
		const s = this.view.scale;
		const next = direction > 0 ? steps.find((v) => v > s * 1.001) : [...steps].reverse().find((v) => v < s * 0.999);
		if (next) this.zoomTo(next, sx, sy);
	}

	// ---- Undo ----

	push(step: UndoStep | null, canvas: Canvas = this.canvas) {
		if (!step) return;
		canvas.undo.push(step);
		this.edits++;
		this.changed();
	}

	undo() {
		if (this.transition) return;
		if (this.selection) {
			this.cancelSelection();
			return;
		}
		const step = this.canvas.undo.undo();
		if (!step) return;
		this.edits--;
		this.changed();
	}

	redo() {
		if (this.transition) return;
		this.dropSelection();
		const step = this.canvas.undo.redo();
		if (!step) return;
		this.edits++;
		this.changed();
	}

	// ---- Tools that act at a point ----

	activeSheetOrSay(): Sheet | null {
		const sheet = this.canvas.activeSheet;
		if (!sheet.visible) {
			this.say(`${sheet.name || 'This layer'} is hidden. Show it to draw on it.`);
			return null;
		}
		return sheet;
	}

	fillAt(wx: number, wy: number, color: Pixel) {
		if (!this.activeSheetOrSay()) return;
		const canvas = this.canvas;
		const result = bucketFill(canvas, wx, wy, color);
		if (result.kind === 'nothing') return;
		const pixels = result.edit.step('Fill');
		if (result.kind === 'shape') {
			this.push(pixels);
			return;
		}
		const was = result.was, now = canvas.color;
		const paper = canvas.sheets[0];
		const recolour: UndoStep = {
			name: 'Canvas Colour',
			undo: () => { canvas.color = was; paper.rev++; damage.report(paper, canvas.frame); },
			redo: () => { canvas.color = now; paper.rev++; damage.report(paper, canvas.frame); },
		};
		this.push(joinSteps('Canvas Colour', [pixels, recolour]));
	}

	pickAt(wx: number, wy: number, which: 'ink' | 'back' = 'ink') {
		const c = visibleColorAt(this.canvas, wx, wy);
		if (which === 'ink') this.ink = c;
		else this.back = c;
		this.changed();
	}

	// The Dream tool: click a box to dive in, a closed shape to make it a box
	dreamAt(wx: number, wy: number, removing: boolean) {
		const canvas = this.canvas;
		const existing = canvas.portalAt(wx, wy);
		if (existing) {
			if (removing) this.unmakePortal(existing);
			else this.enter(existing);
			return;
		}
		if (removing) return;
		const made = makePortal(canvas, wx, wy, this.viewport);
		if (typeof made === 'string') {
			this.say(made);
			return;
		}
		made.name = canvas.nextPortalName();
		canvas.addPortal(made);
		this.push({
			name: 'Dream Box',
			undo: () => canvas.removePortal(made),
			redo: () => canvas.addPortal(made),
		});
		this.say(`${made.name} is dreaming. Click it again to dive in.`);
	}

	unmakePortal(p: Portal, deleted = false) {
		const canvas = this.canvas;
		const index = canvas.portals.indexOf(p);
		if (index < 0) return;
		canvas.removePortal(p);
		if (this.hovered === p) this.hovered = null;
		this.push({
			name: deleted ? 'Delete Box' : 'Dream Box',
			undo: () => canvas.portals.splice(Math.min(index, canvas.portals.length), 0, p),
			redo: () => canvas.removePortal(p),
		});
		this.say(deleted ? `${p.name} deleted (Ctrl+Z to undo)` : `${p.name} is a plain shape again (Ctrl+Z to undo)`);
	}

	renamePortal(p: Portal, name: string) {
		name = name.replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, 64);
		if (!name || name === p.name) return;
		const was = p.name;
		p.name = name;
		this.push({ name: 'Rename', undo: () => { p.name = was; }, redo: () => { p.name = name; } }, p.child?.parent ?? this.canvas);
	}

	// ---- Diving in and coming back ----

	enter(p: Portal) {
		if (this.transition) return;
		this.dropSelection();
		const parent = this.canvas;
		parent.view = { ...this.view };
		const created = !p.child;
		const child = parent.canvasInside(p, this.paperFor(this.appearance));
		if (created) this.edits++;		// the box has an inside now, which a save should keep
		const childView = this.fit(p.home);
		this.hovered = null;
		this.transition = {
			parent, child, portal: p, parentView: { ...this.view }, childView, entering: true,
			start: performance.now(), duration: 620,
			done: () => this.show(child, childView),
		};
		this.changed();
	}

	goUp() {
		if (this.transition) return;
		const child = this.canvas, parent = child.parent, p = child.portal;
		if (!parent || !p) return;
		this.dropSelection();
		child.view = { ...this.view };
		const b = p.bounds;
		const parentView = parent.view ? { ...parent.view } : this.fit({ x: b.x - b.w, y: b.y - b.h, w: b.w * 3, h: b.h * 3 });
		this.transition = {
			parent, child, portal: p, parentView, childView: { ...this.view }, entering: false,
			start: performance.now(), duration: 620,
			done: () => this.show(parent, parentView),
		};
		this.changed();
	}

	jumpTo(target: Canvas) {
		if (this.transition || target === this.canvas) return;
		if (target === this.canvas.parent) {
			this.goUp();
			return;
		}
		this.dropSelection();
		this.canvas.view = { ...this.view };
		this.show(target, this.initialView(target));
	}

	show(canvas: Canvas, view: View) {
		this.transition = null;
		this.canvas = canvas;
		this.view = { ...view };
		this.hovered = null;
		this.changed();
	}

	// ---- Layers ----

	private layerStep(name: string, change: () => void, back: () => void) {
		change();
		this.push({ name, undo: back, redo: change });
	}

	addLayer() {
		this.dropSelection();
		const c = this.canvas;
		const number = c.nextLayerNumber;
		const sheet = new Sheet(newId(), c.nextLayerName(), newBitmap(c.frame.w, c.frame.h));
		const index = c.active + 1, was = c.active;
		// The canvas may have grown by the time this is redone
		const fit = () => {
			if (sheet.bitmap.width !== c.frame.w || sheet.bitmap.height !== c.frame.h) sheet.bitmap = newBitmap(c.frame.w, c.frame.h);
		};
		this.layerStep('New Layer',
			() => { fit(); c.sheets.splice(index, 0, sheet); c.active = index; c.nextLayerNumber = number + 1; },
			() => { c.sheets.splice(c.sheets.indexOf(sheet), 1); c.active = Math.min(was, c.sheets.length - 1); c.nextLayerNumber = number; });
	}

	deleteLayer(index = this.canvas.active) {
		const c = this.canvas;
		if (index <= 0 || index >= c.sheets.length) {
			this.say("The Background can't be deleted.");
			return;
		}
		this.dropSelection();
		const sheet = c.sheets[index], was = c.active;
		// Kept as it was when it left; a canvas that has grown since needs it grown too
		const frame = { ...c.frame };
		this.layerStep('Delete Layer',
			() => { c.sheets.splice(c.sheets.indexOf(sheet), 1); c.active = Math.max(0, was >= index ? was - 1 : was); },
			() => { refit(c, sheet, frame); c.sheets.splice(Math.min(index, c.sheets.length), 0, sheet); c.active = was; });
	}

	duplicateLayer(index = this.canvas.active) {
		const c = this.canvas, source = c.sheets[index];
		if (!source) return;
		this.dropSelection();
		const copy = new Sheet(newId(), `${source.name} copy`, { ...source.bitmap, data: source.bitmap.data.slice() });
		copy.visible = source.visible;
		if (index === 0) {
			// A copy of the paper is just its drawing: what's still paper is clear
			const d = copy.bitmap.data, [r, g, b] = c.color;
			for (let i = 0; i < d.length; i += 4)
				if (d[i] === r && d[i + 1] === g && d[i + 2] === b && d[i + 3] === 255) d[i] = d[i + 1] = d[i + 2] = d[i + 3] = 0;
		}
		const was = c.active, frame = { ...c.frame };
		this.layerStep('Duplicate Layer',
			() => { refit(c, copy, frame); c.sheets.splice(index + 1, 0, copy); c.active = index + 1; },
			() => { c.sheets.splice(c.sheets.indexOf(copy), 1); c.active = was; });
	}

	// The chosen layer goes down onto the one below it
	mergeDown(index = this.canvas.active) {
		const c = this.canvas;
		if (index <= 0 || index >= c.sheets.length) return;
		this.dropSelection();
		const upper = c.sheets[index], lower = c.sheets[index - 1];
		const edit = new PixelEdit(c, lower);
		edit.touch(c.frame);
		const s = upper.bitmap.data, d = lower.bitmap.data;
		for (let i = 0; i < d.length; i += 4) {
			const a = s[i + 3];
			if (a === 0) continue;
			if (a === 255) {
				d[i] = s[i]; d[i + 1] = s[i + 1]; d[i + 2] = s[i + 2]; d[i + 3] = 255;
				continue;
			}
			const k = a / 255, under = d[i + 3] / 255, out = k + under * (1 - k);
			d[i] = Math.round((s[i] * k + d[i] * under * (1 - k)) / out);
			d[i + 1] = Math.round((s[i + 1] * k + d[i + 1] * under * (1 - k)) / out);
			d[i + 2] = Math.round((s[i + 2] * k + d[i + 2] * under * (1 - k)) / out);
			d[i + 3] = Math.round(out * 255);
		}
		const pixels = edit.step('Merge Down');
		const was = c.active, frame = { ...c.frame };
		const remove: UndoStep = {
			name: 'Merge Down',
			redo: () => { c.sheets.splice(c.sheets.indexOf(upper), 1); c.active = index - 1; },
			undo: () => { refit(c, upper, frame); c.sheets.splice(Math.min(index, c.sheets.length), 0, upper); c.active = was; },
		};
		remove.redo();
		// Undone in reverse: the layer comes back, then the one below loses what it took
		this.push(joinSteps('Merge Down', [pixels, remove]));
	}

	setActiveLayer(index: number) {
		if (index < 0 || index >= this.canvas.sheets.length || index === this.canvas.active) return;
		this.dropSelection();
		this.canvas.active = index;
		this.changed();
	}

	toggleLayer(index: number) {
		const sheet = this.canvas.sheets[index];
		if (!sheet) return;
		this.dropSelection();
		this.layerStep(sheet.visible ? 'Hide Layer' : 'Show Layer',
			() => { sheet.visible = !sheet.visible; },
			() => { sheet.visible = !sheet.visible; });
	}

	renameLayer(index: number, name: string) {
		const sheet = this.canvas.sheets[index];
		name = name.replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, 64);
		if (!sheet || !name || name === sheet.name) return;
		const was = sheet.name;
		this.layerStep('Rename Layer', () => { sheet.name = name; }, () => { sheet.name = was; });
	}

	moveLayer(index: number, by: 1 | -1) {
		const c = this.canvas, to = index + by;
		if (index <= 0 || to <= 0 || to >= c.sheets.length) return;
		this.dropSelection();
		const swap = () => {
			const activeSheet = c.activeSheet;
			[c.sheets[index], c.sheets[to]] = [c.sheets[to], c.sheets[index]];
			c.active = c.sheets.indexOf(activeSheet);
		};
		this.layerStep(by > 0 ? 'Move Layer Up' : 'Move Layer Down', swap, swap);
	}

	// ---- Selections ----

	// Take a rectangle of the active layer in hand
	select(r: Rect): boolean {
		this.dropSelection();
		const sheet = this.activeSheetOrSay();
		if (!sheet) return false;
		const edit = new PixelEdit(this.canvas, sheet);
		const piece = lift(edit, r);
		if (!piece) return false;
		// Shrink to what was actually taken, so the outline hugs the drawing
		const tight = trim(piece);
		this.selection = { piece: tight, edit, pasted: false };
		edit.flush();
		this.changed();
		return true;
	}

	selectAll() {
		const ink = this.canvas.inkBounds();
		if (!ink) return;
		if (this.tool !== 'select') this.tool = 'select';
		this.select(ink);
	}

	// Put the selection down where it is
	dropSelection() {
		const s = this.selection;
		if (!s) return;
		this.selection = null;
		stamp(s.edit, s.piece);
		const step = s.edit.step(s.pasted ? 'Paste' : 'Move');
		if (step) {
			s.edit.canvas.undo.push(step);
			this.edits++;
		}
		this.changed();
	}

	// Let go of it as if it had never been picked up (pasted: it just goes)
	cancelSelection() {
		const s = this.selection;
		if (!s) return;
		this.selection = null;
		s.edit.revert();
		this.changed();
	}

	deleteSelection(name = 'Delete') {
		const s = this.selection;
		if (!s) return;
		this.selection = null;
		const b = floatingBounds(s.piece);
		const pixels = s.edit.step(name);
		// A selection that covered a whole box takes the box with it
		const canvas = s.edit.canvas;
		const gone = s.pasted || s.piece.rotation ? [] : canvas.portals.filter((p) =>
			p.bounds.x >= b.x && p.bounds.y >= b.y && p.bounds.x + p.bounds.w <= b.x + b.w && p.bounds.y + p.bounds.h <= b.y + b.h);
		const boxes: UndoStep | null = gone.length ? {
			name,
			undo: () => { for (const p of gone) canvas.addPortal(p); },
			redo: () => { for (const p of gone) canvas.removePortal(p); },
		} : null;
		boxes?.redo();
		const step = joinSteps(name, [pixels, boxes]);
		if (step) {
			canvas.undo.push(step);
			this.edits++;
		}
		this.changed();
	}

	copySelection(): Floating | null {
		const s = this.selection;
		if (!s) return null;
		this.clipboard = { ...s.piece, bitmap: { ...s.piece.bitmap, data: s.piece.bitmap.data.slice() } };
		return this.clipboard;
	}

	cutSelection(): Floating | null {
		const copy = this.copySelection();
		if (copy) this.deleteSelection('Cut');
		return copy;
	}

	// Bring a piece in as a selection in the middle of the view (or where it
	// came from, when that's on screen)
	paste(piece: Floating | null = this.clipboard, at?: { x: number; y: number }) {
		if (!piece) return;
		this.dropSelection();
		const sheet = this.activeSheetOrSay();
		if (!sheet) return;
		if (this.tool !== 'select') this.tool = 'select';
		const copy: Floating = { ...piece, bitmap: { ...piece.bitmap, data: piece.bitmap.data.slice() } };
		const centre = at ?? { x: this.view.cx, y: this.view.cy };
		const topLeft = this.toWorld(0, 0), bottomRight = this.toWorld(this.viewport.w, this.viewport.h);
		const visible = piece.x + piece.w > topLeft.x && piece.x < bottomRight.x && piece.y + piece.h > topLeft.y && piece.y < bottomRight.y;
		if (at || !visible) {
			copy.x = Math.round(centre.x - copy.w / 2);
			copy.y = Math.round(centre.y - copy.h / 2);
		} else {
			copy.x += 16;
			copy.y += 16;
		}
		this.selection = { piece: copy, edit: new PixelEdit(this.canvas, sheet), pasted: true };
		this.changed();
	}

	pasteImage(bitmap: { width: number; height: number; data: Uint8ClampedArray }, at?: { x: number; y: number }) {
		const generic = newBitmap(bitmap.width, bitmap.height);
		srgbToGeneric.run(bitmap.data, generic.data, bitmap.width * bitmap.height);
		this.paste({ bitmap: generic, x: 0, y: 0, w: bitmap.width, h: bitmap.height, rotation: 0 }, at ?? { x: this.view.cx, y: this.view.cy });
	}
}

// A layer that sat out a while comes back the size the canvas is now
function refit(c: Canvas, sheet: Sheet, frame: Rect) {
	const f = c.frame;
	if (sheet.bitmap.width === f.w && sheet.bitmap.height === f.h && frame.x === f.x && frame.y === f.y) return;
	const grown = newBitmap(f.w, f.h);
	const dx = frame.x - f.x, dy = frame.y - f.y, row = frame.w * 4;
	for (let y = 0; y < frame.h; y++)
		grown.data.set(sheet.bitmap.data.subarray(y * row, y * row + row), ((y + dy) * f.w + dx) * 4);
	sheet.bitmap = grown;
	frame.x = f.x; frame.y = f.y; frame.w = f.w; frame.h = f.h;
	sheet.rev++;
}

// A lifted piece without its empty margins
function trim(piece: Floating): Floating {
	const { width: w, height: h, data } = piece.bitmap;
	let x0 = w, y0 = h, x1 = -1, y1 = -1;
	for (let y = 0; y < h; y++)
		for (let x = 0; x < w; x++)
			if (data[(y * w + x) * 4 + 3]) {
				if (x < x0) x0 = x;
				if (x > x1) x1 = x;
				if (y < y0) y0 = y;
				if (y > y1) y1 = y;
			}
	if (x1 < 0 || (x0 === 0 && y0 === 0 && x1 === w - 1 && y1 === h - 1)) return piece;
	const tw = x1 - x0 + 1, th = y1 - y0 + 1;
	const out = newBitmap(tw, th);
	for (let y = 0; y < th; y++)
		out.data.set(data.subarray(((y + y0) * w + x0) * 4, ((y + y0) * w + x0 + tw) * 4), y * tw * 4);
	return { bitmap: out, x: piece.x + x0, y: piece.y + y0, w: tw, h: th, rotation: 0 };
}
