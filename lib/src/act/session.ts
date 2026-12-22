// A board in an agent's hands: open one (or start one), look at it, draw on
// it in plain steps, go into its boxes, save it. No window, no mouse.
// Everything drawn can be undone, and places are canvas pixels (x right, y
// down), the same numbers the outline and the pictures give.

import { Board, Canvas, Pixel, Portal, Rect, Sheet, newId } from '../core/board';
import { newBitmap } from '../core/png';
import { srgbToGeneric } from '../core/color';
import { Painter, bucketFill, makePortal } from '../core/raster';
import { PixelEdit, UndoStep, joinSteps } from '../core/undo';
import { eachDot, textSize } from '../see/font';
import { BoardOutline, OutlineOptions, canvasAt, legibleScale, outline, outlineText, pathOf, survey } from '../see/outline';
import { Pack, PackOptions, boxMarks, pack } from '../see/pack';
import { Fit, Picture, contentBounds, picture } from '../see/picture';

export type Point = [number, number];
export type Box = [number, number, number, number];		// x, y, w, h

// A colour as a screen has it: "#rrggbb", or "ink" (what shows on this
// canvas's paper: white on dark, black on light) or "paper"
export type Color = string;

export type Step =
	| { do: 'line'; from: Point; to: Point; color?: Color; width?: number }
	| { do: 'arrow'; from: Point; to: Point; color?: Color; width?: number }
	| { do: 'path'; points: Point[]; color?: Color; width?: number }
	| { do: 'rect'; at: Box; color?: Color; width?: number; fill?: Color; round?: number }
	| { do: 'ellipse'; at: Box; color?: Color; width?: number; fill?: Color }
	| { do: 'text'; at: Point; text: string; size?: number; color?: Color }
	| { do: 'fill'; at: Point; color: Color }
	| { do: 'erase'; at: Box }
	// A dream box. With a rectangle: draws it, writes the label in it, and
	// makes it a box. With a point: the closed shape round the point becomes one.
	| { do: 'box'; at: Box | Point; name?: string; label?: string; color?: Color; width?: number }
	| { do: 'rename'; box: string; name: string }
	| { do: 'enter'; box: string }
	| { do: 'leave' }
	| { do: 'goto'; path: string }
	| { do: 'layer'; name?: string }
	| { do: 'undo' }
	| { do: 'redo' };

export interface StepResult {
	ok: boolean;
	said: string;
}

export interface LookOptions {
	at?: Rect;						// a rectangle of the canvas; all of its drawing otherwise
	scale?: number | 'legible';		// default: full size for a rectangle, small but readable for a whole canvas
	fit?: Fit;
	marks?: boolean;				// outline and name the boxes (default true)
}

const VIEWPORT = { w: 1440, h: 900 };

export class Session {
	board: Board;
	canvas: Canvas;

	constructor(board: Board) {
		this.board = board;
		this.canvas = board.root;
	}

	static open(bytes: Uint8Array): Session {
		return new Session(Board.read(bytes));
	}

	static blank(paper: 'dark' | 'light' = 'dark'): Session {
		return new Session(Board.blank(paper === 'dark' ? [0, 0, 0, 255] : [255, 255, 255, 255]));
	}

	save(): Uint8Array {
		return this.board.write();
	}

	// ---- Looking ----

	get path(): string[] {
		return pathOf(this.canvas);
	}

	get where(): string {
		return this.path.join(' / ') || 'the top canvas';
	}

	outline(options?: OutlineOptions): BoardOutline {
		return outline(this.board, options);
	}

	outlineText(title?: string, options?: OutlineOptions): string {
		return outlineText(outline(this.board, options), title);
	}

	pack(options?: PackOptions): Pack {
		return pack(this.board, options);
	}

	// A picture of the canvas you're on, or of a rectangle of it. Null when
	// there's nothing drawn to show.
	look(options: LookOptions = {}): Picture | null {
		const region = options.at ?? contentBounds(this.board, this.canvas);
		if (!region) return null;
		const most = options.scale === 'legible' || (options.scale === undefined && !options.at)
			? legibleScale(survey(this.board, this.canvas).pen)
			: (options.scale as number | undefined) ?? 1;
		return picture(this.board, this.canvas, region, {
			fit: options.fit,
			scale: most,
			marks: options.marks === false ? undefined : boxMarks(this.board, this.path),
		});
	}

