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


#import "SWAirbrushTool.h"
#import "SWDocument.h"
#import "SWPaintView.h"
#import "SWImageDataSource.h"
#import <stdlib.h>

@implementation SWAirbrushTool


// Generates the path to be drawn to the image
- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	CGFloat effectiveWidth = lineWidth;
	if (effectiveWidth < 1.0) {
		effectiveWidth = 1.0;
	} else if (effectiveWidth > 64.0) {
		effectiveWidth = 64.0;
	}
	CGFloat radius = 2.0 * effectiveWidth;

	// Custom setting the redraw rect
	redrawRect = NSMakeRect(end.x - radius, end.y - radius, 2.0 * radius, 2.0 * radius);

	NSBezierPath *sprayPath = [NSBezierPath bezierPath];
	NSInteger count = MAX(1, (NSInteger)((effectiveWidth * effectiveWidth) / 2.0));
	for (NSInteger i = 0; i < count; i++) {
		double u = ((double)arc4random_uniform(100000) + 0.5) / 100000.0;
		double r = radius * sqrt(u);
		double theta = (2.0 * M_PI * (double)arc4random_uniform(100000)) / 100000.0;
		CGFloat x = floor(end.x + r * cos(theta));
		CGFloat y = floor(end.y + r * sin(theta));
		[sprayPath appendBezierPathWithRect:NSMakeRect(x, y, 0.0, 0.0)];
	}
	return sprayPath;
}

- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{
	p = point;
	if (event == MOUSE_UP) {
		[self endSpray:airbrushTimer];
	} else if (event == MOUSE_DOWN) {
		if (airbrushTimer) {
			[airbrushTimer invalidate];
			airbrushTimer = nil;
		}

		_bufferImage = bufferImage;
		_mainImage = mainImage;

		// Prep the images
		[SWImageTools drawToImage:_bufferImage fromImage:_mainImage withComposition:NO];

		airbrushTimer = [NSTimer scheduledTimerWithTimeInterval:0.02 // 20 ms
														 target:self
													   selector:@selector(spray:)
													   userInfo:nil
														repeats:YES];
		isSpraying = YES;
	}
	return nil;
}

- (void)spray:(NSTimer *)timer
{
	if (!isSpraying || !document) {
		[self endSpray:timer];
		return;
	}
	NSBitmapImageRep *bufImg = [[document dataSource] bufferImage];
	if (!bufImg) {
		return;
	}

	SWLockFocus(bufImg);

	[[NSGraphicsContext currentContext] setShouldAntialias:NO];
	if (flags & NSAlternateKeyMask) {
		[backColor setStroke];
	} else {
		[frontColor setStroke];
	}
	[[self pathFromPoint:savedPoint toPoint:p] stroke];
	savedPoint = p;

	SWUnlockFocus(bufImg);

	// Get the view to perform a redraw to see the new spray
	[[document paintView] refreshImage:self];
}

// Once they lift the mouse button, this happens
- (void)endSpray:(NSTimer *)timer
{
	if (!isSpraying) {
		return;
	}
	isSpraying = NO;

	[airbrushTimer invalidate];
	airbrushTimer = nil;

	SWImageDataSource *ds = [document dataSource];
	NSBitmapImageRep *mainImg = [ds mainImage];
	NSBitmapImageRep *bufImg = [ds bufferImage];
	if (document && mainImg && bufImg) {
		[document handleUndoWithImageData:nil frame:NSZeroRect];
		[SWImageTools drawToImage:mainImg fromImage:bufImg withComposition:NO];
		[SWImageTools clearImage:bufImg];
		[[document paintView] refreshImage:self];
	}
	_mainImage = nil;
	_bufferImage = nil;
}

- (BOOL)growsCanvasWhileDragging
{
	return isSpraying;
}

- (CGFloat)strokeReach
{
	return 2.0 * MIN(64.0, MAX(1.0, lineWidth)) + 8.0;
}

// The overlay holds the whole layer with the spray on top (it replaces the
// layer when the spray ends), so the new canvas around the old one has to
// be in it too
- (void)canvasDidShiftBy:(NSPoint)d oldSize:(NSSize)oldSize
{
	[super canvasDidShiftBy:d oldSize:oldSize];
	p.x += d.x;
	p.y += d.y;
	SWImageDataSource *ds = [document dataSource];
	NSBitmapImageRep *mainImg = [ds mainImage], *bufImg = [ds bufferImage];
	_mainImage = mainImg;
	_bufferImage = bufImg;
	if (!isSpraying || !mainImg || !bufImg)
		return;
	NSBitmapImageRep *sprayed = nil;
	[SWImageTools initImageRep:&sprayed withSize:NSMakeSize([bufImg pixelsWide], [bufImg pixelsHigh])];
	if (!sprayed)
		return;
	[SWImageTools drawToImage:sprayed fromImage:bufImg withComposition:NO];
	[SWImageTools drawToImage:bufImg fromImage:mainImg withComposition:NO];
	NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:bufImg];
	CGImageRef cg = [sprayed CGImage];
	if (ctx && cg)
	{
		CGContextRef c = [ctx CGContext];
		CGContextSaveGState(c);
		CGContextClipToRect(c, CGRectMake(d.x, d.y, oldSize.width, oldSize.height));
		CGContextSetBlendMode(c, kCGBlendModeCopy);
		CGContextDrawImage(c, CGRectMake(0, 0, [sprayed pixelsWide], [sprayed pixelsHigh]), cg);
		CGContextRestoreGState(c);
	}
	[sprayed release];
}

- (void)abandonStroke
{
	if (isSpraying) {
		isSpraying = NO;
		[airbrushTimer invalidate];
		airbrushTimer = nil;
		NSBitmapImageRep *bufImg = [[document dataSource] bufferImage];
		if (bufImg) {
			[SWImageTools clearImage:bufImg];
		}
		_mainImage = nil;
		_bufferImage = nil;
	}
}

- (NSCursor *)cursor
{
	if (!customCursor) {
		NSImage *customImage = [NSImage imageNamed:@"airbrush-cursor-2.png"];
		customCursor = [[NSCursor alloc] initWithImage:customImage hotSpot:NSMakePoint(6,3)];
	}
	return customCursor;
}


- (void)tieUpLooseEnds
{
	if (isSpraying) {
		[self endSpray:airbrushTimer];
	}
	[super tieUpLooseEnds];
}


- (NSString *)description
{
	return @"Airbrush";
}

- (void)dealloc
{
	[airbrushTimer invalidate];
	airbrushTimer = nil;
	[super dealloc];
}

@end
