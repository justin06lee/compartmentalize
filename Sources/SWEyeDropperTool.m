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


#import "SWEyeDropperTool.h"
#import "SWToolboxController.h"
#import "SWDocument.h"
#import "SWImageDataSource.h"


@implementation SWEyeDropperTool

- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{
	// This should happen regardless of the type of click
	// The colour you see there, whichever layer it's on
	NSColor *colorClicked = nil;
	if ([document dataSource]) {
		colorClicked = [[document dataSource] visibleColorAtImagePoint:point];
	} else if (mainImage) {
		NSInteger ix = (NSInteger)floor(point.x);
		NSInteger iy = [mainImage pixelsHigh] - (NSInteger)floor(point.y) - 1;
		if (ix >= 0 && ix < [mainImage pixelsWide] && iy >= 0 && iy < [mainImage pixelsHigh]) {
			colorClicked = [mainImage colorAtX:ix y:iy];
		}
	}
	
	if (colorClicked != nil) {
		NSColor *colorClickedConverted = [colorClicked colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
		if (colorClickedConverted != nil) {
			if (flags & NSAlternateKeyMask) {
				[[SWToolboxController sharedToolboxPanelController] setBackgroundColor:colorClickedConverted];
			} else {
				[[SWToolboxController sharedToolboxPanelController] setForegroundColor:colorClickedConverted];
			}
		}
	}

	return nil;
}

- (NSCursor *)cursor
{
	if (!customCursor) {
		NSImage *customImage = [NSImage imageNamed:@"eyedrop-cursor.png"];
		customCursor = [[NSCursor alloc] initWithImage:customImage hotSpot:NSMakePoint(1,15)];
	}
	return customCursor;
}

- (NSString *)description
{
	return @"Eyedropper";
}


@end
