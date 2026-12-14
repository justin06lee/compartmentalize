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


#import "SWCurveTool.h"
#import "SWDocument.h"
#import "SWImageDataSource.h"

@implementation SWCurveTool

- (id)initWithController:(SWToolboxController *)controller
{
	if ((self = [super initWithController:controller]))
		numberOfClicks = 0;

	return self;
}

- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	NSBezierPath *p = [NSBezierPath bezierPath];
	[p setLineWidth:lineWidth];

	// Shift should only affect the line on the first click
	if (numberOfClicks == 1 && (flags & NSShiftKeyMask)) {
		CGFloat dx = end.x - begin.x;
		CGFloat dy = end.y - begin.y;
		CGFloat sx = (dx >= 0) ? 1.0 : -1.0;
		CGFloat sy = (dy >= 0) ? 1.0 : -1.0;
		CGFloat theta = fabs(atan2(dy, dx) * 180.0 / M_PI);
		if (theta > 90.0) {
			theta = 180.0 - theta;
		}
		CGFloat size = fmin(fabs(dx), fabs(dy));

		if (theta <= 67.5 && theta >= 22.5) {
			endPoint = NSMakePoint(size * sx + beginPoint.x, size * sy + beginPoint.y);
		} else if (theta > 67.5) {
			endPoint = NSMakePoint(beginPoint.x, beginPoint.y + dy);
		} else {
			endPoint = NSMakePoint(beginPoint.x + dx, beginPoint.y);
		}

		// Gotta keep it from curving too early - we changed endPoint, so we change cp2 on click 1
		cp2 = endPoint;
	}

	NSPoint bp = beginPoint;
	NSPoint ep = endPoint;
	NSPoint c1 = cp1;
	NSPoint c2 = cp2;
	if (lineWidth <= 1) 
	{
		bp.x += 0.5;
		bp.y += 0.5;
		ep.x += 0.5;
		ep.y += 0.5;
		c1.x += 0.5;
		c1.y += 0.5;
		c2.x += 0.5;
		c2.y += 0.5;
	}

	[p moveToPoint:bp];
	[p curveToPoint:ep controlPoint1:c1 controlPoint2:c2];

	return p;
}


- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{	
	if (event == MOUSE_DOWN) {
		numberOfClicks++;
		if (numberOfClicks == 1) {
			NSColor *chosen = (flags & NSAlternateKeyMask) ? backColor : frontColor;
			NSColor *newPrimary = [chosen copy];
			[primaryColor release];
			primaryColor = newPrimary;
		}
	}
	
	[SWImageTools clearImage:bufferImage];
	drawToMe = bufferImage;
	
	_bufferImage = bufferImage;
	_mainImage = mainImage;
	
	// Different meaning for different clicks
	switch(numberOfClicks) {
		case 1:
			beginPoint = cp1 = savedPoint;
			endPoint = cp2 = point;
			break;
		case 2:
			cp1 = point;
			break;
		case 3:
			cp2 = point;
			if (event == MOUSE_UP) 
			{
				[document handleUndoWithImageData:nil frame:NSZeroRect];
				drawToMe = mainImage;
				numberOfClicks = 0;
			}
			break;
		default:
			break;
	}
	
	SWLockFocus(drawToMe);
	[[NSGraphicsContext currentContext] setShouldAntialias:NO];
	
	[primaryColor setStroke];
	NSBezierPath *p = [self pathFromPoint:savedPoint toPoint:point];
	[p stroke];
	
	SWUnlockFocus(drawToMe);
	
	// Use the points clicked to build a redraw rectangle
	NSRect curveRect = [p bounds];
	curveRect.origin.x -= lineWidth;
	curveRect.origin.y -= lineWidth;
	curveRect.size.width += 2 * lineWidth;
	curveRect.size.height += 2 * lineWidth;
	[super addRectToRedrawRect:curveRect];
	return nil;
}

- (void)setNumberOfClicks:(NSInteger)clicks
{
	numberOfClicks = clicks;
}

- (NSInteger)numberOfClicks
{
	return numberOfClicks;
}

- (void)abandonStroke
{
	numberOfClicks = 0;
	_mainImage = nil;
	_bufferImage = nil;
}

- (void)tieUpLooseEnds
{
	SWImageDataSource *ds = [document dataSource];
	NSBitmapImageRep *mainImg = [ds mainImage];
	NSBitmapImageRep *bufImg = [ds bufferImage];
	if (numberOfClicks > 0 && document && mainImg && bufImg) 
	{
		numberOfClicks = 0;
		[document handleUndoWithImageData:nil frame:NSZeroRect];
		[SWImageTools drawToImage:mainImg fromImage:bufImg withComposition:YES];
		[SWImageTools clearImage:bufImg];
	}
	else if (numberOfClicks > 0)
	{
		numberOfClicks = 0;
		if (bufImg) {
			[SWImageTools clearImage:bufImg];
		}
	}
	_mainImage = nil;
	_bufferImage = nil;
	
	[super tieUpLooseEnds];
}

- (NSCursor *)cursor
{
	if (!customCursor)
		customCursor = [[NSCursor crosshairCursor] retain];

	return customCursor;
}

- (NSString *)description
{
	return @"Curve";
}

- (void)dealloc
{
	[primaryColor release];
	[super dealloc];
}

@end
