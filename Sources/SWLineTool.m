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


#import "SWLineTool.h"
#import "SWDocument.h"

@implementation SWLineTool

- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	NSBezierPath *p = [NSBezierPath bezierPath];
	[p setLineWidth:lineWidth];
	if (lineWidth <= 1) 
	{
		begin.x += 0.5;
		begin.y += 0.5;
		end.x += 0.5;
		end.y += 0.5;
	}
	[p moveToPoint:begin];
	if (flags & NSShiftKeyMask) {
		CGFloat dx = end.x - begin.x;
		CGFloat dy = end.y - begin.y;
		CGFloat sx = (dx >= 0) ? 1.0 : -1.0;
		CGFloat sy = (dy >= 0) ? 1.0 : -1.0;
		CGFloat theta = fabs(atan2(dy, dx) * 180.0 / M_PI);
		if (theta > 90.0) {
			theta = 180.0 - theta;
		}
		CGFloat size = fmin(fabs(dx), fabs(dy));
		NSPoint newPoint = NSZeroPoint;
		if (theta <= 67.5 && theta >= 22.5) {
			newPoint = NSMakePoint(size * sx, size * sy);
		} else if (theta > 67.5) {
			newPoint = NSMakePoint(0, dy);
		} else {
			newPoint = NSMakePoint(dx, 0);
		}
		[p relativeLineToPoint:newPoint];
	} else {
		[p lineToPoint:end];
	}
	
	return p;
}

- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{
	// Use the points clicked to build a redraw rectangle
	[super addRedrawRectFromPoint:savedPoint toPoint:point];

	[SWImageTools clearImage:bufferImage];
	
	if (event == MOUSE_UP) 
	{
		[document handleUndoWithImageData:nil frame:NSZeroRect];
		drawToMe = mainImage;
	}
	else
		drawToMe = bufferImage;
	
	// Which color do we use?
	if (event == MOUSE_DOWN) {
		NSColor *chosen = (flags & NSAlternateKeyMask) ? backColor : frontColor;
		NSColor *newPrimary = [chosen copy];
		[primaryColor release];
		primaryColor = newPrimary;
	}
	
	SWLockFocus(drawToMe); 
	[[NSGraphicsContext currentContext] setShouldAntialias:NO];
	
	[primaryColor setStroke];
	[[self pathFromPoint:savedPoint toPoint:point] stroke];
	
	SWUnlockFocus(drawToMe);
	return nil;
	
}

- (NSCursor *)cursor
{
	if (!customCursor) {
		customCursor = [[NSCursor crosshairCursor] retain];
	}
	return customCursor;
}

- (BOOL)growsCanvasWhileDragging
{
	return YES;
}

- (NSString *)description
{
	return @"Line";
}

- (void)dealloc
{
	[primaryColor release];
	[super dealloc];
}

@end
