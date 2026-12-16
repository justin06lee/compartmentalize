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
#import "SWLayer.h"

@class SWToolboxController;
@class SWToolbox;
@class SWTool;
@class SWDocument;
@class SWImageDataSource;
@class SWTileCache;
@class SWObjectInstance;
@class SWObjectSelection;

#define kSWMinScale 0.1
#define kSWMaxScale 32.0

// The infinite canvas on a touch screen: the Mac's SWPaintView, with fingers
// and a pencil for a mouse. One finger (or the pencil) uses the tool; two
// fingers pan and pinch to zoom; a two-finger tap undoes, three redoes; a
// double tap on a box dives into it. Same interface as the Mac's, so the
// shared document code drives both.
@interface SWPaintView : UIView
{
	SWDocument *document;	// weak
	SWLayer *layer;
	SWImageDataSource *dataSource;
	SWToolboxController *toolboxController;
	SWToolbox *toolbox;
	NSPoint currentPoint;
	BOOL isPayingAttention;		// a stroke started on the canvas and isn't over
	UITouch *strokeTouch;		// the finger or pencil drawing it

	SWViewState view;

	// Two fingers: pan and pinch
	BOOL isNavigating;
	CGFloat navStartScale;
	NSPoint navStartWorld;		// the world point under the fingers' midpoint at the start
	CGFloat navStartDistance;
	BOOL navMoved;
	NSTimeInterval navStartTime;
	NSUInteger navMaxTouches;

	// A touch that may still turn out to be the first of two: drawing waits
	// a moment before it starts, so a two-finger gesture leaves no dot
	NSTimer *strokeDelay;
	NSPoint pendingViewPoint;
	BOOL strokeStarted;

	// Press and hold still: a freehand selection
	NSTimer *holdTimer;
	NSPoint holdViewPoint;
	NSPoint holdImagePoint;

	// Placed objects: the ones picked, and moving them or resizing one by a corner
	SWObjectSelection *objectSelection;
	BOOL draggingInstance;
	BOOL startedNewSelection;		// this touch draws a new selection (which may take in objects)

	SWTileCache *bufferTiles;

	// Diving in and out
	CADisplayLink *transitionLink;
	CFTimeInterval transitionStart;
	CGFloat transitionProgress;
	BOOL transitionEntering;
	CGImageRef transitionParentImage;
	CGImageRef transitionChildImage;
	SWViewState transitionFrom, transitionTo;
	NSRect transitionParentRect;
	NSRect transitionChildRect;
	SWPortal *transitionPortal;
	void (^transitionCompletion)(void);

	BOOL showsGrid;
	CGFloat gridSpacing;
	NSColor *gridColor;
}

@property (assign, nonatomic) SWDocument *document;

- (void)setCanvasLayer:(SWLayer *)aLayer toolbox:(SWToolbox *)tb;
- (SWLayer *)canvasLayer;

// Viewing
- (SWViewState)viewState;
- (void)setViewState:(SWViewState)state;
- (SWViewState)viewStateFittingWorldRect:(NSRect)rect;
- (NSRect)visibleWorldRect;
- (NSRect)visibleImageRect;
- (CGFloat)scaleFactor;
- (void)zoomBy:(CGFloat)factor aroundWorldPoint:(NSPoint)point;
- (void)setScaleFactor:(CGFloat)scale;
- (NSPoint)worldPointFromImagePoint:(NSPoint)p;
- (NSPoint)worldPointFromViewPoint:(NSPoint)p;
- (BOOL)isTransitioning;
- (BOOL)isTracking;

- (void)prepareCanvasAroundWorldPoint:(NSPoint)p;

- (void)transitionWithParent:(SWLayer *)parentLayer
				 parentState:(SWViewState)parentState
					  portal:(SWPortal *)portal
					   child:(SWLayer *)childLayer
				  childState:(SWViewState)childState
					entering:(BOOL)entering
				  completion:(void (^)(void))completion;

// Placed objects
- (SWObjectInstance *)selectedInstance;		// the picked one, when just one is
- (NSArray *)selectedInstances;
- (void)selectInstance:(SWObjectInstance *)instance;
- (void)selectInstances:(NSArray *)list;
- (void)deselectInstance:(SWObjectInstance *)instance;
- (void)followPixelSelection:(BOOL)starting;
- (NSRect)viewRectForWorldRect:(NSRect)r;

- (void)showToast:(NSString *)text;
- (void)redisplay;				// new viewpoint, same pixels
- (void)setNeedsDisplay:(BOOL)flag;	// pixels may have changed (AppKit's name)
- (void)activeLayerDidChange;
- (void)clearOverlay;
- (IBAction)delete:(id)sender;
- (void)refreshImage:(id)sender;
- (void)cursorUpdate:(id)event;
- (BOOL)windowIsFocused;

// Leaving whatever's under way (a stroke, a selection): the Esc key's job
- (void)cancelCurrentAction;

- (void)setShowsGrid:(BOOL)shouldShowGrid;
- (void)setGridSpacing:(CGFloat)spacing;
- (void)setGridColor:(NSColor *)color;
- (BOOL)showsGrid;
- (CGFloat)gridSpacing;
- (NSColor *)gridColor;

@end
