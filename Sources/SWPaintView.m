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


#import "SWObject.h"
#import "SWObjectSelection.h"
#import "SWPaintView.h"
#import "SWToolList.h"
#import "SWToolbox.h"
#import "SWToolboxController.h"
#import "SWAppController.h"
#import "SWDocument.h"
#import "SWImageDataSource.h"
#import "SWTileCache.h"
#import <QuartzCore/QuartzCore.h>

// The bitmap only grows this far around a click, so zoomed-out clicks don't
// allocate gigabytes of empty canvas
#define kSWMaxGrowthRadius 2048.0
#define kSWTransitionDuration 0.62
// Press and hold this long, within this many points, to select instead
#define kSWHoldToSelect 0.45
#define kSWHoldSlop 4.0

static CGFloat SWClamp(CGFloat v, CGFloat lo, CGFloat hi)
{
	if (!isfinite(v)) return lo;
	return v < lo ? lo : (v > hi ? hi : v);
}

static CGFloat SWSmoothstep(CGFloat a, CGFloat b, CGFloat x)
{
	CGFloat t = SWClamp((x - a) / (b - a), 0, 1);
	return t * t * (3 - 2 * t);
}

static CGFloat SWEaseInOut(CGFloat t)
{
	return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2;
}


@interface SWPaintView (Private)
- (NSPoint)worldPointFromViewPoint:(NSPoint)p;
- (NSPoint)viewPointFromWorldPoint:(NSPoint)p;
- (NSRect)viewRectFromWorldRect:(NSRect)r;
- (NSRect)worldRectFromViewRect:(NSRect)r;
- (NSPoint)imagePointFromEvent:(NSEvent *)event;
- (void)applyViewState:(SWViewState)state toContext:(CGContextRef)ctx;
- (void)invalidateImageRect:(NSRect)imageRect;
- (void)updateHoverAtViewPoint:(NSPoint)p;
- (NSCursor *)currentCursor;
- (BOOL)wantsPortalHover;
- (void)drawTransitionInContext:(CGContextRef)ctx;
- (CGImageRef)newSnapshotOfLayer:(SWLayer *)l state:(SWViewState)state CF_RETURNS_RETAINED;
- (void)cancelTransitionWithoutCompletion;
- (void)handlePrimaryMouseDown:(NSEvent *)event;
- (void)handlePrimaryMouseDragged:(NSEvent *)event;
- (void)handlePrimaryMouseUp:(NSEvent *)event;
@end


@implementation SWPaintView

- (id)initWithFrame:(NSRect)frame
{
	self = [super initWithFrame:frame];
	if (self)
	{
		view.center = NSZeroPoint;
		view.scale = 1.0;
	}
	return self;
}


- (id)initWithCoder:(NSCoder *)coder
{
	self = [super initWithCoder:coder];
	if (self)
	{
		view.center = NSZeroPoint;
		view.scale = 1.0;
	}
	return self;
}


- (void)awakeFromNib
{
	if (!isfinite(view.scale) || view.scale <= 0)
		view.scale = 1.0;
	
	// Since macOS 14 views may draw outside their bounds; the canvas mustn't
	[self setClipsToBounds:YES];
}


- (void)cancelTransitionWithoutCompletion
{
	[transitionTimer invalidate];
	transitionTimer = nil;
	if (transitionParentImage) {
		CGImageRelease(transitionParentImage);
		transitionParentImage = NULL;
	}
	if (transitionChildImage) {
		CGImageRelease(transitionChildImage);
		transitionChildImage = NULL;
	}
	[transitionPortal release];
	transitionPortal = nil;
	[transitionCompletion release];
	transitionCompletion = nil;
}


- (void)windowDidResignKey:(NSNotification *)note
{
	spaceDown = NO;
	commandDown = NO;
	[holdTimer invalidate];
	holdTimer = nil;
	if (isPanning) {
		isPanning = NO;
		[panPortal release];
		panPortal = nil;
	}
	[self cursorUpdate:nil];
}


- (void)viewWillMoveToWindow:(NSWindow *)newWindow
{
	NSWindow *oldWindow = [self window];
	if (oldWindow) {
		[[NSNotificationCenter defaultCenter] removeObserver:self
														name:NSWindowDidResignKeyNotification
													  object:oldWindow];
	}
	if (newWindow == nil) {
		[self cancelTransitionWithoutCompletion];
		[holdTimer invalidate];
		holdTimer = nil;
		isPanning = NO;
		spaceDown = NO;
		commandDown = NO;
		[panPortal release];
		panPortal = nil;
	} else {
		[[NSNotificationCenter defaultCenter] addObserver:self
												 selector:@selector(windowDidResignKey:)
													 name:NSWindowDidResignKeyNotification
												   object:newWindow];
	}
	[super viewWillMoveToWindow:newWindow];
}


- (void)setCanvasLayer:(SWLayer *)aLayer toolbox:(SWToolbox *)tb
{
	if (tb && tb != toolbox)
	{
		[toolbox release];
		toolbox = [tb retain];
	}

	[aLayer retain];
	[layer release];
	layer = aLayer;

	[dataSource release];
	dataSource = [[layer dataSource] retain];

	[hoveredPortal release];
	hoveredPortal = nil;
	[panPortal release];
	panPortal = nil;
	[[self objectSelection] setCanvas:layer];
	[hoveredInstance release];
	hoveredInstance = nil;
	[panInstance release];
	panInstance = nil;
	draggingInstance = NO;

	if (!toolboxController)
	{
		toolboxController = [SWToolboxController sharedToolboxPanelController];
		isPayingAttention = NO;

		[self addTrackingArea:[[[NSTrackingArea alloc] initWithRect:NSZeroRect
															options:NSTrackingMouseMoved | NSTrackingCursorUpdate
							   | NSTrackingEnabledDuringMouseDrag | NSTrackingActiveInKeyWindow
							   | NSTrackingInVisibleRect
															  owner:self
														   userInfo:nil] autorelease]];
		[[self window] setAcceptsMouseMovedEvents:YES];

		// Grid related
		showsGrid = NO;
		gridSpacing = 1;
		gridColor = [[NSColor gridColor] retain];

		// Set up drag stuff
		[self registerForDraggedTypes:[NSArray arrayWithObjects:NSPasteboardTypeFileURL, NSPasteboardTypeTIFF,
									   NSPasteboardTypePNG, nil]];
	}

	[self cursorUpdate:nil];
	[self setNeedsDisplay:YES];
}


- (SWLayer *)canvasLayer
{
	return layer;
}


- (void)dealloc
{
	[self cancelTransitionWithoutCompletion];
	[holdTimer invalidate];
	holdTimer = nil;
	[hoveredPortal release];
	[panPortal release];
	[[NSNotificationCenter defaultCenter] removeObserver:self name:SWSelectionWillSettleNotification object:nil];
	[objectSelection release];
	[hoveredInstance release];
	[panInstance release];
	[bufferTiles release];
	[layer release];
	[dataSource release];
	[toolbox release];
	[gridColor release];
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[super dealloc];
}


#pragma mark Coordinates

- (NSPoint)worldPointFromViewPoint:(NSPoint)p
{
	NSRect b = [self bounds];
	return NSMakePoint(view.center.x + (p.x - NSMidX(b)) / view.scale,
					   view.center.y + (p.y - NSMidY(b)) / view.scale);
}


- (NSPoint)viewPointFromWorldPoint:(NSPoint)p
{
	NSRect b = [self bounds];
	return NSMakePoint((p.x - view.center.x) * view.scale + NSMidX(b),
					   (p.y - view.center.y) * view.scale + NSMidY(b));
}


