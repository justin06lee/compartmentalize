/**
 * Paintbrush
 * Copyright (C) 2007-2019  Michael Schreiber
 * Compartmentalize changes Copyright (C) 2026  the Compartmentalize authors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */


#import "SWPlatform.h"

#define kSWMaxCanvasDimension	16384
#define kSWMaxCanvasPixels		(64ULL * 1024ULL * 1024ULL)

@class SWTileCache;

// One layer of a canvas: a sheet of pixels, all of a canvas's layers the same
// size and in the same place. The bottom one is the Background: it's the
// paper itself (opaque, canvas-coloured where untouched); the ones above it
// start out clear.
@interface SWPaintLayer : NSObject
{
	NSBitmapImageRep *bitmap;
	NSString *name;
	BOOL visible;
	NSPoint bitmapOrigin;	// world point of the bitmap's top-left pixel
	SWTileCache *tiles;		// what's on screen of it, kept by the paint view
	NSString *uid;			// stable within its canvas: "bg" for the Background
}

@property (retain) NSBitmapImageRep *bitmap;
@property (copy) NSString *uid;
@property (copy) NSString *name;
@property (assign) BOOL visible;
@property (assign) NSPoint bitmapOrigin;
@property (retain) SWTileCache *tiles;

@end


// A layer's pixels kept for undo, with the world frame they cover. Kept as
// tiles on a fixed grid in the world: blank ones aren't kept at all, ones
// that haven't changed since the layer's last snapshot are shared with it,
// and the rest are packed. So a step costs what it changed, not the whole
// layer, and undo can go back as far as you like.
// While a board is shared, other people's strokes are written into the
// snapshots of the layer they land on too, so undoing your own stroke
// doesn't wipe theirs.
@class SWSnapTile;
@interface SWLayerSnapshot : NSObject
{
	SWPaintLayer *layer;	// weak: only ever compared
	NSRect frame;
	uint32_t blank;			// what an empty pixel was: the paper on the Background, clear above
	NSInteger tx0, ty0, cols, rows;
	SWSnapTile **tiles;		// cols * rows, NULL where the tile is blank
	uint64_t seq;
}
// autoreleased; nil on failure
+ (SWLayerSnapshot *)snapshotOfLayer:(SWPaintLayer *)l frame:(NSRect)worldFrame blank:(uint32_t)blankPixel;
+ (void)enumerateSnapshotsOfLayer:(SWPaintLayer *)l usingBlock:(void (^)(SWLayerSnapshot *snapshot))block;
// One pixel changed under it (someone else's stroke on a shared board)
- (void)writePixel:(uint32_t)raw atWorldX:(NSInteger)x y:(NSInteger)y;
+ (void)settleWrites;	// after a run of writePixel:: pack what they touched again
// Its pixels into a bitmap's rows (stored like a bitmap's: image row y at
// height - 1 - y), its frame's corner going at image point (dx, dy)
- (void)writeToBitmapData:(unsigned char *)dst width:(NSInteger)w height:(NSInteger)h
			  bytesPerRow:(NSInteger)bpr atX:(NSInteger)dx y:(NSInteger)dy;
+ (NSUInteger)totalBytes;	// what every snapshot alive is holding
@property (readonly) NSRect frame;
@property (readonly) SWPaintLayer *layer;
@end


// The pixels of one infinite canvas.
//
// The canvas is infinite, but its pixels live in finite bitmaps that are
// anchored somewhere in "world" space and grow on demand. Tools keep drawing
// in image coordinates (0,0 = the bitmap's top-left pixel); the view converts
// between world and image coordinates with -origin.
//
// A canvas has one or more layers, bottom first. Tools draw into the active
// one: -mainImage is its bitmap.
//
// Image coordinate (x, y) is stored at memory row (pixelsHigh - 1 - y), the
// same pre-flipped layout Paintbrush has always used for its flipped views.
@interface SWImageDataSource : NSObject
{
	NSMutableArray *paintLayers;	// SWPaintLayer, bottom first
	NSInteger activeIndex;
	NSInteger nextLayerNumber;
	NSBitmapImageRep * bufferImage;	// The buffer drawn to for temporary actions

