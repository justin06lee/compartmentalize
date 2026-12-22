// A whole board made ready for a model: a page of words saying what there is
// and where, and a picture of every canvas, each as small as still reads.
// Boxes are outlined and named on the pictures, so the model can tell which
// drawn shape leads to which canvas.

import { Board, Rect } from '../core/board';
import { BoardOutline, OutlineOptions, canvasAt, outline, outlineText } from './outline';
import { FITS, Mark, Picture, picture } from './picture';

export interface PackedPicture extends Picture {
	name: string;			// a file name for it
	path: string[];			// the canvas it's of
}

export interface Pack {
	text: string;
	pictures: PackedPicture[];
	outline: BoardOutline;
	tokens: number;			// what the pictures cost a model
}

export interface PackOptions extends OutlineOptions {
	title?: string;
	marks?: boolean;		// outline and name the boxes on the pictures (default true)
}

const slug = (path: string[]) => (path.length ? path[path.length - 1] : 'top').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'box';

export function boxMarks(board: Board, path: string[]): Mark[] {
	const canvas = canvasAt(board, path);
	if (typeof canvas === 'string') return [];
	return canvas.portals.map((p) => ({ rect: p.bounds, mask: p.mask, label: p.name }));
}

export function pack(board: Board, options: PackOptions = {}): Pack {
	const o = outline(board, options);
	const fit = options.fit ?? FITS.hires;
	const pictures: PackedPicture[] = [];
	const lists = o.canvases.map((c, index) => {
		const canvas = canvasAt(board, c.path);
		if (typeof canvas === 'string' || !c.content) return [];
		const marks = options.marks === false ? undefined : boxMarks(board, c.path);
		const lines: string[] = [];
		c.pieces.forEach((region: Rect, k) => {
			const shot = picture(board, canvas, region, { fit, scale: c.scale, marks });
			const name = `${String(index + 1).padStart(2, '0')}-${slug(c.path)}${c.pieces.length > 1 ? `-${k + 1}of${c.pieces.length}` : ''}.png`;
			pictures.push({ ...shot, name, path: c.path });
			const s = +shot.scale.toFixed(3);
			lines.push(`Picture ${name}: shows ${shot.region.w}×${shot.region.h} at (${shot.region.x}, ${shot.region.y}), ×${s}. A point (px, py) in it is (${shot.region.x} + px/${s}, ${shot.region.y} + py/${s}) on the canvas.`);
		});
		return lines;
	});
	const intro = options.marks === false ? '' : '\nOn the pictures, each box is outlined in red with its name on a red tag; those marks are not part of the drawing.\n';
	const text = outlineText(o, options.title, (_c, index) => lists[index]) + intro;
	return { text, pictures, outline: o, tokens: pictures.reduce((sum, p) => sum + p.tokens, 0) };
}
