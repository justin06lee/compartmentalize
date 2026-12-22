// The canvas in the window: draws the board, and turns the mouse, the
// touchpad and the pen into panning, zooming and the tools' strokes.

import { Pixel, Rect } from '../../../lib/src/core/board';
import { Floating, Painter } from '../../../lib/src/core/raster';
import { PixelEdit } from '../../../lib/src/core/undo';
import type { App } from './app';
import { HANDLE, TURN_STALK, drawCanvas, drawMarquee, drawSelection, drawTransition, lensFor, nextFrame } from './render';

type Drag =
	| { kind: 'pan'; lastX: number; lastY: number }
	| { kind: 'ctrl'; startX: number; startY: number; lastX: number; lastY: number; moved: boolean }
	| { kind: 'stroke'; edit: PixelEdit; painter: Painter; lastX: number; lastY: number; name: string; spray: boolean }
	| { kind: 'shape'; edit: PixelEdit; x0: number; y0: number; color: Pixel; fill: Pixel; name: string }
	| { kind: 'pick'; which: 'ink' | 'back' }
	| { kind: 'marquee'; x0: number; y0: number; rect: Rect | null }
	| { kind: 'move'; lastX: number; lastY: number }
	| { kind: 'resize'; corner: number; anchorX: number; anchorY: number; ratio: number }
	| { kind: 'turn'; grab: number; from: number };

export class CanvasView {
	private ctx: CanvasRenderingContext2D;
	private drag: Drag | null = null;
	private queued = false;
	private spaceDown = false;
	private pointer = { x: 0, y: 0, inside: false };
	private sprayTimer: number | null = null;
	lastDrawMs = 0;

	constructor(readonly app: App, readonly el: HTMLCanvasElement) {
		this.ctx = el.getContext('2d', { alpha: false })!;
		app.onRepaint(() => this.queue());
		new ResizeObserver(() => this.resize()).observe(el);
		this.resize();

		el.addEventListener('pointerdown', (e) => this.down(e));
		el.addEventListener('pointermove', (e) => this.move(e));
		el.addEventListener('pointerup', (e) => this.up(e));
		el.addEventListener('pointercancel', (e) => this.up(e));
		el.addEventListener('pointerleave', () => {
			this.pointer.inside = false;
			if (this.app.hovered) {
				this.app.hovered = null;
				this.queue();
			}
		});
		el.addEventListener('wheel', (e) => this.wheel(e), { passive: false });
		el.addEventListener('contextmenu', (e) => e.preventDefault());
		el.addEventListener('dblclick', (e) => e.preventDefault());
	}

	// ---- Drawing ----

	private resize() {
		const dpr = window.devicePixelRatio || 1;
		const w = Math.max(1, Math.round(this.el.clientWidth * dpr)), h = Math.max(1, Math.round(this.el.clientHeight * dpr));
		if (this.el.width !== w || this.el.height !== h) {
			this.el.width = w;
			this.el.height = h;
		}
		this.app.viewport = { w: this.el.clientWidth || 1, h: this.el.clientHeight || 1 };
		this.draw();
	}

	queue() {
		if (this.queued) return;
		this.queued = true;
		requestAnimationFrame(() => {
			this.queued = false;
			this.draw();
		});
	}

	draw() {
		const started = performance.now();
		const app = this.app, ctx = this.ctx;
		const dpr = window.devicePixelRatio || 1;
		const width = this.el.width, height = this.el.height;
		nextFrame();
		ctx.setTransform(1, 0, 0, 1, 0, 0);
		ctx.globalAlpha = 1;

		const t = app.transition;
		if (t) {
			const going = drawTransition(ctx, t, app, width, height, dpr, performance.now());
			if (going) this.queue();
			else t.done();
			this.lastDrawMs = performance.now() - started;
			return;
		}

		const lens = lensFor(app.view, width, height, dpr);
		drawCanvas(ctx, app.canvas, app, lens, width, height, { hovered: app.hovered });
		if (app.selection) drawSelection(ctx, app.selection.piece, lens, dpr);
		if (this.drag?.kind === 'marquee' && this.drag.rect) drawMarquee(ctx, this.drag.rect, lens, dpr);
		this.lastDrawMs = performance.now() - started;
	}

