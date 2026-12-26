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
#import "SWPreferenceController.h"
#import "SWToolboxController.h"
#import "SWDocument.h"
#import "SWAppearance.h"
#import "SWSharePanel.h"
#import "SWCanvasChrome.h"
#import "SWAccount.h"
#import "SWShareSession.h"
#import "SWMacLink.h"
#import "SWLinkPanel.h"
#import "SWCloudLink.h"

NSString * const kSWUndoKey = @"UndoLevels";

static void * const kSWEffectiveAppearanceContext = (void *)&kSWEffectiveAppearanceContext;

static BOOL SWColorsMatch(NSColor *a, NSColor *b)
{
	NSColor *ra = [a colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	NSColor *rb = [b colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (!ra || !rb)
		return NO;
	return fabs([ra redComponent] - [rb redComponent]) < 0.005 &&
		   fabs([ra greenComponent] - [rb greenComponent]) < 0.005 &&
		   fabs([ra blueComponent] - [rb blueComponent]) < 0.005 &&
		   fabs([ra alphaComponent] - [rb alphaComponent]) < 0.005;
}

@interface SWAppController (Private)
- (void)renameAppInMenu:(NSMenu *)menu;
- (void)removeItemsTitled:(NSArray *)titles fromMenu:(NSMenu *)menu;
- (void)stopObservingAppearance;
@end

@implementation SWAppController


- (id)init
{
	if ((self = [super init])) {
		// Register default user preferences
		// Zero: undo goes back as far as you like
		NSDictionary *defaultValues = [NSDictionary dictionaryWithObject:[NSNumber numberWithInt:0]
																  forKey:kSWUndoKey];
		[[NSUserDefaults standardUserDefaults] registerDefaults:defaultValues];

		[[NSColorPanel sharedColorPanel] setShowsAlpha:YES];
		[NSColorPanel setPickerMode:NSCrayonModeColorPanel];
		// Dark unless the user picked otherwise; set before any window exists
		SWApplyAppearance();

		// Initialize the shared tool-state singleton
		[SWToolboxController sharedToolboxPanelController];
	}

	return self;
}


- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)sender
{
	return YES;
}


// compartment://join/… links: friends' invites, clicked in Messages, Mail…
- (void)applicationWillFinishLaunching:(NSNotification *)note
{
	[[NSAppleEventManager sharedAppleEventManager] setEventHandler:self
													   andSelector:@selector(handleURLEvent:withReplyEvent:)
													 forEventClass:kInternetEventClass
														andEventID:kAEGetURL];
}


- (void)handleURLEvent:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)reply
{
	NSString *url = [[event paramDescriptorForKeyword:keyDirectObject] stringValue];
	if (![url isKindOfClass:[NSString class]] || ![[url lowercaseString] hasPrefix:@"compartment:"])
		return;
	// compartment://auth?… : the website handing a sign-in back
	NSURL *u = [NSURL URLWithString:url];
	if (u && [[SWAccount shared] handleCallbackURL:u])
		return;
	[self joinInvite:url];
}


- (void)joinInvite:(NSString *)invite
{
	[SWSharePanel joinInvite:invite completion:^(NSString *problem) {
		if (!problem)
			return;
		SWDocument *doc = [[NSDocumentController sharedDocumentController] currentDocument];
		if ([doc isKindOfClass:[SWDocument class]] && [[doc windowForSheet] isVisible])
			[doc showToast:[NSString stringWithFormat:NSLocalizedString(@"Couldn't join: %@", nil), problem]];
		else
		{
			NSAlert *alert = [[[NSAlert alloc] init] autorelease];
			[alert setMessageText:NSLocalizedString(@"Couldn't join the board", nil)];
			[alert setInformativeText:problem];
			[alert runModal];
		}
	}];
}


