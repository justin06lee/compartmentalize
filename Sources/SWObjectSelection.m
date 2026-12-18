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


#import "SWObjectSelection.h"
#import "SWObject.h"
#import "SWLayer.h"
#import "SWSelectionTool.h"

NSArray *SWMakeInstanceState(SWObjectInstance *instance, NSPoint origin, CGFloat scale, CGFloat rotation)
{
	return [NSArray arrayWithObjects:instance, [NSValue valueWithPoint:origin],
			[NSNumber numberWithDouble:scale], [NSNumber numberWithDouble:rotation], nil];
}

NSArray *SWInstanceState(SWObjectInstance *instance)
{
	return SWMakeInstanceState(instance, [instance origin], [instance scale], [instance rotation]);
}

static NSPoint SWStateOrigin(NSArray *state)	{ return [[state objectAtIndex:1] pointValue]; }
static CGFloat SWStateScale(NSArray *state)		{ return [[state objectAtIndex:2] doubleValue]; }
static CGFloat SWStateRotation(NSArray *state)	{ return [state count] > 3 ? [[state objectAtIndex:3] doubleValue] : 0; }

void SWApplyInstanceState(NSArray *state)
{
	SWObjectInstance *i = [state objectAtIndex:0];
	[i setOrigin:SWStateOrigin(state)];
	[i setScale:SWStateScale(state)];
	[i setRotation:SWStateRotation(state)];
}

static BOOL SWStateDiffers(NSArray *state)
{
	SWObjectInstance *i = [state objectAtIndex:0];
	return !NSEqualPoints([i origin], SWStateOrigin(state)) || [i scale] != SWStateScale(state)
		|| [i rotation] != SWCleanRotation(SWStateRotation(state));
}

static NSPoint SWMiddle(NSRect r)	{ return NSMakePoint(NSMidX(r), NSMidY(r)); }


@implementation SWObjectSelection

- (id)init
{
	self = [super init];
	if (self)
	{
		picked = [[NSMutableArray alloc] init];
		settled = [[NSMutableDictionary alloc] init];
	}
	return self;
}

- (void)dealloc
{
	[canvas release];
	[picked release];
	[startStates release];
	[followStates release];
	[settled release];
	[super dealloc];
}


#pragma mark What's picked

- (void)setCanvas:(SWLayer *)aCanvas
{
	if (aCanvas == canvas)
		return;
	[self cancel];
	[self stopFollowing];
	[picked removeAllObjects];
	[aCanvas retain];
	[canvas release];
	canvas = aCanvas;
}

- (SWLayer *)canvas
{
	return canvas;
}

- (NSArray *)instances
{
	NSMutableArray *list = [NSMutableArray array];
	for (SWObjectInstance *i in [canvas instances])
		if ([picked containsObject:i])
			[list addObject:i];
	return list;
}

- (SWObjectInstance *)single
{
	NSArray *list = [self instances];
	return [list count] == 1 ? [list objectAtIndex:0] : nil;
}

- (NSUInteger)count
{
	return [[self instances] count];
}

- (BOOL)containsInstance:(SWObjectInstance *)instance
{
	return instance && [picked containsObject:instance] && [[canvas instances] containsObject:instance];
}

- (void)setInstances:(NSArray *)list
{
	[self cancel];
	[self stopFollowing];
	[picked removeAllObjects];
	for (SWObjectInstance *i in list)
		if (![picked containsObject:i])
			[picked addObject:i];
}

- (void)addInstance:(SWObjectInstance *)instance
{
	if (instance && ![picked containsObject:instance])
		[picked addObject:instance];
}

- (void)removeInstance:(SWObjectInstance *)instance
{
	if (instance)
		[picked removeObject:instance];
}

- (void)toggleInstance:(SWObjectInstance *)instance
{
	if ([picked containsObject:instance])
		[self removeInstance:instance];
	else
		[self addInstance:instance];
}

- (void)clear
{
	[self setInstances:[NSArray array]];
}

- (NSRect)worldBounds
{
	NSRect all = NSZeroRect;
	for (SWObjectInstance *i in [self instances])
	{
		NSRect r = [canvas worldRectOfInstance:i];
		all = NSIsEmptyRect(all) ? r : NSUnionRect(all, r);
	}
	return all;
}

- (NSArray *)statesOf:(NSArray *)list
{
	NSMutableArray *states = [NSMutableArray array];
	for (SWObjectInstance *i in list)
		[states addObject:SWInstanceState(i)];
	return states;
}

- (NSArray *)changedAmong:(NSArray *)states
{
	NSMutableArray *changed = [NSMutableArray array];
	for (NSArray *s in states)
		if (SWStateDiffers(s))
			[changed addObject:s];
	return changed;
}


