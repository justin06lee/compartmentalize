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


#import "SWDreamTool.h"
#import "SWDocument.h"

@implementation SWDreamTool

- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{
	[self resetRedrawRect];
	if (event == MOUSE_DOWN)
		[document dreamClickAtImagePoint:point removing:(flags & NSAlternateKeyMask) != 0];
	return nil;
}


- (NSCursor *)cursor
{
	if (!customCursor)
	{
		// A crosshair with a little box in its corner
		NSImage *image = [NSImage imageWithSize:NSMakeSize(24, 24) flipped:YES drawingHandler:^BOOL(NSRect r) {
			[[NSColor whiteColor] setStroke];
			NSBezierPath *halo = [NSBezierPath bezierPath];
			[halo setLineWidth:3];
			[halo moveToPoint:NSMakePoint(8, 1)]; [halo lineToPoint:NSMakePoint(8, 15)];
			[halo moveToPoint:NSMakePoint(1, 8)]; [halo lineToPoint:NSMakePoint(15, 8)];
			[halo appendBezierPathWithRect:NSMakeRect(13.5, 13.5, 8, 8)];
			[halo stroke];
			[[NSColor blackColor] setStroke];
			NSBezierPath *cross = [NSBezierPath bezierPath];
			[cross setLineWidth:1];
			[cross moveToPoint:NSMakePoint(8, 1)]; [cross lineToPoint:NSMakePoint(8, 15)];
			[cross moveToPoint:NSMakePoint(1, 8)]; [cross lineToPoint:NSMakePoint(15, 8)];
			[cross stroke];
			[[NSColor colorWithCalibratedRed:0.55 green:0.45 blue:1.0 alpha:1] setFill];
			NSRectFill(NSMakeRect(14, 14, 7, 7));
			[[NSColor blackColor] setStroke];
			[NSBezierPath strokeRect:NSMakeRect(13.5, 13.5, 8, 8)];
			return YES;
		}];
		customCursor = [[NSCursor alloc] initWithImage:image hotSpot:NSMakePoint(8, 8)];
	}
	return customCursor;
}


+ (NSImage *)toolImage
{
	// A hand-drawn box with a smaller, dreamier box inside it, in the same
	// glossy blue as Paintbrush's shape tools
	return [NSImage imageWithSize:NSMakeSize(32, 32) flipped:YES drawingHandler:^BOOL(NSRect r) {
		NSColor *ink = [NSColor colorWithCalibratedRed:0.10 green:0.27 blue:0.60 alpha:1];
		
		NSBezierPath *outer = [NSBezierPath bezierPath];
		[outer moveToPoint:NSMakePoint(4.5, 7)];
		[outer curveToPoint:NSMakePoint(27.5, 5.5) controlPoint1:NSMakePoint(12, 5.5) controlPoint2:NSMakePoint(20, 7)];
		[outer curveToPoint:NSMakePoint(27, 26.5) controlPoint1:NSMakePoint(28.5, 12) controlPoint2:NSMakePoint(26, 20)];
		[outer curveToPoint:NSMakePoint(5, 26) controlPoint1:NSMakePoint(19, 27.5) controlPoint2:NSMakePoint(12, 25)];
		[outer curveToPoint:NSMakePoint(4.5, 7) controlPoint1:NSMakePoint(4, 19) controlPoint2:NSMakePoint(5.5, 13)];
		[outer closePath];
		NSGradient *fill = [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:0.62 green:0.80 blue:0.98 alpha:1]
														 endingColor:[NSColor colorWithCalibratedRed:0.33 green:0.58 blue:0.90 alpha:1]] autorelease];
		[fill drawInBezierPath:outer angle:90];
		[ink setStroke];
		[outer setLineWidth:1.5];
		[outer stroke];
		
		NSBezierPath *inner = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(11, 11.5, 11, 9.5) xRadius:1.5 yRadius:1.5];
		NSGradient *dream = [[[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:0.92 green:0.88 blue:1.0 alpha:1]
														  endingColor:[NSColor colorWithCalibratedRed:0.70 green:0.60 blue:0.98 alpha:1]] autorelease];
		[dream drawInBezierPath:inner angle:90];
		[[NSColor colorWithCalibratedRed:0.32 green:0.20 blue:0.66 alpha:1] setStroke];
		[inner setLineWidth:1.0];
		[inner stroke];
		
		// A little sparkle
		[[NSColor whiteColor] setFill];
		NSBezierPath *spark = [NSBezierPath bezierPath];
		NSPoint c = NSMakePoint(16.5, 16.25);
		[spark moveToPoint:NSMakePoint(c.x, c.y - 3)];
		[spark lineToPoint:NSMakePoint(c.x + 0.8, c.y - 0.8)];
		[spark lineToPoint:NSMakePoint(c.x + 3, c.y)];
		[spark lineToPoint:NSMakePoint(c.x + 0.8, c.y + 0.8)];
		[spark lineToPoint:NSMakePoint(c.x, c.y + 3)];
		[spark lineToPoint:NSMakePoint(c.x - 0.8, c.y + 0.8)];
		[spark lineToPoint:NSMakePoint(c.x - 3, c.y)];
		[spark lineToPoint:NSMakePoint(c.x - 0.8, c.y - 0.8)];
		[spark closePath];
		[spark fill];
		return YES;
	}];
}


- (NSString *)description
{
	return @"Dream";
}

@end
