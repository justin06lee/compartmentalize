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


#import "SWAppController.h"
#import "SWSizeWindowController.h"
#import "SWPreferenceController.h"
#import "SWToolboxController.h"
#import "SWDocument.h"
#import "SWAppearance.h"
#ifndef APPSTORE
#import "PFMoveApplication.h"
#import <Sparkle/Sparkle.h>
#endif // APPSTORE

NSString * const kSWUndoKey = @"UndoLevels";

@implementation SWAppController


- (id)init
{
	// Leopard's AppKit version is ≥ 949, while older versions of the OS hae a lower number. This 
	// program requires 10.5 or higher, so this checks to make sure. I'm sure there's an easier
	// way to do this, but whatever - this works fine

	// NOTE: 10.5.3 is version 949.33
	if (floor(NSAppKitVersionNumber) <= NSAppKitVersionNumber10_4) {
		// Pop up a warning dialog... 
		NSRunAlertPanel(@"Sorry, this program requires Mac OS X 10.5.3 or later", @"You are running %@", 
						@"OK", nil, nil, [[[NSProcessInfo alloc] operatingSystemVersionString] autorelease]);
		DebugLog(@"Failed to run: running version %lf", NSAppKitVersionNumber);
		// then quit the program
		[NSApp terminate:self]; 
		
	} else if (self = [super init]) {
		
		// Create a dictionary
		NSMutableDictionary *defaultValues = [NSMutableDictionary dictionary];
		
		// Put initial defaults in the dictionary
		[defaultValues setObject:[NSNumber numberWithInt:640] forKey:@"HorizontalSize"];
		[defaultValues setObject:[NSNumber numberWithInt:480] forKey:@"VerticalSize"];
		[defaultValues setObject:[NSNumber numberWithInt:10] forKey:kSWUndoKey];
		[defaultValues setObject:@"PNG" forKey:@"FileType"];
		
		// Register the dictionary of defaults
		[[NSUserDefaults standardUserDefaults] registerDefaults:defaultValues];		

		[[NSColorPanel sharedColorPanel] setShowsAlpha:YES];
		[NSColorPanel setPickerMode:NSCrayonModeColorPanel];
		// Dark unless the user picked otherwise; set before any window exists
		SWApplyAppearance();
		
		// Paintbrush's floating palette still holds the tool state, but the
		// tools themselves now live in each window's glass toolbox
		[[SWToolboxController sharedToolboxPanelController] window];
	}
	
	return self;
}


// Override to ensure that the app is in the /Applications/ directory
- (void)applicationWillFinishLaunching:(NSNotification *)aNotification
{
	// Offer to the move the Application if necessary.
	// Note that if the user chooses to move the application,
	// this call will never return. Therefore you can suppress
	// any first run UI by putting it after this call.
	
	// Oh, and don't do it for debug or app store builds
#ifndef APPSTORE
#ifndef DEBUG
	PFMoveToApplicationsFolderIfNecessary();
#endif // !DEBUG
#endif // APPSTORE
}


