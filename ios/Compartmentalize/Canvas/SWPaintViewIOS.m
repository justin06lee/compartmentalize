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


#import "SWPaintView.h"
#import "SWObject.h"
#import "SWObjectSelection.h"
#import "SWToolList.h"
#import "SWToolbox.h"
#import "SWToolboxController.h"
#import "SWDocument.h"
#import "SWImageDataSource.h"
#import "SWTileCache.h"
#import "SWShareSession.h"
#import <QuartzCore/QuartzCore.h>

NSString * const SWCanvasGestureDidEndNotification = @"SWCanvasGestureDidEnd";
NSString * const kSWUndoKey = @"UndoLevels";

#define kSWMaxGrowthRadius 2048.0
#define kSWTransitionDuration 0.62
#define kSWHoldToSelect 0.45		// hold still this long: a freehand selection (or, on an object, its uses)
#define kSWHoldSlop 8.0
#define kSWStrokeDelay 0.07			// a finger waits this long to see if a second one comes
#define kSWStrokeSlop 6.0			// ...or until it has moved this far
#define kSWTapTime 0.3
#define kSWTapSlop 10.0
#define kSWPinchMinSpread 10.0		// fingers closer than this can't measure a pinch yet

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


@interface SWPaintView ()
- (NSPoint)viewPointFromWorldPoint:(NSPoint)p;
- (NSRect)viewRectFromWorldRect:(NSRect)r;
- (NSRect)worldRectFromViewRect:(NSRect)r;
- (NSPoint)imagePointFromViewPoint:(NSPoint)p;
- (void)applyViewState:(SWViewState)state toContext:(CGContextRef)ctx;
- (void)invalidateImageRect:(NSRect)imageRect;
- (void)drawTransitionInContext:(CGContextRef)ctx;
- (CGImageRef)newSnapshotOfLayer:(SWLayer *)l state:(SWViewState)state CF_RETURNS_RETAINED;
- (void)cancelTransitionWithoutCompletion;
@end


@implementation SWPaintView
{
	NSTimeInterval touchStartTime;
	NSPoint touchStartPoint;
	BOOL touchMoved;
	BOOL waitsForLift;			// a tool that acts once, on a tap (fill, dream, eyedropper)
	SWObjectInstance *pressedInstance;	// held still on this object: its uses
	NSPoint navStartMid;
}

@synthesize document;

- (id)initWithFrame:(CGRect)frame
{
	self = [super initWithFrame:frame];
	if (self)
	{
		view.center = NSZeroPoint;
		view.scale = 1.0;
		[self setMultipleTouchEnabled:YES];
		[self setOpaque:YES];
		[self setContentMode:UIViewContentModeRedraw];
		[self setClipsToBounds:YES];
		gridSpacing = 1;
		gridColor = [[UIColor gridColor] retain];
	}
	return self;
}


- (void)cancelTransitionWithoutCompletion
{
	[transitionLink invalidate];
	transitionLink = nil;
	if (transitionParentImage)
	{
		CGImageRelease(transitionParentImage);
		transitionParentImage = NULL;
	}
	if (transitionChildImage)
	{
		CGImageRelease(transitionChildImage);
		transitionChildImage = NULL;
	}
	[transitionPortal release];
	transitionPortal = nil;
	[transitionCompletion release];
	transitionCompletion = nil;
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
	[[self objectSelection] setCanvas:layer];
	draggingInstance = NO;
	if (!toolboxController)
		toolboxController = [SWToolboxController sharedToolboxPanelController];
	isPayingAttention = NO;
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
	[strokeDelay invalidate];
	[[NSNotificationCenter defaultCenter] removeObserver:self name:SWSelectionWillSettleNotification object:nil];
	[objectSelection release];
	[pressedInstance release];
	[bufferTiles release];
	[layer release];
	[dataSource release];
	[toolbox release];
	[gridColor release];
	[strokeTouch release];
	[super dealloc];
}


#pragma mark Coordinates

- (NSPoint)worldPointFromViewPoint:(NSPoint)p
{
	CGRect b = [self bounds];
	return NSMakePoint(view.center.x + (p.x - CGRectGetMidX(b)) / view.scale,
					   view.center.y + (p.y - CGRectGetMidY(b)) / view.scale);
}

