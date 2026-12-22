// The few controls on the canvas, laid out as on the Mac: the toolbox (a
// notch on the top edge that opens into the toolbar), the menu (top left),
// the path of boxes you're inside (bottom left), layers and zoom (bottom
// right), and messages (bottom centre).

import { genericToSrgb, hexFromRgb, rgbFromHex } from '../core/color';
import { App, SWATCHES, TOOL_GROUPS, ToolId } from './app';
import type { Host } from './host';
import { icon } from './icons';

type Child = Node | string | null | undefined | false;

function h<K extends keyof HTMLElementTagNameMap>(tag: K, props: Record<string, any> = {}, ...children: Child[]): HTMLElementTagNameMap[K] {
	const el = document.createElement(tag);
	for (const [key, value] of Object.entries(props)) {
		if (value === undefined || value === null || value === false) continue;
		if (key === 'class') el.className = value;
		else if (key === 'html') el.innerHTML = value;
		else if (key.startsWith('on')) el.addEventListener(key.slice(2), value);
		else if (key === 'style') Object.assign(el.style, value);
		else el.setAttribute(key, value === true ? '' : String(value));
	}
	for (const child of children) if (child) el.append(child);
	return el;
}

const TOOL_ICONS: Record<ToolId, string> = {
	select: 'square-dashed', brush: 'paintbrush', eraser: 'eraser', airbrush: 'spray-can', fill: 'paint-bucket',
	eyedropper: 'pipette', line: 'slash', rectangle: 'rectangle', rounded: 'rounded-rectangle', ellipse: 'ellipse',
	zoom: 'zoom-in', dream: 'box',
};
const SHAPE_TOOLS: ToolId[] = ['rectangle', 'rounded', 'ellipse'];

// What the menu's file items do. One that's left out isn't on the menu (a
// board shown inside another app has no New or Open of its own).
export interface Commands {
	newBoard?(): void;
	open?(): void;
	save?(): void;
	saveAs?(): void;
	exportPng?(): void;
}

// Where the controls live: the element they belong to, the canvas they sit
// on, and what's remembered between visits
export interface Surroundings {
	owner: HTMLElement;				// dressed dark or light, to suit the paper
	canvas: HTMLElement;
	host(): Host;
	page: boolean;					// the board is the whole page
	recall(key: string): string | null;
	remember(key: string, value: string): void;
}

export class Chrome {
	private root: HTMLElement;
	private notch!: HTMLElement;
	private bar!: HTMLElement;
	private crumbs!: HTMLElement;
	private corner!: HTMLElement;
	private toastEl!: HTMLElement;
	private popover: HTMLElement | null = null;
	private popoverControl = '';		// the data-control of the button that opened it
	private signatures: Record<string, string> = {};
	private popoverKind = '';
	private open = false;
	pinned: boolean;
	private foldTimer: number | null = null;
	private overNotch = false;
	private toastTimer: number | null = null;
	private shownToast = 0;
	private renaming = false;

	constructor(readonly app: App, root: HTMLElement, readonly commands: Commands, private around: Surroundings) {
		this.root = root;
		this.pinned = around.recall('pinned') === '1';
		this.build();
		app.onChange(() => this.update());
		this.update();
		if (this.pinned) this.setOpen(true, false);
	}

	// A press anywhere else puts away what's open. Listens on the page until
	// the signal says stop.
	attach(signal: AbortSignal) {
		document.addEventListener('pointerdown', (e) => {
			// The thing actually pressed, even inside this element's own tree
			const target = (e.composedPath()[0] ?? e.target) as Node;
			const control = (target as Element).closest?.('[data-control]')?.getAttribute('data-control');
			if (this.popover && !this.popover.contains(target) && control !== this.popoverControl) {
				this.closePopover();
				// A click on the canvas that puts a popover away doesn't also draw
				if (target === this.around.canvas) {
					e.stopPropagation();
					e.preventDefault();
				}
			}
			if (this.open && !this.pinned && !this.notch.contains(target) && !this.popover?.contains(target)) this.setOpen(false);
		}, { capture: true, signal });
	}

