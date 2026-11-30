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


#import <Cocoa/Cocoa.h>

// The pixels of one infinite canvas.
//
// The canvas is infinite, but its pixels live in a finite bitmap that is
// anchored somewhere in "world" space and grows on demand. Tools keep drawing
// in image coordinates (0,0 = the bitmap's top-left pixel); the view converts
// between world and image coordinates with -origin.
//
// Image coordinate (x, y) is stored at memory row (pixelsHigh - 1 - y), the
// same pre-flipped layout Paintbrush has always used for its flipped views.
@interface SWImageDataSource : NSObject
{
	NSBitmapImageRep * mainImage;	// The main storage image
	NSBitmapImageRep * bufferImage;	// The buffer drawn to for temporary actions

	NSSize size;			// Cached size
	NSPoint origin;			// World coordinate of the bitmap's top-left pixel
	NSColor *canvasColor;	// What the infinite canvas is "made of" outside the ink
}

// Initializers
- (id)initWithWorldRect:(NSRect)rect;
- (id)initWithURL:(NSURL *)url;
- (id)initWithData:(NSData *)data;
- (id)initWithPasteboard;
- (id)initWithBitmap:(NSBitmapImageRep *)bitmap atOrigin:(NSPoint)origin;

// The infinite canvas: make sure the bitmap covers a world rectangle, growing
// it (in generous chunks) if needed. Returns YES if the bitmap was reallocated.
- (BOOL)ensureCoversWorldRect:(NSRect)worldRect;
- (NSRect)worldFrame;

// Undo support: a raw snapshot of the pixels plus the frame they cover
- (NSData *)copyMainImageData;
- (void)restoreMainImageFromData:(NSData *)rawData worldFrame:(NSRect)frame;
- (void)restoreBufferImageFromData:(NSData *)tiffData; // For pasting

// The bounding box (image coordinates) of everything that isn't blank canvas
- (NSRect)contentBounds;

// The infinite canvas's own colour: everything not drawn on, including
// everywhere the bitmap doesn't reach yet. New canvases get the default for
// the current appearance; an "infinite" bucket fill changes it.
@property (nonatomic, retain) NSColor *canvasColor;

// Is this pixel untouched canvas?
- (BOOL)isCanvasColorAtImagePoint:(NSPoint)point;

// Accessing information about the image source
@property (readonly) NSSize size;
@property (readonly) NSPoint origin;
@property (readonly) NSBitmapImageRep * mainImage;
@property (readonly) NSBitmapImageRep * bufferImage;

@end