- (NSPoint)viewPointFromWorldPoint:(NSPoint)p
{
	CGRect b = [self bounds];
	return NSMakePoint((p.x - view.center.x) * view.scale + CGRectGetMidX(b),
					   (p.y - view.center.y) * view.scale + CGRectGetMidY(b));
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

- (NSPoint)imagePointFromViewPoint:(NSPoint)p
{
	NSPoint world = [self worldPointFromViewPoint:p];
	NSPoint o = [dataSource origin];
	return NSMakePoint(floor(world.x - o.x), floor(world.y - o.y));
}

- (void)applyViewState:(SWViewState)state toContext:(CGContextRef)ctx
{
	CGRect b = [self bounds];
	CGContextTranslateCTM(ctx, CGRectGetMidX(b), CGRectGetMidY(b));
	CGContextScaleCTM(ctx, state.scale, state.scale);
	CGContextTranslateCTM(ctx, -state.center.x, -state.center.y);
}

- (NSRect)visibleWorldRectForState:(SWViewState)state
{
	CGFloat scale = (isfinite(state.scale) && state.scale > 0) ? state.scale : 1.0;
	CGSize s = [self bounds].size;
	return NSMakeRect(state.center.x - s.width / (2 * scale), state.center.y - s.height / (2 * scale),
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
	CGSize s = [self bounds].size;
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
	CGFloat newScale = SWClamp(view.scale * factor, kSWMinScale, kSWMaxScale);
	CGFloat ratio = view.scale / newScale;
	SWViewState state;
	state.scale = newScale;
	state.center = NSMakePoint(p.x + (view.center.x - p.x) * ratio, p.y + (view.center.y - p.y) * ratio);
	[self setViewState:state];
}

- (BOOL)isTracking
{
	return isPayingAttention || draggingInstance || isNavigating;
}

- (BOOL)isTransitioning
{
	return transitionLink != nil;
}

- (BOOL)windowIsFocused
{
	return YES;
}


#pragma mark Drawing

- (void)drawRect:(CGRect)rect
{
	CGContextRef ctx = UIGraphicsGetCurrentContext();
	if (transitionLink)
	{
		[self drawTransitionInContext:ctx];
		return;
	}
	if (!dataSource)
	{
		CGContextSetFillColorWithColor(ctx, [[UIColor systemBackgroundColor] CGColor]);
		CGContextFillRect(ctx, rect);
		return;
	}

	CGContextSaveGState(ctx);
	[self applyViewState:view toContext:ctx];
	CGContextSetInterpolationQuality(ctx, view.scale >= 1.0 ? kCGInterpolationNone : kCGInterpolationMedium);

	NSRect worldRect = NSInsetRect([self worldRectFromViewRect:rect], -2, -2);
	CGContextSetFillColorWithColor(ctx, [[dataSource canvasColor] CGColor]);
	CGContextFillRect(ctx, worldRect);
	if (!bufferTiles)
		bufferTiles = [[SWTileCache alloc] initSkippingBlankTiles:YES];
	NSArray *sheets = [dataSource paintLayers];
	NSInteger active = [dataSource activeLayerIndex];
	for (NSInteger i = 0; i < (NSInteger)[sheets count]; i++)
	{
		SWPaintLayer *sheet = [sheets objectAtIndex:i];
		if ([sheet visible])
		{
			if (![sheet tiles])
				[sheet setTiles:[[[SWTileCache alloc] initSkippingBlankTiles:(i > 0)] autorelease]];
			[[sheet tiles] drawBitmap:[sheet bitmap] atOrigin:[dataSource origin] worldRect:worldRect inContext:ctx];
		}
		if (i == active)
			[bufferTiles drawBitmap:[dataSource bufferImage] atOrigin:[dataSource origin] worldRect:worldRect inContext:ctx];
	}
	[layer drawObjectsInContext:ctx worldRect:worldRect];
	[layer drawPortalsInContext:ctx worldRect:worldRect highlighting:nil];

	// The picked objects: outlines, and corner handles to resize one
	[objectSelection drawInContext:ctx viewScale:view.scale color:[[self tintColor] CGColor] handles:YES handleSize:11.0];

	if (showsGrid && view.scale > 2.0)
	{
		CGFloat spacing = MAX(1.0, gridSpacing);
		CGContextSetShouldAntialias(ctx, false);
		CGContextSetLineWidth(ctx, 1.0 / view.scale);
		CGContextSetStrokeColorWithColor(ctx, [gridColor CGColor]);
		for (CGFloat x = floor(NSMinX(worldRect) / spacing) * spacing; x <= NSMaxX(worldRect); x += spacing)
		{
			CGContextMoveToPoint(ctx, x, NSMinY(worldRect));
			CGContextAddLineToPoint(ctx, x, NSMaxY(worldRect));
		}
		for (CGFloat y = floor(NSMinY(worldRect) / spacing) * spacing; y <= NSMaxY(worldRect); y += spacing)
		{
			CGContextMoveToPoint(ctx, NSMinX(worldRect), y);
			CGContextAddLineToPoint(ctx, NSMaxX(worldRect), y);
		}
		CGContextStrokePath(ctx);
	}
	CGContextRestoreGState(ctx);
}

- (void)showToast:(NSString *)text
{
	[document showToast:text];
}

- (void)redisplay
{
	[super setNeedsDisplay];
}

- (void)setNeedsDisplay:(BOOL)flag
{
	if (!flag)
		return;
	for (SWPaintLayer *sheet in [dataSource paintLayers])
		[[sheet tiles] invalidateAll];
	[bufferTiles invalidateAll];
	[super setNeedsDisplay];
}

- (void)activeLayerDidChange
{
	[[[dataSource activeLayer] tiles] invalidateAll];
	[bufferTiles invalidateAll];
	[super setNeedsDisplay];
}

- (void)layoutSubviews
{
	[super layoutSubviews];
	[document viewStateDidChange];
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
	[[NSNotificationCenter defaultCenter] postNotificationName:SWCanvasGestureDidEndNotification object:self];
}

- (void)deselectInstance:(SWObjectInstance *)instance
{
	if (![objectSelection containsInstance:instance])
		return;
	[objectSelection removeInstance:instance];
	[self redisplay];
	[[NSNotificationCenter defaultCenter] postNotificationName:SWCanvasGestureDidEndNotification object:self];
}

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

// The picked objects ride along with the drawn selection: starting now, or
// following it to where it's been moved or resized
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

- (void)settleFollowers
{
	if (![objectSelection isFollowing])
		return;
	[self followPixelSelection:NO];
	[document commitInstanceChanges:[objectSelection settleFollowing] onCanvas:layer actionName:nil];
}

// The drawn selection is being put down: the objects with it settle in the same undo step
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

- (SWObjectInstance *)instanceAtViewPoint:(NSPoint)p
{
	if (![[layer instances] count])
		return nil;
	// Fingers are wide: a generous margin around the ink
	NSInteger slop = (NSInteger)ceil(MAX(2.0, 14.0 / view.scale));
	return [layer instanceAtWorldPoint:[self worldPointFromViewPoint:p] slop:slop];
}


#pragma mark Accessibility

// Each placed object on screen is an element of its own: its name, and
// whether it's picked (VoiceOver, and the UI test, find them this way)
- (BOOL)isAccessibilityElement
{
	return NO;
}

- (NSArray *)accessibilityElements
{
	NSMutableArray *list = [NSMutableArray array];
	SWObjectLibrary *lib = [layer objectLibrary];
	CGRect bounds = [self bounds];
	for (SWObjectInstance *i in [layer instances])
	{
		SWObject *o = [lib objectWithUID:[i objectUID]];
		CGRect r = CGRectIntersection([self viewRectFromWorldRect:[layer worldRectOfInstance:i]], bounds);
		if (!o || CGRectIsEmpty(r))
			continue;
		UIAccessibilityElement *e = [[[UIAccessibilityElement alloc] initWithAccessibilityContainer:self] autorelease];
		[e setAccessibilityLabel:[o name]];
		[e setAccessibilityIdentifier:[NSString stringWithFormat:@"object:%@", [o name]]];
		[e setAccessibilityFrameInContainerSpace:r];
		[e setAccessibilityTraits:UIAccessibilityTraitButton | ([objectSelection containsInstance:i] ? UIAccessibilityTraitSelected : 0)];
		[list addObject:e];
	}
	return list;
}


#pragma mark The infinite canvas

- (void)prepareCanvasAroundWorldPoint:(NSPoint)p
{
	NSRect near = NSMakeRect(p.x - kSWMaxGrowthRadius, p.y - kSWMaxGrowthRadius, 2 * kSWMaxGrowthRadius, 2 * kSWMaxGrowthRadius);
	NSRect need = NSIntersectionRect(NSInsetRect([self visibleWorldRect], -64, -64), near);
	if (NSContainsRect([dataSource worldFrame], NSIntegralRect(need)))
		return;
	[toolbox tieUpLooseEndsForCurrentTool];
	[SWImageTools clearImage:[dataSource bufferImage]];
	[dataSource ensureCoversWorldRect:need];
}

- (void)invalidateImageRect:(NSRect)imageRect
{
	if (imageRect.origin.x > 1e12 || imageRect.origin.y > 1e12 || NSIsEmptyRect(imageRect))
		return;
	[[[dataSource activeLayer] tiles] invalidateImageRect:NSInsetRect(imageRect, -1, -1)];
	[bufferTiles invalidateImageRect:NSInsetRect(imageRect, -1, -1)];
	NSPoint o = [dataSource origin];
	imageRect.origin.x += o.x;
	imageRect.origin.y += o.y;
	[self setNeedsDisplayInRect:NSInsetRect([self viewRectFromWorldRect:imageRect], -2, -2)];
}


#pragma mark Touches

- (BOOL)isLookingTool:(SWTool *)tool
{
	return [tool isKindOfClass:[SWZoomTool class]] || [tool isKindOfClass:[SWEyeDropperTool class]]
		|| [tool isKindOfClass:[SWDreamTool class]];
}

// Tools that act once, where you touch: they wait for the finger to lift, so
// a pan or pinch that starts with one finger never triggers them
- (BOOL)actsOnTap:(SWTool *)tool
{
	return [self isLookingTool:tool] || [tool isKindOfClass:[SWFillTool class]] || [tool isKindOfClass:[SWBombTool class]];
}

- (BOOL)holdCanSelect
{
	if ([toolbox isBorrowing])
		return NO;
	SWTool *tool = [toolbox currentTool];
	return [tool isKindOfClass:[SWBrushTool class]] || [tool isKindOfClass:[SWEraserTool class]]
		|| [tool isKindOfClass:[SWLineTool class]] || [tool isKindOfClass:[SWRectangleTool class]]
		|| [tool isKindOfClass:[SWEllipseTool class]] || [tool isKindOfClass:[SWRoundedRectangleTool class]];
}


- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
	if (transitionLink)
		return;
	NSSet *all = [event touchesForView:self];
	navMaxTouches = MAX(navMaxTouches, [all count]);

	if ([all count] >= 2)
	{
		[self beginNavigationWithTouches:all];
		return;
	}
	if (isNavigating || strokeTouch)
		return;

	UITouch *touch = [touches anyObject];
	[strokeTouch release];
	strokeTouch = [touch retain];
	navMaxTouches = 1;
	touchStartTime = [touch timestamp];
	touchStartPoint = [touch locationInView:self];
	touchMoved = NO;
	pendingViewPoint = touchStartPoint;
	strokeStarted = NO;
	waitsForLift = NO;

	// Picking up a placed object, whatever the tool (except the looking ones);
	// a corner handle of the one picked resizes it
	SWTool *tool = [toolbox currentTool];
	BOOL onSelection = [tool isKindOfClass:[SWSelectionTool class]]
		&& [(SWSelectionTool *)tool isOnSelection:[self imagePointFromViewPoint:touchStartPoint]];
	SWObjectSelection *picked = [self objectSelection];
	NSPoint world = [self worldPointFromViewPoint:touchStartPoint];
	if (!onSelection && ![self isLookingTool:tool] && [picked turnHandleAtWorldPoint:world reach:22.0 / view.scale viewScale:view.scale])
	{
		[picked beginTurnAtWorldPoint:world];
		draggingInstance = YES;
		return;
	}
	NSInteger corner = (onSelection || [self isLookingTool:tool]) ? 0 : [picked cornerAtWorldPoint:world reach:22.0 / view.scale];
	if (corner)
	{
		[picked beginResizeFromCorner:corner];
		draggingInstance = YES;
		return;
	}
	SWObjectInstance *thing = (onSelection || [self isLookingTool:tool]) ? nil : [self instanceAtViewPoint:touchStartPoint];
	if (thing)
	{
		[toolbox tieUpLooseEndsForCurrentTool];
		if ([toolbox isBorrowing])
			[toolbox returnBorrowedTool];
		if (![picked containsInstance:thing])
			[self selectInstance:thing];
		[picked beginMoveAtWorldPoint:world];
		draggingInstance = YES;
		[pressedInstance release];
		pressedInstance = [thing retain];
		[self startHoldTimer];
		return;
	}
	if (!onSelection && [picked count])
		[self selectInstance:nil];

	// A borrowed selection: a touch on it moves it, anywhere else drops it
	if ([toolbox isBorrowing])
	{
		SWTool *borrowed = [toolbox currentTool];
		if (!([borrowed isKindOfClass:[SWSelectionTool class]] &&
			  [(SWSelectionTool *)borrowed isOnSelection:[self imagePointFromViewPoint:touchStartPoint]]))
		{
			[toolbox returnBorrowedTool];
			[self activeLayerDidChange];
			[strokeTouch release];
			strokeTouch = nil;
			return;
		}
	}

	if ([self actsOnTap:tool])
	{
		waitsForLift = YES;
		return;
	}

	startedNewSelection = [tool isKindOfClass:[SWSelectionTool class]] && !onSelection;

	// The pencil draws at once; a finger waits a moment for a second one
	if ([touch type] == UITouchTypePencil)
		[self startStroke];
	else
	{
		strokeDelay = [NSTimer scheduledTimerWithTimeInterval:kSWStrokeDelay target:self selector:@selector(strokeDelayFired:)
													 userInfo:nil repeats:NO];
	}
}

- (void)strokeDelayFired:(NSTimer *)t
{
	strokeDelay = nil;
	if (strokeTouch && !isNavigating && !strokeStarted)
		[self startStroke];
}

- (void)startStrokeAtViewPoint:(NSPoint)viewPoint
{
	[strokeDelay invalidate];
	strokeDelay = nil;
	strokeStarted = YES;
	SWTool *tool = [toolbox currentTool];
	BOOL looking = [self isLookingTool:tool];
	if (![[dataSource activeLayer] visible] && !looking)
	{
		NSBeep();
		[self showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ is hidden. Show it to draw on it.", nil),
						 [[dataSource activeLayer] name]]];
		isPayingAttention = NO;
		return;
	}
	isPayingAttention = YES;
	NSPoint imagePoint = [self imagePointFromViewPoint:viewPoint];
	BOOL onSelection = [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isOnSelection:imagePoint];
	if (!looking && !onSelection)
		[self prepareCanvasAroundWorldPoint:[self worldPointFromViewPoint:viewPoint]];
	currentPoint = [self imagePointFromViewPoint:viewPoint];
	[tool setSavedPoint:currentPoint];
	[tool setFlags:0];
	[tool performDrawAtPoint:currentPoint withMainImage:[dataSource mainImage] bufferImage:[dataSource bufferImage] mouseEvent:MOUSE_DOWN];
	[self invalidateImageRect:[tool invalidRect]];
}

