// The editor: a board you can draw on, as an element any web page or app
// can show. Needs a browser (or a webview: Electron, Wails, Tauri).
//
//   import { defineCompartmentBoard } from 'compartmentalize/editor';
//   defineCompartmentBoard();		// then <compartment-board> works

export { CompartmentBoard, defineCompartmentBoard, type BoardChange } from './element';
export { type Host, type OpenedFile, webHost } from './host';
export { App, type ToolId, type Appearance } from './app';