// Join: the field in the front window's people popover (a window if there's none)
- (IBAction)joinSharedBoard:(id)sender
{
	SWDocument *doc = [[NSDocumentController sharedDocumentController] currentDocument];
	if (![doc isKindOfClass:[SWDocument class]])
	{
		doc = [[NSDocumentController sharedDocumentController] openUntitledDocumentAndDisplay:YES error:NULL];
		if (![doc isKindOfClass:[SWDocument class]])
			return;
	}
	[doc showJoinField:sender];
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

	// Strip the Help menu if all of its legacy items were removed
	NSMenuItem *helpItem = [mainMenu itemWithTitle:@"Help"];
	if (helpItem && [[helpItem submenu] numberOfItems] == 0)
		[mainMenu removeItem:helpItem];

	// Ensure Quit invokes standard -[NSApplication terminate:] even if the nib still wired legacy quit:
	if ([mainMenu numberOfItems] > 0)
	{
		NSMenu *appMenu = [[mainMenu itemAtIndex:0] submenu];
		SEL legacyQuit = NSSelectorFromString(@"quit:");
		for (NSMenuItem *appItem in [appMenu itemArray])
		{
			if ([appItem action] == legacyQuit)
			{
				[appItem setTarget:NSApp];
				[appItem setAction:@selector(terminate:)];
			}
		}
	}

	// Strip Font ▸ Bigger / Smaller key equivalents so ⌘+ and ⌘- belong to Zoom
	NSMenu *fontMenu = [[mainMenu itemWithTitle:@"Font"] submenu];
	[[fontMenu itemWithTitle:@"Bigger"] setKeyEquivalent:@""];
	[[fontMenu itemWithTitle:@"Smaller"] setKeyEquivalent:@""];

	// Today's zoom shortcuts rather than Paintbrush's ⌘> and ⌘<
	NSMenu *viewMenu = [[mainMenu itemWithTitle:@"View"] submenu];
	[[viewMenu itemWithTitle:@"Zoom In"] setKeyEquivalent:@"="];
	[[viewMenu itemWithTitle:@"Zoom Out"] setKeyEquivalent:@"-"];

	// File ▸ Rename… (the board's file), after Save As…
	NSMenu *fileMenu = [[mainMenu itemWithTitle:@"File"] submenu];
	NSInteger saveAsIndex = [fileMenu indexOfItemWithTitle:@"Save As…"];
	if (saveAsIndex >= 0 && [fileMenu indexOfItemWithTitle:NSLocalizedString(@"Rename…", nil)] < 0)
		[fileMenu insertItem:[[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Rename…", nil)
														 action:@selector(renameDocument:) keyEquivalent:@""] autorelease]
					 atIndex:saveAsIndex + 1];

	// File ▸ Export
	NSInteger revertIndex = [fileMenu indexOfItemWithTitle:@"Revert"];
	NSMenuItem *export = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Export Canvas as PNG…", nil)
													 action:@selector(exportLayerAsImage:)
											  keyEquivalent:@"e"] autorelease];
	[export setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagShift];
	[fileMenu insertItem:export atIndex:(revertIndex >= 0 ? revertIndex + 1 : [fileMenu numberOfItems])];

	// File ▸ Share Board…, Join Shared Board…
	NSInteger exportIndex = [fileMenu indexOfItem:export];
	NSMenuItem *shareItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Share Board…", nil)
														action:@selector(showSharing:) keyEquivalent:@""] autorelease];
	NSMenuItem *joinItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Join Shared Board…", nil)
													   action:@selector(joinSharedBoard:) keyEquivalent:@"j"] autorelease];
	[joinItem setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagShift];
	[joinItem setTarget:self];
	[fileMenu insertItem:[NSMenuItem separatorItem] atIndex:exportIndex + 1];
	[fileMenu insertItem:shareItem atIndex:exportIndex + 2];
	[fileMenu insertItem:joinItem atIndex:exportIndex + 3];

	// File ▸ Save to Cloud, Open from Cloud ▸ (the boards, filled as it opens)
	NSMenuItem *cloudSave = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Save to Cloud", nil)
														action:@selector(saveToCloud:) keyEquivalent:@""] autorelease];
	NSMenuItem *cloudOpen = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open from Cloud", nil)
														action:NULL keyEquivalent:@""] autorelease];
	NSMenu *cloudMenu = [[[NSMenu alloc] initWithTitle:[cloudOpen title]] autorelease];
	[cloudMenu setDelegate:self];
	[cloudOpen setSubmenu:cloudMenu];
	[fileMenu insertItem:[NSMenuItem separatorItem] atIndex:exportIndex + 4];
	[fileMenu insertItem:cloudSave atIndex:exportIndex + 5];
	[fileMenu insertItem:cloudOpen atIndex:exportIndex + 6];

	// File ▸ Connect iPhone…: this Mac's boards, on your phone
	NSMenuItem *linkItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Connect iPhone…", nil)
													   action:@selector(connectPhone:) keyEquivalent:@""] autorelease];
	[linkItem setTarget:self];
	[fileMenu insertItem:linkItem atIndex:exportIndex + 7];
	// Once a phone has the code, the Mac is there for it whenever the app is open
	[[SWLinkHost shared] startIfOn];

	// Edit ▸ Make Object, Show Where It's Used
	NSMenu *editMenu = [[mainMenu itemWithTitle:@"Edit"] submenu];
	if (editMenu)
	{
		[editMenu addItem:[NSMenuItem separatorItem]];
		NSMenuItem *makeObject = [editMenu addItemWithTitle:NSLocalizedString(@"Make Object", nil)
													 action:@selector(makeObject:) keyEquivalent:@"o"];
		[makeObject setKeyEquivalentModifierMask:NSEventModifierFlagCommand | NSEventModifierFlagShift];
		[editMenu addItemWithTitle:NSLocalizedString(@"Show Where It's Used", nil)
							action:@selector(showUsesOfSelectedObject:) keyEquivalent:@""];
		[editMenu addItemWithTitle:NSLocalizedString(@"Object at Its Own Size", nil)
							action:@selector(resetObjectSize:) keyEquivalent:@""];
		[editMenu addItemWithTitle:NSLocalizedString(@"Straighten Object", nil)
							action:@selector(straightenObject:) keyEquivalent:@""];
		[editMenu addItemWithTitle:NSLocalizedString(@"Rename…", nil)
							action:@selector(renameSelection:) keyEquivalent:@""];
	}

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
	[mainMenu insertItem:canvasItem atIndex:(viewIndex >= 0 ? viewIndex + 1 : MAX(0, [mainMenu numberOfItems] - 1))];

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

	// Track system Light/Dark changes so untouched defaults follow System mode
	lastEffectiveDark = SWAppearanceIsDark();
	if (!observingAppearance)
	{
		[NSApp addObserver:self
				forKeyPath:@"effectiveAppearance"
				   options:0
				   context:kSWEffectiveAppearanceContext];
		observingAppearance = YES;
	}
}