- (void)startStroke
{
	[self startStrokeAtViewPoint:pendingViewPoint];
	if (isPayingAttention && [self holdCanSelect])
	{
		holdViewPoint = pendingViewPoint;
		holdImagePoint = currentPoint;
		[self startHoldTimer];
	}
}

- (void)startHoldTimer
{
	[holdTimer invalidate];
	holdTimer = [NSTimer scheduledTimerWithTimeInterval:kSWHoldToSelect target:self selector:@selector(holdFired:)
											   userInfo:nil repeats:NO];
}

- (void)holdFired:(NSTimer *)timer
{
	holdTimer = nil;
	if (transitionLink || isNavigating)
		return;

	// Held still on an object: everywhere it's used
	if (pressedInstance && draggingInstance && !touchMoved)
	{
		SWObjectInstance *thing = [[pressedInstance retain] autorelease];
		[objectSelection cancel];
		draggingInstance = NO;
		[pressedInstance release];
		pressedInstance = nil;
		[strokeTouch release];
		strokeTouch = nil;
		[self haptic];
		[document showUsesOfInstance:thing];
		return;
	}
	if (!isPayingAttention)
		return;

	// Held still while drawing: a freehand selection from there instead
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
	[lasso performDrawAtPoint:holdImagePoint withMainImage:[dataSource mainImage] bufferImage:[dataSource bufferImage] mouseEvent:MOUSE_DOWN];
	[self invalidateImageRect:[lasso invalidRect]];
	[self haptic];
}

