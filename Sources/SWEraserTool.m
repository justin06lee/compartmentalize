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


#import "SWEraserTool.h"
#import "SWDocument.h"

@implementation SWEraserTool

// Generates the path to be drawn to the image
- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	if (!path)
	{
		path = [[NSBezierPath bezierPath] retain];
		[path setLineWidth:lineWidth];		
	}
	// Off-by-half: Cocoa drawing is done based on gridlines AROUND pixels.  
	// We want to actually fill the pixels themselves!
	begin.x += 0.5;
	begin.y += 0.5;
	end.x += 0.5;
	end.y += 0.5;
	[path moveToPoint:begin];
	[path lineToPoint:end];
	
	return path;
}


- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{
	// Use the points clicked to build a redraw rectangle
	[super addRedrawRectFromPoint:point toPoint:savedPoint];
	
	// On a layer above the Background, erasing makes it clear again, so you
	// see through to what's below; it happens as you go
	if (![document isDrawingOnBackground])
	{
		// Nothing happens until it moves, so a press that turns into
		// something else (a hold to select) leaves no trace
		if (event == MOUSE_DOWN)
		{
			erasing = NO;
			return nil;
		}
		if (event == MOUSE_UP)
		{
			if (!erasing)
			{
				[document handleUndoWithImageData:nil frame:NSZeroRect];
				CGFloat w = MAX(1.0, lineWidth);
				NSRect dotRect = NSMakeRect(floor(point.x + 0.5 - w / 2.0),
											floor(point.y + 0.5 - w / 2.0),
											w, w);
				SWLockFocus(mainImage);
				[[NSGraphicsContext currentContext] setShouldAntialias:NO];
				[[NSColor clearColor] setFill];
				NSRectFillUsingOperation(dotRect, NSCompositingOperationClear);
				SWUnlockFocus(mainImage);
				[super addRectToRedrawRect:dotRect];
			}
			[self abandonStroke];
			return nil;
		}
		if (!erasing)
		{
			[document handleUndoWithImageData:nil frame:NSZeroRect];
			erasing = YES;
		}
		NSBezierPath *segment = [NSBezierPath bezierPath];
		[segment setLineWidth:lineWidth];
		[segment moveToPoint:NSMakePoint(savedPoint.x + 0.5, savedPoint.y + 0.5)];
		[segment lineToPoint:NSMakePoint(point.x + 0.5, point.y + 0.5)];

		SWLockFocus(mainImage);
		[[NSGraphicsContext currentContext] setShouldAntialias:NO];
		CGContextSetBlendMode([[NSGraphicsContext currentContext] CGContext], kCGBlendModeClear);
		[[NSColor blackColor] setStroke];
		[segment stroke];
		SWUnlockFocus(mainImage);
		savedPoint = point;
		return nil;
	}
	
	if (event == MOUSE_UP) 
	{
		[document handleUndoWithImageData:nil frame:NSZeroRect];
		[SWImageTools drawToImage:mainImage fromImage:bufferImage withComposition:YES];
		if (!NSIsEmptyRect(strokeDirtyRect)) {
			[SWImageTools clearImage:bufferImage inRect:strokeDirtyRect];
			[super addRectToRedrawRect:strokeDirtyRect];
		} else {
			[SWImageTools clearImage:bufferImage];
		}

		[self abandonStroke];
	} 
	else 
	{
		NSColor *strokeColor = (flags & NSAlternateKeyMask) ? frontColor : backColor;
		if (event == MOUSE_DOWN) {
			[self abandonStroke];
			strokeIsOpaque = (!strokeColor || [strokeColor alphaComponent] >= 0.999);
		}

		CGFloat pad = ceil(lineWidth / 2.0) + 2.0;
		NSRect segRect = NSMakeRect(floor(fmin(savedPoint.x, point.x) - pad),
									floor(fmin(savedPoint.y, point.y) - pad),
									ceil(fabs(point.x - savedPoint.x) + 2.0 * pad),
									ceil(fabs(point.y - savedPoint.y) + 2.0 * pad));

		if (strokeIsOpaque) {
			NSBezierPath *segment = [NSBezierPath bezierPath];
			[segment setLineWidth:lineWidth];
			[segment moveToPoint:NSMakePoint(savedPoint.x + 0.5, savedPoint.y + 0.5)];
			[segment lineToPoint:NSMakePoint(point.x + 0.5, point.y + 0.5)];

			SWLockFocus(bufferImage);
			[[NSGraphicsContext currentContext] setShouldAntialias:NO];
			[NSGraphicsContext saveGraphicsState];
			[[NSGraphicsContext currentContext] setCompositingOperation:NSCompositingOperationCopy];
			[strokeColor setStroke];
			[segment stroke];
			[NSGraphicsContext restoreGraphicsState];
			SWUnlockFocus(bufferImage);
		} else {
			if (!NSIsEmptyRect(strokeDirtyRect)) {
				[SWImageTools clearImage:bufferImage inRect:strokeDirtyRect];
			}
			SWLockFocus(bufferImage);
			[[NSGraphicsContext currentContext] setShouldAntialias:NO];
			[NSGraphicsContext saveGraphicsState];
			[[NSGraphicsContext currentContext] setCompositingOperation:NSCompositingOperationCopy];
			[strokeColor setStroke];
			[[self pathFromPoint:savedPoint toPoint:point] stroke];
			[NSGraphicsContext restoreGraphicsState];
			SWUnlockFocus(bufferImage);
		}

		strokeDirtyRect = NSIsEmptyRect(strokeDirtyRect) ? segRect : NSUnionRect(strokeDirtyRect, segRect);
		savedPoint = point;
	}
	return nil;
}

- (void)abandonStroke
{
	erasing = NO;
	strokeIsOpaque = NO;
	strokeDirtyRect = NSZeroRect;
	[path release];
	path = nil;
}

- (BOOL)growsCanvasWhileDragging
{
	return YES;
}

- (void)canvasDidShiftBy:(NSPoint)d oldSize:(NSSize)oldSize
{
	[super canvasDidShiftBy:d oldSize:oldSize];
	if (!NSIsEmptyRect(strokeDirtyRect))
		strokeDirtyRect = NSOffsetRect(strokeDirtyRect, d.x, d.y);
}

- (void)tieUpLooseEnds
{
	[self abandonStroke];
	[super tieUpLooseEnds];
}

- (NSCursor *)cursor
{
	if (!customCursor) {
		NSImage *customImage = [NSImage imageNamed:@"eraser-cursor.png"];
		customCursor = [[NSCursor alloc] initWithImage:customImage hotSpot:NSMakePoint(2,13)];
	}
	return customCursor;
}

- (NSColor *)drawingColor
{
	return backColor;
}

- (NSString *)description
{
	return @"Eraser";
}

- (void)dealloc
{
	[self abandonStroke];
	[super dealloc];
}

@end
