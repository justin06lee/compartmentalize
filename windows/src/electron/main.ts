// The Windows app: one window per board, around the page in dist/.

import { BrowserWindow, Menu, app, dialog, ipcMain, nativeTheme, session, shell } from 'electron';
import { readFile, writeFile } from 'node:fs/promises';
import { basename, extname, join, resolve } from 'node:path';

// The tests on a developer's own machine run the app without ever putting a
// window on their screen; on the build machines it runs as anyone would see it
const UNSEEN = process.env.COMPARTMENT_UNSEEN === '1';
if (UNSEEN && process.platform === 'darwin') {
	app.setActivationPolicy('accessory');
	app.dock?.hide();
}

const OPENABLE = ['.compartment', '.png', '.jpg', '.jpeg', '.gif', '.bmp', '.webp'];

// A file named on the command line: how Windows hands over a double-clicked board
function fileIn(argv: string[]): string | null {
	for (const arg of argv.slice(1)) {
		if (arg.startsWith('-')) continue;
		if (OPENABLE.includes(extname(arg).toLowerCase())) return resolve(arg);
	}
	return null;
}

interface WindowState {
	pending: string | null;		// a file to open once the page is ready
	ready: boolean;
	closing: boolean;
	writable: Set<string>;		// only files this window opened or chose may be written
}
const states = new Map<number, WindowState>();

async function read(path: string) {
	return { name: basename(path), path, bytes: new Uint8Array(await readFile(path)) };
}

function createWindow(file: string | null): BrowserWindow {
	const windows = process.platform === 'win32';
	const win = new BrowserWindow({
		width: 1100,
		height: 740,
		minWidth: 720,
		minHeight: 480,
		show: false,
		backgroundColor: '#000000',
		title: 'Compartmentalize',
		icon: windows ? undefined : join(app.getAppPath(), 'assets', 'icon.png'),
		// No title bar, as on the Mac: just the window's own buttons, over the canvas
		...(windows ? { titleBarStyle: 'hidden' as const, titleBarOverlay: { color: '#00000000', symbolColor: '#ffffff', height: 32 } } : {}),
		webPreferences: {
			preload: join(app.getAppPath(), 'dist', 'preload.cjs'),
			contextIsolation: true,
			nodeIntegration: false,
			sandbox: true,
			spellcheck: false,
			offscreen: UNSEEN,
			backgroundThrottling: !UNSEEN,
		},
	});
	const state: WindowState = { pending: file, ready: false, closing: false, writable: new Set() };
	const id = win.webContents.id;
	states.set(id, state);

	win.webContents.setWindowOpenHandler(({ url }) => {
		if (url.startsWith('https://')) void shell.openExternal(url);
		return { action: 'deny' };
	});
	win.webContents.on('will-navigate', (event) => event.preventDefault());

	// The page decides whether it can close: it may have work to save first
	win.on('close', (event) => {
		if (state.closing || !state.ready) return;
		event.preventDefault();
		win.webContents.send('close-request');
	});
	win.on('closed', () => states.delete(id));

	void win.loadFile(join(app.getAppPath(), 'dist', 'index.html'));
	// Shown when the page says it's drawn; this is the fallback if it never does
	setTimeout(() => {
		if (!UNSEEN && !win.isDestroyed() && !win.isVisible()) win.show();
	}, 3000);
	return win;
}

async function openInWindow(win: BrowserWindow, path: string) {
	const state = states.get(win.webContents.id);
	if (!state) return;
	if (!state.ready) {
		state.pending = path;
		return;
	}
	try {
		const file = await read(path);
		if (extname(path).toLowerCase() === '.compartment') state.writable.add(path);
		win.webContents.send('open-file', file);
	} catch {
		void dialog.showMessageBox(win, { type: 'error', message: `${basename(path)} couldn't be opened.` });
	}
}

const stateOf = (event: Electron.IpcMainInvokeEvent | Electron.IpcMainEvent) => states.get(event.sender.id);
const windowOf = (event: Electron.IpcMainInvokeEvent | Electron.IpcMainEvent) => BrowserWindow.fromWebContents(event.sender);

