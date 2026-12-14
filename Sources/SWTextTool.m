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


#import "SWTextTool.h"
#import "SWDocument.h"
#import "SWPaintView.h"
#import "SWImageDataSource.h"

@implementation SWTextTool

- (id)initWithController:(SWToolboxController *)controller
{
	if ((self = [super initWithController:controller])) {
		canInsert = NO;
		stringToInsert = nil;
	}
	return self;
}

- (void)setDocument:(SWDocument *)doc
{
	if (document != doc) {
		if (document) {
			[[NSNotificationCenter defaultCenter] removeObserver:self
															name:@"SWTextEntered"
														  object:document];
		}
		[super setDocument:doc];
		if (document) {
			[[NSNotificationCenter defaultCenter] addObserver:self
													 selector:@selector(insertText:)
														 name:@"SWTextEntered"
													   object:document];
		}
	}
}

- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	return nil;
}

- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{
	_mainImage = mainImage;
	_bufferImage = bufferImage;
	
	[SWImageTools clearImage:bufferImage];
	if (canInsert && stringToInsert) 
	{
		BOOL placing = NO;
		if (event == MOUSE_MOVED) {
			drawToMe = bufferImage;
		} else if (event == MOUSE_DOWN) {
			// We're about to draw, so prep an undo
			[document handleUndoWithImageData:nil frame:NSZeroRect];
			drawToMe = mainImage;
			placing = YES;
		} else {
			return nil; // Return in all other cases
		}
		
		NSAttributedString *text = [stringToInsert retain];
		if (placing) {
			[stringToInsert release];
			stringToInsert = nil;
			canInsert = NO;
		}
		
		// The size of the string, as a guesstimate
		NSSize textSize = [text size];
		
		// Assign the redrawRect based on the string's size and the insertion point
		NSRect rect = [text boundingRectWithSize:textSize 
										 options:NSStringDrawingUsesFontLeading | NSStringDrawingUsesDeviceMetrics];
		
		CGFloat xOffset = fabs(rect.origin.x);
		CGFloat yOffset = fabs(rect.origin.y);
		rect.size.width += xOffset + textSize.width;
		rect.size.height += yOffset + textSize.height;
		
		// Shift it
		rect.origin = NSMakePoint(floor(point.x), floor(point.y));
		rect.origin.y -= rect.size.height;
		rect.origin.y += yOffset;

		[super addRectToRedrawRect:rect];
		rect.origin.x += xOffset;

		// Fix the origin, since we're dealing with flipped stuff
		rect.origin.y = [drawToMe pixelsHigh] - rect.origin.y - rect.size.height;
		
		SWLockFocus(drawToMe);
		NSAffineTransform *transform = [NSAffineTransform transform];			
		// Create the transform
		[transform scaleXBy:1.0 yBy:-1.0];
		[transform translateXBy:0 yBy:(0 - [drawToMe pixelsHigh])];
		[transform concat];
		[text drawAtPoint:rect.origin];
		SWUnlockFocus(drawToMe);
		
		[text release];
		[[document paintView] refreshImage:self];
	}
	else if (event == MOUSE_DOWN && document) 
	{
		NSDictionary *info = frontColor ? [NSDictionary dictionaryWithObject:frontColor forKey:@"frontColor"] : nil;
		[[NSNotificationCenter defaultCenter] postNotificationName:@"SWText"
															object:document
														  userInfo:info];
	}
	return nil;
}

// Summoned by the NSNotificationCenter when the user clicks "OK" in the sheet
- (void)insertText:(NSNotification *)note
{
	NSAttributedString *newText = [[note userInfo] objectForKey:@"newText"];
	[stringToInsert release];
	stringToInsert = nil;
	canInsert = NO;
	if ([newText isKindOfClass:[NSAttributedString class]] && [newText length] > 0) {
		stringToInsert = [[NSAttributedString alloc] initWithAttributedString:newText];
		canInsert = YES;
	}
	[[document paintView] refreshImage:self];
}

// Overridden for drawing to the buffer image
- (void)mouseHasMoved:(NSPoint)point
{
	if (canInsert && stringToInsert && document) 
	{
		SWImageDataSource *ds = [document dataSource];
		NSBitmapImageRep *mainImg = [ds mainImage];
		NSBitmapImageRep *bufImg = [ds bufferImage];
		if (mainImg && bufImg) {
			[self performDrawAtPoint:point withMainImage:mainImg bufferImage:bufImg mouseEvent:MOUSE_MOVED];
		}
	}
}

- (void)abandonStroke
{
	[self tieUpLooseEnds];
}

- (void)tieUpLooseEnds
{
	[stringToInsert release];
	stringToInsert = nil;
	canInsert = NO;
	NSBitmapImageRep *bufImg = [[document dataSource] bufferImage];
	if (bufImg) {
		[SWImageTools clearImage:bufImg];
		[[document paintView] refreshImage:self];
	}
	
	[super tieUpLooseEnds];
}

- (NSCursor *)cursor
{
	if (!customCursor) {
		customCursor = [[NSCursor IBeamCursor] retain];
	}
	return customCursor;
}

- (NSString *)description
{
	return @"Text";
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[stringToInsert release];
	[super dealloc];
}

@end