	// ---- Building ----

	private build() {
		this.root.append(
			h('button', { class: 'bare menu-button', 'data-control': 'menu', title: 'Menu', 'aria-label': 'Menu', html: icon('menu', 18), onclick: (e: MouseEvent) => this.toggleMenu(e.currentTarget as HTMLElement) }),
			(this.notch = h('div', { class: 'notch', role: 'toolbar', 'aria-label': 'Tools' },
				h('div', { class: 'flare left' }), h('div', { class: 'flare right' }),
				h('div', { class: 'clip' }, (this.bar = h('div', { class: 'bar' }))))),
			(this.crumbs = h('div', { class: 'crumbs' })),
			(this.corner = h('div', { class: 'corner' })),
			(this.toastEl = h('div', { class: 'toast', role: 'status' })),
		);

		this.notch.addEventListener('click', (e) => {
			if (!this.open) {
				e.stopPropagation();
				this.setOpen(true);
			}
		});
		this.notch.addEventListener('pointerleave', () => {
			this.overNotch = false;
			this.scheduleFold();
		});
		this.notch.addEventListener('pointerenter', () => {
			this.overNotch = true;
			this.cancelFold();
		});
	}

	private scheduleFold() {
		if (this.pinned || !this.open || this.popover) return;
		this.cancelFold();
		this.foldTimer = window.setTimeout(() => {
			if (!this.pinned && !this.popover) this.setOpen(false);
		}, 420);
	}

	private cancelFold() {
		if (this.foldTimer !== null) clearTimeout(this.foldTimer);
		this.foldTimer = null;
	}

	setOpen(open: boolean, animate = true) {
		this.cancelFold();
		if (!open) this.closePopover();
		this.open = open;
		this.notch.classList.toggle('instant', !animate);
		this.notch.classList.toggle('open', open);
		if (open) this.notch.style.setProperty('--open-width', this.bar.offsetWidth + 'px');
	}

	get isOpen() {
		return this.open;
	}

	togglePinned() {
		this.pinned = !this.pinned;
		this.around.remember('pinned', this.pinned ? '1' : '0');
		if (this.pinned) this.setOpen(true);
		this.update();
	}

	// Escape: closes what's open, most recent first. True if it did anything.
	escape(): boolean {
		if (this.popover) {
			this.closePopover();
			return true;
		}
		if (this.open && !this.pinned) {
			this.setOpen(false);
			return true;
		}
		return false;
	}

	// ---- Keeping up with the app ----

	update() {
		const app = this.app;
		// The controls dress for the paper they sit on, so they always show
		const [r, g, b] = app.canvas.color;
		const look = r * 0.3 + g * 0.59 + b * 0.11 > 140 ? 'light' : 'dark';
		if (this.around.owner.dataset.appearance !== look) {
			this.around.owner.dataset.appearance = look;
			this.around.host().setLook(look === 'dark');
		}
		this.updateBar();
		this.updateCrumbs();
		this.updateCorner();
		this.updateToast();
		if (this.popover && this.popoverKind === 'layers') this.fillLayers(this.popover);
	}

	private swatch(generic: ArrayLike<number>): string {
		const [r, g, b] = genericToSrgb.one(generic[0], generic[1], generic[2]);
		return hexFromRgb(r, g, b);
	}

	// Rebuild a part only when what it shows has changed
	private stale(part: string, signature: string): boolean {
		if (this.signatures[part] === signature) return false;
		this.signatures[part] = signature;
		return true;
	}

