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


#import "SWRectangleTool.h"
#import "SWDocument.h"

@implementation SWRectangleTool

- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	NSBezierPath *p = [NSBezierPath bezierPath];
	[p setLineWidth:lineWidth];
	[p setLineCapStyle:NSLineCapStyleSquare];
	if (lineWidth <= 1) 
	{
		begin.x += 0.5;
		begin.y += 0.5;
		end.x += 0.5;
		end.y += 0.5;
	}
	if (flags & NSShiftKeyMask) {
		CGFloat dx = end.x - begin.x;
		CGFloat dy = end.y - begin.y;
		CGFloat sx = (dx >= 0) ? 1.0 : -1.0;
		CGFloat sy = (dy >= 0) ? 1.0 : -1.0;
		CGFloat size = fmin(fabs(dx), fabs(dy));
		[p appendBezierPathWithRect:NSMakeRect(begin.x, begin.y, sx * size, sy * size)];
	} else {
		[p appendBezierPathWithRect:NSMakeRect(begin.x, begin.y, (end.x - begin.x), (end.y - begin.y))];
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
	
	SWLockFocus(drawToMe); 
	[[NSGraphicsContext currentContext] setShouldAntialias:NO];
	
	// Which colors should we draw with?
	if (event == MOUSE_DOWN) {
		NSColor *newPrimary = [(flags & NSAlternateKeyMask) ? backColor : frontColor copy];
		NSColor *newSecondary = [(flags & NSAlternateKeyMask) ? frontColor : backColor copy];
		[primaryColor release];
		primaryColor = newPrimary;
		[secondaryColor release];
		secondaryColor = newSecondary;
	}
	
	NSBezierPath *p = [self pathFromPoint:savedPoint toPoint:point];
	if (shouldFill && shouldStroke)
	{
		[primaryColor setStroke];
		[secondaryColor setFill];
		[p fill];
		[p stroke];
	}
	else if (shouldFill) 
	{
		[primaryColor setFill];
		[p fill];
	}
	else if (shouldStroke) 
	{
		[primaryColor setStroke];
		[p stroke];
	}
	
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

- (BOOL)shouldShowFillOptions
{
	return YES;
}

- (BOOL)growsCanvasWhileDragging
{
	return YES;
}

- (NSString *)description
{
	return @"Rectangle";
}

- (void)dealloc
{
	[primaryColor release];
	[secondaryColor release];
	[super dealloc];
}

@end