	// ---- Where things are ----

	private at(e: { clientX: number; clientY: number }) {
		const box = this.el.getBoundingClientRect();
		const sx = e.clientX - box.left, sy = e.clientY - box.top;
		const w = this.app.toWorld(sx, sy);
		return { sx, sy, wx: w.x, wy: w.y, px: Math.floor(w.x), py: Math.floor(w.y) };
	}

	// Which part of the selection is under a world point: 1 to 4 a corner
	// (clockwise from top-left), 5 the turning handle, 6 its inside, 0 none
	private selectionPart(wx: number, wy: number): number {
		const s = this.app.selection?.piece;
		if (!s) return 0;
		const scale = this.app.view.scale;
		const reach = (HANDLE * 0.75 + 3) / scale;
		const local = toLocal(s, wx, wy);
		const knobY = -s.h / 2 - TURN_STALK / scale;
		if (Math.hypot(local.x, local.y - knobY) <= reach * 1.2) return 5;
		const cornersAt = [[-1, -1], [1, -1], [1, 1], [-1, 1]];
		for (let i = 0; i < 4; i++)
			if (Math.abs(local.x - (cornersAt[i][0] * s.w) / 2) <= reach && Math.abs(local.y - (cornersAt[i][1] * s.h) / 2) <= reach) return i + 1;
		if (Math.abs(local.x) <= s.w / 2 && Math.abs(local.y) <= s.h / 2) return 6;
		return 0;
	}

	private updateCursor(e?: PointerEvent) {
		const app = this.app;
		let cursor = 'default';
		const panning = this.drag?.kind === 'pan' || (this.drag?.kind === 'ctrl' && this.drag.moved);
		if (panning) cursor = 'grabbing';
		else if (this.spaceDown) cursor = 'grab';
		else if (e && (e.ctrlKey || app.tool === 'dream') && app.canvas.portalAt(this.at(e).wx, this.at(e).wy)) cursor = 'pointer';
		else if (app.tool === 'select') {
			const part = e ? this.selectionPart(this.at(e).wx, this.at(e).wy) : 0;
			cursor = part === 6 ? 'move' : part === 5 ? 'grab' : part === 1 || part === 3 ? 'nwse-resize' : part === 2 || part === 4 ? 'nesw-resize' : 'crosshair';
		} else if (app.tool === 'zoom') cursor = e?.altKey ? 'zoom-out' : 'zoom-in';
		else if (app.tool !== 'brush') cursor = 'crosshair';
		this.el.style.cursor = cursor;
	}

	setSpace(down: boolean) {
		this.spaceDown = down;
		this.updateCursor();
	}

	get busy(): boolean {
		return this.drag !== null;
	}

	// ---- The mouse ----

