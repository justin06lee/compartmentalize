/**
 * Paintbrush
 * Copyright (C) 2007-2019  Michael Schreiber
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
#import "SWTool.h"

@interface SWSelectionTool : SWTool {
	NSRect clippingRect;
	NSRect lastDrawnRect;
	
	// The two images, and the one pointer to the active image
	NSBitmapImageRep *selectedImage;
	NSBitmapImageRep *selImageWithTransparency;
	NSBitmapImageRep *selImageSansTransparency;
	
	NSTimer *animationTimer;
	CGFloat dottedLineArray[2];
	NSInteger dottedLineOffset;
	NSBitmapImageRep *originalImageCopy;
	NSPoint previousPoint;
	NSPoint oldOrigin;
	BOOL isSelected;
	BOOL movingSelection;
	NSInteger deltax, deltay;
	
	BOOL shouldOmitBackground;
	
	// Resizing by a corner handle: which corner (0 when not resizing), the
	// selection as it was, and its pixels at that size
	NSInteger resizeCorner;
	NSRect resizeStart;
	NSBitmapImageRep *resizeSans;
	NSBitmapImageRep *resizeWith;

	// Freehand (lasso) selections: the outline's points in image coordinates
	// as it was drawn, and the rect it was cut from, so the outline follows
	// the selection when it's moved or resized
	NSMutableData *lassoPoints;
	NSRect shapeRect;
	BOOL lassoing;		// this drag draws a freehand outline
	BOOL lassoNext;		// the next selection is freehand, whatever the mode
	NSRect liftedRect;	// where the selection was cut from (image coordinates)
}

// Freehand is the mode when this default is on; a right-drag is always freehand
#define kSWSelectionLassoKey @"SelectionLasso"

// Posted just before a selection is put down (and its undo made), so things
// carried along with it can settle in the same undo step
extern NSString * const SWSelectionWillSettleNotification;
- (void)lassoNextSelection;

- (BOOL)isSelected;
- (NSRect)clippingRect;
- (NSRect)liftedRect;
- (BOOL)isOnSelection:(NSPoint)imagePoint;	// inside it, or on a corner handle
- (NSBitmapImageRep *)selectedImage;
- (NSBitmapImageRep *)inkImage;		// just the drawing, on clear, whatever the ink-only setting
// A pasted or dropped image, already in the canvas's (flipped) layout, as a
// selection covering rect
- (void)placeImage:(NSBitmapImageRep *)image inRect:(NSRect)rect
	 withMainImage:(NSBitmapImageRep *)main bufferImage:(NSBitmapImageRep *)buffer;
// Put it back exactly as it was lifted, leaving nothing to undo (a selection
// that took in only placed objects, no drawing)
- (void)cancelSelection;
- (void)drawNewBorder:(NSTimer *)timer;
// The canvas ends somewhere: grow it so it reaches the image rect r (and
// the selection's own rect), keeping the selection, its outline and its
// undo copy where they are in the world. YES when it grew; the caller
// redraws, since every image coordinate just moved.
- (BOOL)growCanvasToCover:(NSRect)r;
- (void)updateBackgroundOmission;

@property (assign, readonly) NSPoint oldOrigin;

@end