	private updateBar() {
		const app = this.app;
		if (!this.stale('bar', [app.tool, app.shapeStyle, app.widthDisplay, app.ink, app.back, this.pinned].join('|'))) return;
		const tool = (t: { id: ToolId; name: string; key: string }) =>
			h('button', {
				class: 'tool' + (app.tool === t.id ? ' on' : ''), title: `${t.name} (${t.key})`, 'aria-label': t.name,
				'aria-pressed': app.tool === t.id ? 'true' : 'false', 'data-tool': t.id, html: icon(TOOL_ICONS[t.id]),
				onclick: () => app.setTool(t.id),
			});
		const items: Child[] = [];
		TOOL_GROUPS.forEach((group, i) => {
			if (i) items.push(h('span', { class: 'gap' }));
			for (const t of group) items.push(tool(t));
		});
		items.push(h('span', { class: 'rule' }));
		if (SHAPE_TOOLS.includes(app.tool))
			items.push(h('button', {
				class: 'tool', title: 'Shape style', 'aria-label': 'Shape style', 'data-control': 'style', html: icon('style-' + app.shapeStyle),
				onclick: () => {
					app.shapeStyle = app.shapeStyle === 'outline' ? 'filled' : app.shapeStyle === 'filled' ? 'both' : 'outline';
					app.changed();
				},
			}));
		items.push(h('button', {
			class: 'tool stroke', title: 'Stroke width (Alt+↑ / Alt+↓)', 'aria-label': 'Stroke width', 'data-control': 'stroke',
			onclick: (e: MouseEvent) => this.toggleStroke(e.currentTarget as HTMLElement),
		}, h('span', { class: 'weight', style: { height: Math.min(10, Math.max(1, app.widthDisplay)) + 'px' } })));
		items.push(h('span', { class: 'dots' },
			h('button', { class: 'dot back', title: 'Background colour', 'aria-label': 'Background colour', 'data-control': 'back', style: { background: this.swatch(app.back) }, onclick: (e: MouseEvent) => this.toggleColours(e.currentTarget as HTMLElement, 'back') }),
			h('button', { class: 'dot ink', title: 'Ink colour', 'aria-label': 'Ink colour', 'data-control': 'ink', style: { background: this.swatch(app.ink) }, onclick: (e: MouseEvent) => this.toggleColours(e.currentTarget as HTMLElement, 'ink') }),
		));
		items.push(h('span', { class: 'rule' }));
		items.push(h('button', {
			class: 'tool' + (this.pinned ? ' on' : ''), title: 'Keep tools visible', 'aria-label': 'Keep tools visible',
			'aria-pressed': this.pinned ? 'true' : 'false', 'data-control': 'pin', html: icon('pin'), onclick: () => this.togglePinned(),
		}));
		this.bar.replaceChildren(...(items.filter(Boolean) as Node[]));
		if (this.open) this.notch.style.setProperty('--open-width', this.bar.offsetWidth + 'px');
	}

	private updateCrumbs() {
		if (this.renaming) return;
		const app = this.app;
		const path = app.canvas.path;
		if (!this.stale('crumbs', [app.name, ...path.map((c) => c.name)].join('\u0000'))) return;
		const parts: Child[] = [];
		path.forEach((canvas, i) => {
			if (i) parts.push(h('span', { class: 'sep' }, '›'));
			const last = i === path.length - 1;
			const label = i === 0 ? app.name : canvas.name;
			const crumb = h('button', {
				class: 'crumb' + (last ? ' here' : ''), 'data-level': i,
				title: last ? (i ? 'Double-click to rename' : undefined) : `Go to ${label}`,
				onclick: () => { if (!last) app.jumpTo(canvas); },
				ondblclick: () => { if (last && i > 0) this.renameBox(crumb); },
			}, label);
			parts.push(crumb);
		});
		this.crumbs.replaceChildren(...(parts.filter(Boolean) as Node[]));
	}

