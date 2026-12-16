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

#if TARGET_OS_IPHONE
// The iPhone and iPad app has its own (ios/Compartmentalize)
#import "SWPaintViewIOS.h"
#else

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

// An infinite canvas. Shows one SWLayer at a time, pans (space-drag, scroll,
// middle-drag) and zooms (pinch, ⌘-scroll, the zoom tool) without bounds,
// and animates diving into and out of dream boxes.
@interface SWPaintView : NSView
{
	// Have a connection to the SWDocument instance that owns this view
	IBOutlet SWDocument *document;

	SWLayer *layer;
	SWImageDataSource *dataSource;
	SWToolboxController *toolboxController;
	SWToolbox *toolbox;

	NSPoint currentPoint;
	BOOL isPayingAttention;		// a stroke started on the canvas and isn't over

	// Where we're looking: world point at the centre of the view, and zoom
	SWViewState view;

	// Panning
	BOOL spaceDown;
	BOOL commandDown;
	BOOL isPanning;
	BOOL rightDragging;		// a right-drag, erasing with a borrowed eraser
	
	// Press and hold still: the press becomes a freehand selection
	NSTimer *holdTimer;
	NSPoint holdViewPoint;	// where the press was, on screen
	NSPoint holdImagePoint;
	NSPoint panStartMouse;
	NSPoint panStartCenter;
	BOOL panMoved;
	SWPortal *panPortal;	// ⌘-pressed on this box: a ⌘-click without a drag dives in

	// The dream box under the pointer, when it would be clickable
	SWPortal *hoveredPortal;

	// Placed objects: the ones picked (any tool picks one with a click, ⇧ adds
	// more, a drawn selection takes in the ones inside it), the one under the
	// pointer, and dragging or resizing them
	SWObjectSelection *objectSelection;
	SWObjectInstance *hoveredInstance;
	SWObjectInstance *panInstance;	// ⌘-pressed on this one: a ⌘-click shows where it's used
	BOOL draggingInstance;			// moving the picked ones, or resizing one by a corner
	BOOL hoveringHandle;
	BOOL startedNewSelection;		// this press draws a new selection (which may take in objects)

	// What's on screen, cut into tiles
	SWTileCache *bufferTiles;	// each layer keeps its own tiles

	// Diving in/out animation
	NSTimer *transitionTimer;
	CFTimeInterval transitionStart;
	CGFloat transitionProgress;
	BOOL transitionEntering;
	CGImageRef transitionParentImage;
	CGImageRef transitionChildImage;
	SWViewState transitionFrom, transitionTo;
	NSRect transitionParentRect;	// parent world rect covered by the parent snapshot
	NSRect transitionChildRect;		// parent world rect covered by the child snapshot
	SWPortal *transitionPortal;
	void (^transitionCompletion)(void);

	// Grid related
	BOOL showsGrid;
	CGFloat gridSpacing;
	NSColor *gridColor;
}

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
- (BOOL)isTransitioning;
- (BOOL)isTracking;		// a stroke or a right-drag is under way

// The infinite canvas: grow the bitmap so it covers the screen around a point
- (void)prepareCanvasAroundWorldPoint:(NSPoint)p;

// Diving: animate from the parent canvas into a box's child canvas (or back)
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
- (void)selectInstance:(SWObjectInstance *)instance;	// nil: none
- (void)selectInstances:(NSArray *)list;
- (void)deselectInstance:(SWObjectInstance *)instance;
- (void)followPixelSelection:(BOOL)starting;	// the picked ones ride along with the drawn selection
- (NSRect)viewRectForWorldRect:(NSRect)r;

- (void)showToast:(NSString *)text;
- (void)redisplay;	// new viewpoint, same pixels
- (void)activeLayerDidChange;	// the active layer's pixels changed (anywhere)
- (void)clearOverlay;
- (IBAction)delete:(id)sender;
- (void)refreshImage:(id)sender;
- (void)cursorUpdate:(NSEvent *)event;
- (BOOL)windowIsFocused;	// the click that focuses the window does nothing else

// Grid related
- (void)setShowsGrid:(BOOL)shouldShowGrid;
- (void)setGridSpacing:(CGFloat)spacing;
- (void)setGridColor:(NSColor *)color;
- (BOOL)showsGrid;
- (CGFloat)gridSpacing;
- (NSColor *)gridColor;

@end

#endif
