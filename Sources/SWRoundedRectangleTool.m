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


#import "SWRoundedRectangleTool.h"
#import "SWDocument.h"

@implementation SWRoundedRectangleTool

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
	
	// Rounded rects require non-negative width and height
	BOOL negX = (end.x - begin.x) < 0;
	BOOL negY = (end.y - begin.y) < 0;
	if (negX) {
		CGFloat tmp = begin.x;
		begin.x = end.x;
		end.x = tmp;
	}
	if (negY) {
		CGFloat tmp = begin.y;
		begin.y = end.y;
		end.y = tmp;
	}
	
	CGFloat w = end.x - begin.x;
	CGFloat h = end.y - begin.y;
	if (flags & NSShiftKeyMask)
	{
		CGFloat size = fmin(w, h);
		if (negX) {
			begin.x += (w - size);
		}
		if (negY) {
			begin.y += (h - size);
		}
		CGFloat r = floor(fmin(size / 5.0, 15.0));
		[p appendBezierPathWithRoundedRect:NSMakeRect(begin.x, begin.y, size, size) 
								   xRadius:r
								   yRadius:r];
	} 
	else
	{
		CGFloat rx = floor(fmin(w / 5.0, 15.0));
		CGFloat ry = floor(fmin(h / 5.0, 15.0));
		[p appendBezierPathWithRoundedRect:NSMakeRect(begin.x, begin.y, w, h) 
								   xRadius:rx  
								   yRadius:ry];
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
	return @"Rounded Rectangle";
}

- (void)dealloc
{
	[primaryColor release];
	[secondaryColor release];
	[super dealloc];
}

@end
