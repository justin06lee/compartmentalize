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


// The canvas zooms out to a grid of every place an object is used: the spot
// you were on shrinks into its square, the others come in around it. Tap one
// and it grows to fill the screen, and you're there; tap outside goes back.
@interface SWObjectUsesView : UIScrollView
{
	NSArray *tiles;
	NSMutableArray *tileLayers;
	NSMutableArray *labelLayers;
	UIView *backdrop;
	NSUInteger startIndex;
	NSRect startFrame;
	BOOL leaving;
	void (^chosen)(SWObjectUseTile *tile, CGFloat side);
}
+ (SWObjectUsesView *)showTiles:(NSArray *)tiles startingAt:(NSUInteger)index fromFrame:(NSRect)frame inView:(UIView *)host
						 chosen:(void (^)(SWObjectUseTile *tile, CGFloat side))handler;
+ (SWObjectUsesView *)shownInView:(UIView *)host;
- (void)choose:(NSUInteger)index;
- (void)cancel;
@property (readonly) NSArray *tiles;
@end
