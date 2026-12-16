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


#import "SWObjectUses.h"
#import "SWLayer.h"
#import "SWObject.h"

#define kSWTilePixels	560.0	// each cutout's resolution
#define kSWTileMax		240.0
#define kSWTileMin		112.0
#define kSWTileGap		24.0
#define kSWLabelHeight	22.0
#define kSWAnimate		0.3


@implementation SWObjectUseTile

@synthesize canvas;
@synthesize instance;
@synthesize worldRect;
@synthesize title;

+ (SWObjectUseTile *)tileWithCanvas:(SWLayer *)c instance:(SWObjectInstance *)i worldRect:(NSRect)square
							  title:(NSString *)t backing:(CGFloat)backing
{
	SWObjectUseTile *tile = [[[SWObjectUseTile alloc] init] autorelease];
	tile->canvas = [c retain];
	tile->instance = [i retain];
	tile->worldRect = square;
	tile->title = [t copy];

	size_t px = (size_t)kSWTilePixels;
	CGContextRef ctx = SWCreateFlippedBitmapContext(px, px);
	if (ctx)
	{
		CGFloat k = (CGFloat)px / NSWidth(square);
		CGContextScaleCTM(ctx, k, k);
		CGContextTranslateCTM(ctx, -NSMinX(square), -NSMinY(square));
		CGContextSetInterpolationQuality(ctx, k >= 1 ? kCGInterpolationNone : kCGInterpolationHigh);
		[c drawInContext:ctx worldRect:square includeBuffer:NO highlighting:nil];
		tile->image = CGBitmapContextCreateImage(ctx);
		CGContextRelease(ctx);
	}
	(void)backing;
	return tile;
}


- (void)dealloc
{
	[canvas release];
	[instance release];
	[title release];
	if (image)
		CGImageRelease(image);
	[super dealloc];
}


- (CGImageRef)image
{
	return image;
}

@end


@interface SWObjectUsesView ()
- (void)layoutTilesAnimated:(BOOL)animated;
- (NSRect)gridFrameOfTile:(NSUInteger)i;
@end


@implementation SWObjectUsesView

@synthesize tiles;

+ (SWObjectUsesView *)shownInView:(NSView *)host
{
	for (NSView *v in [host subviews])
		if ([v isKindOfClass:[SWObjectUsesView class]] && !((SWObjectUsesView *)v)->leaving)
			return (SWObjectUsesView *)v;
	return nil;
}