- (NSRect)viewRectFromWorldRect:(NSRect)r
{
	NSPoint a = [self viewPointFromWorldPoint:r.origin];
	return NSMakeRect(a.x, a.y, r.size.width * view.scale, r.size.height * view.scale);
}


- (NSRect)worldRectFromViewRect:(NSRect)r
{
	NSPoint a = [self worldPointFromViewPoint:r.origin];
	return NSMakeRect(a.x, a.y, r.size.width / view.scale, r.size.height / view.scale);
}


- (NSPoint)worldPointFromImagePoint:(NSPoint)p
{
	NSPoint o = [dataSource origin];
	return NSMakePoint(p.x + o.x, p.y + o.y);
}


- (NSPoint)imagePointFromEvent:(NSEvent *)event
{
	NSPoint viewPoint = [self convertPoint:[event locationInWindow] fromView:nil];
	NSPoint world = [self worldPointFromViewPoint:viewPoint];
	NSPoint o = [dataSource origin];
	return NSMakePoint(floor(world.x - o.x), floor(world.y - o.y));
}


- (void)applyViewState:(SWViewState)state toContext:(CGContextRef)ctx
{
	NSRect b = [self bounds];
	CGContextTranslateCTM(ctx, NSMidX(b), NSMidY(b));
	CGContextScaleCTM(ctx, state.scale, state.scale);
	CGContextTranslateCTM(ctx, -state.center.x, -state.center.y);
}


- (NSRect)visibleWorldRectForState:(SWViewState)state
{
	CGFloat scale = (isfinite(state.scale) && state.scale > 0) ? state.scale : 1.0;
	NSSize s = [self bounds].size;
	return NSMakeRect(state.center.x - s.width / (2 * scale),
					  state.center.y - s.height / (2 * scale),
					  s.width / scale, s.height / scale);
}


- (NSRect)visibleWorldRect
{
	return [self visibleWorldRectForState:view];
}


- (NSRect)visibleImageRect
{
	NSRect r = [self visibleWorldRect];
	NSPoint o = [dataSource origin];
	r.origin.x -= o.x;
	r.origin.y -= o.y;
	return r;
}


#pragma mark View state

- (SWViewState)viewState
{
	return view;
}


- (void)setViewState:(SWViewState)state
{
	if (!isfinite(state.scale) || state.scale <= 0)
		state.scale = 1.0;
	state.scale = SWClamp(state.scale, kSWMinScale, kSWMaxScale);
	if (!isfinite(state.center.x) || !isfinite(state.center.y))
		state.center = view.center;
	view = state;
	[document viewStateDidChange];
	[self redisplay];
}


- (SWViewState)viewStateFittingWorldRect:(NSRect)rect
{
	NSSize s = [self bounds].size;
	SWViewState state;
	state.center = NSMakePoint(NSMidX(rect), NSMidY(rect));
	state.scale = MIN(s.width / NSWidth(rect), s.height / NSHeight(rect));
	if (!isfinite(state.scale) || state.scale <= 0)
		state.scale = 1.0;
	state.scale = SWClamp(state.scale, kSWMinScale, kSWMaxScale);
	return state;
}


- (CGFloat)scaleFactor
{
	return view.scale;
}


- (void)setScaleFactor:(CGFloat)scale
{
	SWViewState state = view;
	state.scale = scale;
	[self setViewState:state];
}


- (void)zoomBy:(CGFloat)factor aroundWorldPoint:(NSPoint)p
{
	if (!isfinite(factor) || factor <= 0)
		return;
	// Keep p under the same spot on screen
	CGFloat newScale = SWClamp(view.scale * factor, kSWMinScale, kSWMaxScale);
	CGFloat ratio = view.scale / newScale;
	SWViewState state;
	state.scale = newScale;
	state.center = NSMakePoint(p.x + (view.center.x - p.x) * ratio,
							   p.y + (view.center.y - p.y) * ratio);
	[self setViewState:state];
}


- (BOOL)isTracking
{
	if (draggingInstance)
		return YES;
	return isPayingAttention || rightDragging;
}


- (BOOL)isTransitioning
{
	return transitionTimer != nil;
}


#pragma mark Drawing

- (void)drawRect:(NSRect)rect
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];

	if (transitionTimer)
	{
		[self drawTransitionInContext:ctx];
		return;
	}

	CGContextSaveGState(ctx);
	[self applyViewState:view toContext:ctx];

	// Crisp pixels when zoomed in, smooth when zoomed out
	CGContextSetInterpolationQuality(ctx, view.scale >= 1.0 ? kCGInterpolationNone : kCGInterpolationMedium);

	// Only what's on screen: the canvas colour, then the visible tiles of
	// the pixels and of the tool's overlay, then the boxes
	NSRect worldRect = NSInsetRect([self worldRectFromViewRect:rect], -2, -2);
	CGContextSetFillColorWithColor(ctx, [[dataSource canvasColor] CGColor]);
	CGContextFillRect(ctx, NSRectToCGRect(worldRect));
	if (!bufferTiles)
		bufferTiles = [[SWTileCache alloc] initSkippingBlankTiles:YES];
	NSArray *sheets = [dataSource paintLayers];
	NSInteger active = [dataSource activeLayerIndex];
	for (NSInteger i = 0; i < (NSInteger)[sheets count]; i++)
	{
		SWPaintLayer *sheet = [sheets objectAtIndex:i];
		if ([sheet visible])
		{
			// The Background is opaque everywhere; the layers above are
			// mostly clear, and their empty tiles cost nothing
			if (![sheet tiles])
				[sheet setTiles:[[[SWTileCache alloc] initSkippingBlankTiles:(i > 0)] autorelease]];
			[[sheet tiles] drawBitmap:[sheet bitmap] atOrigin:[dataSource origin] worldRect:worldRect inContext:ctx];
		}
		if (i == active)
			[bufferTiles drawBitmap:[dataSource bufferImage] atOrigin:[dataSource origin] worldRect:worldRect inContext:ctx];
	}
	[layer drawObjectsInContext:ctx worldRect:worldRect];
	[layer drawPortalsInContext:ctx worldRect:worldRect highlighting:hoveredPortal];

	// The picked objects: thin outlines in the accent colour, and corner
	// handles to resize one
	[objectSelection drawInContext:ctx viewScale:view.scale color:[[NSColor controlAccentColor] CGColor]
						   handles:YES handleSize:7.0];

	// The grid lines sit on pixel boundaries
	if (showsGrid && view.scale > 2.0)
	{
		CGFloat spacing = MAX(1.0, gridSpacing);
		CGFloat xStart = floor(NSMinX(worldRect) / spacing) * spacing;
		CGFloat yStart = floor(NSMinY(worldRect) / spacing) * spacing;
		CGFloat xEnd = NSMaxX(worldRect);
		CGFloat yEnd = NSMaxY(worldRect);
		NSInteger nx = (xEnd >= xStart) ? (NSInteger)floor((xEnd - xStart) / spacing) + 1 : 0;
		NSInteger ny = (yEnd >= yStart) ? (NSInteger)floor((yEnd - yStart) / spacing) + 1 : 0;
		NSInteger totalLines = nx + ny;
		if (totalLines > 0 && totalLines <= 100000)
		{
			size_t pointCount = (size_t)totalLines * 2;
			CGPoint stackPts[512];
			CGPoint *pts = (pointCount <= 512) ? stackPts : (CGPoint *)malloc(pointCount * sizeof(CGPoint));
			if (pts)
			{
				size_t idx = 0;
				for (NSInteger i = 0; i < nx; i++)
				{
					CGFloat x = xStart + (CGFloat)i * spacing;
					pts[idx++] = CGPointMake(x, NSMinY(worldRect));
					pts[idx++] = CGPointMake(x, NSMaxY(worldRect));
				}
				for (NSInteger j = 0; j < ny; j++)
				{
					CGFloat y = yStart + (CGFloat)j * spacing;
					pts[idx++] = CGPointMake(NSMinX(worldRect), y);
					pts[idx++] = CGPointMake(NSMaxX(worldRect), y);
				}
				CGContextSetShouldAntialias(ctx, false);
				CGContextSetLineWidth(ctx, 1.0 / view.scale);
				CGContextSetStrokeColorWithColor(ctx, [gridColor CGColor]);
				CGContextStrokeLineSegments(ctx, pts, idx);
				if (pts != stackPts)
					free(pts);
			}
		}
	}

	CGContextRestoreGState(ctx);

}