- (void)haptic
{
	UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
	[g impactOccurred];
	[g release];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
	if (transitionLink)
		return;
	if (isNavigating)
	{
		[self continueNavigationWithTouches:[event touchesForView:self]];
		return;
	}
	if (!strokeTouch || ![touches containsObject:strokeTouch])
		return;

	NSPoint p = [strokeTouch locationInView:self];
	if (hypot(p.x - touchStartPoint.x, p.y - touchStartPoint.y) > kSWTapSlop)
		touchMoved = YES;

	if (draggingInstance)
	{
		if (hypot(p.x - touchStartPoint.x, p.y - touchStartPoint.y) > kSWHoldSlop)
		{
			[holdTimer invalidate];
			holdTimer = nil;
		}
		NSPoint w = [self worldPointFromViewPoint:p];
		if ([objectSelection isTurning])
			[objectSelection turnToWorldPoint:w snapping:NO];
		else if ([objectSelection isResizing])
			[objectSelection resizeToWorldPoint:w];
		else
			[objectSelection moveToWorldPoint:w];
		[self redisplay];
		return;
	}
	if (waitsForLift)
		return;

	if (!strokeStarted)
	{
		if (hypot(p.x - pendingViewPoint.x, p.y - pendingViewPoint.y) < kSWStrokeSlop)
			return;
		[self startStroke];
	}

	// Small wobbles while deciding whether it's a hold don't reach the tool
	if (holdTimer)
	{
		if (hypot(p.x - holdViewPoint.x, p.y - holdViewPoint.y) <= kSWHoldSlop)
			return;
		[holdTimer invalidate];
		holdTimer = nil;
	}
	if (!isPayingAttention)
		return;

	// Every point the finger passed through, not just the latest
	SWTool *tool = [toolbox currentTool];
	NSArray *points = [event coalescedTouchesForTouch:strokeTouch];
	if (![points count])
		points = [NSArray arrayWithObject:strokeTouch];
	for (UITouch *t in points)
	{
		NSPoint ip = [self imagePointFromViewPoint:[t locationInView:self]];
		if (NSEqualPoints(ip, currentPoint))
			continue;
		currentPoint = ip;
		// A selection can be dragged (or drawn, or stretched) past where the
		// canvas ends: grow it underneath rather than cut the selection off
		SWSelectionTool *sel = [tool isKindOfClass:[SWSelectionTool class]] ? (SWSelectionTool *)tool : nil;
		// ...and so can a stroke
		if (sel ? [sel growCanvasToCover:NSMakeRect(currentPoint.x, currentPoint.y, 1, 1)]
				: [tool growCanvasForStrokeAt:currentPoint visible:[self visibleImageRect]])
		{
			currentPoint = [self imagePointFromViewPoint:[t locationInView:self]];
			[self activeLayerDidChange];
		}
		[tool setFlags:0];
		[tool performDrawAtPoint:currentPoint withMainImage:[dataSource mainImage] bufferImage:[dataSource bufferImage] mouseEvent:MOUSE_DRAGGED];
		if (sel && [sel growCanvasToCover:[sel clippingRect]])
		{
			currentPoint = [self imagePointFromViewPoint:[t locationInView:self]];
			[self activeLayerDidChange];
		}
		if ([tool takeCanvasFullWarning])
			[self showToast:NSLocalizedString(@"This canvas can't grow any further.", nil)];
		[self invalidateImageRect:[tool invalidRect]];
	}
	[self followPixelSelection:NO];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
	[self finishTouches:touches event:event cancelled:NO];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
	[self finishTouches:touches event:event cancelled:YES];
}

