// Compartmentalize boards as a library.
//
//   core: the board itself (read and write .compartment files, canvases,
//         layers, dream boxes, drawing, undo), with no window
//   see:  a board put in front of a model (an outline in words, pictures of
//         any part of it, a whole board packed up)
//   act:  a board in an agent's hands (draw in plain steps, make boxes, go
//         inside them, save)

export * from './core/board';
export * from './core/raster';
export * from './core/undo';
export { type Bitmap, decodePng, encodePng, newBitmap } from './core/png';
export { genericToSrgb, srgbToGeneric, hexFromRgb, rgbFromHex } from './core/color';
export * from './see/picture';
export * from './see/outline';
export * from './see/pack';
export { eachDot, textSize } from './see/font';
export * from './act/session';