// Messages and hints are shown by the window's glass chrome
- (void)showToast:(NSString *)text
{
	[document showToast:text];
}


#pragma mark Placed objects

- (SWObjectSelection *)objectSelection
{
	if (!objectSelection)
	{
		objectSelection = [[SWObjectSelection alloc] init];
		[objectSelection setCanvas:layer];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(selectionWillSettle:)
													 name:SWSelectionWillSettleNotification object:nil];
	}
	return objectSelection;
}


- (SWObjectInstance *)selectedInstance
{
	return [objectSelection single];
}


- (NSArray *)selectedInstances
{
	return objectSelection ? [objectSelection instances] : [NSArray array];
}


- (void)selectInstance:(SWObjectInstance *)instance
{
	[self selectInstances:instance ? [NSArray arrayWithObject:instance] : [NSArray array]];
}


- (void)selectInstances:(NSArray *)list
{
	if ([list isEqualToArray:[self selectedInstances]] && ![objectSelection isFollowing])
		return;
	[self settleFollowers];
	[[self objectSelection] setInstances:list];
	[self redisplay];
}


// Whatever the objects riding along with the drawn selection have done so
// far, made undoable
- (void)settleFollowers
{
	if (![objectSelection isFollowing])
		return;
	[self followPixelSelection:NO];
	[document commitInstanceChanges:[objectSelection settleFollowing] onCanvas:layer actionName:nil];
}


- (void)deselectInstance:(SWObjectInstance *)instance
{
	if (![objectSelection containsInstance:instance])
		return;
	[objectSelection removeInstance:instance];
	[self redisplay];
}


// The drawn selection's rect in the world, if there is one
- (BOOL)pixelSelectionWorldRect:(NSRect *)rect
{
	SWTool *tool = [toolbox currentTool];
	if (![tool isKindOfClass:[SWSelectionTool class]] || ![(SWSelectionTool *)tool isSelected])
		return NO;
	NSRect r = [(SWSelectionTool *)tool clippingRect];
	NSPoint o = [dataSource origin];
	*rect = NSOffsetRect(r, o.x, o.y);
	return YES;
}


- (void)followPixelSelection:(BOOL)starting
{
	NSRect r;
	if (![self pixelSelectionWorldRect:&r])
		return;
	if (starting)
		[[self objectSelection] followSelectionFromWorldRect:r];
	else if ([objectSelection isFollowing])
	{
		// Moved, resized or turned: the tool knows which
		[objectSelection followSelectionTool:(SWSelectionTool *)[toolbox currentTool] origin:[dataSource origin]];
		[self redisplay];
	}
}


// The drawn selection is being put down: the objects that rode along with it
// settle too, in the same undo step
- (void)selectionWillSettle:(NSNotification *)note
{
	// By its document, not by being the current tool: a borrowed selection
	// tool (press and hold) has already been handed back when it settles
	if (![objectSelection isFollowing] || [(SWTool *)[note object] document] != document)
		return;
	[self settleFollowers];
	[objectSelection stopFollowing];
	[self redisplay];
}


- (NSRect)viewRectForWorldRect:(NSRect)r
{
	return [self viewRectFromWorldRect:r];
}


// The object under a point, within a few screen points of its ink
- (SWObjectInstance *)instanceAtViewPoint:(NSPoint)p
{
	if (![[layer instances] count])
		return nil;
	NSInteger slop = (NSInteger)ceil(MAX(1.0, 4.0 / view.scale));
	return [layer instanceAtWorldPoint:[self worldPointFromViewPoint:p] slop:slop];
}


- (NSString *)hoverHint
{
	if (hoveredInstance && !hoveredPortal)
		return commandDown ? NSLocalizedString(@"⌘-click to see everywhere it's used", nil) : nil;
	if (!hoveredPortal)
		return nil;
	NSString *verb = commandDown && ![[toolbox currentTool] isKindOfClass:[SWDreamTool class]]
		? NSLocalizedString(@"⌘-click to dive into %@", nil)
		: NSLocalizedString(@"Click to dive into %@  ·  ⌫ to delete it", nil);
	return [NSString stringWithFormat:verb, [hoveredPortal name]];
}


// A redraw for a new viewpoint (pan, zoom, hover): the pixels are the same,
// so the cached tiles stay
- (void)redisplay
{
	[super setNeedsDisplay:YES];
}


// Anyone else asking for a full redraw may have changed pixels
- (void)setNeedsDisplay:(BOOL)flag
{
	if (flag)
	{
		for (SWPaintLayer *sheet in [dataSource paintLayers])
			[[sheet tiles] invalidateAll];
		[bufferTiles invalidateAll];
	}
	[super setNeedsDisplay:flag];
}


// The tools only ever change the active layer and their overlay
- (void)activeLayerDidChange
{
	[[[dataSource activeLayer] tiles] invalidateAll];
	[bufferTiles invalidateAll];
	[super setNeedsDisplay:YES];
}


#pragma mark Mouse/keyboard events: the cornerstone of the drawing process


// The infinite canvas: before a tool touches the bitmap, make sure the bitmap
// reaches everywhere on screen near the click
- (void)prepareCanvasAroundWorldPoint:(NSPoint)p
{
	NSRect near = NSMakeRect(p.x - kSWMaxGrowthRadius, p.y - kSWMaxGrowthRadius,
							 2 * kSWMaxGrowthRadius, 2 * kSWMaxGrowthRadius);
	NSRect need = NSIntersectionRect(NSInsetRect([self visibleWorldRect], -64, -64), near);
	if (NSContainsRect([dataSource worldFrame], NSIntegralRect(need)))
		return;

	// Floating selections and the like are in image coordinates, which are
	// about to move: settle them first
	[toolbox tieUpLooseEndsForCurrentTool];
	[SWImageTools clearImage:[dataSource bufferImage]];
	[dataSource ensureCoversWorldRect:need];
}


- (void)invalidateImageRect:(NSRect)imageRect
{
	if (imageRect.origin.x > 1e12 || imageRect.origin.y > 1e12 || NSIsEmptyRect(imageRect))
	{
		return;
	}
	[[[dataSource activeLayer] tiles] invalidateImageRect:NSInsetRect(imageRect, -1, -1)];
	[bufferTiles invalidateImageRect:NSInsetRect(imageRect, -1, -1)];
	NSPoint o = [dataSource origin];
	imageRect.origin.x += o.x;
	imageRect.origin.y += o.y;
	[self setNeedsDisplayInRect:NSInsetRect([self viewRectFromWorldRect:imageRect], -2, -2)];
}


- (void)startPanWithEvent:(NSEvent *)event
{
	isPanning = YES;
	panMoved = NO;
	[panPortal release];
	panPortal = nil;
	panStartMouse = [self convertPoint:[event locationInWindow] fromView:nil];
	panStartCenter = view.center;
	[[NSCursor closedHandCursor] set];
}