// Paintbrush's menus, reshaped for an infinite, nested canvas
- (void)applicationDidFinishLaunching:(NSNotification *)aNotification
{
	NSMenu *mainMenu = [NSApp mainMenu];
	
	// Things that don't apply any more: fixed-size image operations, printing,
	// Paintbrush's update/donation/forum links, text-editing leftovers
	NSArray *unwanted = [NSArray arrayWithObjects:@"Check for Updates...", @"Donate!", @"Page Setup…", @"Print…",
						 @"Paste and Match Style", @"Find", @"Spelling", @"Paintbrush Help", @"Paintbrush Forums",
						 @"Contact Us", @"Image", @"Toolbox", nil];
	[self removeItemsTitled:unwanted fromMenu:mainMenu];
	[self renameAppInMenu:mainMenu];
	
	// Today's zoom shortcuts rather than Paintbrush's ⌘> and ⌘<
	NSMenu *viewMenu = [[mainMenu itemWithTitle:@"View"] submenu];
	[[viewMenu itemWithTitle:@"Zoom In"] setKeyEquivalent:@"="];
	[[viewMenu itemWithTitle:@"Zoom Out"] setKeyEquivalent:@"-"];
	
	// File ▸ Export
	NSMenu *fileMenu = [[mainMenu itemWithTitle:@"File"] submenu];
	NSInteger revertIndex = [fileMenu indexOfItemWithTitle:@"Revert"];
	NSMenuItem *export = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Export Canvas as PNG…", nil)
													 action:@selector(exportLayerAsImage:)
											  keyEquivalent:@"e"] autorelease];
	[export setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagShift];
	[fileMenu insertItem:export atIndex:(revertIndex >= 0 ? revertIndex + 1 : [fileMenu numberOfItems])];
	
	// Canvas: getting around the tree of dream boxes
	NSMenu *canvasMenu = [[[NSMenu alloc] initWithTitle:NSLocalizedString(@"Canvas", nil)] autorelease];
	NSString *up = [NSString stringWithFormat:@"%C", (unichar)NSUpArrowFunctionKey];
	NSMenuItem *item = [canvasMenu addItemWithTitle:NSLocalizedString(@"Go Up a Level", nil)
											 action:@selector(goUpOneLevel:)
									  keyEquivalent:up];
	[item setKeyEquivalentModifierMask:NSEventModifierFlagCommand];
	item = [canvasMenu addItemWithTitle:NSLocalizedString(@"Go to Top Level", nil)
								 action:@selector(goToTopLevel:)
						  keyEquivalent:up];
	[item setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagShift];
	[canvasMenu addItem:[NSMenuItem separatorItem]];
	item = [canvasMenu addItemWithTitle:NSLocalizedString(@"Dream Tool", nil)
								 action:@selector(selectDreamTool:)
						  keyEquivalent:@""];
	[item setTarget:self];
	
	// View ▸ Keep Tools Visible, View ▸ Appearance
	[viewMenu addItem:[NSMenuItem separatorItem]];
	NSMenuItem *pin = [viewMenu addItemWithTitle:NSLocalizedString(@"Keep Tools Visible", nil)
										  action:@selector(togglePinnedTools:) keyEquivalent:@"t"];
	[pin setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagOption];
	NSMenu *appearanceMenu = [[[NSMenu alloc] initWithTitle:NSLocalizedString(@"Appearance", nil)] autorelease];
	NSArray *modes = [NSArray arrayWithObjects:NSLocalizedString(@"System", nil), NSLocalizedString(@"Light", nil),
					  NSLocalizedString(@"Dark", nil), nil];
	for (NSUInteger i = 0; i < [modes count]; i++)
	{
		NSMenuItem *m = [appearanceMenu addItemWithTitle:[modes objectAtIndex:i] action:@selector(chooseAppearance:) keyEquivalent:@""];
		[m setTag:i];
		[m setTarget:self];
	}
	NSMenuItem *appearanceItem = [viewMenu addItemWithTitle:NSLocalizedString(@"Appearance", nil) action:NULL keyEquivalent:@""];
	[appearanceItem setSubmenu:appearanceMenu];
	
	NSMenuItem *canvasItem = [[[NSMenuItem alloc] initWithTitle:[canvasMenu title] action:NULL keyEquivalent:@""] autorelease];
	[canvasItem setSubmenu:canvasMenu];
	NSInteger viewIndex = [mainMenu indexOfItemWithTitle:@"View"];
	[mainMenu insertItem:canvasItem atIndex:(viewIndex >= 0 ? viewIndex + 1 : [mainMenu numberOfItems] - 1)];
	
	// Layer: the layers of the canvas on screen
	NSMenu *layerMenu = [[[NSMenu alloc] initWithTitle:NSLocalizedString(@"Layer", nil)] autorelease];
	NSArray *layerItems = [NSArray arrayWithObjects:
						   @[NSLocalizedString(@"New Layer", nil), @"newLayer:", @"n", @(NSEventModifierFlagCommand | NSEventModifierFlagOption)],
						   @[NSLocalizedString(@"Duplicate Layer", nil), @"duplicateLayer:", @"j", @(NSEventModifierFlagCommand)],
						   @[NSLocalizedString(@"Delete Layer", nil), @"deleteLayer:", @"", @0],
						   @[@"-"],
						   @[NSLocalizedString(@"Hide Layer", nil), @"toggleActiveLayerVisible:", @"", @0],
						   @[NSLocalizedString(@"Merge Down", nil), @"mergeLayerDown:", @"e", @(NSEventModifierFlagCommand)],
						   @[@"-"],
						   @[NSLocalizedString(@"Move Layer Up", nil), @"moveLayerUp:", @"]", @(NSEventModifierFlagCommand)],
						   @[NSLocalizedString(@"Move Layer Down", nil), @"moveLayerDown:", @"[", @(NSEventModifierFlagCommand)],
						   @[NSLocalizedString(@"Select Layer Above", nil), @"selectLayerAbove:", @"]", @(NSEventModifierFlagCommand | NSEventModifierFlagOption)],
						   @[NSLocalizedString(@"Select Layer Below", nil), @"selectLayerBelow:", @"[", @(NSEventModifierFlagCommand | NSEventModifierFlagOption)],
						   @[@"-"],
						   @[NSLocalizedString(@"Show Layers", nil), @"showLayers:", @"l", @(NSEventModifierFlagCommand | NSEventModifierFlagOption)], nil];
	for (NSArray *spec in layerItems)
	{
		if ([spec count] == 1)
		{
			[layerMenu addItem:[NSMenuItem separatorItem]];
			continue;
		}
		NSMenuItem *li = [layerMenu addItemWithTitle:[spec objectAtIndex:0]
											  action:NSSelectorFromString([spec objectAtIndex:1])
									   keyEquivalent:[spec objectAtIndex:2]];
		[li setKeyEquivalentModifierMask:[[spec objectAtIndex:3] unsignedIntegerValue]];
	}
	NSMenuItem *layerItem = [[[NSMenuItem alloc] initWithTitle:[layerMenu title] action:NULL keyEquivalent:@""] autorelease];
	[layerItem setSubmenu:layerMenu];
	[mainMenu insertItem:layerItem atIndex:[mainMenu indexOfItem:canvasItem] + 1];
	
	// Always start with something to draw on, even when window restoration
	// brought nothing back
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		NSDocumentController *dc = [NSDocumentController sharedDocumentController];
		if ([[dc documents] count] == 0)
			[dc openUntitledDocumentAndDisplay:YES error:NULL];
	});
}


