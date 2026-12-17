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

@class SWToolboxController;
@class SWDocument;

typedef enum 
{
	MOUSE_DOWN, 
	MOUSE_DRAGGED,
	MOUSE_UP,
	MOUSE_MOVED
} SWMouseEvent;

@interface SWTool : NSObject
{
	NSColor *frontColor;
	NSColor *backColor;
	NSBitmapImageRep *drawToMe;
	NSBitmapImageRep *_mainImage;
	NSBitmapImageRep *_bufferImage;
	NSBezierPath *path;
	CGFloat lineWidth;
	BOOL shouldFill;
	BOOL shouldStroke;
	NSUInteger flags;
	NSPoint savedPoint;
	NSRect redrawRect, savedRect;
	SWToolboxController *toolboxController;
	
	NSCursor *customCursor;

	// The canvas couldn't grow under this stroke; said once per time it happens
	BOOL canvasFull, canvasFullUnsaid;
	
	// We need to talk to the document once in a while
	SWDocument *document;
}

- (id)initWithController:(SWToolboxController *)controller;

// Some setters
- (void)setFrontColor:(NSColor *)front;
- (void)setBackColor:(NSColor *)back;
- (void)setLineWidth:(CGFloat)width;
- (void)setShouldFill:(BOOL)fill stroke:(BOOL)stroke;


- (NSPoint)savedPoint;
- (NSColor *)drawingColor;
- (void)setSavedPoint:(NSPoint)aPoint;
- (void)tieUpLooseEnds;
- (void)abandonStroke;	// forget a stroke that was started but won't be finished
- (void)mouseHasMoved:(NSPoint)aPoint;
- (void)deleteKey;

// The canvas ends somewhere, and a stroke can run past it. Tools that draw
// as they're dragged say so, and the canvas grows under the stroke: p is
// where the stroke has got to (image coordinates), visible what's on screen.
// YES when it grew; every image coordinate just moved, so the caller works
// its point out again and redraws.
- (BOOL)growsCanvasWhileDragging;
- (CGFloat)strokeReach;		// how far from the pointer the tool's ink can land
- (BOOL)growCanvasForStrokeAt:(NSPoint)p visible:(NSRect)visibleImageRect;
// YES once, when the canvas is as big as it gets and the stroke ran off it
- (BOOL)takeCanvasFullWarning;
- (void)noteCanvasFull:(BOOL)full;
// Image coordinates count from the canvas's corner, which moved by d; the
// canvas was oldSize before
- (void)canvasDidShiftBy:(NSPoint)d oldSize:(NSSize)oldSize;

// Used for faster drawing: don't redraw the entire screen, just this portion
- (NSRect)addRedrawRectFromPoint:(NSPoint)p1 toPoint:(NSPoint)p2;
- (NSRect)addRectToRedrawRect:(NSRect)newRect;
- (NSRect)invalidRect;
- (void)resetRedrawRect;

@property (readonly) BOOL shouldShowFillOptions;
@property (readonly) BOOL shouldShowTransparencyOptions;
@property (assign) NSUInteger flags;
@property (assign, readwrite) SWDocument *document;

@end


// Abstract category on SWTool -- the base class doesn't implement these methods at all
@interface SWTool (Abstract)
- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end;
- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event;
- (NSCursor *)cursor;

@end