- (void)continuePanWithEvent:(NSEvent *)event
{
	NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
	if (hypot(p.x - panStartMouse.x, p.y - panStartMouse.y) > 3)
		panMoved = YES;
	SWViewState state = view;
	state.center = NSMakePoint(panStartCenter.x - (p.x - panStartMouse.x) / view.scale,
							   panStartCenter.y - (p.y - panStartMouse.y) / view.scale);
	[self setViewState:state];
}


- (void)endPan
{
	isPanning = NO;
	SWPortal *portal = panMoved ? nil : [panPortal retain];
	[panPortal release];
	panPortal = nil;
	SWObjectInstance *thing = panMoved ? nil : [[panInstance retain] autorelease];
	[panInstance release];
	panInstance = nil;
	[self cursorUpdate:nil];
	if (thing && [[layer instances] containsObject:thing])
	{
		[document showUsesOfInstance:thing];
		return;
	}
	if (portal && [[layer portals] containsObject:portal])
		[document enterPortal:portal];
	[portal release];
}


- (void)mouseDown:(NSEvent *)event
{
	if (rightDragging || isPanning || transitionTimer)
		return;
	[self handlePrimaryMouseDown:event];
}


- (void)handlePrimaryMouseDown:(NSEvent *)event
{
	if (transitionTimer)
		return;

	if (spaceDown)
	{
		[self startPanWithEvent:event];
		return;
	}

	NSPoint viewPoint = [self convertPoint:[event locationInWindow] fromView:nil];
	NSPoint world = [self worldPointFromViewPoint:viewPoint];

	// ⌘-drag pans, whatever the tool; a ⌘-click (no drag) on a box dives in
	if ([event modifierFlags] & NSEventModifierFlagCommand)
	{
		[self startPanWithEvent:event];
		SWObjectInstance *thing = [self instanceAtViewPoint:viewPoint];
		[thing retain];
		[panInstance release];
		panInstance = thing;
		SWPortal *hit = thing ? nil : [layer portalAtWorldPoint:world];
		[hit retain];
		[panPortal release];
		panPortal = hit;
		return;
	}

	// With a borrowed selection out, a click on it moves or resizes it; a
	// click anywhere else drops it and gives the canvas back to your tool.
	// Checked before the hidden-layer guard so a selection can always be dismissed.
	if ([toolbox isBorrowing] && [event type] == NSEventTypeLeftMouseDown && !rightDragging)
	{
		SWTool *borrowed = [toolbox currentTool];
		if (!([borrowed isKindOfClass:[SWSelectionTool class]] &&
			  [(SWSelectionTool *)borrowed isOnSelection:[self imagePointFromEvent:event]]))
		{
			[toolbox returnBorrowedTool];
			[self activeLayerDidChange];
			isPayingAttention = NO;
			return;
		}
	}

	// Drawing on a layer you can't see would be drawing blind
	SWTool *tool = [toolbox currentTool];
	BOOL isNonDrawingTool = [tool isKindOfClass:[SWZoomTool class]] ||
		[tool isKindOfClass:[SWEyeDropperTool class]] || [tool isKindOfClass:[SWDreamTool class]];

	// A click on a placed object picks it up, whatever the tool (except the
	// ones that look rather than draw); a click anywhere else lets it go
	if ([event type] == NSEventTypeLeftMouseDown && !rightDragging && !isNonDrawingTool)
	{
		BOOL onSelection = [tool isKindOfClass:[SWSelectionTool class]] &&
			[(SWSelectionTool *)tool isOnSelection:[self imagePointFromEvent:event]];
		SWObjectSelection *picked = [self objectSelection];

		// The round handle above the one picked object turns it; a corner
		// handle resizes it
		if (!onSelection && [picked turnHandleAtWorldPoint:world reach:7.0 / view.scale viewScale:view.scale])
		{
			[picked beginTurnAtWorldPoint:world];
			draggingInstance = YES;
			isPayingAttention = NO;
			[[NSCursor crosshairCursor] set];
			return;
		}
		NSInteger corner = onSelection ? 0 : [picked cornerAtWorldPoint:world reach:7.0 / view.scale];
		if (corner)
		{
			[picked beginResizeFromCorner:corner];
			draggingInstance = YES;
			isPayingAttention = NO;
			[[NSCursor crosshairCursor] set];
			return;
		}
		SWObjectInstance *thing = onSelection ? nil : [self instanceAtViewPoint:viewPoint];
		if (thing)
		{
			[toolbox tieUpLooseEndsForCurrentTool];
			if ([toolbox isBorrowing])
				[toolbox returnBorrowedTool];
			// ⇧ adds it to the picked ones (or takes it away); one already
			// picked drags them all
			if ([event modifierFlags] & NSEventModifierFlagShift)
			{
				[picked toggleInstance:thing];
				[self redisplay];
			}
			else if (![picked containsInstance:thing])
				[self selectInstance:thing];
			isPayingAttention = NO;
			if (![picked containsInstance:thing])
				return;
			[picked beginMoveAtWorldPoint:world];
			draggingInstance = YES;
			[[NSCursor closedHandCursor] set];
			return;
		}
		if (!onSelection && [picked count])
			[self selectInstance:nil];
	}
	if (![[dataSource activeLayer] visible] && !isNonDrawingTool)
	{
		NSBeep();
		[self showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ is hidden. Show it to draw on it.", nil),
						 [[dataSource activeLayer] name]]];
		isPayingAttention = NO;
		return;
	}

	isPayingAttention = YES;
	NSPoint preImagePoint = [self imagePointFromEvent:event];
	BOOL clickingOnSelection = [tool isKindOfClass:[SWSelectionTool class]] &&
		[(SWSelectionTool *)tool isOnSelection:preImagePoint];
	startedNewSelection = [tool isKindOfClass:[SWSelectionTool class]] && !clickingOnSelection;
	if (!isNonDrawingTool && !clickingOnSelection)
	{
		[self prepareCanvasAroundWorldPoint:world];
	}
	currentPoint = [self imagePointFromEvent:event];

	[[toolbox currentTool] setSavedPoint:currentPoint];

	// If it's shifted, do something about it
	[[toolbox currentTool] setFlags:[event modifierFlags]];
	[[toolbox currentTool] performDrawAtPoint:currentPoint
					  withMainImage:[dataSource mainImage]
						bufferImage:[dataSource bufferImage]
						 mouseEvent:MOUSE_DOWN];

	[self invalidateImageRect:[[toolbox currentTool] invalidRect]];

	// Holding still instead of moving off turns this press into a selection
	[holdTimer invalidate];
	holdTimer = nil;
	if ([self holdCanSelect])
	{
		holdViewPoint = viewPoint;
		holdImagePoint = currentPoint;
		holdTimer = [NSTimer timerWithTimeInterval:kSWHoldToSelect target:self selector:@selector(holdFired:)
										  userInfo:nil repeats:NO];
		[[NSRunLoop currentRunLoop] addTimer:holdTimer forMode:NSRunLoopCommonModes];
	}
}


// The tools a press-and-hold can turn into a selection: ones that draw as
// you drag, and haven't touched the canvas yet when the button goes down
- (BOOL)holdCanSelect
{
	if (rightDragging || [toolbox isBorrowing])
		return NO;
	SWTool *tool = [toolbox currentTool];
	return [tool isKindOfClass:[SWBrushTool class]] || [tool isKindOfClass:[SWEraserTool class]]
		|| [tool isKindOfClass:[SWLineTool class]] || [tool isKindOfClass:[SWRectangleTool class]]
		|| [tool isKindOfClass:[SWEllipseTool class]] || [tool isKindOfClass:[SWRoundedRectangleTool class]];
}