- (void)finishTouches:(NSSet *)touches event:(UIEvent *)event cancelled:(BOOL)cancelled
{
	NSMutableSet *remaining = [[[event touchesForView:self] mutableCopy] autorelease];
	for (UITouch *t in [event touchesForView:self])
		if ([t phase] == UITouchPhaseEnded || [t phase] == UITouchPhaseCancelled)
			[remaining removeObject:t];

	if (isNavigating)
	{
		if ([remaining count] == 0)
			[self endNavigation];
		else if ([remaining count] >= 2)
			[self beginNavigationWithTouches:remaining];	// fingers changed: start over from here
		return;
	}
	if (!strokeTouch || ![touches containsObject:strokeTouch])
		return;

	[holdTimer invalidate];
	holdTimer = nil;
	[strokeDelay invalidate];
	strokeDelay = nil;
	NSPoint p = [strokeTouch locationInView:self];
	BOOL tap = !touchMoved && ([strokeTouch timestamp] - touchStartTime) < kSWTapTime;
	[strokeTouch release];
	strokeTouch = nil;
	[pressedInstance release];
	pressedInstance = nil;

	if (draggingInstance)
	{
		// One undoable step, from where they were picked up
		draggingInstance = NO;
		if (cancelled)
			[objectSelection cancel];
		else
		{
			BOOL turning = [objectSelection isTurning], resizing = [objectSelection isResizing];
			NSArray *before = turning ? [objectSelection endTurn] : resizing ? [objectSelection endResize] : [objectSelection endMove];
			[document commitInstanceChanges:before onCanvas:layer
								 actionName:turning ? NSLocalizedString(@"Rotate Object", nil)
											: resizing ? NSLocalizedString(@"Resize Object", nil)
											: ([before count] > 1 ? NSLocalizedString(@"Move Objects", nil) : NSLocalizedString(@"Move Object", nil))];
		}
		[self redisplay];
		[self gestureEnded];
		return;
	}
	if (cancelled)
	{
		[self cancelCurrentAction];
		return;
	}

	SWTool *tool = [toolbox currentTool];

	// A tap on a box dives in (the Dream tool makes and unmakes boxes itself)
	SWPortal *portal = tap && ![tool isKindOfClass:[SWDreamTool class]] && ![tool isKindOfClass:[SWSelectionTool class]]
		? [layer portalAtWorldPoint:[self worldPointFromViewPoint:p]] : nil;
	if (portal)
	{
		if (strokeStarted)
		{
			[tool abandonStroke];
			[SWImageTools clearImage:[dataSource bufferImage]];
			[self activeLayerDidChange];
		}
		isPayingAttention = NO;
		[document enterPortal:portal];
		return;
	}

	if (waitsForLift)
	{
		waitsForLift = NO;
		if (!tap)
			return;
		pendingViewPoint = p;
		[self startStrokeAtViewPoint:p];
	}
	else if (!strokeStarted)
		[self startStroke];		// a quick tap: a dot

	if (isPayingAttention && !transitionLink)
	{
		currentPoint = [self imagePointFromViewPoint:p];
		[tool setFlags:0];
		[tool performDrawAtPoint:currentPoint withMainImage:[dataSource mainImage] bufferImage:[dataSource bufferImage] mouseEvent:MOUSE_UP];
		[self invalidateImageRect:[tool invalidRect]];
		if (![self isLookingTool:tool])
			[self activeLayerDidChange];
		[self followPixelSelection:NO];
		// A selection just drawn takes in the objects inside it
		SWTool *now = [toolbox currentTool];
		if (startedNewSelection && [now isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)now isSelected])
			[document gatherObjectsIntoSelection];
	}
	startedNewSelection = NO;

	SWTool *borrowed = [toolbox currentTool];
	if ([toolbox isBorrowing] && [borrowed isKindOfClass:[SWSelectionTool class]] && ![(SWSelectionTool *)borrowed isSelected])
		[toolbox returnBorrowedTool];
	isPayingAttention = NO;
	[self gestureEnded];
}

