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

NSArray *SWInstanceState(SWObjectInstance *instance)
{
	return [NSArray arrayWithObjects:instance, [NSValue valueWithPoint:[instance origin]],
			[NSNumber numberWithDouble:[instance scale]], nil];
}

static NSPoint SWStateOrigin(NSArray *state)	{ return [[state objectAtIndex:1] pointValue]; }
static CGFloat SWStateScale(NSArray *state)		{ return [[state objectAtIndex:2] doubleValue]; }

static BOOL SWStateDiffers(NSArray *state)
{
	SWObjectInstance *i = [state objectAtIndex:0];
	return !NSEqualPoints([i origin], SWStateOrigin(state)) || [i scale] != SWStateScale(state);
}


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
	NSRect r = [canvas worldRectOfInstance:one];
	if (NSIsEmptyRect(r))
		return 0;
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
	resizeStartRect = [canvas worldRectOfInstance:one];
	[startStates release];
	startStates = [[NSArray arrayWithObject:SWInstanceState(one)] retain];
}

- (void)resizeToWorldPoint:(NSPoint)p
{
	if (!resizeCorner || ![startStates count] || NSIsEmptyRect(resizeStartRect))
		return;
	NSArray *s = [startStates objectAtIndex:0];
	SWObjectInstance *one = [s objectAtIndex:0];
	CGFloat s0 = SWStateScale(s);

	// How far along the diagonal from the fixed corner the pointer is: the
	// shape stays the same, whichever way the pointer strays
	NSPoint anchor = SWCornerOfRect(resizeStartRect, 5 - resizeCorner);
	NSPoint from = SWCornerOfRect(resizeStartRect, resizeCorner);
	CGFloat vx = from.x - anchor.x, vy = from.y - anchor.y;
	CGFloat len2 = vx * vx + vy * vy;
	if (len2 <= 0)
		return;
	CGFloat f = ((p.x - anchor.x) * vx + (p.y - anchor.y) * vy) / len2;
	CGFloat scale = SWCleanObjectScale(s0 * MAX(f, 1e-3));
	CGFloat k = scale / s0;
	CGFloat w = NSWidth(resizeStartRect) * k, h = NSHeight(resizeStartRect) * k;
	BOOL fromRight = (resizeCorner == 2 || resizeCorner == 4), fromBottom = (resizeCorner == 3 || resizeCorner == 4);
	NSPoint origin = NSMakePoint(round(fromRight ? anchor.x : anchor.x - w), round(fromBottom ? anchor.y : anchor.y - h));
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

- (void)cancel
{
	for (NSArray *s in startStates)
	{
		SWObjectInstance *i = [s objectAtIndex:0];
		[i setOrigin:SWStateOrigin(s)];
		[i setScale:SWStateScale(s)];
	}
	[startStates release];
	startStates = nil;
	moving = NO;
	resizeCorner = 0;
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
	for (SWObjectInstance *i in list)
	{
		NSRect r = NSInsetRect([canvas worldRectOfInstance:i], -3.0 / scale, -3.0 / scale);
		CGPathRef path = CGPathCreateWithRoundedRect(NSRectToCGRect(r), 3.0 / scale, 3.0 / scale, NULL);
		CGContextAddPath(ctx, path);
		CGContextStrokePath(ctx);
		CGPathRelease(path);
	}
	if (handles && [list count] == 1 && ![self isFollowing])
	{
		// Corner handles: white squares edged in the accent colour
		NSRect r = NSInsetRect([canvas worldRectOfInstance:[list objectAtIndex:0]], -3.0 / scale, -3.0 / scale);
		CGFloat h = handleSize / scale;
		for (NSInteger c = 1; c <= 4; c++)
		{
			NSPoint k = SWCornerOfRect(r, c);
			CGRect box = CGRectMake(k.x - h / 2, k.y - h / 2, h, h);
			CGContextSetGrayFillColor(ctx, 1.0, 1.0);
			CGContextFillRect(ctx, box);
			CGContextStrokeRect(ctx, box);
		}
	}
	CGContextRestoreGState(ctx);
}

@end