- (void)observeValueForKeyPath:(NSString *)keyPath
					  ofObject:(id)object
						change:(NSDictionary *)change
					   context:(void *)context
{
	if (context != kSWEffectiveAppearanceContext)
	{
		[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
		return;
	}

	BOOL isDark = SWAppearanceIsDark();
	if (updatingAppearance || isDark == lastEffectiveDark)
	{
		lastEffectiveDark = isDark;
		return;
	}

	BOOL wasDark = lastEffectiveDark;
	lastEffectiveDark = isDark;

	if (SWCurrentAppearanceMode() != SWAppearanceSystem)
		return;

	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	NSColor *oldInk = wasDark
		? [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:1.0]
		: [NSColor colorWithCalibratedRed:0.0 green:0.0 blue:0.0 alpha:1.0];
	NSColor *oldCanvas = wasDark
		? [NSColor colorWithCalibratedRed:0.0 green:0.0 blue:0.0 alpha:1.0]
		: [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:1.0];
	if (SWColorsMatch([tc foregroundColor], oldInk) && SWColorsMatch([tc backgroundColor], oldCanvas))
	{
		[tc setForegroundColor:SWDefaultInkColor()];
		[tc setBackgroundColor:SWDefaultCanvasColor()];
	}
}


- (void)stopObservingAppearance
{
	if (observingAppearance)
	{
		[NSApp removeObserver:self forKeyPath:@"effectiveAppearance" context:kSWEffectiveAppearanceContext];
		observingAppearance = NO;
	}
}


#pragma mark Cloud

// Open from Cloud ▸ lists the boards as last fetched, and fetches again
- (void)menuNeedsUpdate:(NSMenu *)menu
{
	SWAccount *account = [SWAccount shared];
	[menu removeAllItems];
	if (![account isSignedIn])
	{
		NSMenuItem *signIn = [menu addItemWithTitle:NSLocalizedString(@"Sign In…", nil) action:@selector(signInToCloud:) keyEquivalent:@""];
		[signIn setTarget:self];
		return;
	}
	if (!cloudMenuObserved)
	{
		cloudMenuObserved = YES;
		[[NSNotificationCenter defaultCenter] addObserverForName:SWAccountDidChangeNotification object:account queue:nil
			usingBlock:^(NSNotification *note) {
				// Refresh an open menu in place
				[self menuNeedsUpdate:menu];
			}];
	}
	NSArray *boards = [account boards];
	for (NSDictionary *board in boards)
	{
		NSMenuItem *item = [menu addItemWithTitle:[board objectForKey:@"name"] action:@selector(openCloudBoard:) keyEquivalent:@""];
		[item setTarget:self];
		[item setRepresentedObject:board];
		if ([[board objectForKey:@"owner"] isKindOfClass:[NSNumber class]] && ![[board objectForKey:@"owner"] boolValue])
			[item setImage:[NSImage imageWithSystemSymbolName:@"person.2" accessibilityDescription:nil]];
	}
	if (![boards count])
	{
		NSMenuItem *none = [menu addItemWithTitle:NSLocalizedString(@"No Boards Yet", nil) action:NULL keyEquivalent:@""];
		[none setEnabled:NO];
	}
	[menu addItem:[NSMenuItem separatorItem]];
	NSString *who = [account email];
	NSMenuItem *manage = [menu addItemWithTitle:who ? [NSString stringWithFormat:NSLocalizedString(@"Account (%@)…", nil), who]
														  : NSLocalizedString(@"Account…", nil)
									 action:@selector(showCloudAccount:) keyEquivalent:@""];
	[manage setTarget:self];
	NSMenuItem *signOut = [menu addItemWithTitle:NSLocalizedString(@"Sign Out", nil) action:@selector(signOutOfCloud:) keyEquivalent:@""];
	[signOut setTarget:self];
}


- (void)menuWillOpen:(NSMenu *)menu
{
	[[SWAccount shared] refresh];
}


- (void)reportCloudProblem:(NSString *)problem
{
	if (!problem)
		return;
	SWDocument *doc = [[NSDocumentController sharedDocumentController] currentDocument];
	if ([doc isKindOfClass:[SWDocument class]] && [[doc windowForSheet] isVisible])
		[doc showToast:problem];
	else
	{
		NSAlert *alert = [[[NSAlert alloc] init] autorelease];
		[alert setMessageText:NSLocalizedString(@"Couldn't open the board", nil)];
		[alert setInformativeText:problem];
		[alert runModal];
	}
}


- (IBAction)openCloudBoard:(id)sender
{
	NSDictionary *board = [sender representedObject];
	if (![board isKindOfClass:[NSDictionary class]])
		return;
	[SWSharePanel openCloudBoard:board completion:^(NSString *problem) {
		[self reportCloudProblem:problem];
	}];
}


- (IBAction)signInToCloud:(id)sender
{
	[[SWAccount shared] signInThen:nil];
}


- (IBAction)signOutOfCloud:(id)sender
{
	[[SWAccount shared] signOut];
}


- (IBAction)showCloudAccount:(id)sender
{
	[[SWAccount shared] openWebPage:@"/account"];
}


// Back from the browser (where Sync is bought): the plan may have changed
- (IBAction)connectPhone:(id)sender
{
	[[SWLinkPanel shared] show];
}


- (void)applicationDidBecomeActive:(NSNotification *)note
{
	if ([[SWAccount shared] isSignedIn])
		[[SWAccount shared] refresh];
}


// Cloud boards send their last changes before the app goes (a few seconds at most)
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender
{
	for (NSDocument *doc in [[NSDocumentController sharedDocumentController] documents])
		if ([doc isKindOfClass:[SWDocument class]] && [[(SWDocument *)doc shareSession] isCloud])
			[[(SWDocument *)doc shareSession] stop];
	// Boards open only for a phone: saved, and put away without a question
	[[SWLinkHost shared] finish];
	if (![SWCloudLink isFinishing])
		return NSTerminateNow;
	CFAbsoluteTime giveUp = CFAbsoluteTimeGetCurrent() + 6;
	__block void (^check)(void) = nil;
	check = [^{
		if ([SWCloudLink isFinishing] && CFAbsoluteTimeGetCurrent() < giveUp)
		{
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), check);
			return;
		}
		[NSApp replyToApplicationShouldTerminate:YES];
		[check autorelease];
	} copy];
	check();
	return NSTerminateLater;
}