	private down(e: PointerEvent) {
		const app = this.app;
		if (app.transition || this.drag) return;
		this.el.setPointerCapture(e.pointerId);
		const p = this.at(e);

		if (e.button === 1 || (e.button === 0 && this.spaceDown)) {
			this.drag = { kind: 'pan', lastX: p.sx, lastY: p.sy };
			this.updateCursor(e);
			return;
		}
		if (e.button === 0 && e.ctrlKey) {
			this.drag = { kind: 'ctrl', startX: p.sx, startY: p.sy, lastX: p.sx, lastY: p.sy, moved: false };
			return;
		}
		if (e.button === 2) {
			// Right-drag erases, whatever tool you're holding
			if (app.tool === 'zoom') {
				app.zoomStep(-1, p.sx, p.sy);
				return;
			}
			app.dropSelection();
			this.beginStroke(p.px, p.py, true, false, e);
			return;
		}
		if (e.button !== 0) return;

		switch (app.tool) {
			case 'brush':
			case 'eraser':
			case 'airbrush':
				this.beginStroke(p.px, p.py, app.tool === 'eraser', app.tool === 'airbrush', e);
				break;
			case 'line':
			case 'rectangle':
			case 'rounded':
			case 'ellipse': {
				const sheet = app.activeSheetOrSay();
				if (!sheet) break;
				const names = { line: 'Line', rectangle: 'Rectangle', rounded: 'Rounded Rectangle', ellipse: 'Ellipse' };
				this.drag = {
					kind: 'shape', edit: new PixelEdit(app.canvas, sheet), x0: p.px, y0: p.py,
					color: e.altKey ? app.back : app.ink, fill: e.altKey ? app.ink : app.back, name: names[app.tool],
				};
				this.shapeTo(p.px, p.py, e.shiftKey);
				break;
			}
			case 'fill':
				app.fillAt(p.wx, p.wy, e.altKey ? app.back : app.ink);
				break;
			case 'eyedropper':
				this.drag = { kind: 'pick', which: e.altKey ? 'back' : 'ink' };
				app.pickAt(p.wx, p.wy, this.drag.which);
				break;
			case 'zoom':
				app.zoomStep(e.altKey ? -1 : 1, p.sx, p.sy);
				break;
			case 'dream':
				app.dreamAt(p.wx, p.wy, e.altKey);
				this.hover(e);
				break;
			case 'select': {
				const part = this.selectionPart(p.wx, p.wy);
				const s = app.selection?.piece;
				if (s && part === 6) this.drag = { kind: 'move', lastX: p.wx, lastY: p.wy };
				else if (s && part === 5) {
					const cx = s.x + s.w / 2, cy = s.y + s.h / 2;
					this.drag = { kind: 'turn', grab: Math.atan2(p.wy - cy, p.wx - cx), from: s.rotation };
				} else if (s && part >= 1) {
					// The corner across from the one being dragged stays where it is
					const signs = [[-1, -1], [1, -1], [1, 1], [-1, 1]][part - 1];
					const anchor = toWorldFrom(s, (-signs[0] * s.w) / 2, (-signs[1] * s.h) / 2);
					this.drag = { kind: 'resize', corner: part, anchorX: anchor.x, anchorY: anchor.y, ratio: s.w / Math.max(1, s.h) };
				} else {
					app.dropSelection();
					this.drag = { kind: 'marquee', x0: p.px, y0: p.py, rect: null };
				}
				break;
			}
		}
		this.updateCursor(e);
	}

	private beginStroke(px: number, py: number, erasing: boolean, spray: boolean, e: PointerEvent) {
		const app = this.app;
		const sheet = app.activeSheetOrSay();
		if (!sheet) return;
		const edit = new PixelEdit(app.canvas, sheet);
		const color: Pixel = erasing ? app.canvas.blank(sheet) : e.altKey ? app.back : app.ink;
		const painter = new Painter(edit, color);
		this.drag = { kind: 'stroke', edit, painter, lastX: px, lastY: py, name: erasing ? 'Eraser' : spray ? 'Airbrush' : 'Brush', spray };
		if (spray) {
			painter.spray(px, py, app.width);
			// Holding still keeps spraying
			this.sprayTimer = window.setInterval(() => {
				if (this.drag?.kind !== 'stroke') return;
				this.drag.painter.spray(this.drag.lastX, this.drag.lastY, app.width);
				this.drag.edit.flush();
				this.queue();
			}, 40);
		} else painter.line(px, py, px, py, erasing ? Math.max(app.width, 2) : app.width);
		edit.flush();
		this.queue();
	}

	private shapeTo(px: number, py: number, constrain: boolean) {
		const d = this.drag, app = this.app;
		if (d?.kind !== 'shape') return;
		let x1 = px, y1 = py;
		if (constrain) {
			const dx = x1 - d.x0, dy = y1 - d.y0;
			if (app.tool === 'line') {
				// Along the flat, the upright or the diagonal
				const angle = Math.round(Math.atan2(dy, dx) / (Math.PI / 4)) * (Math.PI / 4);
				const far = Math.max(Math.abs(dx), Math.abs(dy));
				x1 = d.x0 + Math.round(Math.cos(angle)) * far;
				y1 = d.y0 + Math.round(Math.sin(angle)) * far;
			} else {
				const side = Math.max(Math.abs(dx), Math.abs(dy));
				x1 = d.x0 + Math.sign(dx || 1) * side;
				y1 = d.y0 + Math.sign(dy || 1) * side;
			}
		}
		d.edit.revert();
		const painter = new Painter(d.edit, d.color);
		const width = app.width;
		if (app.tool === 'line') painter.line(d.x0, d.y0, x1, y1, width);
		else if (app.tool === 'ellipse') painter.ellipse(d.x0, d.y0, x1, y1, width, app.shapeStyle, d.fill);
		else {
			const radius = app.tool === 'rounded' ? Math.max(2, Math.round(Math.min(Math.abs(x1 - d.x0), Math.abs(y1 - d.y0)) * 0.22)) : 0;
			painter.box(d.x0, d.y0, x1, y1, width, app.shapeStyle, d.fill, radius);
		}
		d.edit.flush();
		this.queue();
	}