#pragma mark Dragging

- (void)beginMoveAtWorldPoint:(NSPoint)p
{
	[self cancel];
	moveStart = p;
	[startStates release];
	startStates = [[self statesOf:[self instances]] retain];
	moving = YES;
}

- (void)moveToWorldPoint:(NSPoint)p
{
	if (!moving)
		return;
	CGFloat dx = round(p.x - moveStart.x), dy = round(p.y - moveStart.y);
	for (NSArray *s in startStates)
	{
		NSPoint o = SWStateOrigin(s);
		[[s objectAtIndex:0] setOrigin:NSMakePoint(o.x + dx, o.y + dy)];
	}
}

- (NSArray *)endMove
{
	if (!moving)
		return [NSArray array];
	moving = NO;
	NSArray *changed = [self changedAmong:startStates];
	[startStates release];
	startStates = nil;
	return changed;
}

- (BOOL)isMoving
{
	return moving;
}


#pragma mark Resizing

static NSPoint SWCornerOfRect(NSRect r, NSInteger c)
{
	return NSMakePoint((c == 2 || c == 4) ? NSMaxX(r) : NSMinX(r), (c == 3 || c == 4) ? NSMaxY(r) : NSMinY(r));
}

- (NSInteger)cornerAtWorldPoint:(NSPoint)p reach:(CGFloat)reach
{
	SWObjectInstance *one = [self single];
	if (!one || [self isFollowing])
		return 0;
	NSRect r = [canvas baseRectOfInstance:one];
	if (NSIsEmptyRect(r))
		return 0;
	// The handles turn with it: look where the pointer is on it unturned
	p = SWTurnPoint(p, SWMiddle(r), -[one rotation]);
	NSInteger best = 0;
	CGFloat bestDistance = reach;
	for (NSInteger c = 1; c <= 4; c++)
	{
		NSPoint k = SWCornerOfRect(r, c);
		CGFloat d = hypot(p.x - k.x, p.y - k.y);
		if (d <= bestDistance)
		{
			best = c;
			bestDistance = d;
		}
	}
	return best;
}

- (void)beginResizeFromCorner:(NSInteger)corner
{
	SWObjectInstance *one = [self single];
	if (!one || corner < 1 || corner > 4)
		return;
	[self cancel];
	resizeCorner = corner;
	resizeStartRect = [canvas baseRectOfInstance:one];
	[startStates release];
	startStates = [[NSArray arrayWithObject:SWInstanceState(one)] retain];
}

- (void)resizeToWorldPoint:(NSPoint)p
{
	if (!resizeCorner || ![startStates count] || NSIsEmptyRect(resizeStartRect))
		return;
	NSArray *s = [startStates objectAtIndex:0];
	SWObjectInstance *one = [s objectAtIndex:0];
	CGFloat s0 = SWStateScale(s), turn = SWStateRotation(s);

	// How far along the diagonal from the fixed corner the pointer is: the
	// shape stays the same, whichever way the pointer strays. Turned ones
	// too: the corners are where they show.
	NSPoint middle = SWMiddle(resizeStartRect);
	NSPoint anchor = SWTurnPoint(SWCornerOfRect(resizeStartRect, 5 - resizeCorner), middle, turn);
	NSPoint from = SWTurnPoint(SWCornerOfRect(resizeStartRect, resizeCorner), middle, turn);
	CGFloat vx = from.x - anchor.x, vy = from.y - anchor.y;
	CGFloat len2 = vx * vx + vy * vy;
	if (len2 <= 0)
		return;
	CGFloat f = ((p.x - anchor.x) * vx + (p.y - anchor.y) * vy) / len2;
	CGFloat scale = SWCleanObjectScale(s0 * MAX(f, 1e-3));
	CGFloat k = scale / s0;
	CGFloat w = NSWidth(resizeStartRect) * k, h = NSHeight(resizeStartRect) * k;
	// Its middle is halfway along the new diagonal
	NSPoint origin = NSMakePoint(round(anchor.x + vx * k / 2 - w / 2), round(anchor.y + vy * k / 2 - h / 2));
	[one setScale:scale];
	[one setOrigin:origin];
}

- (NSArray *)endResize
{
	if (!resizeCorner)
		return [NSArray array];
	resizeCorner = 0;
	NSArray *changed = [self changedAmong:startStates];
	[startStates release];
	startStates = nil;
	return changed;
}

- (BOOL)isResizing
{
	return resizeCorner != 0;
}


#pragma mark Turning