- (void)gestureEnded
{
	[[NSNotificationCenter defaultCenter] postNotificationName:SWCanvasGestureDidEndNotification object:self];
}


#pragma mark Two fingers

static NSPoint SWMidpoint(NSArray *pts)
{
	CGFloat x = 0, y = 0;
	for (NSValue *v in pts) { x += [v CGPointValue].x; y += [v CGPointValue].y; }
	return NSMakePoint(x / MAX(1, [pts count]), y / MAX(1, [pts count]));
}

- (NSArray *)pointsOfTouches:(NSSet *)touches
{
	NSMutableArray *pts = [NSMutableArray array];
	for (UITouch *t in touches)
		if ([t phase] != UITouchPhaseEnded && [t phase] != UITouchPhaseCancelled)
			[pts addObject:[NSValue valueWithCGPoint:[t locationInView:self]]];
	return pts;
}

- (CGFloat)spreadOfPoints:(NSArray *)pts
{
	if ([pts count] < 2)
		return 0;
	CGPoint a = [[pts objectAtIndex:0] CGPointValue], b = [[pts objectAtIndex:1] CGPointValue];
	return hypot(a.x - b.x, a.y - b.y);
}

- (void)beginNavigationWithTouches:(NSSet *)touches
{
	// A stroke that had only just begun was the first finger of this
	if (!isNavigating)
	{
		[strokeDelay invalidate];
		strokeDelay = nil;
		[holdTimer invalidate];
		holdTimer = nil;
		if (strokeStarted && isPayingAttention)
		{
			[[toolbox currentTool] abandonStroke];
			[SWImageTools clearImage:[dataSource bufferImage]];
			[self activeLayerDidChange];
		}
		if (draggingInstance)
		{
			[objectSelection cancel];
			draggingInstance = NO;
		}
		isPayingAttention = NO;
		strokeStarted = NO;
		waitsForLift = NO;
		[strokeTouch release];
		strokeTouch = nil;
		[pressedInstance release];
		pressedInstance = nil;
		navMoved = NO;
		navStartTime = CACurrentMediaTime();
	}
	isNavigating = YES;
	NSArray *pts = [self pointsOfTouches:touches];
	navStartMid = SWMidpoint(pts);
	navStartWorld = [self worldPointFromViewPoint:navStartMid];
	navStartDistance = [self spreadOfPoints:pts];
	navStartScale = view.scale;
}

