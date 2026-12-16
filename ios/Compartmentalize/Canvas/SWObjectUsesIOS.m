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

#define kSWTilePixels	560.0
#define kSWTileMax		220.0
#define kSWTileMin		96.0
#define kSWTileGap		20.0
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


@implementation SWObjectUsesView

@synthesize tiles;

+ (SWObjectUsesView *)shownInView:(UIView *)host
{
	for (UIView *v in [host subviews])
		if ([v isKindOfClass:[SWObjectUsesView class]] && !((SWObjectUsesView *)v)->leaving)
			return (SWObjectUsesView *)v;
	return nil;
}

+ (SWObjectUsesView *)showTiles:(NSArray *)list startingAt:(NSUInteger)index fromFrame:(NSRect)frame inView:(UIView *)host
						 chosen:(void (^)(SWObjectUseTile *, CGFloat))handler
{
	if ([SWObjectUsesView shownInView:host] || ![list count])
		return nil;
	SWObjectUsesView *v = [[[SWObjectUsesView alloc] initWithFrame:[host bounds]] autorelease];
	[v setAccessibilityIdentifier:@"uses-grid"];
	v->tiles = [list copy];
	v->startIndex = MIN(index, [list count] - 1);
	v->startFrame = frame;
	v->chosen = [handler copy];
	v->tileLayers = [[NSMutableArray alloc] init];
	v->labelLayers = [[NSMutableArray alloc] init];
	[v setAutoresizingMask:UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight];
	[v setAlwaysBounceVertical:YES];
	[v setBackgroundColor:[UIColor clearColor]];
	[host addSubview:v];
	[v build];
	return v;
}

- (void)dealloc
{
	[tiles release];
	[tileLayers release];
	[labelLayers release];
	[chosen release];
	[backdrop release];
	[super dealloc];
}

- (void)gridColumns:(NSUInteger *)columns side:(CGFloat *)side
{
	CGRect area = CGRectInset([self bounds], 24, 0);
	area.size.width -= [self safeAreaInsets].left + [self safeAreaInsets].right;
	NSUInteger n = [tiles count];
	NSUInteger best = 1;
	CGFloat bestSide = kSWTileMin;
	for (NSUInteger c = 1; c <= n; c++)
	{
		CGFloat s = MIN(kSWTileMax, (CGRectGetWidth(area) - (c - 1) * kSWTileGap) / c);
		if (s < kSWTileMin)
			break;
		NSUInteger rows = (n + c - 1) / c;
		CGFloat height = rows * (s + kSWLabelHeight) + (rows - 1) * kSWTileGap;
		best = c;
		bestSide = s;
		if (height <= CGRectGetHeight([self bounds]) - 160)
			break;
	}
	*columns = best;
	*side = floor(bestSide);
}

- (CGRect)gridFrameOfTile:(NSUInteger)i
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
	CGFloat top = MAX(96, (CGRectGetHeight([self bounds]) - gridH) / 2);
	[self setContentSize:CGSizeMake(CGRectGetWidth([self bounds]), top * 2 + gridH)];
	return CGRectMake(round(CGRectGetMidX([self bounds]) - rowW / 2 + col * (s + kSWTileGap)), round(top + row * (cell + kSWTileGap)), s, s);
}