ipcMain.handle('open', async (event) => {
	const win = windowOf(event), state = stateOf(event);
	if (!win || !state) return null;
	const result = await dialog.showOpenDialog(win, {
		properties: ['openFile'],
		filters: [
			{ name: 'Boards and images', extensions: OPENABLE.map((e) => e.slice(1)) },
			{ name: 'Compartmentalize boards', extensions: ['compartment'] },
		],
	});
	const path = result.filePaths[0];
	if (result.canceled || !path) return null;
	try {
		const file = await read(path);
		if (extname(path).toLowerCase() === '.compartment') state.writable.add(path);
		return file;
	} catch {
		return null;
	}
});

ipcMain.handle('save-as', async (event, suggested: string, bytes: Uint8Array, kind: string) => {
	const win = windowOf(event), state = stateOf(event);
	if (!win || !state) return null;
	const png = kind === 'png';
	const result = await dialog.showSaveDialog(win, {
		defaultPath: String(suggested).replace(/[\\/:*?"<>|]/g, ' '),
		filters: [png ? { name: 'PNG image', extensions: ['png'] } : { name: 'Compartmentalize board', extensions: ['compartment'] }],
	});
	if (result.canceled || !result.filePath) return null;
	let path = result.filePath;
	const wanted = png ? '.png' : '.compartment';
	if (extname(path).toLowerCase() !== wanted) path += wanted;
	await writeFile(path, Buffer.from(bytes));
	if (!png) {
		state.writable.add(path);
		app.addRecentDocument(path);
	}
	return { name: basename(path), path };
});

ipcMain.handle('write', async (event, path: string, bytes: Uint8Array) => {
	const state = stateOf(event);
	if (!state || !state.writable.has(path)) return false;
	await writeFile(path, Buffer.from(bytes));
	return true;
});

ipcMain.on('title', (event, title: string, edited: boolean) => {
	const win = windowOf(event);
	if (!win) return;
	win.setTitle(String(title));
	win.setDocumentEdited?.(Boolean(edited));
});

ipcMain.on('look', (event, dark: boolean) => {
	const win = windowOf(event);
	if (!win) return;
	win.setBackgroundColor(dark ? '#000000' : '#ffffff');
	if (process.platform === 'win32') win.setTitleBarOverlay({ color: '#00000000', symbolColor: dark ? '#ffffff' : '#000000', height: 32 });
});

ipcMain.on('ready', (event) => {
	const win = windowOf(event), state = stateOf(event);
	if (!win || !state) return;
	state.ready = true;
	if (!UNSEEN && !win.isVisible()) win.show();
	if (state.pending) {
		const path = state.pending;
		state.pending = null;
		void openInWindow(win, path);
	}
});

ipcMain.on('close', (event) => {
	const win = windowOf(event), state = stateOf(event);
	if (!win || !state) return;
	state.closing = true;
	win.close();
});

if (!app.requestSingleInstanceLock()) {
	app.quit();
} else {
	// Opening a second board (double-clicking another file) gives it a window of its own
	app.on('second-instance', (_event, argv) => {
		const file = fileIn(argv);
		const existing = BrowserWindow.getAllWindows()[0];
		if (file) createWindow(file);
		else if (existing) {
			if (existing.isMinimized()) existing.restore();
			existing.focus();
		} else createWindow(null);
	});

	app.on('window-all-closed', () => app.quit());

	void app.whenReady().then(() => {
		nativeTheme.themeSource = 'dark';
		Menu.setApplicationMenu(null);
		// The page copies and pastes pictures through the clipboard; nothing else is granted
		const allowed = ['clipboard-read', 'clipboard-sanitized-write'];
		session.defaultSession.setPermissionRequestHandler((_contents, permission, grant) => grant(allowed.includes(permission)));
		session.defaultSession.setPermissionCheckHandler((_contents, permission) => allowed.includes(permission));
		if (process.platform === 'win32') app.setAppUserModelId('dev.justin06lee.compartmentalize');
		createWindow(fileIn(process.argv));
	});
}