- (void)continueNavigationWithTouches:(NSSet *)touches
{
	NSArray *pts = [self pointsOfTouches:touches];
	if ([pts count] < 2)
		return;
	NSPoint mid = SWMidpoint(pts);
	CGFloat spread = [self spreadOfPoints:pts];
	// Fingers that came down almost together: the pinch measures from where
	// they first get far enough apart to tell a spread from a wobble
	if (navStartDistance <= kSWPinchMinSpread && spread > kSWPinchMinSpread)
	{
		navStartDistance = spread;
		navStartScale = view.scale;
		navStartMid = mid;
		navStartWorld = [self worldPointFromViewPoint:mid];
	}
	CGFloat scale = navStartScale;
	if (navStartDistance > kSWPinchMinSpread && spread > kSWPinchMinSpread)
		scale = SWClamp(navStartScale * spread / navStartDistance, kSWMinScale, kSWMaxScale);
	// The world point that was under the fingers stays under them
	CGRect b = [self bounds];
	SWViewState state;
	state.scale = scale;
	state.center = NSMakePoint(navStartWorld.x - (mid.x - CGRectGetMidX(b)) / scale,
							   navStartWorld.y - (mid.y - CGRectGetMidY(b)) / scale);
	if (fabs(scale / navStartScale - 1) > 0.04 || hypot(mid.x - navStartMid.x, mid.y - navStartMid.y) > 8)
		navMoved = YES;
	[self setViewState:state];
}


- (void)endNavigation
{
	isNavigating = NO;
	NSUInteger fingers = navMaxTouches;
	navMaxTouches = 0;
	BOOL quick = CACurrentMediaTime() - navStartTime < 0.35;
	if (!navMoved && quick)
	{
		// A two-finger tap undoes; three redoes
		NSUndoManager *undo = [document undoManager];
		if (fingers == 2 && [undo canUndo])
		{
			[toolbox tieUpLooseEndsForCurrentTool];
			[undo undo];
			[self showToast:[NSString stringWithFormat:NSLocalizedString(@"Undo %@", nil), [undo redoActionName]]];
		}
		else if (fingers >= 3 && [undo canRedo])
		{
			[undo redo];
			[self showToast:[NSString stringWithFormat:NSLocalizedString(@"Redo %@", nil), [undo undoActionName]]];
		}
	}
	[self gestureEnded];
}


#pragma mark Diving in and out

- (CGImageRef)newSnapshotOfLayer:(SWLayer *)l state:(SWViewState)state
{
	CGFloat backing = [[self window] backingScaleFactor];
	if (backing <= 0) backing = 2;
	CGSize s = [self bounds].size;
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
	if (transitionLink)
		return;
	NSRect childWorldRect = [portal parentRectFromChildRect:[self visibleWorldRectForState:childState]];
	if (!(NSWidth(childWorldRect) > 0 && CGRectGetWidth([self bounds]) > 0 && isfinite(parentState.scale) && parentState.scale > 0))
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
	transitionFrom = parentState;
	transitionTo.center = NSMakePoint(NSMidX(transitionChildRect), NSMidY(transitionChildRect));
	transitionTo.scale = CGRectGetWidth([self bounds]) / NSWidth(transitionChildRect);
	transitionProgress = entering ? 0 : 1;
	transitionStart = CACurrentMediaTime();
	transitionLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(transitionTick:)];
	[transitionLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
	[self redisplay];
}