- (NSPoint)turnHandleOf:(SWObjectInstance *)one viewScale:(CGFloat)scale
{
	NSRect r = [canvas baseRectOfInstance:one];
	return SWTurnPoint(NSMakePoint(NSMidX(r), NSMinY(r) - (3.0 + kSWTurnStalk) / scale), SWMiddle(r), [one rotation]);
}

- (BOOL)turnHandleAtWorldPoint:(NSPoint)p reach:(CGFloat)reach viewScale:(CGFloat)scale
{
	SWObjectInstance *one = [self single];
	if (!one || [self isFollowing] || scale <= 0 || NSIsEmptyRect([canvas baseRectOfInstance:one]))
		return NO;
	NSPoint k = [self turnHandleOf:one viewScale:scale];
	return hypot(p.x - k.x, p.y - k.y) <= reach;
}

- (void)beginTurnAtWorldPoint:(NSPoint)p
{
	SWObjectInstance *one = [self single];
	if (!one)
		return;
	[self cancel];
	NSPoint c = SWMiddle([canvas baseRectOfInstance:one]);
	turning = YES;
	turnStart = atan2(p.y - c.y, p.x - c.x);
	[startStates release];
	startStates = [[NSArray arrayWithObject:SWInstanceState(one)] retain];
}

- (void)turnToWorldPoint:(NSPoint)p snapping:(BOOL)snap
{
	if (!turning || ![startStates count])
		return;
	NSArray *s = [startStates objectAtIndex:0];
	SWObjectInstance *one = [s objectAtIndex:0];
	NSPoint c = SWMiddle([canvas baseRectOfInstance:one]);
	if (hypot(p.x - c.x, p.y - c.y) < 1e-6)
		return;
	[one setRotation:SWSnapRotation(SWStateRotation(s) + atan2(p.y - c.y, p.x - c.x) - turnStart, snap)];
}

- (NSArray *)endTurn
{
	if (!turning)
		return [NSArray array];
	turning = NO;
	NSArray *changed = [self changedAmong:startStates];
	[startStates release];
	startStates = nil;
	return changed;
}

- (BOOL)isTurning
{
	return turning;
}

- (void)cancel
{
	for (NSArray *s in startStates)
		SWApplyInstanceState(s);
	[startStates release];
	startStates = nil;
	moving = NO;
	resizeCorner = 0;
	turning = NO;
}


#pragma mark Following a drawn selection

- (void)followSelectionFromWorldRect:(NSRect)rect
{
	[self stopFollowing];
	if (NSWidth(rect) <= 0 || NSHeight(rect) <= 0 || ![self count])
		return;
	followFrom = rect;
	followStates = [[self statesOf:[self instances]] retain];
	for (NSArray *s in followStates)
		[settled setObject:s forKey:[[s objectAtIndex:0] uid]];
}

// Where they are now is where they follow from, from here on; what's been
// made undoable so far stays as it is
- (void)rebaseFollowingAtWorldRect:(NSRect)rect
{
	if (!followStates || NSWidth(rect) <= 0 || NSHeight(rect) <= 0)
		return;
	NSMutableArray *now = [NSMutableArray array];
	for (NSArray *s in followStates)
		[now addObject:SWInstanceState([s objectAtIndex:0])];
	[followStates release];
	followStates = [now retain];
	followFrom = rect;
}

// The selection turned about c: they go round with it, and turn as far
- (void)followSelectionTurnedBy:(CGFloat)angle aboutWorldPoint:(NSPoint)c
{
	for (NSArray *s in followStates)
	{
		SWObjectInstance *i = [s objectAtIndex:0];
		NSSize size = [canvas baseRectOfInstance:i].size;	// its scale doesn't change in a turn
		NSPoint o = SWStateOrigin(s);
		NSPoint middle = SWTurnPoint(NSMakePoint(o.x + size.width / 2, o.y + size.height / 2), c, angle);
		[i setOrigin:NSMakePoint(round(middle.x - size.width / 2), round(middle.y - size.height / 2))];
		[i setRotation:SWStateRotation(s) + angle];
	}
}

- (void)followSelectionTool:(SWSelectionTool *)tool origin:(NSPoint)origin
{
	if (!followStates || ![tool isSelected])
		return;
	NSRect rect = NSOffsetRect([tool clippingRect], origin.x, origin.y);
	if ([tool isTurning] || followTurning)
	{
		// A turn starts from wherever moving and resizing have left them
		if (!followTurning)
			[self rebaseFollowingAtWorldRect:followFrom];
		NSPoint c = [tool turnCentre];
		[self followSelectionTurnedBy:[tool turnAngle] aboutWorldPoint:NSMakePoint(c.x + origin.x, c.y + origin.y)];
		followTurning = [tool isTurning];
		if (!followTurning)
			[self rebaseFollowingAtWorldRect:rect];		// let go: resizing and moving carry on from here
	}
	else
		[self followSelectionToWorldRect:rect];
}