	private move(e: PointerEvent) {
		const app = this.app;
		const p = this.at(e);
		this.pointer = { x: p.sx, y: p.sy, inside: true };
		const d = this.drag;
		if (!d) {
			this.hover(e);
			this.updateCursor(e);
			return;
		}
		switch (d.kind) {
			case 'pan':
				app.panBy(p.sx - d.lastX, p.sy - d.lastY);
				d.lastX = p.sx;
				d.lastY = p.sy;
				break;
			case 'ctrl':
				if (!d.moved && Math.hypot(p.sx - d.startX, p.sy - d.startY) > 3) {
					d.moved = true;
					this.updateCursor(e);
				}
				if (d.moved) app.panBy(p.sx - d.lastX, p.sy - d.lastY);
				d.lastX = p.sx;
				d.lastY = p.sy;
				break;
			case 'stroke': {
				const events = typeof e.getCoalescedEvents === 'function' ? e.getCoalescedEvents() : [];
				for (const one of events.length ? events : [e]) {
					const q = this.at(one);
					if (d.spray) d.painter.spray(q.px, q.py, app.width);
					else d.painter.line(d.lastX, d.lastY, q.px, q.py, d.name === 'Eraser' ? Math.max(app.width, 2) : app.width);
					d.lastX = q.px;
					d.lastY = q.py;
				}
				d.edit.flush();
				this.queue();
				break;
			}
			case 'shape':
				this.shapeTo(p.px, p.py, e.shiftKey);
				break;
			case 'pick':
				app.pickAt(p.wx, p.wy, d.which);
				break;
			case 'marquee': {
				const x = Math.min(d.x0, p.px), y = Math.min(d.y0, p.py);
				const w = Math.abs(p.px - d.x0) + 1, h = Math.abs(p.py - d.y0) + 1;
				d.rect = w > 2 || h > 2 ? { x, y, w, h } : null;
				this.queue();
				break;
			}
			case 'move': {
				const s = app.selection?.piece;
				if (!s) break;
				const dx = Math.round(p.wx - d.lastX), dy = Math.round(p.wy - d.lastY);
				if (dx || dy) {
					s.x += dx;
					s.y += dy;
					d.lastX += dx;
					d.lastY += dy;
					this.queue();
				}
				break;
			}
			case 'resize': {
				const s = app.selection?.piece;
				if (!s) break;
				const cos = Math.cos(s.rotation), sin = Math.sin(s.rotation);
				const signs = [[-1, -1], [1, -1], [1, 1], [-1, 1]][d.corner - 1];
				// The drag, seen along the selection's own sides
				const dx = p.wx - d.anchorX, dy = p.wy - d.anchorY;
				let w = Math.max(1, Math.round((dx * cos + dy * sin) * signs[0]));
				let h = Math.max(1, Math.round((-dx * sin + dy * cos) * signs[1]));
				if (e.shiftKey) {
					if (w / h > d.ratio) h = Math.max(1, Math.round(w / d.ratio));
					else w = Math.max(1, Math.round(h * d.ratio));
				}
				const cx = d.anchorX + ((signs[0] * w) / 2) * cos - ((signs[1] * h) / 2) * sin;
				const cy = d.anchorY + ((signs[0] * w) / 2) * sin + ((signs[1] * h) / 2) * cos;
				s.w = w;
				s.h = h;
				s.x = s.rotation ? cx - w / 2 : Math.round(cx - w / 2);
				s.y = s.rotation ? cy - h / 2 : Math.round(cy - h / 2);
				this.queue();
				break;
			}
			case 'turn': {
				const s = app.selection?.piece;
				if (!s) break;
				const cx = s.x + s.w / 2, cy = s.y + s.h / 2;
				if (Math.hypot(p.wx - cx, p.wy - cy) < 1e-6) break;
				let turned = Math.atan2(p.wy - cy, p.wx - cx) - d.grab;
				turned = Math.atan2(Math.sin(turned), Math.cos(turned));
				s.rotation = snapRotation(d.from + turned, e.shiftKey);
				this.queue();
				break;
			}
		}
	}

