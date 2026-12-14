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


#import "SWBombTool.h"
#import "SWDocument.h"
#import "SWPaintView.h"
#import "SWImageDataSource.h"

@implementation SWBombTool

- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	return nil;
}

- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{	
	if (event == MOUSE_DOWN) {
		// If there's an explosion going on, finish it first
		if (isExploding) {
			[self endExplosion:bombTimer];
		}
		
		i = 0;
		rect = NSZeroRect;
		p = point;
		_bufferImage = bufferImage;
		_mainImage = mainImage;
		
		// Retain a copy of the explosion color for the timer's lifetime
		NSColor *chosen = (flags & NSAlternateKeyMask) ? frontColor : backColor;
		NSColor *newColor = [chosen copy];
		[bombColor release];
		bombColor = newColor;
		
		if (flags & NSShiftKeyMask) {
			bombSpeed = 2;
		} else {
			bombSpeed = 50;
		}
		[SWImageTools clearImage:bufferImage];
		CGFloat w = (CGFloat)[mainImage pixelsWide];
		CGFloat h = (CGFloat)[mainImage pixelsHigh];
		max = (NSInteger)ceil(sqrt(w * w + h * h));
		bombTimer = [NSTimer scheduledTimerWithTimeInterval:(1.0/60.0)
													 target:self
												   selector:@selector(drawNewCircle:)
												   userInfo:nil
													repeats:YES];
		isExploding = YES;
	}
	return nil;
}

// Animate expanding circle on bufferImage; only overwrite mainImage in endExplosion:
// right after registering undo so cancelling/undoing never loses pixels.
- (void)drawNewCircle:(NSTimer *)timer
{
	if (!isExploding || !document) {
		[self endExplosion:timer];
		return;
	}
	NSBitmapImageRep *bufImg = [[document dataSource] bufferImage];
	if (!bufImg) {
		[self endExplosion:timer];
		return;
	}

	if (i < max) {
		// Where to draw the circle - it's a square!
		rect.origin.x = p.x - i;
		rect.origin.y = p.y - i;
		rect.size.width = 2 * i;
		rect.size.height = 2 * i;
		
		SWLockFocus(bufImg);
		[NSGraphicsContext saveGraphicsState];
		[[NSGraphicsContext currentContext] setCompositingOperation:NSCompositingOperationCopy];
		[bombColor set];
		[[NSBezierPath bezierPathWithOvalInRect:rect] fill];
		[NSGraphicsContext restoreGraphicsState];
		SWUnlockFocus(bufImg);
		
		redrawRect = rect;
		[[document paintView] refreshImage:self];
		
		i += bombSpeed;
	} else {
		[self endExplosion:timer];
	}
}

- (void)endExplosion:(NSTimer *)timer
{
	if (!isExploding) {
		return;
	}
	isExploding = NO;

	[bombTimer invalidate];
	bombTimer = nil;

	SWImageDataSource *ds = [document dataSource];
	NSBitmapImageRep *mainImg = [ds mainImage];
	NSBitmapImageRep *bufImg = [ds bufferImage];
	if (document && mainImg) {
		[document handleUndoWithImageData:nil frame:NSZeroRect];
		
		SWLockFocus(mainImg);
		[bombColor set];
		NSRectFillUsingOperation(NSMakeRect(0, 0, [mainImg pixelsWide], [mainImg pixelsHigh]),
								 NSCompositingOperationCopy);
		SWUnlockFocus(mainImg);
	}

	if (bufImg) {
		[SWImageTools clearImage:bufImg];
	}
	[bombColor release];
	bombColor = nil;
	_mainImage = nil;
	_bufferImage = nil;

	[[document paintView] refreshImage:self];
}

- (void)abandonStroke
{
	if (isExploding) {
		isExploding = NO;
		[bombTimer invalidate];
		bombTimer = nil;
		NSBitmapImageRep *bufImg = [[document dataSource] bufferImage];
		if (bufImg) {
			[SWImageTools clearImage:bufImg];
		}
		[bombColor release];
		bombColor = nil;
		_mainImage = nil;
		_bufferImage = nil;
		[[document paintView] refreshImage:self];
	}
}

- (NSCursor *)cursor
{
	if (!customCursor) {
		NSImage *customImage = [NSImage imageNamed:@"bomb-cursor.png"];
		customCursor = [[NSCursor alloc] initWithImage:customImage hotSpot:NSMakePoint(8,8)];
	}
	return customCursor;
}


// Overwrite to stop the animation
- (void)tieUpLooseEnds
{
	if (isExploding) {
		[self endExplosion:bombTimer];
	}
	
	[super tieUpLooseEnds];
}

- (NSString *)description
{
	return @"Bomb";
}

- (void)dealloc
{
	[bombTimer invalidate];
	bombTimer = nil;
	[bombColor release];
	bombColor = nil;
	[super dealloc];
}

@end