- (void)followSelectionToWorldRect:(NSRect)rect
{
	if (!followStates || NSWidth(rect) <= 0 || NSHeight(rect) <= 0)
		return;
	CGFloat kx = NSWidth(rect) / NSWidth(followFrom), ky = NSHeight(rect) / NSHeight(followFrom);
	CGFloat k = sqrt(kx * ky);
	for (NSArray *s in followStates)
	{
		SWObjectInstance *i = [s objectAtIndex:0];
		NSPoint o = SWStateOrigin(s);
		[i setOrigin:NSMakePoint(round(NSMinX(rect) + (o.x - NSMinX(followFrom)) * kx),
								 round(NSMinY(rect) + (o.y - NSMinY(followFrom)) * ky))];
		[i setScale:SWStateScale(s) * k];
	}
}

- (NSArray *)settleFollowing
{
	NSMutableArray *changed = [NSMutableArray array];
	for (NSArray *s in followStates)
	{
		SWObjectInstance *i = [s objectAtIndex:0];
		NSArray *before = [settled objectForKey:[i uid]];
		if (before && SWStateDiffers(before))
		{
			[changed addObject:before];
			[settled setObject:SWInstanceState(i) forKey:[i uid]];
		}
	}
	return changed;
}

- (void)stopFollowing
{
	[followStates release];
	followStates = nil;
	[settled removeAllObjects];
	followTurning = NO;
}

- (BOOL)isFollowing
{
	return followStates != nil;
}


#pragma mark Drawing

- (void)drawInContext:(CGContextRef)ctx viewScale:(CGFloat)scale color:(CGColorRef)color
			 handles:(BOOL)handles handleSize:(CGFloat)handleSize
{
	NSArray *list = [self instances];
	if (![list count] || scale <= 0)
		return;
	CGContextSaveGState(ctx);
	CGContextSetStrokeColorWithColor(ctx, color);
	CGContextSetLineWidth(ctx, 1.5 / scale);
	BOOL withHandles = handles && [list count] == 1 && ![self isFollowing];
	for (SWObjectInstance *i in list)
	{
		// Turned with it, about its middle
		NSRect base = [canvas baseRectOfInstance:i];
		if (NSIsEmptyRect(base))
			continue;
		NSRect r = NSInsetRect(base, -3.0 / scale, -3.0 / scale);
		NSPoint a = SWTurnPoint(NSMakePoint(1, 0), NSZeroPoint, [i rotation]);
		CGContextSaveGState(ctx);
		CGContextTranslateCTM(ctx, NSMidX(r), NSMidY(r));
		CGContextConcatCTM(ctx, CGAffineTransformMake(a.x, a.y, -a.y, a.x, 0, 0));
		CGContextTranslateCTM(ctx, -NSMidX(r), -NSMidY(r));
		CGPathRef path = CGPathCreateWithRoundedRect(NSRectToCGRect(r), 3.0 / scale, 3.0 / scale, NULL);
		CGContextAddPath(ctx, path);
		CGContextStrokePath(ctx);
		CGPathRelease(path);
		if (withHandles)
		{
			// The turning handle: a round one on a stalk above the middle
			CGFloat h = handleSize / scale;
			CGPoint top = CGPointMake(NSMidX(r), NSMinY(r)), knob = CGPointMake(top.x, top.y - kSWTurnStalk / scale);
			CGContextMoveToPoint(ctx, top.x, top.y);
			CGContextAddLineToPoint(ctx, knob.x, knob.y);
			CGContextStrokePath(ctx);
			CGRect dot = CGRectMake(knob.x - h * 0.6, knob.y - h * 0.6, h * 1.2, h * 1.2);
			CGContextSetGrayFillColor(ctx, 1.0, 1.0);
			CGContextFillEllipseInRect(ctx, dot);
			CGContextStrokeEllipseInRect(ctx, dot);
			// Corner handles: white squares edged in the accent colour
			for (NSInteger c = 1; c <= 4; c++)
			{
				NSPoint k = SWCornerOfRect(r, c);
				CGRect box = CGRectMake(k.x - h / 2, k.y - h / 2, h, h);
				CGContextFillRect(ctx, box);
				CGContextStrokeRect(ctx, box);
			}
		}
		CGContextRestoreGState(ctx);
	}
	CGContextRestoreGState(ctx);
}

@end