+ (SWObjectUsesView *)showTiles:(NSArray *)list startingAt:(NSUInteger)index fromFrame:(NSRect)frame inView:(NSView *)host
						 chosen:(void (^)(SWObjectUseTile *, CGFloat))handler
{
	if ([SWObjectUsesView shownInView:host] || ![list count])
		return nil;
	SWObjectUsesView *v = [[[SWObjectUsesView alloc] initWithFrame:[host bounds]] autorelease];
	v->tiles = [list copy];
	v->startIndex = MIN(index, [list count] - 1);
	v->startFrame = frame;
	v->chosen = [handler copy];
	[v setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	[host addSubview:v positioned:NSWindowAbove relativeTo:nil];
	[[v window] makeFirstResponder:v];
	[v layoutTilesAnimated:YES];
	return v;
}


- (id)initWithFrame:(NSRect)frame
{
	self = [super initWithFrame:frame];
	if (self)
	{
		[self setWantsLayer:YES];
		tileLayers = [[NSMutableArray alloc] init];
		labelLayers = [[NSMutableArray alloc] init];
	}
	return self;
}


- (void)dealloc
{
	[tiles release];
	[tileLayers release];
	[labelLayers release];
	[chosen release];
	[super dealloc];
}


- (BOOL)acceptsFirstResponder	{ return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e	{ return YES; }
- (BOOL)mouseDownCanMoveWindow	{ return NO; }


#pragma mark Layout

// The biggest squares that fit them all; below the smallest size, it scrolls
- (void)gridColumns:(NSUInteger *)columnsOut side:(CGFloat *)sideOut
{
	NSRect area = NSInsetRect([self bounds], 48, 64);
	NSUInteger n = [tiles count], bestC = 1;
	CGFloat best = 0;
	for (NSUInteger c = 1; c <= n; c++)
	{
		NSUInteger rows = (n + c - 1) / c;
		CGFloat s = MIN(kSWTileMax, (NSWidth(area) - (c - 1) * kSWTileGap) / c);
		s = MIN(s, (NSHeight(area) - rows * kSWLabelHeight - (rows - 1) * kSWTileGap) / rows);
		if (s > best)
		{
			best = s;
			bestC = c;
		}
	}
	if (best < kSWTileMin)
	{
		best = kSWTileMin;
		bestC = MAX(1, (NSUInteger)floor((NSWidth(area) + kSWTileGap) / (kSWTileMin + kSWTileGap)));
	}
	*columnsOut = MIN(bestC, MAX((NSUInteger)1, n));
	*sideOut = floor(best);
}


// In content coordinates, y up, before scrolling
- (NSRect)gridFrameOfTile:(NSUInteger)i
{
	NSUInteger c = 1;
	CGFloat s = kSWTileMin;
	[self gridColumns:&c side:&s];
	NSUInteger n = [tiles count], rows = (n + c - 1) / c;
	NSUInteger row = i / c, col = i % c;
	NSUInteger inRow = (row == rows - 1) ? n - row * c : c;
	CGFloat cell = s + kSWLabelHeight;
	CGFloat gridH = rows * cell + (rows - 1) * kSWTileGap;
	CGFloat rowW = inRow * s + (inRow - 1) * kSWTileGap;
	CGFloat top = gridH < NSHeight([self bounds]) - 128 ? NSMidY([self bounds]) + gridH / 2 : NSMaxY([self bounds]) - 64;
	contentHeight = gridH + 128;
	CGFloat x = round(NSMidX([self bounds]) - rowW / 2 + col * (s + kSWTileGap));
	CGFloat y = round(top - row * (cell + kSWTileGap) - s);
	return NSMakeRect(x, y, s, s);
}


- (void)setFrameSize:(NSSize)size
{
	[super setFrameSize:size];
	if ([tileLayers count] && !leaving)
	{
		[CATransaction begin];
		[CATransaction setDisableActions:YES];
		[backdrop setFrame:[self bounds]];
		[content setFrame:[self bounds]];
		for (NSUInteger i = 0; i < [tileLayers count]; i++)
		{
			NSRect f = [self gridFrameOfTile:i];
			[[tileLayers objectAtIndex:i] setFrame:NSRectToCGRect(f)];
			[[labelLayers objectAtIndex:i] setFrame:CGRectMake(NSMinX(f) - 12, NSMinY(f) - kSWLabelHeight, NSWidth(f) + 24, 16)];
		}
		[CATransaction commit];
	}
}


- (void)layoutTilesAnimated:(BOOL)animated
{
	CALayer *root = [self layer];
	CGFloat scale = [[self window] backingScaleFactor] ?: 2.0;
	__block CGColorRef backColor = NULL, labelColor = NULL, edgeColor = NULL;
	[[self effectiveAppearance] performAsCurrentDrawingAppearance:^{
		// Opaque, and a tone apart from both a white and a black canvas, so the cutouts read as squares
		NSColor *window = [[NSColor windowBackgroundColor] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
		NSColor *ink = [[NSColor labelColor] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
		NSColor *back = [window blendedColorWithFraction:0.06 ofColor:ink] ?: window;
		backColor = CGColorRetain([[back colorWithAlphaComponent:1.0] CGColor]);
		labelColor = CGColorRetain([[NSColor secondaryLabelColor] CGColor]);
		edgeColor = CGColorRetain([[NSColor separatorColor] CGColor]);
	}];

	backdrop = [CALayer layer];
	[backdrop setFrame:[self bounds]];
	[backdrop setBackgroundColor:backColor];
	[backdrop setOpacity:0];
	[root addSublayer:backdrop];
	content = [CALayer layer];
	[content setFrame:[self bounds]];
	[root addSublayer:content];

	for (NSUInteger i = 0; i < [tiles count]; i++)
	{
		SWObjectUseTile *tile = [tiles objectAtIndex:i];
		NSRect f = [self gridFrameOfTile:i];
		CALayer *t = [CALayer layer];
		[t setContents:(id)[tile image]];
		[t setContentsGravity:kCAGravityResizeAspectFill];
		[t setMagnificationFilter:kCAFilterNearest];
		[t setCornerRadius:10];
		[t setMasksToBounds:YES];
		[t setBorderWidth:1.0 / scale];
		[t setBorderColor:edgeColor];
		[t setFrame:NSRectToCGRect(f)];
		CATextLayer *label = [CATextLayer layer];
		[label setString:[tile title]];
		[label setFont:(CFTypeRef)[NSFont systemFontOfSize:11 weight:NSFontWeightMedium]];
		[label setFontSize:11];
		[label setForegroundColor:labelColor];
		[label setAlignmentMode:kCAAlignmentCenter];
		[label setTruncationMode:kCATruncationMiddle];
		[label setContentsScale:scale];
		[label setFrame:CGRectMake(NSMinX(f) - 12, NSMinY(f) - kSWLabelHeight, NSWidth(f) + 24, 16)];
		[content addSublayer:t];
		[content addSublayer:label];
		[tileLayers addObject:t];
		[labelLayers addObject:label];
		if (animated)
		{
			[label setOpacity:0];
			if (i == startIndex)
			{
				// It starts where it is on screen, filling the spot it covers
				[t setFrame:NSRectToCGRect(startFrame)];
				[t setCornerRadius:0];
			}
			else
			{
				[t setOpacity:0];
				[t setTransform:CATransform3DMakeScale(0.9, 0.9, 1)];
			}
		}
	}
	CGColorRelease(backColor);
	CGColorRelease(labelColor);
	CGColorRelease(edgeColor);
	if (!animated)
		return;

	// Next turn of the run loop, so the starting state is on screen first
	dispatch_async(dispatch_get_main_queue(), ^{
		[CATransaction begin];
		[CATransaction setAnimationDuration:kSWAnimate];
		[CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]];
		[backdrop setOpacity:1];
		for (NSUInteger i = 0; i < [tileLayers count]; i++)
		{
			CALayer *t = [tileLayers objectAtIndex:i];
			[t setTransform:CATransform3DIdentity];	// first: a frame set under a scale would size the bounds to match it
			[t setFrame:NSRectToCGRect([self gridFrameOfTile:i])];
			[t setCornerRadius:10];
			[t setOpacity:1];
			[[labelLayers objectAtIndex:i] setOpacity:1];
		}
		[CATransaction commit];
	});
}


#pragma mark Choosing and leaving

- (NSInteger)tileAtPoint:(NSPoint)p
{
	p.y -= scrollOffset;
	for (NSUInteger i = 0; i < [tiles count]; i++)
		if (NSPointInRect(p, [self gridFrameOfTile:i]))
			return (NSInteger)i;
	return -1;
}


- (void)finishLeaving
{
	[[self retain] autorelease];
	NSWindow *w = [self window];
	[self removeFromSuperview];
	[w makeFirstResponder:[w initialFirstResponder] ? [w initialFirstResponder] : nil];
	[w invalidateCursorRectsForView:[w contentView]];
}


- (void)choose:(NSUInteger)index
{
	if (leaving || index >= [tiles count])
		return;
	leaving = YES;
	[self retain];
	SWObjectUseTile *tile = [[[tiles objectAtIndex:index] retain] autorelease];
	CGFloat side = floor(MIN(NSWidth([self bounds]), NSHeight([self bounds])));
	NSRect target = NSMakeRect(round(NSMidX([self bounds]) - side / 2), round(NSMidY([self bounds]) - side / 2), side, side);
	target.origin.y -= scrollOffset;
	CALayer *t = [tileLayers objectAtIndex:index];
	[t removeFromSuperlayer];
	[content addSublayer:t];	// on top of the others

	[CATransaction begin];
	[CATransaction setAnimationDuration:kSWAnimate];
	[CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
	[CATransaction setCompletionBlock:^{
		// The canvas behind is now the place chosen; the cutout fades into it
		if (chosen)
			chosen(tile, side);
		[CATransaction begin];
		[CATransaction setAnimationDuration:0.16];
		[CATransaction setCompletionBlock:^{
			[self finishLeaving];
			[self release];
		}];
		[[self layer] setOpacity:0];
		[CATransaction commit];
	}];
	[t setFrame:NSRectToCGRect(target)];
	[t setCornerRadius:0];
	for (NSUInteger i = 0; i < [tileLayers count]; i++)
	{
		if (i != index)
			[[tileLayers objectAtIndex:i] setOpacity:0];
		[[labelLayers objectAtIndex:i] setOpacity:0];
	}
	[CATransaction commit];
}


- (void)cancel
{
	if (leaving)
		return;
	leaving = YES;
	[self retain];
	NSRect back = startFrame;
	back.origin.y -= scrollOffset;
	[CATransaction begin];
	[CATransaction setAnimationDuration:kSWAnimate * 0.85];
	[CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
	[CATransaction setCompletionBlock:^{
		[self finishLeaving];
		[self release];
	}];
	[backdrop setOpacity:0];
	for (NSUInteger i = 0; i < [tileLayers count]; i++)
	{
		CALayer *t = [tileLayers objectAtIndex:i];
		if (i == startIndex)
		{
			[t setFrame:NSRectToCGRect(back)];
			[t setCornerRadius:0];
			[t setOpacity:0];
		}
		else
		{
			[t setOpacity:0];
			[t setTransform:CATransform3DMakeScale(0.9, 0.9, 1)];
		}
		[[labelLayers objectAtIndex:i] setOpacity:0];
	}
	[CATransaction commit];
}


- (void)mouseDown:(NSEvent *)event
{
	NSInteger i = [self tileAtPoint:[self convertPoint:[event locationInWindow] fromView:nil]];
	if (i >= 0)
		[self choose:(NSUInteger)i];
	else
		[self cancel];
}


- (void)rightMouseDown:(NSEvent *)event	{ [self cancel]; }


- (void)keyDown:(NSEvent *)event
{
	if ([event keyCode] == 53)
		[self cancel];
	else if ([event keyCode] == 36 || [event keyCode] == 76)
		[self choose:startIndex];
	else
		[super keyDown:event];
}


- (void)cancelOperation:(id)sender
{
	[self cancel];
}


- (void)scrollWheel:(NSEvent *)event
{
	CGFloat overflow = MAX(0, contentHeight - NSHeight([self bounds]));
	if (overflow <= 0 || leaving)
		return;
	scrollOffset = MIN(overflow, MAX(0, scrollOffset + [event scrollingDeltaY] * ([event hasPreciseScrollingDeltas] ? 1 : 10)));
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	[content setTransform:CATransform3DMakeTranslation(0, scrollOffset, 0)];
	[CATransaction commit];
}


- (void)resetCursorRects
{
	for (NSUInteger i = 0; i < [tiles count]; i++)
	{
		NSRect f = [self gridFrameOfTile:i];
		f.origin.y += scrollOffset;
		[self addCursorRect:f cursor:[NSCursor pointingHandCursor]];
	}
}

@end
