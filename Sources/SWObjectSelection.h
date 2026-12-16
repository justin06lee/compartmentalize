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


#import "SWPlatform.h"

@class SWLayer;
@class SWObjectInstance;

// A change made to a placed object, as it was before: [instance, NSValue
// origin, NSNumber scale]. The document makes a list of them undoable.
NSArray *SWInstanceState(SWObjectInstance *instance);

// The placed objects picked on the canvas on screen, and what's being done to
// them: dragged together, resized by a corner (when there's just one), or
// carried along by a drawn selection as it's moved and resized. Both
// canvases (the Mac's and iOS's) keep one; all of it is in world coordinates.
@interface SWObjectSelection : NSObject
{
	SWLayer *canvas;
	NSMutableArray *picked;

	NSPoint moveStart;
	NSArray *startStates;		// the picked ones as they were when a drag or resize began
	BOOL moving;
	NSInteger resizeCorner;		// 1 top-left, 2 top-right, 3 bottom-left, 4 bottom-right (world y down)
	NSRect resizeStartRect;

	NSRect followFrom;			// the drawn selection's rect when they joined it
	NSArray *followStates;		// the picked ones then
	NSMutableDictionary *settled;	// instance uid -> state last made undoable, while following
}

- (void)setCanvas:(SWLayer *)aCanvas;	// a different canvas drops the picked ones
- (SWLayer *)canvas;

// What's picked: only ones still on the canvas, in the canvas's order
- (NSArray *)instances;
- (SWObjectInstance *)single;			// the one picked, if just one is
- (NSUInteger)count;
- (BOOL)containsInstance:(SWObjectInstance *)instance;
- (void)setInstances:(NSArray *)list;
- (void)addInstance:(SWObjectInstance *)instance;
- (void)removeInstance:(SWObjectInstance *)instance;
- (void)toggleInstance:(SWObjectInstance *)instance;
- (void)clear;
- (NSRect)worldBounds;					// round all of them; NSZeroRect if none

// Dragging them all together
- (void)beginMoveAtWorldPoint:(NSPoint)p;
- (void)moveToWorldPoint:(NSPoint)p;
- (NSArray *)endMove;					// the states before, of the ones that moved
- (BOOL)isMoving;

// Resizing the single one by a corner handle, keeping its shape and the
// opposite corner where it is
- (NSInteger)cornerAtWorldPoint:(NSPoint)p reach:(CGFloat)reach;	// 0 if none
- (void)beginResizeFromCorner:(NSInteger)corner;
- (void)resizeToWorldPoint:(NSPoint)p;
- (NSArray *)endResize;
- (BOOL)isResizing;

// Put back whatever a drag or resize under way has done
- (void)cancel;

// Riding along with a drawn selection: where it is now maps them from where
// it was when they joined (moved, and resized with it)
- (void)followSelectionFromWorldRect:(NSRect)rect;
- (void)followSelectionToWorldRect:(NSRect)rect;
- (NSArray *)settleFollowing;			// the states before, of the ones changed since last settled
- (void)stopFollowing;
- (BOOL)isFollowing;

// Outlines round them in the accent colour, and corner handles on a single one
- (void)drawInContext:(CGContextRef)ctx viewScale:(CGFloat)scale color:(CGColorRef)color
			 handles:(BOOL)handles handleSize:(CGFloat)handleSize;

@end
