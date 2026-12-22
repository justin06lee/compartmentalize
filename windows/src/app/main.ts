// The page: one board, the whole window. The board itself is the
// <compartment-board> element from the library (lib/src/editor); this file
// only joins it to the window Electron gives it (src/electron/preload.ts).

import { CompartmentBoard, defineCompartmentBoard } from '../../../lib/src/editor/element';
import type { Host } from '../../../lib/src/editor/host';

declare global {
	interface Window {
		compartmentHost?: Partial<Host>;
	}
}

defineCompartmentBoard();
const board = document.querySelector('compartment-board') as CompartmentBoard;

// The app's own bridge covers files and the window; pictures go through the
// page's clipboard either way
board.host = window.compartmentHost ?? {};
const host = board.host;
if (host.kind === 'app') board.classList.add('in-app');

host.onOpenFile(async (file) => {
	if (board.app.untouched || (await board.settle())) await board.loadFile(file);
});

host.onCloseRequest(async () => {
	if (await board.settle()) host.close();
});

host.ready();

// For the tests, and for poking at it from the console
(window as any).compartment = { app: board.app, view: board.view, chrome: board.chrome, commands: board.commands, loadFile: (file: Parameters<CompartmentBoard['loadFile']>[0]) => board.loadFile(file) };