- (void)applicationWillTerminate:(NSNotification *)aNotification
{
	[self stopObservingAppearance];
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
	BOOL untouched = SWColorsMatch([tc foregroundColor], oldInk) && SWColorsMatch([tc backgroundColor], oldCanvas);

	updatingAppearance = YES;
	SWSetAppearanceMode((SWAppearanceMode)[sender tag]);
	lastEffectiveDark = SWAppearanceIsDark();
	updatingAppearance = NO;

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


- (IBAction)showPreferencePanel:(id)sender
{
	if (!preferenceController) {
		preferenceController = [[SWPreferenceController alloc] init];
	}
	[preferenceController showWindow:self];
}


// Creates a new instance of SWDocument based on the image in the clipboard
- (IBAction)newFromClipboard:(id)sender
{
	if ([SWImageTools pasteboardHasImage:[NSPasteboard generalPasteboard]])
	{
		[SWDocument setWillShowSheet:NO];
		@try {
			[[NSDocumentController sharedDocumentController] newDocument:self];
		} @finally {
			[SWDocument setWillShowSheet:YES];
		}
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
		return [SWImageTools pasteboardHasImage:[NSPasteboard generalPasteboard]];
	}
	return YES;
}


- (void)dealloc
{
	[self stopObservingAppearance];
	[preferenceController release];
	[super dealloc];
}

@end