// "About Paintbrush", "Quit Paintbrush"... are ours now
- (void)renameAppInMenu:(NSMenu *)menu
{
	for (NSMenuItem *item in [menu itemArray])
	{
		if ([[item title] rangeOfString:@"Paintbrush"].location != NSNotFound)
			[item setTitle:[[item title] stringByReplacingOccurrencesOfString:@"Paintbrush" withString:@"Compartmentalize"]];
		if ([item submenu])
			[self renameAppInMenu:[item submenu]];
	}
}


- (void)removeItemsTitled:(NSArray *)titles fromMenu:(NSMenu *)menu
{
	for (NSMenuItem *item in [[[menu itemArray] copy] autorelease])
	{
		if ([titles containsObject:[item title]])
			[menu removeItem:item];
		else if ([item submenu])
			[self removeItemsTitled:titles fromMenu:[item submenu]];
	}
	
	// No doubled-up, leading or trailing separators
	BOOL lastWasSeparator = YES;
	for (NSMenuItem *item in [[[menu itemArray] copy] autorelease])
	{
		if ([item isSeparatorItem] && lastWasSeparator)
			[menu removeItem:item];
		else
			lastWasSeparator = [item isSeparatorItem];
	}
	if ([menu numberOfItems] && [[menu itemAtIndex:[menu numberOfItems] - 1] isSeparatorItem])
		[menu removeItemAtIndex:[menu numberOfItems] - 1];
}