	// ---- Getting about ----

	goto(path: string | string[]): string | null {
		const found = canvasAt(this.board, path);
		if (typeof found === 'string') return found;
		this.canvas = found;
		return null;
	}

	private boxNamed(name: string): Portal | string {
		const wanted = name.trim().toLowerCase();
		const box = this.canvas.portals.find((p) => p.name.toLowerCase() === wanted) ?? this.canvas.portals.find((p) => p.id.toLowerCase() === wanted);
		if (box) return box;
		const names = this.canvas.portals.map((p) => `"${p.name}"`).join(', ');
		return `There's no box called "${name}" on ${this.where}. ${names ? 'Its boxes: ' + names + '.' : 'It has no boxes.'}`;
	}

	// ---- Drawing ----

	get dark(): boolean {
		const [r, g, b] = this.canvas.color;
		return r * 0.3 + g * 0.6 + b * 0.1 < 128;
	}

	private color(color: Color | undefined, fallback: 'ink' | 'paper' = 'ink'): Pixel | string {
		const c = (color ?? fallback).trim().toLowerCase();
		if (c === 'ink') return this.dark ? [255, 255, 255, 255] : [0, 0, 0, 255];
		if (c === 'paper') return [...this.canvas.color] as Pixel;
		const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/.exec(c) ?? /^#?([0-9a-f])([0-9a-f])([0-9a-f])$/.exec(c);
		if (!m) return `"${color}" isn't a colour. Use "#rrggbb", "ink" or "paper".`;
		const [r, g, b] = m.slice(1, 4).map((h) => parseInt(h.length === 1 ? h + h : h, 16));
		const [gr, gg, gb] = srgbToGeneric.one(r, g, b);
		return [gr, gg, gb, 255];
	}

	// Do a list of steps, in order. Stops at the first that can't be done;
	// what was done before it stays (and can be undone).
	act(steps: Step[]): StepResult[] {
		const results: StepResult[] = [];
		for (const step of steps) {
			let said: string;
			let ok = true;
			try {
				const result = this.one(step);
				if (result.startsWith('!')) {
					ok = false;
					said = result.slice(1);
				} else said = result;
			} catch (e) {
				ok = false;
				said = (e as Error).message;
			}
			results.push({ ok, said });
			if (!ok) break;
		}
		return results;
	}

	private push(step: UndoStep | null) {
		if (step) this.canvas.undo.push(step);
	}

	private paint(name: string, color: Pixel, draw: (p: Painter) => void) {
		const edit = new PixelEdit(this.canvas, this.canvas.activeSheet);
		draw(new Painter(edit, color));
		this.push(edit.step(name));
	}

