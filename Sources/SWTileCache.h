/**
 * Compartmentalize
 * Copyright (C) 2026  the Compartmentalize authors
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

// Draws a (possibly huge) bitmap by only ever touching the part on screen.
//
// The bitmap is cut into square tiles; each tile becomes a small CGImage the
// first time it's needed and is reused until the pixels under it change.
// Drawing a frame therefore costs the visible tiles, not the whole canvas,
// and a brush stroke only re-copies the few tiles it touched.
@interface SWTileCache : NSObject
{
	NSBitmapImageRep *source;	// weak: the bitmap the tiles were cut from
	NSInteger sourceWidth, sourceHeight;
	NSMutableDictionary *tiles;	// tile index -> CGImage, or NSNull for a blank tile
	BOOL skipsBlankTiles;
}

// Blank (fully transparent) tiles are remembered and not drawn: good for
// overlays that are mostly empty
- (id)initSkippingBlankTiles:(BOOL)skip;

// Draw the part of the bitmap inside worldRect; the bitmap's top-left pixel
// sits at origin. The context maps world coordinates with y pointing down.
- (void)drawBitmap:(NSBitmapImageRep *)bitmap
		  atOrigin:(NSPoint)origin
		 worldRect:(NSRect)worldRect
		 inContext:(CGContextRef)ctx;

// Pixels changed: forget the tiles under this rect (bitmap coordinates)
- (void)invalidateImageRect:(NSRect)rect;
- (void)invalidateAll;

@end