	private up(e: PointerEvent) {
		const app = this.app;
		const d = this.drag;
		if (!d) return;
		this.drag = null;
		if (this.sprayTimer !== null) {
			clearInterval(this.sprayTimer);
			this.sprayTimer = null;
		}
		try {
			this.el.releasePointerCapture(e.pointerId);
		} catch {
			// already let go
		}
		const p = this.at(e);
		switch (d.kind) {
			case 'ctrl':
				if (!d.moved) {
					const portal = app.canvas.portalAt(p.wx, p.wy);
					if (portal) app.enter(portal);
				}
				break;
			case 'stroke':
				app.push(d.edit.step(d.name));
				break;
			case 'shape':
				app.push(d.edit.step(d.name));
				break;
			case 'marquee':
				if (d.rect) app.select(d.rect);
				this.queue();
				break;
			case 'pan':
			case 'move':
			case 'resize':
			case 'turn':
			case 'pick':
				app.changed();
				break;
		}
		this.updateCursor(e);
	}

	// Stop whatever is being dragged, leaving nothing behind (Escape)
	cancelDrag(): boolean {
		const d = this.drag;
		if (!d) return false;
		this.drag = null;
		if (this.sprayTimer !== null) {
			clearInterval(this.sprayTimer);
			this.sprayTimer = null;
		}
		if (d.kind === 'stroke' || d.kind === 'shape') d.edit.revert();
		this.queue();
		return true;
	}

	// The box under the pointer lights up while the Dream tool or Ctrl could act on it
	private hover(e: PointerEvent) {
		const app = this.app;
		const p = this.at(e);
		const portal = app.tool === 'dream' || e.ctrlKey ? app.canvas.portalAt(p.wx, p.wy) : null;
		if (portal !== app.hovered) {
			app.hovered = portal;
			this.queue();
		}
	}

	private wheel(e: WheelEvent) {
		e.preventDefault();
		const app = this.app;
		if (app.transition) return;
		const p = this.at(e);
		const unit = e.deltaMode === 1 ? 32 : e.deltaMode === 2 ? app.viewport.h : 1;
		if (e.ctrlKey || e.metaKey) {
			// A pinch arrives as Ctrl + small wheel steps; a mouse wheel as big ones
			// (a notch of which is a step of about a quarter)
			const amount = Math.max(-24, Math.min(24, e.deltaY * unit));
			app.zoomTo(app.view.scale * Math.exp(-amount * 0.01), p.sx, p.sy);
			return;
		}
		if (e.shiftKey && !e.deltaX) app.panBy(-e.deltaY * unit, 0);
		else app.panBy(-e.deltaX * unit, -e.deltaY * unit);
	}
}

// A world point in a selection's own frame: from its middle, before turning
function toLocal(s: Floating, wx: number, wy: number) {
	const dx = wx - (s.x + s.w / 2), dy = wy - (s.y + s.h / 2);
	const cos = Math.cos(s.rotation), sin = Math.sin(s.rotation);
	return { x: dx * cos + dy * sin, y: -dx * sin + dy * cos };
}

function toWorldFrom(s: Floating, lx: number, ly: number) {
	const cos = Math.cos(s.rotation), sin = Math.sin(s.rotation);
	return { x: s.x + s.w / 2 + lx * cos - ly * sin, y: s.y + s.h / 2 + lx * sin + ly * cos };
}

// Catches on the quarter turns; Shift goes in steps of 15°
export function snapRotation(angle: number, steps: boolean): number {
	if (steps) return Math.round(angle / (Math.PI / 12)) * (Math.PI / 12);
	const quarter = Math.round(angle / (Math.PI / 2)) * (Math.PI / 2);
	return Math.abs(angle - quarter) < (2.5 * Math.PI) / 180 ? quarter : angle;
}