- (void)holdFired:(NSTimer *)timer
{
	holdTimer = nil;
	if (!isPayingAttention || transitionTimer || isPanning)
		return;

	// Forget the stroke that started, and lend out the selection tool,
	// starting from where the press was
	SWTool *tool = [toolbox currentTool];
	[tool abandonStroke];
	[SWImageTools clearImage:[dataSource bufferImage]];
	[self activeLayerDidChange];

	SWSelectionTool *lasso = (SWSelectionTool *)[toolbox toolForLabel:@"Selection"];
	if (![lasso isKindOfClass:[SWSelectionTool class]])
		return;
	[toolbox borrowTool:lasso];
	startedNewSelection = YES;
	[lasso lassoNextSelection];
	[lasso setSavedPoint:holdImagePoint];
	[lasso setFlags:0];
	[lasso performDrawAtPoint:holdImagePoint
				withMainImage:[dataSource mainImage]
				  bufferImage:[dataSource bufferImage]
				   mouseEvent:MOUSE_DOWN];
	[self invalidateImageRect:[lasso invalidRect]];
	[[NSHapticFeedbackManager defaultPerformer] performFeedbackPattern:NSHapticFeedbackPatternAlignment
													   performanceTime:NSHapticFeedbackPerformanceTimeNow];
	[[NSCursor crosshairCursor] set];
}


- (void)mouseDragged:(NSEvent *)event
{
	if (rightDragging)
		return;
	[self handlePrimaryMouseDragged:event];
}


- (void)handlePrimaryMouseDragged:(NSEvent *)event
{
	if (isPanning)
	{
		[self continuePanWithEvent:event];
		return;
	}
	if (draggingInstance)
	{
		NSPoint w = [self worldPointFromViewPoint:[self convertPoint:[event locationInWindow] fromView:nil]];
		if ([objectSelection isTurning])
			[objectSelection turnToWorldPoint:w snapping:([event modifierFlags] & NSEventModifierFlagShift) != 0];
		else if ([objectSelection isResizing])
			[objectSelection resizeToWorldPoint:w];
		else
			[objectSelection moveToWorldPoint:w];
		[self redisplay];
		return;
	}

	// Still deciding whether this is a hold: small wobbles don't count as
	// moving, and don't reach the tool; moving off for real makes it a stroke
	if (holdTimer)
	{
		NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
		if (hypot(p.x - holdViewPoint.x, p.y - holdViewPoint.y) <= kSWHoldSlop)
			return;
		[holdTimer invalidate];
		holdTimer = nil;
	}

	if (isPayingAttention && !transitionTimer)
	{
		currentPoint = [self imagePointFromEvent:event];
		SWTool *tool = [toolbox currentTool];
		SWSelectionTool *sel = [tool isKindOfClass:[SWSelectionTool class]] ? (SWSelectionTool *)tool : nil;
		// A selection can be dragged (or drawn, or stretched) past where the
		// canvas ends: grow it underneath rather than cut the selection off
		// ...and so can a stroke
		if (sel ? [sel growCanvasToCover:NSMakeRect(currentPoint.x, currentPoint.y, 1, 1)]
				: [tool growCanvasForStrokeAt:currentPoint visible:[self visibleImageRect]])
		{
			currentPoint = [self imagePointFromEvent:event];
			[self activeLayerDidChange];
		}
		[tool setFlags:[event modifierFlags]];
		[tool performDrawAtPoint:currentPoint
				   withMainImage:[dataSource mainImage]
					 bufferImage:[dataSource bufferImage]
					  mouseEvent:MOUSE_DRAGGED];
		if (sel && [sel growCanvasToCover:[sel clippingRect]])
		{
			currentPoint = [self imagePointFromEvent:event];
			[self activeLayerDidChange];
		}
		if ([tool takeCanvasFullWarning])
			[self showToast:NSLocalizedString(@"This canvas can't grow any further.", nil)];

		[self invalidateImageRect:[tool invalidRect]];
		[self followPixelSelection:NO];
	}
}


- (void)mouseUp:(NSEvent *)event
{
	if (rightDragging)
		return;
	[self handlePrimaryMouseUp:event];
}


- (void)handlePrimaryMouseUp:(NSEvent *)event
{
	if (isPanning)
	{
		[self endPan];
		return;
	}
	if (draggingInstance)
	{
		// One undoable step, from where they were picked up
		draggingInstance = NO;
		BOOL turning = [objectSelection isTurning], resizing = [objectSelection isResizing];
		NSArray *before = turning ? [objectSelection endTurn] : resizing ? [objectSelection endResize] : [objectSelection endMove];
		[document commitInstanceChanges:before onCanvas:layer
							 actionName:turning ? NSLocalizedString(@"Rotate Object", nil)
										: resizing ? NSLocalizedString(@"Resize Object", nil)
										: ([before count] > 1 ? NSLocalizedString(@"Move Objects", nil) : NSLocalizedString(@"Move Object", nil))];
		[self cursorUpdate:nil];
		return;
	}

	if (isPayingAttention && !transitionTimer)
	{
		SWTool *tool = [toolbox currentTool];
		BOOL isNonDrawingTool = [tool isKindOfClass:[SWZoomTool class]] ||
			[tool isKindOfClass:[SWEyeDropperTool class]] || [tool isKindOfClass:[SWDreamTool class]];

		currentPoint = [self imagePointFromEvent:event];
		[tool setFlags:[event modifierFlags]];
		[tool performDrawAtPoint:currentPoint
				   withMainImage:[dataSource mainImage]
					 bufferImage:[dataSource bufferImage]
					  mouseEvent:MOUSE_UP];

		[self invalidateImageRect:[tool invalidRect]];
		if (!isNonDrawingTool)
			[self activeLayerDidChange];
		[self followPixelSelection:NO];
		// A selection just drawn takes in the objects inside it
		if (startedNewSelection && [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected])
			[document gatherObjectsIntoSelection];
	}
	startedNewSelection = NO;
	
	[holdTimer invalidate];
	holdTimer = nil;

	// A borrowed selection tool that ends up with nothing selected (too
	// small a loop) goes straight back
	SWTool *borrowed = [toolbox currentTool];
	if ([toolbox isBorrowing] && !rightDragging && [borrowed isKindOfClass:[SWSelectionTool class]]
		&& ![(SWSelectionTool *)borrowed isSelected])
		[toolbox returnBorrowedTool];

	// The stroke is over. A drag or a button-up that didn't start with a
	// click on the canvas (dragging the window by the notch ends with one)
	// mustn't finish a stroke that already ended.
	isPayingAttention = NO;
}


// Middle button always pans
- (void)otherMouseDown:(NSEvent *)event
{
	if (transitionTimer || isPayingAttention || rightDragging || isPanning)
		return;
	[self startPanWithEvent:event];
}

- (void)otherMouseDragged:(NSEvent *)event
{
	if (isPanning)
		[self continuePanWithEvent:event];
}

- (void)otherMouseUp:(NSEvent *)event
{
	if (isPanning)
		[self endPan];
}


