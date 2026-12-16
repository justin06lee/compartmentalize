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

#if TARGET_OS_IPHONE
// The iPhone and iPad app has its own (ios/Compartmentalize)
#import "SWObjectUsesIOS.h"
#else

#import <QuartzCore/QuartzCore.h>

@class SWLayer;
@class SWObjectInstance;

// One place an object is used: a square cut out of the canvas around it
@interface SWObjectUseTile : NSObject
{
	SWLayer *canvas;
	SWObjectInstance *instance;
	NSRect worldRect;
	NSString *title;
	CGImageRef image;
}

+ (SWObjectUseTile *)tileWithCanvas:(SWLayer *)canvas instance:(SWObjectInstance *)instance
						  worldRect:(NSRect)square title:(NSString *)title backing:(CGFloat)backing;

@property (readonly) SWLayer *canvas;
@property (readonly) SWObjectInstance *instance;
@property (readonly) NSRect worldRect;
@property (readonly) NSString *title;
- (CGImageRef)image;

@end


// The canvas zooms out to a grid of every place an object is used, at any
// depth: the spot you were looking at shrinks into its square, and the
// others come in around it. Click one and it grows to fill the window, and
// you're there; Esc or a click outside them goes back.
@interface SWObjectUsesView : NSView
{
	NSArray *tiles;
	NSMutableArray *tileLayers;
	NSMutableArray *labelLayers;
	CALayer *backdrop;
	CALayer *content;		// everything that scrolls
	NSUInteger startIndex;
	NSRect startFrame;
	CGFloat scrollOffset, contentHeight;
	BOOL leaving;
	void (^chosen)(SWObjectUseTile *tile, CGFloat side);
}

+ (SWObjectUsesView *)showTiles:(NSArray *)tiles startingAt:(NSUInteger)index fromFrame:(NSRect)frame inView:(NSView *)host
						 chosen:(void (^)(SWObjectUseTile *tile, CGFloat side))handler;
+ (SWObjectUsesView *)shownInView:(NSView *)host;

- (void)choose:(NSUInteger)index;
- (void)cancel;
@property (readonly) NSArray *tiles;

@end

#endif
