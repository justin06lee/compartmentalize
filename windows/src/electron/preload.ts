// The page's way out to the window, files and clipboard (see src/app/host.ts).
import { contextBridge, ipcRenderer } from 'electron';

contextBridge.exposeInMainWorld('compartmentHost', {
	kind: 'app',
	open: () => ipcRenderer.invoke('open'),
	saveAs: (suggested: string, bytes: Uint8Array, kind: string) => ipcRenderer.invoke('save-as', suggested, bytes, kind),
	write: (path: string, bytes: Uint8Array) => ipcRenderer.invoke('write', path, bytes),
	setTitle: (title: string, edited: boolean) => ipcRenderer.send('title', title, edited),
	setLook: (dark: boolean) => ipcRenderer.send('look', dark),
	onOpenFile: (handler: (file: unknown) => void) => ipcRenderer.on('open-file', (_event, file) => handler(file)),
	onCloseRequest: (handler: () => void) => ipcRenderer.on('close-request', () => handler()),
	close: () => ipcRenderer.send('close'),
	ready: () => ipcRenderer.send('ready'),
});
