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


#import "SWPreferenceController.h"
#import "SWAppController.h"

@implementation SWPreferenceController

- (id)init
{
	if (self = [super initWithWindowNibName:@"Preferences"]) {
	}
	return self;
}

- (void)dealloc
{
	[generalPrefsView release];
	[advancedPrefsView release];
	[super dealloc];
}

- (void)awakeFromNib
{
	NSToolbar *toolbar = [[self window] toolbar];
	if ([[toolbar items] count] > 0)
		[toolbar setSelectedItemIdentifier:[[[toolbar items] objectAtIndex:0] itemIdentifier]];

	// Set the initial preference view
	if (generalPrefsView) {
		[[self window] setContentSize:[generalPrefsView frame].size];
		[[[self window] contentView] addSubview:generalPrefsView];
	}
	[[self window] setTitle:NSLocalizedString(@"General", @"Preferences window: general prefs")];
	currentViewTag = 0;
}

- (void)windowDidLoad
{
	// Load current defaults into the various fields
	NSInteger undoLimit = [[[NSUserDefaults standardUserDefaults] objectForKey:kSWUndoKey] integerValue];
	[undoStepper setIntegerValue:undoLimit];
	[undoTextField setIntegerValue:undoLimit];
}

- (IBAction)changeUndoLimit:(id)sender {
	NSInteger limit = [sender integerValue];
	if (limit < 0) {
		NSBeep();
		limit = 0;
	}
	[undoStepper setIntegerValue:limit];
	[undoTextField setIntegerValue:limit];

	NSNumber *value = [NSNumber numberWithInteger:limit];
	[[NSUserDefaults standardUserDefaults] setObject:value
											  forKey:kSWUndoKey];

	// Post a notification that the level has changed
	[[NSNotificationCenter defaultCenter] postNotificationName:kSWUndoKey
														object:value];
}

- (void)controlTextDidChange:(NSNotification *)aNotification
{
	if ([aNotification object] == undoTextField) {
		[self changeUndoLimit:[aNotification object]];
	}
}


////////////////////////////////////////////////////////////////////////////////
//////////		Things for the toolbar at the top
////////////////////////////////////////////////////////////////////////////////


- (void)viewForTag:(int)tag view:(NSView **)view title:(NSString **)title
{
	switch (tag) {
		case 0:
			*view = generalPrefsView;
			*title = NSLocalizedString(@"General", @"Preferences window: general prefs");
			break;
		case 1:
			*view = advancedPrefsView;
			*title = NSLocalizedString(@"Advanced", @"Preferences window: advanced prefs");
			break;
		default:
			break;
	}
}

- (NSRect)newFrameForNewContentView:(NSView *)view
{
	NSRect newFrameRect = [[self window] frameRectForContentRect:[view frame]];
	NSRect oldFrameRect = [[self window] frame];
	NSSize newSize = newFrameRect.size;
	NSSize oldSize = oldFrameRect.size;
	NSRect frame = [[self window] frame];
	frame.size = newSize;
	frame.origin.y = frame.origin.y - (newSize.height - oldSize.height);
	return frame;
}

- (IBAction)selectPrefPane:(id)sender
{
	NSInteger tag = [sender tag];
	if (tag == currentViewTag)
		return;
	NSView *view = nil;
	NSString *title = nil;
	[self viewForTag:(int)tag view:&view title:&title];
	if (!view)
		return;

	NSView *previousView = nil;
	NSString *previousTitle = nil;
	[self viewForTag:currentViewTag view:&previousView title:&previousTitle];

	[[self window] setTitle:title ? title : @""];
	currentViewTag = (int)tag;
	NSRect newFrame = [self newFrameForNewContentView:view];

	[previousView removeFromSuperview];
	[[self window] setFrame:newFrame display:YES animate:YES];
	[[[self window] contentView] addSubview:view];
}

- (NSArray *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar
{
	NSMutableArray *selectable = [[NSMutableArray alloc] initWithCapacity:[[toolbar items] count]];
	for (NSToolbarItem *nsti in [toolbar items])
	{
		[selectable addObject:[nsti itemIdentifier]];
	}
	return [selectable autorelease];
}


@end
