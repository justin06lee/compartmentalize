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


#import <Cocoa/Cocoa.h>
#import "SWTool.h"

@interface SWSelectionTool : SWTool {
	NSRect clippingRect;
	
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
	BOOL isAlreadyShifting;
	NSInteger deltax, deltay;
	char direction;					// Either X or Y
	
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
- (void)lassoNextSelection;

- (BOOL)isSelected;
- (NSRect)clippingRect;
- (NSRect)liftedRect;
- (BOOL)isOnSelection:(NSPoint)imagePoint;	// inside it, or on a corner handle
- (NSBitmapImageRep *)selectedImage;
- (NSData *)imageData;
- (void)setClippingRect:(NSRect)rect forImage:(NSBitmapImageRep *)image withMainImage:(NSBitmapImageRep *)image;
// A pasted or dropped image, already in the canvas's (flipped) layout, as a
// selection covering rect
- (void)placeImage:(NSBitmapImageRep *)image inRect:(NSRect)rect
	 withMainImage:(NSBitmapImageRep *)main bufferImage:(NSBitmapImageRep *)buffer;
- (void)drawNewBorder:(NSTimer *)timer;
- (void)updateBackgroundOmission;

@property (assign, readonly) NSPoint oldOrigin;

@end