	private renameBox(crumb: HTMLElement) {
		const portal = this.app.canvas.portal;
		if (!portal) return;
		this.renaming = true;
		const input = h('input', { class: 'rename', value: portal.name, maxlength: 64, 'aria-label': 'Box name' });
		input.style.width = Math.max(6, portal.name.length + 2) + 'ch';
		const finish = (keep: boolean) => {
			if (!this.renaming) return;
			this.renaming = false;
			this.signatures.crumbs = '';
			if (keep) this.app.renamePortal(portal, input.value);
			this.update();
		};
		input.addEventListener('keydown', (e) => {
			e.stopPropagation();
			if (e.key === 'Enter') finish(true);
			if (e.key === 'Escape') finish(false);
		});
		input.addEventListener('blur', () => finish(true));
		crumb.replaceWith(input);
		input.focus();
		input.select();
	}

	private updateCorner() {
		const app = this.app;
		const c = app.canvas;
		if (!this.stale('corner', [c.sheets.length > 1 ? c.activeSheet.name : '', Math.round(app.view.scale * 100)].join('\u0000'))) return;
		const layers = h('button', {
			class: 'bare layers-button', title: 'Layers', 'aria-label': 'Layers', 'data-control': 'layers',
			onclick: (e: MouseEvent) => this.toggleLayers(e.currentTarget as HTMLElement),
		});
		layers.innerHTML = icon('layers', 16);
		if (c.sheets.length > 1) layers.append(h('span', {}, c.activeSheet.name));
		const zoom = h('button', {
			class: 'bare zoom', title: 'Actual size', 'aria-label': 'Zoom', 'data-control': 'zoom', onclick: () => app.zoomTo(1),
		}, Math.round(app.view.scale * 100) + '%');
		this.corner.replaceChildren(layers, zoom);
	}

	private updateToast() {
		const t = this.app.toast;
		if (!t || t.at === this.shownToast) return;
		this.shownToast = t.at;
		this.toastEl.textContent = t.text;
		this.toastEl.classList.add('show');
		if (this.toastTimer !== null) clearTimeout(this.toastTimer);
		this.toastTimer = window.setTimeout(() => this.toastEl.classList.remove('show'), 3200);
	}

	// ---- Popovers ----

	private closePopover() {
		if (!this.popover) return;
		const el = this.popover;
		this.popover = null;
		this.popoverControl = '';
		this.popoverKind = '';
		el.classList.remove('show');
		setTimeout(() => el.remove(), 160);
		// The pointer went off to the popover and never came back to the toolbox
		if (!this.overNotch) this.scheduleFold();
	}

	// Opens under (or over) the control that owns it; a second click closes it
	private togglePopover(kind: string, owner: HTMLElement, fill: (el: HTMLElement) => void, place: 'below' | 'above' = 'below') {
		if (this.popover && this.popoverKind === kind) {
			this.closePopover();
			return;
		}
		this.closePopover();
		const el = h('div', { class: 'popover ' + kind, role: 'menu' });
		fill(el);
		this.root.append(el);
		// Placed within the board, wherever on the page the board is
		const box = owner.getBoundingClientRect(), mine = el.getBoundingClientRect(), all = this.root.getBoundingClientRect();
		const left = Math.max(8, Math.min(all.width - mine.width - 8, box.left - all.left + box.width / 2 - mine.width / 2));
		el.style.left = left + 'px';
		if (place === 'below') el.style.top = box.bottom - all.top + 10 + 'px';
		else el.style.bottom = all.bottom - box.top + 10 + 'px';
		el.dataset.place = place;
		this.popover = el;
		this.popoverControl = owner.getAttribute('data-control') ?? '';
		this.popoverKind = kind;
		requestAnimationFrame(() => el.classList.add('show'));
	}

	private item(label: string, hint: string, act: () => void, disabled = false): HTMLElement {
		return h('button', { class: 'item', role: 'menuitem', disabled, onclick: () => { this.closePopover(); act(); } },
			h('span', {}, label), hint ? h('kbd', {}, hint) : null);
	}