- (void)build
{
	backdrop = [[UIView alloc] initWithFrame:CGRectMake(0, -2000, CGRectGetWidth([self bounds]), 8000)];
	[backdrop setAutoresizingMask:UIViewAutoresizingFlexibleWidth];
	// A tone apart from both a white and a black canvas, so the cutouts read as squares
	[backdrop setBackgroundColor:[UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
		return [t userInterfaceStyle] == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.13 alpha:1] : [UIColor colorWithWhite:0.92 alpha:1];
	}]];
	[backdrop setAlpha:0];
	[self addSubview:backdrop];

	for (NSUInteger i = 0; i < [tiles count]; i++)
	{
		SWObjectUseTile *tile = [tiles objectAtIndex:i];
		CGRect f = [self gridFrameOfTile:i];
		UIImageView *t = [[[UIImageView alloc] initWithImage:[tile image] ? [UIImage imageWithCGImage:[tile image]] : nil] autorelease];
		[t setContentMode:UIViewContentModeScaleAspectFill];
		[t setClipsToBounds:YES];
		[[t layer] setCornerRadius:12];
		[[t layer] setBorderWidth:1.0 / [[UIScreen mainScreen] scale]];
		[[t layer] setBorderColor:[[UIColor separatorColor] CGColor]];
		[[t layer] setMagnificationFilter:kCAFilterNearest];
		[t setUserInteractionEnabled:YES];
		[t setTag:(NSInteger)i];
		[t addGestureRecognizer:[[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tileTapped:)] autorelease]];
		[t setFrame:f];
		UILabel *label = [[[UILabel alloc] initWithFrame:CGRectMake(CGRectGetMinX(f) - 10, CGRectGetMaxY(f) + 4, CGRectGetWidth(f) + 20, 16)] autorelease];
		[label setText:[tile title]];
		[label setFont:[UIFont systemFontOfSize:11 weight:UIFontWeightMedium]];
		[label setTextColor:[UIColor secondaryLabelColor]];
		[label setTextAlignment:NSTextAlignmentCenter];
		[label setLineBreakMode:NSLineBreakByTruncatingMiddle];
		[label setAlpha:0];
		[self addSubview:t];
		[self addSubview:label];
		[tileLayers addObject:t];
		[labelLayers addObject:label];
		if (i == startIndex)
		{
			// It starts where it is on screen, filling the spot it covers
			[t setFrame:[self convertRect:startFrame fromView:[self superview]]];
			[[t layer] setCornerRadius:0];
		}
		else
		{
			[t setAlpha:0];
			[t setTransform:CGAffineTransformMakeScale(0.9, 0.9)];
		}
	}
	UITapGestureRecognizer *outside = [[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cancel)] autorelease];
	[backdrop addGestureRecognizer:outside];

	[UIView animateWithDuration:kSWAnimate delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
		[backdrop setAlpha:1];
		for (NSUInteger i = 0; i < [tileLayers count]; i++)
		{
			UIImageView *t = [tileLayers objectAtIndex:i];
			// The transform goes back first: a frame set under a scale is sized for it
			[t setTransform:CGAffineTransformIdentity];
			[t setFrame:[self gridFrameOfTile:i]];
			[[t layer] setCornerRadius:12];
			[t setAlpha:1];
			[[labelLayers objectAtIndex:i] setAlpha:1];
		}
	} completion:nil];
}

- (void)tileTapped:(UITapGestureRecognizer *)g
{
	[self choose:(NSUInteger)[[g view] tag]];
}

- (void)choose:(NSUInteger)index
{
	if (leaving || index >= [tiles count])
		return;
	leaving = YES;
	SWObjectUseTile *tile = [[[tiles objectAtIndex:index] retain] autorelease];
	UIImageView *t = [tileLayers objectAtIndex:index];
	[self bringSubviewToFront:t];
	CGRect b = [self bounds];
	CGFloat side = MAX(CGRectGetWidth(b), CGRectGetHeight(b));
	CGRect target = CGRectMake(CGRectGetMidX(b) - side / 2, CGRectGetMidY(b) - side / 2, side, side);
	[self retain];
	[UIView animateWithDuration:kSWAnimate delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
		[t setFrame:target];
		[[t layer] setCornerRadius:0];
		for (UIView *other in tileLayers)
			if (other != t)
				[other setAlpha:0];
		for (UIView *label in labelLayers)
			[label setAlpha:0];
	} completion:^(BOOL done) {
		if (chosen)
			chosen(tile, side);
		[UIView animateWithDuration:0.15 animations:^{ [self setAlpha:0]; } completion:^(BOOL d) {
			[self removeFromSuperview];
			[self release];
		}];
	}];
}

- (void)cancel
{
	if (leaving)
		return;
	leaving = YES;
	[self retain];
	UIView *t = startIndex < [tileLayers count] ? [tileLayers objectAtIndex:startIndex] : nil;
	CGRect back = [self convertRect:startFrame fromView:[self superview]];
	[UIView animateWithDuration:kSWAnimate delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
		[backdrop setAlpha:0];
		for (UIView *other in tileLayers)
		{
			if (other == t)
			{
				[other setFrame:back];
				[[other layer] setCornerRadius:0];
				[other setAlpha:0];
			}
			else
			{
				[other setAlpha:0];
				[other setTransform:CGAffineTransformMakeScale(0.9, 0.9)];
			}
		}
		for (UIView *label in labelLayers)
			[label setAlpha:0];
	} completion:^(BOOL done) {
		[self removeFromSuperview];
		[self release];
	}];
}

@end