// Two-finger scroll pans; ⌘-scroll (or a mouse wheel with ⌥) zooms
- (void)scrollWheel:(NSEvent *)event
{
	if (transitionTimer)
		return;

	NSEventModifierFlags flags = [event modifierFlags];
	BOOL precise = [event hasPreciseScrollingDeltas];
	CGFloat dx = [event scrollingDeltaX], dy = [event scrollingDeltaY];

	if (flags & (NSEventModifierFlagCommand | NSEventModifierFlagOption))
	{
		NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
		CGFloat factor = exp(dy * (precise ? 0.01 : 0.1));
		[self zoomBy:factor aroundWorldPoint:[self worldPointFromViewPoint:p]];
		return;
	}

	if (!precise)
	{
		dx *= 12;
		dy *= 12;
	}
	SWViewState state = view;
	state.center.x -= dx / view.scale;
	state.center.y -= dy / view.scale;
	[self setViewState:state];
}


- (void)magnifyWithEvent:(NSEvent *)event
{
	if (transitionTimer)
		return;
	NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
	[self zoomBy:(1.0 + [event magnification]) aroundWorldPoint:[self worldPointFromViewPoint:p]];
}


// A right-drag erases, whatever the tool: the eraser is borrowed for the
// drag, and your tool is back when you let go
- (NSEvent *)leftEventOfType:(NSEventType)type fromRightEvent:(NSEvent *)theEvent
{
	return [NSEvent mouseEventWithType:type
							  location:[theEvent locationInWindow]
						 modifierFlags:[theEvent modifierFlags] & ~(NSEventModifierFlagControl | NSEventModifierFlagCommand)
							 timestamp:[theEvent timestamp]
						  windowNumber:[theEvent windowNumber]
							   context:nil
						   eventNumber:[theEvent eventNumber]
							clickCount:[theEvent clickCount]
							  pressure:[theEvent pressure]];
}

- (void)rightMouseDown:(NSEvent *)theEvent
{
	if (transitionTimer || isPayingAttention || rightDragging || isPanning)
		return;
	// A right-click on a window in the background doesn't erase (and, as
	// everywhere on the Mac, doesn't bring the app forward either)
	if (![self windowIsFocused])
		return;
	// Drops a borrowed selection, as any click away from it would
	[toolbox tieUpLooseEndsForCurrentTool];
	SWTool *eraser = [toolbox toolForLabel:@"Eraser"];
	if (!eraser)
		return;
	if ([toolbox currentTool] != eraser)
		[toolbox borrowTool:eraser];
	rightDragging = YES;
	[self handlePrimaryMouseDown:[self leftEventOfType:NSEventTypeLeftMouseDown fromRightEvent:theEvent]];
}

- (void)rightMouseDragged:(NSEvent *)theEvent
{
	if (rightDragging)
		[self handlePrimaryMouseDragged:[self leftEventOfType:NSEventTypeLeftMouseDragged fromRightEvent:theEvent]];
}

- (void)rightMouseUp:(NSEvent *)theEvent
{
	if (rightDragging)
	{
		[self handlePrimaryMouseUp:[self leftEventOfType:NSEventTypeLeftMouseUp fromRightEvent:theEvent]];
		rightDragging = NO;
		[toolbox returnBorrowedTool];
	}
}


- (void)mouseMoved:(NSEvent *)event
{
	NSPoint viewPoint = [self convertPoint:[event locationInWindow] fromView:nil];

	// The text tool wants to know where the pointer is
	NSPoint motionPoint = [self imagePointFromEvent:event];
	motionPoint.x += 0.5;
	motionPoint.y += 0.5;
	[[toolbox currentTool] mouseHasMoved:motionPoint];

	[self updateHoverAtViewPoint:viewPoint];
	[document pointerMovedInWindow:[event locationInWindow]];
}


- (BOOL)wantsPortalHover
{
	return [[toolbox currentTool] isKindOfClass:[SWDreamTool class]] || commandDown;
}


- (void)updateHoverAtViewPoint:(NSPoint)p
{
	SWPortal *portal = nil;
	if ([self wantsPortalHover] && !isPanning && !spaceDown && NSPointInRect(p, [self bounds]))
		portal = [layer portalAtWorldPoint:[self worldPointFromViewPoint:p]];

	SWObjectInstance *thing = nil;
	if (!isPanning && !spaceDown && NSPointInRect(p, [self bounds]))
		thing = [self instanceAtViewPoint:p];
	hoveringHandle = !isPanning && !spaceDown && NSPointInRect(p, [self bounds])
		&& ([objectSelection cornerAtWorldPoint:[self worldPointFromViewPoint:p] reach:7.0 / view.scale] != 0
			|| [objectSelection turnHandleAtWorldPoint:[self worldPointFromViewPoint:p] reach:7.0 / view.scale viewScale:view.scale]);
	if (thing)
		portal = nil;	// the object is on top
	BOOL hintChanged = thing != hoveredInstance;
	if (thing != hoveredInstance)
	{
		[thing retain];
		[hoveredInstance release];
		hoveredInstance = thing;
	}
	if (portal != hoveredPortal)
	{
		[portal retain];
		[hoveredPortal release];
		hoveredPortal = portal;
		[self redisplay];
		hintChanged = YES;
	}
	if (hintChanged)
		[document hoverHintChanged:[self hoverHint]];
	if (isPanning)
		[[self currentCursor] set];
	else if (NSPointInRect(p, [self bounds]))
	{
		// Over the toolbox and the other controls: their cursor, not the tool's
		NSCursor *chromeCursor = [document chromeCursorAtWindowPoint:[self convertPoint:p toView:nil]];
		[(chromeCursor ? chromeCursor : [self currentCursor]) set];
	}
}


- (NSCursor *)currentCursor
{
	if (isPanning)
		return [NSCursor closedHandCursor];
	if (spaceDown)
		return [NSCursor openHandCursor];
	if (draggingInstance)
		return ([objectSelection isResizing] || [objectSelection isTurning]) ? [NSCursor crosshairCursor] : [NSCursor closedHandCursor];
	if (hoveringHandle)
		return [NSCursor crosshairCursor];
	if (hoveredInstance)
		return commandDown ? [NSCursor pointingHandCursor] : [NSCursor openHandCursor];
	if (commandDown && !hoveredPortal)
		return [NSCursor openHandCursor];
	if (hoveredPortal)
		return [NSCursor pointingHandCursor];
	NSCursor *cursor = [[toolbox currentTool] cursor];
	return cursor ? cursor : [NSCursor arrowCursor];
}


// Sets the right cursor (and box highlight) for wherever the pointer is.
// Called by the tracking area and whenever the tool or keys change; the cursor
// is set directly rather than through cursor rects, which would have to be
// invalidated from inside AppKit's own cursor pass.
- (void)cursorUpdate:(NSEvent *)event
{
	NSPoint p = [self convertPoint:[[self window] mouseLocationOutsideOfEventStream] fromView:nil];
	[self updateHoverAtViewPoint:p];
}


- (void)flagsChanged:(NSEvent *)event
{
	BOOL cmd = ([event modifierFlags] & NSEventModifierFlagCommand) != 0;
	if (cmd != commandDown)
	{
		commandDown = cmd;
		[self cursorUpdate:nil];
		[self redisplay];
		[document hoverHintChanged:[self hoverHint]];
	}
	[super flagsChanged:event];
}