	private toggleMenu(owner: HTMLElement) {
		const app = this.app, c = this.commands;
		this.togglePopover('menu', owner, (el) => {
			const files = [
				c.newBoard && this.item('New', 'Ctrl+N', c.newBoard),
				c.open && this.item('Open…', 'Ctrl+O', c.open),
				c.save && this.item('Save', 'Ctrl+S', c.save),
				c.saveAs && this.item('Save As…', 'Ctrl+Shift+S', c.saveAs),
				c.exportPng && this.item('Export as PNG…', 'Ctrl+Shift+E', c.exportPng),
			].filter(Boolean) as HTMLElement[];
			el.append(
				...files,
				files.length ? h('hr') : '',
				this.item('Undo', 'Ctrl+Z', () => app.undo(), !app.canvas.undo.canUndo && !app.selection),
				this.item('Redo', 'Ctrl+Y', () => app.redo(), !app.canvas.undo.canRedo),
				h('hr'),
				// New boards are dark or light; a blank one changes on the spot
				this.item(app.appearance === 'dark' ? 'Light' : 'Dark', '', () => {
					app.setAppearance(app.appearance === 'dark' ? 'light' : 'dark');
					this.around.remember('appearance', app.appearance);
					if (app.untouched) app.newBoard();
					else app.say(`New boards will be ${app.appearance}`);
				}),
			);
		});
		if (this.popover) {
			this.popover.style.left = '10px';
		}
	}

	private toggleStroke(owner: HTMLElement) {
		const app = this.app;
		this.togglePopover('strokes', owner, (el) => {
			for (let w = 1; w <= 10; w++)
				el.append(h('button', {
					class: 'item' + (w === app.widthDisplay ? ' on' : ''), role: 'menuitemradio', 'aria-checked': w === app.widthDisplay ? 'true' : 'false', 'data-width': w,
					onclick: () => { this.closePopover(); app.widthDisplay = w; app.changed(); },
				}, h('span', { class: 'weight', style: { height: w + 'px' } }), h('kbd', {}, String(w))));
		});
	}

	private toggleColours(owner: HTMLElement, which: 'ink' | 'back') {
		const app = this.app;
		this.togglePopover('colours-' + which, owner, (el) => {
			const current = this.swatch(which === 'ink' ? app.ink : app.back);
			const grid = h('div', { class: 'swatches' });
			for (const [r, g, b] of SWATCHES) {
				const hex = hexFromRgb(r, g, b);
				grid.append(h('button', {
					class: 'swatch' + (hex === current ? ' on' : ''), title: hex, 'aria-label': hex, 'data-colour': hex, style: { background: hex },
					onclick: () => { this.closePopover(); app.setInkFromSrgb(r, g, b, which); },
				}));
			}
			const more = h('input', { type: 'color', class: 'more-colours', value: current, 'aria-label': 'More colours' });
			more.addEventListener('input', () => {
				const [r, g, b] = rgbFromHex(more.value);
				app.setInkFromSrgb(r, g, b, which);
			});
			el.append(
				h('div', { class: 'heading' }, which === 'ink' ? 'Ink' : 'Background'),
				grid,
				h('hr'),
				this.item('Swap Colours', 'X', () => app.swapColours()),
				h('label', { class: 'item' }, h('span', {}, 'More Colours…'), more),
			);
		});
	}

	toggleLayers(owner?: HTMLElement) {
		const el = owner ?? (this.corner.querySelector('.layers-button') as HTMLElement);
		this.togglePopover('layers', el, (p) => this.fillLayers(p), 'above');
		if (this.popover && this.popoverKind === 'layers') {
			this.popover.style.left = '';
			this.popover.style.right = '14px';
		}
	}