	private one(step: Step): string {
		const num = (v: unknown, what: string, min = -1e7, max = 1e7): number => {
			if (typeof v !== 'number' || !Number.isFinite(v) || v < min || v > max) throw new Error(`${what} has to be a number${min > -1e7 ? ` from ${min} to ${max}` : ''}, not ${JSON.stringify(v)}.`);
			return Math.round(v);
		};
		const point = (v: unknown, what: string): Point => {
			if (!Array.isArray(v) || v.length !== 2) throw new Error(`${what} has to be [x, y], not ${JSON.stringify(v)}.`);
			return [num(v[0], what), num(v[1], what)];
		};
		const box = (v: unknown, what: string): Box => {
			if (!Array.isArray(v) || v.length !== 4) throw new Error(`${what} has to be [x, y, w, h], not ${JSON.stringify(v)}.`);
			return [num(v[0], what), num(v[1], what), num(v[2], what, 1, 16384), num(v[3], what, 1, 16384)];
		};
		const width = (v: unknown) => (v === undefined ? 4 : num(v, 'width', 1, 200));
		const need = (c: Pixel | string): Pixel => {
			if (typeof c === 'string') throw new Error(c);
			return c;
		};

		switch (step.do) {
			case 'line':
			case 'arrow': {
				const from = point(step.from, 'from'), to = point(step.to, 'to');
				const w = width(step.width);
				this.paint(step.do === 'arrow' ? 'Arrow' : 'Line', need(this.color(step.color)), (p) => {
					p.line(from[0], from[1], to[0], to[1], w);
					if (step.do === 'arrow') {
						const angle = Math.atan2(to[1] - from[1], to[0] - from[0]);
						const head = Math.max(10, w * 4);
						for (const side of [-1, 1]) {
							const a = angle + Math.PI + side * 0.45;
							p.line(to[0], to[1], to[0] + Math.cos(a) * head, to[1] + Math.sin(a) * head, w);
						}
					}
				});
				return `${step.do === 'arrow' ? 'Arrow' : 'Line'} from (${from}) to (${to}).`;
			}
			case 'path': {
				if (!Array.isArray(step.points) || step.points.length < 2) throw new Error('points has to be a list of at least two [x, y].');
				const points = step.points.map((p, i) => point(p, `points[${i}]`));
				const w = width(step.width);
				this.paint('Line', need(this.color(step.color)), (p) => {
					for (let i = 1; i < points.length; i++) p.line(points[i - 1][0], points[i - 1][1], points[i][0], points[i][1], w);
				});
				return `Line through ${points.length} points.`;
			}
			case 'rect':
			case 'ellipse': {
				const [x, y, w, h] = box(step.at, 'at');
				const ink = need(this.color(step.color));
				const fill = step.fill === undefined ? null : need(this.color(step.fill));
				const t = width(step.width);
				this.paint(step.do === 'rect' ? 'Rectangle' : 'Ellipse', ink, (p) => {
					if (step.do === 'rect') p.box(x, y, x + w - 1, y + h - 1, t, fill ? 'both' : 'outline', fill ?? ink, step.round === undefined ? 0 : num(step.round, 'round', 0, 2000));
					else p.ellipse(x, y, x + w - 1, y + h - 1, t, fill ? 'both' : 'outline', fill ?? ink);
				});
				return `${step.do === 'rect' ? 'Rectangle' : 'Ellipse'} ${w}×${h} at (${x}, ${y}).`;
			}
			case 'text': {
				const [x, y] = point(step.at, 'at');
				if (typeof step.text !== 'string' || !step.text) throw new Error('text has to be some writing.');
				const size = step.size === undefined ? 3 : num(step.size, 'size', 1, 40);
				const got = textSize(step.text, size);
				this.paint('Text', need(this.color(step.color)), (p) => eachDot(step.text, x, y, size, (dx, dy, side) => p.rect(dx, dy, side, side)));
				return `Wrote "${step.text.replace(/\n/g, ' / ')}" at (${x}, ${y}): ${got.w}×${got.h}.`;
			}
			case 'fill': {
				const [x, y] = point(step.at, 'at');
				const result = bucketFill(this.canvas, x, y, need(this.color(step.color)));
				if (result.kind === 'nothing') return `Nothing to fill at (${x}, ${y}): it's that colour already.`;
				const canvas = this.canvas;
				const pixels = result.edit.step('Fill');
				if (result.kind === 'canvas') {
					const was = result.was, now = canvas.color;
					this.push(joinSteps('Fill', [pixels, { name: 'Fill', undo: () => { canvas.color = was; }, redo: () => { canvas.color = now; } }]));
					return `Poured onto open canvas at (${x}, ${y}): the whole canvas is that colour now.`;
				}
				this.push(pixels);
				return `Filled the shape at (${x}, ${y}).`;
			}
			case 'erase': {
				const [x, y, w, h] = box(step.at, 'at');
				this.paint('Erase', this.canvas.blank(this.canvas.activeSheet), (p) => p.rect(x, y, w, h));
				return `Erased ${w}×${h} at (${x}, ${y}).`;
			}
			case 'box': {
				const canvas = this.canvas;
				let seed: Point;
				const steps: (UndoStep | null)[] = [];
				if (Array.isArray(step.at) && step.at.length === 4) {
					const [x, y, w, h] = box(step.at, 'at');
					const ink = need(this.color(step.color));
					const t = width(step.width);
					const label = step.label ?? '';
					let size = 3;
					while (size > 1 && label && (textSize(label, size).w > w - 4 * t - 8 || textSize(label, size).h > h - 4 * t - 8)) size--;
					const text = textSize(label, size);
					if (w < 4 * t + 16 || h < 4 * t + 16) throw new Error(`A box has to be at least ${4 * t + 16} pixels each way.`);
					if (label && (text.w > w - 4 * t - 8 || text.h > h - 4 * t - 8))
						throw new Error(`"${label}" doesn't fit in a ${w}×${h} box: it needs at least ${text.w + 4 * t + 8}×${text.h + 4 * t + 8}.`);
					const edit = new PixelEdit(canvas, canvas.activeSheet);
					const p = new Painter(edit, ink);
					p.box(x, y, x + w - 1, y + h - 1, t, 'outline', ink);
					if (label) eachDot(label, x + Math.round((w - text.w) / 2), y + Math.round((h - text.h) / 2), size, (dx, dy, side) => p.rect(dx, dy, side, side));
					steps.push(edit.step('Box'));
					seed = [x + t + 2, y + t + 2];		// a corner, clear of the label
				} else seed = point(step.at, 'at');
				const made = makePortal(canvas, seed[0], seed[1], VIEWPORT);
				if (typeof made === 'string') {
					joinSteps('Box', steps)?.undo();
					return '!' + made;
				}
				if (canvas.portals.some((p) => p.contains(seed[0], seed[1]) && p.bounds.w === made.bounds.w && p.bounds.h === made.bounds.h)) {
					joinSteps('Box', steps)?.undo();
					return `!There's already a box at (${seed}).`;
				}
				made.name = step.name?.trim() || step.label?.trim().replace(/\s+/g, ' ') || canvas.nextPortalName();
				canvas.addPortal(made);
				steps.push({ name: 'Box', undo: () => canvas.removePortal(made), redo: () => canvas.addPortal(made) });
				this.push(joinSteps('Box', steps));
				const b = made.bounds;
				return `Made the box "${made.name}", ${b.w}×${b.h} at (${b.x}, ${b.y}). {"do":"enter","box":"${made.name}"} goes inside.`;
			}
			case 'rename': {
				const found = this.boxNamed(step.box);
				if (typeof found === 'string') return '!' + found;
				const name = (step.name ?? '').trim();
				if (!name) throw new Error('name has to be some writing.');
				const was = found.name;
				found.name = name;
				this.push({ name: 'Rename', undo: () => { found.name = was; }, redo: () => { found.name = name; } });
				return `"${was}" is called "${name}" now.`;
			}
			case 'enter': {
				const found = this.boxNamed(step.box);
				if (typeof found === 'string') return '!' + found;
				const first = !found.child;
				this.canvas = this.canvas.canvasInside(found, this.dark ? [0, 0, 0, 255] : [255, 255, 255, 255]);
				const h = found.home;
				return `Inside "${found.name}"${first ? ' (a new, bare canvas)' : ''}. The part that shows through the box is ${h.w}×${h.h} at (${h.x}, ${h.y}).`;
			}
			case 'leave': {
				if (!this.canvas.parent) return "!You're on the top canvas already.";
				this.canvas = this.canvas.parent;
				return `Back out, on ${this.where}.`;
			}
			case 'goto': {
				const problem = this.goto(step.path ?? '');
				if (problem) return '!' + problem;
				return `On ${this.where}.`;
			}
			case 'layer': {
				const canvas = this.canvas;
				const name = step.name?.trim() || canvas.nextLayerName();
				const sheet = new Sheet(newId(), name, newBitmap(canvas.frame.w, canvas.frame.h));
				const was = canvas.active;
				// The canvas may have grown by the time this is redone
				const add = () => {
					if (sheet.bitmap.width !== canvas.frame.w || sheet.bitmap.height !== canvas.frame.h) sheet.bitmap = newBitmap(canvas.frame.w, canvas.frame.h);
					canvas.sheets.push(sheet);
					canvas.active = canvas.sheets.length - 1;
				};
				add();
				this.push({ name: 'New Layer', undo: () => { canvas.sheets.splice(canvas.sheets.indexOf(sheet), 1); canvas.active = Math.min(was, canvas.sheets.length - 1); }, redo: add });
				return `New layer "${name}"; drawing goes on it now.`;
			}
			case 'undo': {
				const done = this.canvas.undo.undo();
				return done ? `Undid: ${done.name}.` : '!Nothing to undo on this canvas.';
			}
			case 'redo': {
				const done = this.canvas.undo.redo();
				return done ? `Redid: ${done.name}.` : '!Nothing to redo on this canvas.';
			}
			default:
				throw new Error(`There's no step called ${JSON.stringify((step as { do?: unknown }).do)}. Steps: line, arrow, path, rect, ellipse, text, fill, erase, box, rename, enter, leave, goto, layer, undo, redo.`);
		}
	}
}

export type { Rect };