// Handles keyboard events
- (void)keyDown:(NSEvent *)event
{
	if ([[event charactersIgnoringModifiers] isEqualToString:@" "])
	{
		if (!spaceDown)
		{
			spaceDown = YES;
			[self cursorUpdate:nil];
		}
		return;
	}

	// Escape key
	if ([event keyCode] == 53)
	{
		[holdTimer invalidate];
		holdTimer = nil;
		if (isPanning)
		{
			isPanning = NO;
			[panPortal release];
			panPortal = nil;
			[self cursorUpdate:nil];
		}
		isPayingAttention = NO;
		if (draggingInstance)
		{
			draggingInstance = NO;
			[objectSelection cancel];
		}
		SWTool *tool = [toolbox currentTool];
		if ([tool isKindOfClass:[SWSelectionTool class]])
		{
			[toolbox tieUpLooseEndsForCurrentTool];
		}
		else
		{
			[tool abandonStroke];
			if (rightDragging)
			{
				rightDragging = NO;
				[toolbox returnBorrowedTool];
			}
		}
		[SWImageTools clearImage:[dataSource bufferImage]];
		[self selectInstance:nil];
		[self activeLayerDidChange];
	}
	else if ([event keyCode] == 51 || [event keyCode] == 117)
	{
		[self delete:nil];
	}
	else if (!isPayingAttention && !isPanning && !rightDragging
			 && ([event modifierFlags] & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) == 0
			 && [[event charactersIgnoringModifiers] length] == 1)
	{
		// One key per tool, like most paint programs
		NSString *key = [[event charactersIgnoringModifiers] uppercaseString];
		NSDictionary *tools = [NSDictionary dictionaryWithObjectsAndKeys:
							   @"Brush", @"B", @"Eraser", @"E", @"Selection", @"S", @"Airbrush", @"A",
							   @"Fill", @"G", @"Bomb", @"K", @"Line", @"L", @"Curve", @"C", @"Rectangle", @"R",
							   @"Ellipse", @"O", @"Rounded Rectangle", @"U", @"Text", @"T", @"Eyedropper", @"I",
							   @"Zoom", @"Z", @"Dream", @"D", nil];
		if ([tools objectForKey:key])
		{
			// Picking a tool drops a borrowed selection, even the tool you had
			[toolbox returnBorrowedTool];
			[toolboxController selectToolNamed:[tools objectForKey:key]];
		}
		else if ([key isEqualToString:@"X"])
			[toolboxController flipColors:self];
		else
			[toolboxController handleKeyEvent:event];
	}
	else
	{
		[toolboxController handleKeyEvent:event];
	}
}


- (void)keyUp:(NSEvent *)event
{
	if ([[event charactersIgnoringModifiers] isEqualToString:@" "])
	{
		spaceDown = NO;
		if (!isPanning)
			[self cursorUpdate:nil];
		return;
	}
	[super keyUp:event];
}


#pragma mark Diving in and out

- (CGImageRef)newSnapshotOfLayer:(SWLayer *)l state:(SWViewState)state
{
	CGFloat backing = [[self window] backingScaleFactor];
	if (backing <= 0) backing = 1;
	NSSize s = [self bounds].size;
	CGContextRef ctx = SWCreateFlippedBitmapContext((size_t)ceil(s.width * backing), (size_t)ceil(s.height * backing));
	if (!ctx)
		return NULL;

	CGContextScaleCTM(ctx, backing, backing);
	[self applyViewState:state toContext:ctx];
	CGContextSetInterpolationQuality(ctx, state.scale >= 1.0 ? kCGInterpolationNone : kCGInterpolationMedium);
	[l drawInContext:ctx worldRect:[self visibleWorldRectForState:state] includeBuffer:NO highlighting:nil];

	CGImageRef image = CGBitmapContextCreateImage(ctx);
	CGContextRelease(ctx);
	return image;
}


- (void)transitionWithParent:(SWLayer *)parentLayer
				 parentState:(SWViewState)parentState
					  portal:(SWPortal *)portal
					   child:(SWLayer *)childLayer
				  childState:(SWViewState)childState
					entering:(BOOL)entering
				  completion:(void (^)(void))completion
{
	if (transitionTimer)
		return;

	[hoveredPortal release];
	hoveredPortal = nil;
	[document hoverHintChanged:nil];

	NSRect childWorldRect = [portal parentRectFromChildRect:[self visibleWorldRectForState:childState]];
	if (!(NSWidth(childWorldRect) > 0 && NSWidth([self bounds]) > 0 && isfinite(parentState.scale) && parentState.scale > 0))
	{
		if (completion)
			completion();
		return;
	}

	transitionParentImage = [self newSnapshotOfLayer:parentLayer state:parentState];
	transitionChildImage = [self newSnapshotOfLayer:childLayer state:childState];
	transitionParentRect = [self visibleWorldRectForState:parentState];
	transitionChildRect = childWorldRect;
	transitionPortal = [portal retain];
	transitionEntering = entering;
	transitionCompletion = [completion copy];

	// The parent's camera goes from where it was to where the child view
	// exactly fills the window
	transitionFrom = parentState;
	transitionTo.center = NSMakePoint(NSMidX(transitionChildRect), NSMidY(transitionChildRect));
	transitionTo.scale = NSWidth([self bounds]) / NSWidth(transitionChildRect);

	transitionProgress = entering ? 0 : 1;
	transitionStart = CACurrentMediaTime();
	transitionTimer = [NSTimer timerWithTimeInterval:1.0 / 120.0
											  target:self
											selector:@selector(transitionTick:)
											userInfo:nil
											 repeats:YES];
	[[NSRunLoop currentRunLoop] addTimer:transitionTimer forMode:NSRunLoopCommonModes];
	[self redisplay];
}


- (void)transitionTick:(NSTimer *)timer
{
	CGFloat t = SWClamp((CACurrentMediaTime() - transitionStart) / kSWTransitionDuration, 0, 1);
	CGFloat e = SWEaseInOut(t);
	transitionProgress = transitionEntering ? e : 1 - e;

	if (t >= 1)
	{
		[transitionTimer invalidate];
		transitionTimer = nil;

		CGImageRelease(transitionParentImage);
		transitionParentImage = NULL;
		CGImageRelease(transitionChildImage);
		transitionChildImage = NULL;
		[transitionPortal release];
		transitionPortal = nil;

		void (^done)(void) = transitionCompletion;
		transitionCompletion = nil;
		if (done)
		{
			done();
			[done release];
		}
		[self cursorUpdate:nil];
	}
	[self redisplay];
}


// One frame of the dive: the parent camera zooms toward the box while the
// child canvas, first seen through the box, dissolves in to fill the window
- (void)drawTransitionInContext:(CGContextRef)ctx
{
	CGFloat p = transitionProgress;

	// Zoom about the fixed point of the two cameras, so it reads as one motion
	SWViewState a = transitionFrom, b = transitionTo, s;
	if (!(isfinite(a.scale) && a.scale > 0 && isfinite(b.scale) && b.scale > 0) || fabs(a.scale - b.scale) < 1e-6 * a.scale)
	{
		s.scale = (isfinite(a.scale) && a.scale > 0) ? a.scale : 1.0;
		s.center = NSMakePoint(a.center.x + (b.center.x - a.center.x) * p,
							   a.center.y + (b.center.y - a.center.y) * p);
	}
	else
	{
		NSPoint f = NSMakePoint((a.center.x * a.scale - b.center.x * b.scale) / (a.scale - b.scale),
								(a.center.y * a.scale - b.center.y * b.scale) / (a.scale - b.scale));
		NSPoint vf = NSMakePoint((f.x - a.center.x) * a.scale, (f.y - a.center.y) * a.scale);
		s.scale = a.scale * pow(b.scale / a.scale, p);
		s.center = NSMakePoint(f.x - vf.x / s.scale, f.y - vf.y / s.scale);
	}

	CGContextSaveGState(ctx);
	CGContextSetFillColorWithColor(ctx, [[dataSource canvasColor] CGColor]);
	CGContextFillRect(ctx, NSRectToCGRect([self bounds]));
	[self applyViewState:s toContext:ctx];
	CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);

	// Where we came from, fading out at the end
	CGContextSetAlpha(ctx, 1.0 - SWSmoothstep(0.55, 1.0, p));
	SWDrawImageUpright(ctx, transitionParentImage, NSRectToCGRect(transitionParentRect));

	// The world inside the box opens up only once we're on our way in, so
	// nothing of it shows while the box sits on its canvas
	CGContextSaveGState(ctx);
	SWClipToUprightMask(ctx, [transitionPortal maskImage], NSRectToCGRect([transitionPortal bounds]));
	CGContextSetAlpha(ctx, SWSmoothstep(0.1, 0.55, p));
	SWDrawImageUpright(ctx, transitionChildImage, NSRectToCGRect(transitionChildRect));
	CGContextRestoreGState(ctx);

	// ...which takes over the whole window as we arrive
	CGContextSetAlpha(ctx, SWSmoothstep(0.6, 1.0, p));
	SWDrawImageUpright(ctx, transitionChildImage, NSRectToCGRect(transitionChildRect));

	CGContextRestoreGState(ctx);
}


