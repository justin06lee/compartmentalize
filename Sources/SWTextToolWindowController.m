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


#import "SWTextToolWindowController.h"
#import "SWToolbox.h"
#import "SWTool.h"
#import "SWDocument.h"

@implementation SWTextToolWindowController

@synthesize enteredString;

- (id)initWithDocument:(SWDocument *)doc
{
	self = [super initWithWindowNibName:@"TextEntry"];
	if (self) {
		document = doc;
	}
	return self;
}

- (void)awakeFromNib
{
	[textView setFont:[NSFont fontWithName:@"Helvetica" size:16.0]];
	[textView setDrawsBackground:YES];
	[textView setBackgroundColor:[NSColor textBackgroundColor]];
	[textView setTextColor:[NSColor textColor]];
	[textView setInsertionPointColor:[NSColor textColor]];
	[textView selectAll:textView];
}

- (void)endSheetWithReturnCode:(NSModalResponse)code
{
	NSWindow *win = [self window];
	NSWindow *parent = [win sheetParent];
	if (parent) {
		[parent endSheet:win returnCode:code];
	} else {
		[NSApp endSheet:win returnCode:code];
		[self close];
	}
}

// When the user clicks "OK"
- (IBAction)enterText:(id)sender
{
	NSTextStorage *storage = [textView textStorage];
	if (!storage || [storage length] == 0) {
		[self cancel:sender];
		return;
	}
	[enteredString release];
	enteredString = [[NSAttributedString alloc] initWithAttributedString:storage];
	[textView selectAll:textView];
	[self endSheetWithReturnCode:NSModalResponseOK];
}

// A cancel click calls this method
- (IBAction)cancel:(id)sender
{
	[enteredString release];
	enteredString = nil;
	[textView selectAll:textView];
	[self endSheetWithReturnCode:NSModalResponseCancel];
	if (document)
		[[document toolbox] tieUpLooseEndsForCurrentTool];
}

- (void)dealloc
{
	[enteredString release];
	[super dealloc];
}

@end