	NSSize size;			// Cached size
	NSPoint origin;			// World coordinate of the bitmap's top-left pixel
	NSColor *canvasColor;	// What the infinite canvas is "made of" outside the ink
	uint32_t cachedCanvasPixel;
	BOOL canvasPixelValid;
}

// Initializers
- (id)initWithWorldRect:(NSRect)rect;
- (id)initWithWorldRect:(NSRect)rect canvasColor:(NSColor *)color;
- (id)initWithData:(NSData *)data;
- (id)initWithPasteboard;
- (id)initWithBitmap:(NSBitmapImageRep *)bitmap atOrigin:(NSPoint)origin;
- (id)initWithBitmap:(NSBitmapImageRep *)bitmap atOrigin:(NSPoint)origin canvasColor:(NSColor *)color;

// The infinite canvas: make sure the bitmaps cover a world rectangle, growing
// them (in generous chunks) if needed. Returns YES if they were reallocated.
- (BOOL)ensureCoversWorldRect:(NSRect)worldRect;
- (NSRect)worldFrame;

// Layers, bottom first. The bottom one (the Background) can't be removed or
// moved; there's always at least that one.
- (NSArray *)paintLayers;
- (NSUInteger)layerCount;
- (SWPaintLayer *)activeLayer;
- (NSInteger)activeLayerIndex;
- (void)setActiveLayerIndex:(NSInteger)index;
- (BOOL)isBackgroundActive;
- (SWPaintLayer *)makeLayerNamed:(NSString *)name;	// clear, this canvas's size (autoreleased)
- (NSString *)nextLayerName;
- (void)insertLayer:(SWPaintLayer *)l atIndex:(NSUInteger)index;
- (void)removeLayerAtIndex:(NSUInteger)index;
- (void)moveLayerAtIndex:(NSUInteger)from toIndex:(NSUInteger)to;
// Put these layers (some of this canvas's, not the Background) in this order,
// bottom first, in the places they hold between them now; the active layer stays active
- (void)arrangeLayers:(NSArray *)someLayersBottomFirst;
@property (assign) NSInteger nextLayerNumber;

- (SWPaintLayer *)layerWithUID:(NSString *)uid;

// Undo support: put back a snapshot of a layer's pixels. Restoring never
// shrinks the canvas: pixels outside the snapshot's frame stay as they are.
- (void)restoreLayer:(SWPaintLayer *)l fromSnapshot:(SWLayerSnapshot *)snapshot;

// What you see: the canvas colour with the visible layers over it. Just the
// Background itself when that's all there is (autoreleased; don't keep it).
- (NSBitmapImageRep *)visibleImage;
- (NSColor *)visibleColorAtImagePoint:(NSPoint)point;

// The bounding box (image coordinates) of everything that isn't blank canvas
- (NSRect)contentBounds;
- (NSRect)inkWorldBounds;	// where anything is drawn, layers and overlay, in the world

// The infinite canvas's own colour: everything not drawn on, including
// everywhere the bitmap doesn't reach yet. New canvases get the default for
// the current appearance; an "infinite" bucket fill changes it.
@property (nonatomic, retain) NSColor *canvasColor;

// The canvas colour exactly as the Background stores it
- (uint32_t)canvasPixel;

// Nothing drawn on any layer, and the canvas its plain default colour
- (BOOL)isEmpty;

// Is this pixel untouched canvas, as you see it?
- (BOOL)isCanvasColorAtImagePoint:(NSPoint)point inImage:(NSBitmapImageRep *)image;

// Accessing information about the image source
@property (readonly) NSSize size;
@property (readonly) NSPoint origin;
@property (readonly) NSBitmapImageRep * mainImage;		// the active layer's pixels
@property (readonly) NSBitmapImageRep * baseImage;		// the Background's
@property (readonly) NSBitmapImageRep * bufferImage;

@end