#pragma mark Dropping images

- (NSDictionary *)imageFileOptions
{
	return [NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithBool:YES], NSPasteboardURLReadingFileURLsOnlyKey,
			[NSArray arrayWithObject:@"public.image"], NSPasteboardURLReadingContentsConformToTypesKey, nil];
}

- (NSData *)imageDataFromDrag:(id <NSDraggingInfo>)info
{
	static const unsigned long long kSWMaxDroppedFileBytes = 100ULL * 1024ULL * 1024ULL;
	NSPasteboard *pb = [info draggingPasteboard];
	NSArray *urls = [pb readObjectsForClasses:[NSArray arrayWithObject:[NSURL class]] options:[self imageFileOptions]];
	if ([urls count] > 0)
	{
		NSURL *url = [urls objectAtIndex:0];
		NSNumber *isRegular = nil;
		NSNumber *fileSize = nil;
		if (![url getResourceValue:&isRegular forKey:NSURLIsRegularFileKey error:nil] || ![isRegular boolValue])
			return nil;
		if (![url getResourceValue:&fileSize forKey:NSURLFileSizeKey error:nil] ||
			[fileSize unsignedLongLongValue] > kSWMaxDroppedFileBytes)
			return nil;
		return [NSData dataWithContentsOfURL:url];
	}
	NSString *type = [pb availableTypeFromArray:[NSArray arrayWithObjects:NSPasteboardTypePNG, NSPasteboardTypeTIFF, nil]];
	return type ? [pb dataForType:type] : nil;
}

- (NSDragOperation)dragOperationFor:(id <NSDraggingInfo>)info
{
	if (transitionTimer)
		return NSDragOperationNone;
	NSPasteboard *pb = [info draggingPasteboard];
	BOOL image = [pb canReadObjectForClasses:[NSArray arrayWithObject:[NSURL class]] options:[self imageFileOptions]]
		|| [pb availableTypeFromArray:[NSArray arrayWithObjects:NSPasteboardTypePNG, NSPasteboardTypeTIFF, nil]] != nil;
	return image ? NSDragOperationCopy : NSDragOperationNone;
}

- (NSDragOperation)draggingEntered:(id <NSDraggingInfo>)info	{ return [self dragOperationFor:info]; }
- (NSDragOperation)draggingUpdated:(id <NSDraggingInfo>)info	{ return [self dragOperationFor:info]; }

// A dropped image lands centred where it was let go, as a selection
- (BOOL)performDragOperation:(id <NSDraggingInfo>)info
{
	NSData *data = [self imageDataFromDrag:info];
	if (!data)
		return NO;
	NSPoint world = [self worldPointFromViewPoint:[self convertPoint:[info draggingLocation] fromView:nil]];
	BOOL placed = [document placeImageData:data centeredAt:&world];
	if (placed)
		[[self window] makeFirstResponder:self];
	return placed;
}


#pragma mark Grid-Related Methods

- (void)setShowsGrid:(BOOL)shouldShowGrid
{
	if (shouldShowGrid != showsGrid) {
		showsGrid = shouldShowGrid;
		[self redisplay];
	}
}

- (void)setGridSpacing:(CGFloat)newGridSpacing
{
	if (gridSpacing != newGridSpacing) {
		gridSpacing = newGridSpacing;
		[self redisplay];
	}
}

- (void)setGridColor:(NSColor *)newGridColor
{
	[newGridColor retain];
	[gridColor release];
	gridColor = newGridColor;
	[self redisplay];
}

- (BOOL)showsGrid
{
	return showsGrid;
}

- (CGFloat)gridSpacing
{
	return gridSpacing;
}

- (NSColor *)gridColor
{
	return gridColor;
}


#pragma mark Miscellaneous

// Releases the overlay image, then tells the tool about it
- (void)clearOverlay
{
	SWTool *tool = [toolbox currentTool];
	if ([tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected])
	{
		// A box whose drawing goes with the selection goes too
		[document deletePortalsInsideImageRect:[(SWSelectionTool *)tool liftedRect]];
		[SWImageTools clearImage:[dataSource bufferImage]];
		[tool deleteKey];
		[toolbox tieUpLooseEndsForCurrentTool];
		[self activeLayerDidChange];
	}
}


- (IBAction)delete:(id)sender
{
	// Delete (menu item or Backspace/Delete key): the selection, or the box under
	// the pointer
	SWTool *tool = [toolbox currentTool];
	BOOL selecting = [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected];
	NSArray *placed = [self selectedInstances];
	if (!selecting && [placed count])
	{
		// The placed copies go; the objects stay in the objects list
		[document removeInstances:placed fromCanvas:layer];
		return;
	}
	if (!selecting && hoveredPortal)
	{
		SWPortal *doomed = [hoveredPortal retain];
		[hoveredPortal release];
		hoveredPortal = nil;
		if ([[layer portals] containsObject:doomed])
			[document deletePortal:doomed];
		[doomed release];
		[document hoverHintChanged:nil];
		[self cursorUpdate:nil];
	}
	else if (selecting)
	{
		// The drawing, and the objects picked with it
		[self settleFollowers];
		[objectSelection stopFollowing];
		[self clearOverlay];
		if ([placed count])
		{
			[document removeInstances:placed fromCanvas:layer];
			[[document undoManager] setActionName:NSLocalizedString(@"Delete", nil)];
		}
	}
}


- (BOOL)validateMenuItem:(NSMenuItem *)menuItem
{
	if ([menuItem action] == @selector(delete:))
	{
		SWTool *tool = [toolbox currentTool];
		BOOL selecting = [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected];
		return selecting || hoveredPortal != nil || [[self selectedInstances] count] > 0;
	}
	return YES;
}

// Tells the mainImage to refresh itself. Can be called from anywhere in the application.
- (void)refreshImage:(id)sender
{
	if (sender && [sender respondsToSelector:@selector(invalidRect)])
		[self invalidateImageRect:[sender invalidRect]];
	else
		[self setNeedsDisplay:YES];
}


- (void)setFrameSize:(NSSize)newSize
{
	[super setFrameSize:newSize];
	[document viewStateDidChange];
}


- (BOOL)isOpaque
{
	return YES;
}


// Necessary to allow keyboard events and stuff
- (BOOL)acceptsFirstResponder
{
	return YES;
}


- (BOOL)windowIsFocused
{
	return [[self window] isKeyWindow] && [NSApp isActive];
}


// The click that brings the window forward only does that: no stray dot.
// AppKit asks this only about a click on a window that isn't focused yet,
// and may already have focused it by the time it asks, so the answer can't
// depend on focus: it's always no.
- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
	return NO;
}


- (BOOL)isFlipped
{
	return YES;
}

@end
