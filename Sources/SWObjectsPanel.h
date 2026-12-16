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


#import "SWPlatform.h"

@class SWDocument;

// The document's objects, in a popover under the objects button (bottom
// right): Make object (from the selection) at the top, then every object as
// a small square. Click one to place a copy in the middle of the view; its
// pencil opens its drawing on a canvas of its own; right-click to rename or
// delete it.
@interface SWObjectsPanel : NSObject <NSPopoverDelegate, NSTextFieldDelegate>
{
	SWDocument *document;	// weak
	NSPopover *popover;
	NSView *root;
	BOOL tornDown;
	NSTextField *renameField;
	id renaming;			// the object being renamed (weak)
	BOOL cancelledRename;
}

- (id)initWithDocument:(SWDocument *)doc;
- (void)teardown;
- (void)showRelativeToView:(NSView *)view;
- (void)close;
- (BOOL)isShown;
- (void)reload;
- (void)beginRenamingObject:(id)object;	// its name becomes a text field, in place

@end
