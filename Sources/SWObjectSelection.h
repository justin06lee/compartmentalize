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
@class SWSelectionTool;

// A change made to a placed object, as it was before: [instance, NSValue
// origin, NSNumber scale, NSNumber rotation]. The document makes a list of
// them undoable.
NSArray *SWInstanceState(SWObjectInstance *instance);
NSArray *SWMakeInstanceState(SWObjectInstance *instance, NSPoint origin, CGFloat scale, CGFloat rotation);
void SWApplyInstanceState(NSArray *state);		// put its instance back the way the state says

// How far above a picked object its turning handle stands, in screen points
#define kSWTurnStalk 22.0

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
	BOOL turning;				// the single one, by the handle above it
	CGFloat turnStart;			// the angle the pointer was at, from its middle, when that began

	NSRect followFrom;			// the drawn selection's rect when they joined it
	NSArray *followStates;		// the picked ones then
	NSMutableDictionary *settled;	// instance uid -> state last made undoable, while following
	BOOL followTurning;			// the drawn selection is mid-turn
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

// Turning the single one about its middle, by the round handle above it.
// It catches on the quarter turns; snapping goes in steps of 15°.
- (BOOL)turnHandleAtWorldPoint:(NSPoint)p reach:(CGFloat)reach viewScale:(CGFloat)scale;
- (void)beginTurnAtWorldPoint:(NSPoint)p;
- (void)turnToWorldPoint:(NSPoint)p snapping:(BOOL)snap;
- (NSArray *)endTurn;
- (BOOL)isTurning;

// Put back whatever a drag, resize or turn under way has done
- (void)cancel;

// Riding along with a drawn selection: where it is now maps them from where
// it was when they joined (moved, resized and turned with it)
- (void)followSelectionFromWorldRect:(NSRect)rect;
- (void)followSelectionToWorldRect:(NSRect)rect;
// ...read off the selection tool itself (origin: the canvas's, since the
// tool counts from the canvas's corner), which knows when it's being turned
- (void)followSelectionTool:(SWSelectionTool *)tool origin:(NSPoint)origin;
- (NSArray *)settleFollowing;			// the states before, of the ones changed since last settled
- (void)stopFollowing;
- (BOOL)isFollowing;

// Outlines round them in the accent colour, and on a single one the corner
// handles and the turning handle
- (void)drawInContext:(CGContextRef)ctx viewScale:(CGFloat)scale color:(CGColorRef)color
			 handles:(BOOL)handles handleSize:(CGFloat)handleSize;

@end
