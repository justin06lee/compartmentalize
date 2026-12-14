/**
 * Paintbrush
 * Copyright (C) 2007-2019  Michael Schreiber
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


#import "SWFillTool.h"
#import "SWSelectionBuilder.h"
#import "SWDocument.h"
#import "SWPaintView.h"
#import "SWLayer.h"
#import "SWImageDataSource.h"


@interface SWFillTool (Private)

- (void)fillMask:(CGImageRef)mask withColor:(NSColor *)color onImage:(NSBitmapImageRep *)targetImage;

@end


@implementation SWFillTool

- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	return nil;
}


- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{	
	if (event == MOUSE_DOWN && mainImage) 
	{
		NSInteger w = [mainImage pixelsWide];
		NSInteger h = [mainImage pixelsHigh];
		NSInteger ix = (NSInteger)floor(point.x);
		NSInteger iy = (NSInteger)floor(point.y);
		if (ix < 0 || ix >= w || iy < 0 || iy >= h) {
			return nil;
		}
		
		// What you see decides where the paint goes (all the visible
		// layers), and the active layer (or Background for open canvas) takes it
		SWImageDataSource *ds = [document dataSource];
		NSBitmapImageRep *seen = [ds visibleImage];
		if (!seen || [seen pixelsWide] != w || [seen pixelsHigh] != h) {
			seen = mainImage;
		}
		
		// Which color are we using?
		NSColor *chosen = (flags & NSAlternateKeyMask) ? backColor : frontColor;
		NSColor *color = [chosen colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
		if (!color) {
			return nil;
		}
		
		// Check to make sure if we should even bother trying to fill - 
		// if it's the same color, there's nothing to do
		NSColor *clickedColor = [seen colorAtX:ix y:(h - 1 - iy)];
		if (![SWImageTools color:clickedColor isEqualToColor:color]) 
		{
			SWSelectionBuilder *builder = [[SWSelectionBuilder alloc] initWithBitmapImageRep:seen
																					   point:point
																				   tolerance:0.0];
			CGImageRef mask = [builder createMask];
			BOOL touchedBorder = [builder touchedBorder];
			[builder release];
			if (!mask) {
				return nil;
			}
			
			BOOL isOpenCanvas = (ds != nil && touchedBorder && [ds isCanvasColorAtImagePoint:point inImage:seen]);
			
			// Pouring into the open canvas colours the whole infinite canvas and
			// snapshots the exact target layer once inside SWDocument.
			NSBitmapImageRep *target = [document bitmapToFillAtImagePoint:point color:color seen:seen];
			if (!target) {
				CGImageRelease(mask);
				return nil;
			}
			
			// Match opaque canvasColor on open canvas fills so there is no seam.
			NSColor *effectiveColor = color;
			if (ds && target == [ds baseImage] && isOpenCanvas) {
				effectiveColor = [color colorWithAlphaComponent:1.0];
			}
			
			[self fillMask:mask withColor:effectiveColor onImage:target];
			CGImageRelease(mask);
			
			[super addRedrawRectFromPoint:NSZeroPoint toPoint:NSMakePoint([target pixelsWide], [target pixelsHigh])];
		}
	}
	return nil;
}

- (NSCursor *)cursor
{
	if (!customCursor) {
		NSImage *customImage = [NSImage imageNamed:@"bucket-cursor.png"];
		customCursor = [[NSCursor alloc] initWithImage:customImage hotSpot:NSMakePoint(14,13)];
	}
	return customCursor;
}

- (NSString *)description
{
	return @"Fill";
}

@end

@implementation SWFillTool (Private)

- (void)fillMask:(CGImageRef)mask withColor:(NSColor *)color onImage:(NSBitmapImageRep *)targetImage
{
	if (!mask || !color || !targetImage) {
		return;
	}
	NSGraphicsContext *imageContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:targetImage];
	if (!imageContext) {
		return;
	}
	CGContextRef cgContext = [imageContext CGContext];
	CGFloat w = (CGFloat)[targetImage pixelsWide];
	CGFloat h = (CGFloat)[targetImage pixelsHigh];
	
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:imageContext];
	
	// For filling with transparent colors
	[[NSGraphicsContext currentContext] setCompositingOperation:NSCompositingOperationCopy];

	// Clip out everything that we don't want to fill with the new color
	CGContextClipToMask(cgContext, CGRectMake(0, 0, w, h), mask);
	
	[color set];
	[NSBezierPath fillRect:NSMakeRect(0, 0, w, h)];
	
	[NSGraphicsContext restoreGraphicsState];
}

@end