	private fillLayers(el: HTMLElement) {
		const app = this.app, c = app.canvas;
		const rows: Node[] = [];
		for (let i = c.sheets.length - 1; i >= 0; i--) {
			const sheet = c.sheets[i];
			const name = h('span', { class: 'name' }, sheet.name);
			const row = h('div', {
				class: 'layer' + (i === c.active ? ' on' : ''), 'data-layer': i, role: 'menuitemradio', 'aria-checked': i === c.active ? 'true' : 'false',
				onclick: () => app.setActiveLayer(i),
				ondblclick: () => {
					const input = h('input', { class: 'rename', value: sheet.name, maxlength: 64, 'aria-label': 'Layer name' });
					let done = false;
					const finish = (keep: boolean) => {
						if (done) return;
						done = true;
						if (keep) app.renameLayer(i, input.value);
						app.changed();
					};
					input.addEventListener('keydown', (e) => {
						e.stopPropagation();
						if (e.key === 'Enter') finish(true);
						if (e.key === 'Escape') finish(false);
					});
					input.addEventListener('blur', () => finish(true));
					input.addEventListener('click', (e) => e.stopPropagation());
					name.replaceWith(input);
					input.focus();
					input.select();
				},
			},
				h('button', {
					class: 'bare eye', title: sheet.visible ? 'Hide' : 'Show', 'aria-label': sheet.visible ? 'Hide layer' : 'Show layer',
					html: icon(sheet.visible ? 'eye' : 'eye-off', 16), onclick: (e: MouseEvent) => { e.stopPropagation(); app.toggleLayer(i); },
				}),
				name);
			rows.push(row);
		}
		const tool = (name: string, title: string, act: () => void, disabled = false) =>
			h('button', { class: 'bare', title, 'aria-label': title, disabled, 'data-layer-action': name, html: icon(name, 16), onclick: act });
		const top = c.active >= c.sheets.length - 1, background = c.active === 0;
		if (el.querySelector('.rename')) return;		// mid-rename: leave the rows alone
		el.replaceChildren(
			h('div', { class: 'layer-list' }, ...rows),
			h('div', { class: 'layer-tools' },
				tool('plus', 'New layer', () => app.addLayer()),
				tool('copy', 'Duplicate', () => app.duplicateLayer()),
				h('span', { class: 'spacer' }),
				tool('arrow-up', 'Move up', () => app.moveLayer(c.active, 1), background || top),
				tool('arrow-down', 'Move down', () => app.moveLayer(c.active, -1), background || c.active <= 1),
				tool('merge', 'Merge down', () => app.mergeDown(), background),
				h('span', { class: 'spacer' }),
				tool('trash', 'Delete layer', () => app.deleteLayer(), background),
			),
		);
	}

	// ---- A question, in the window ----

	ask(question: string, answers: { label: string; value: string; primary?: boolean }[]): Promise<string> {
		return new Promise((resolve) => {
			const done = (value: string) => {
				veil.classList.remove('show');
				setTimeout(() => veil.remove(), 160);
				document.removeEventListener('keydown', onKey, true);
				resolve(value);
			};
			const onKey = (e: KeyboardEvent) => {
				// Inside another app, only keys pressed in the board are ours
				if (!this.around.page && !e.composedPath().includes(this.around.owner)) return;
				e.stopPropagation();
				if (e.key === 'Escape') done('cancel');
				if (e.key === 'Enter') done(answers.find((a) => a.primary)?.value ?? 'cancel');
			};
			const veil = h('div', { class: 'veil' },
				h('div', { class: 'dialog', role: 'alertdialog', 'aria-label': question },
					h('p', {}, question),
					h('div', { class: 'answers' }, ...answers.map((a) =>
						h('button', { class: 'answer' + (a.primary ? ' primary' : ''), 'data-answer': a.value, onclick: () => done(a.value) }, a.label)))));
			this.root.append(veil);
			document.addEventListener('keydown', onKey, true);
			requestAnimationFrame(() => veil.classList.add('show'));
			if (!this.around.page) (veil.querySelector('.answer.primary') as HTMLElement | null)?.focus();
		});
	}
}
