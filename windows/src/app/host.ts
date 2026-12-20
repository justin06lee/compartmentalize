// What the page needs from outside itself: files, the clipboard, the window.
// In the app, Electron provides it (src/electron/preload.ts); opened as a
// plain web page (how it's tried out while building), the browser stands in.

export interface OpenedFile {
	name: string;			// without the folder, with its extension
	path: string | null;
	bytes: Uint8Array;
}

export interface Host {
	kind: 'app' | 'web';
	open(): Promise<OpenedFile | null>;
	saveAs(suggested: string, bytes: Uint8Array, kind: 'board' | 'png'): Promise<{ name: string; path: string | null } | null>;
	write(path: string, bytes: Uint8Array): Promise<boolean>;
	setTitle(title: string, edited: boolean): void;
	setLook(dark: boolean): void;		// so the window's own buttons show against the canvas
	copyImage(png: Uint8Array): void;
	pasteImage(): Promise<Uint8Array | null>;
	onOpenFile(handler: (file: OpenedFile) => void): void;
	onCloseRequest(handler: () => void): void;
	close(): void;
	ready(): void;
}

declare global {
	interface Window {
		compartmentHost?: Partial<Host>;
	}
}

const webHost: Host = {
	kind: 'web',

	open() {
		return new Promise((resolve) => {
			const input = document.createElement('input');
			input.type = 'file';
			input.accept = '.compartment,image/png,image/jpeg,image/gif,image/bmp,image/webp';
			input.onchange = async () => {
				const file = input.files?.[0];
				resolve(file ? { name: file.name, path: null, bytes: new Uint8Array(await file.arrayBuffer()) } : null);
			};
			input.oncancel = () => resolve(null);
			input.click();
		});
	},

	async saveAs(suggested, bytes, kind) {
		const blob = new Blob([bytes as BlobPart], { type: kind === 'png' ? 'image/png' : 'application/octet-stream' });
		const link = document.createElement('a');
		link.href = URL.createObjectURL(blob);
		link.download = suggested;
		link.click();
		setTimeout(() => URL.revokeObjectURL(link.href), 10_000);
		return { name: suggested, path: null };
	},

	async write() {
		return false;
	},

	setTitle(title) {
		document.title = title;
	},

	setLook() {},

	copyImage(png) {
		try {
			void navigator.clipboard.write([new ClipboardItem({ 'image/png': new Blob([png as BlobPart], { type: 'image/png' }) })]);
		} catch {
			// no clipboard here; the app's own copy still works
		}
	},

	async pasteImage() {
		try {
			for (const item of await navigator.clipboard.read()) {
				const type = item.types.find((t) => t.startsWith('image/'));
				if (type) return new Uint8Array(await (await item.getType(type)).arrayBuffer());
			}
		} catch {
			// not allowed, or nothing there
		}
		return null;
	},

	onOpenFile() {},
	onCloseRequest() {},
	close() {},
	ready() {},
};

// The app's own bridge covers files and the window; pictures go through the
// page's clipboard either way
export const host: Host = { ...webHost, ...(window.compartmentHost ?? {}) };
