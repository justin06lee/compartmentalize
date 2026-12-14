/**
 * Compartmentalize
 * Copyright (C) 2026  the Compartmentalize authors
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


#import <Cocoa/Cocoa.h>

@class SWDocument;

// The layers of the canvas on screen, in a popover: top layer first, an eye
// to show or hide each, click to choose the one you draw on, double-click a
// name to rename it; add, delete, reorder and merge along the bottom.
@interface SWLayersPanel : NSObject <NSPopoverDelegate>
{
	SWDocument *document;	// weak
	NSPopover *popover;
	NSView *listView;
	NSScrollView *scroller;
	NSArray *footerButtons;
	BOOL tornDown;
	BOOL selectingRowInPlace;
}

- (id)initWithDocument:(SWDocument *)doc;
- (void)teardown;
- (void)showRelativeToView:(NSView *)view;
- (void)close;
- (BOOL)isShown;
- (void)reload;		// the layers changed

@end