- (void)transitionTick:(CADisplayLink *)link
{
	CGFloat t = SWClamp((CACurrentMediaTime() - transitionStart) / kSWTransitionDuration, 0, 1);
	CGFloat e = SWEaseInOut(t);
	transitionProgress = transitionEntering ? e : 1 - e;
	if (t >= 1)
	{
		[transitionLink invalidate];
		transitionLink = nil;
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
	}
	[self redisplay];
}

- (void)drawTransitionInContext:(CGContextRef)ctx
{
	CGFloat p = transitionProgress;
	SWViewState a = transitionFrom, b = transitionTo, s;
	if (!(isfinite(a.scale) && a.scale > 0 && isfinite(b.scale) && b.scale > 0) || fabs(a.scale - b.scale) < 1e-6 * a.scale)
	{
		s.scale = (isfinite(a.scale) && a.scale > 0) ? a.scale : 1.0;
		s.center = NSMakePoint(a.center.x + (b.center.x - a.center.x) * p, a.center.y + (b.center.y - a.center.y) * p);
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
	CGContextFillRect(ctx, [self bounds]);
	[self applyViewState:s toContext:ctx];
	CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
	CGContextSetAlpha(ctx, 1.0 - SWSmoothstep(0.55, 1.0, p));
	SWDrawImageUpright(ctx, transitionParentImage, transitionParentRect);
	CGContextSaveGState(ctx);
	SWClipToUprightMask(ctx, [transitionPortal maskImage], [transitionPortal bounds]);
	CGContextSetAlpha(ctx, SWSmoothstep(0.1, 0.55, p));
	SWDrawImageUpright(ctx, transitionChildImage, transitionChildRect);
	CGContextRestoreGState(ctx);
	CGContextSetAlpha(ctx, SWSmoothstep(0.6, 1.0, p));
	SWDrawImageUpright(ctx, transitionChildImage, transitionChildRect);
	CGContextRestoreGState(ctx);
}


#pragma mark Grid

- (void)setShowsGrid:(BOOL)flag		{ if (flag != showsGrid) { showsGrid = flag; [self redisplay]; } }
- (void)setGridSpacing:(CGFloat)s	{ if (s != gridSpacing) { gridSpacing = s; [self redisplay]; } }
- (void)setGridColor:(NSColor *)c	{ [c retain]; [gridColor release]; gridColor = c; [self redisplay]; }
- (BOOL)showsGrid					{ return showsGrid; }
- (CGFloat)gridSpacing				{ return gridSpacing; }
- (NSColor *)gridColor				{ return gridColor; }


#pragma mark Miscellaneous

- (void)clearOverlay
{
	SWTool *tool = [toolbox currentTool];
	if ([tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected])
	{
		[document deletePortalsInsideImageRect:[(SWSelectionTool *)tool liftedRect]];
		[SWImageTools clearImage:[dataSource bufferImage]];
		[tool deleteKey];
		[toolbox tieUpLooseEndsForCurrentTool];
		[self activeLayerDidChange];
	}
}

- (IBAction)delete:(id)sender
{
	SWTool *tool = [toolbox currentTool];
	BOOL selecting = [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected];
	NSArray *placed = [self selectedInstances];
	if (!selecting && [placed count])
	{
		[document removeInstances:placed fromCanvas:layer];
		[self gestureEnded];
		return;
	}
	if (selecting)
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
		[self gestureEnded];
	}
}

- (void)cancelCurrentAction
{
	[holdTimer invalidate];
	holdTimer = nil;
	[strokeDelay invalidate];
	strokeDelay = nil;
	if (draggingInstance)
	{
		draggingInstance = NO;
		[objectSelection cancel];
	}
	SWTool *tool = [toolbox currentTool];
	if ([tool isKindOfClass:[SWSelectionTool class]])
		[toolbox tieUpLooseEndsForCurrentTool];
	else if (isPayingAttention)
		[tool abandonStroke];
	isPayingAttention = NO;
	strokeStarted = NO;
	[SWImageTools clearImage:[dataSource bufferImage]];
	[self selectInstance:nil];
	[self activeLayerDidChange];
	[self gestureEnded];
}

- (void)refreshImage:(id)sender
{
	if (sender && [sender respondsToSelector:@selector(invalidRect)])
		[self invalidateImageRect:[sender invalidRect]];
	else
		[self setNeedsDisplay:YES];
}

- (void)cursorUpdate:(id)event
{
}

@end