// Light, dark or system. New canvases and the starting colours follow it;
// existing canvases keep the colours they have.
- (IBAction)chooseAppearance:(NSMenuItem *)sender
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	NSColor *oldInk = SWDefaultInkColor(), *oldCanvas = SWDefaultCanvasColor();
	BOOL untouched = [[tc foregroundColor] isEqual:oldInk] && [[tc backgroundColor] isEqual:oldCanvas];
	
	SWSetAppearanceMode((SWAppearanceMode)[sender tag]);
	
	if (untouched)
	{
		[tc setForegroundColor:SWDefaultInkColor()];
		[tc setBackgroundColor:SWDefaultCanvasColor()];
	}
}


- (IBAction)selectDreamTool:(id)sender
{
	[[SWToolboxController sharedToolboxPanelController] selectToolNamed:@"Dream"];
}


// The old floating palette is gone; its menu item is removed, but a stray
// key equivalent from the nib still lands here
- (IBAction)showToolboxPanel:(id)sender
{
}

- (IBAction)showPreferencePanel:(id)sender
{
	if (!preferenceController) {
		preferenceController = [[SWPreferenceController alloc] init];
	}
	[preferenceController showWindow:self];
}

- (void)killTheSheet:(id)sender
{
	for (NSWindow *window in [NSApp windows]) 
	{
		if ([window isSheet] && [[[window windowController] class] isEqualTo:[SWSizeWindowController class]]) 
		{
			// Close all the size sheets, but no other ones
			[window close];
			//[NSApp endSheet:window returnCode:NSCancelButton];
		}
	}
}

#ifndef APPSTORE
// Called immediately before relaunching by Sparkle
- (void)updaterWillRelaunchApplication:(SUUpdater *)updater
{
	[self killTheSheet:nil];
}
#endif // APPSTORE

- (IBAction)quit:(id)sender
{
	[self killTheSheet:nil];
	[NSApp terminate:self];
}

// Creates a new instance of SWDocument based on the image in the clipboard
- (IBAction)newFromClipboard:(id)sender
{
	NSData *data = [SWImageTools readImageFromPasteboard:[NSPasteboard generalPasteboard]];
	if (data) 
	{
		[SWDocument setWillShowSheet:NO];
		[[NSDocumentController sharedDocumentController] newDocument:self];
	}
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem
{
	SEL action = [menuItem action];
	if (action == @selector(chooseAppearance:))
	{
		[menuItem setState:([menuItem tag] == SWCurrentAppearanceMode()) ? NSControlStateValueOn : NSControlStateValueOff];
		return YES;
	}
	if (action == @selector(newFromClipboard:)) {
		return ([SWImageTools readImageFromPasteboard:[NSPasteboard generalPasteboard]] != nil);
	}
	return YES;
}


#pragma mark URLS to web pages/email addresses

////////////////////////////////////////////////////////////////////////////////
//////////		URLs to web pages/email addresses
////////////////////////////////////////////////////////////////////////////////


- (IBAction)donate:(id)sender
{	
	// Open the URL
	[[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:
												   @"http://sourceforge.net/project/project_donations.php?group_id=191288"]];
}

- (IBAction)forums:(id)sender
{	
	// Open the URL
	[[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"http://sourceforge.net/forum/?group_id=191288"]];
	
}

- (IBAction)contact:(id)sender
{	
	// Open the URL
	[[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"mailto:soggywaffles@gmail.com"]];
}

- (void)dealloc
{
	[preferenceController release];
	[super dealloc];
}

@end
