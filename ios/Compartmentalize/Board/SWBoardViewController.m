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


#import "SWBoardViewController.h"
#import "SWDocument.h"
#import "SWDocument+iOS.h"
#import "SWPaintView.h"
#import "SWCanvasChrome.h"
#import "SWToolbox.h"
#import "SWToolboxController.h"
#import "SWShareSession.h"

@interface SWBoardViewController () <UIPopoverPresentationControllerDelegate>
@end


@implementation SWBoardViewController
{
	SWDocument *document;
	SWPaintView *paintView;
	SWCanvasChrome *chrome;
	BOOL attached;
	void (^onClose)(SWBoardViewController *);
}

@synthesize document;
@synthesize paintView;
@synthesize onClose;

- (id)initWithDocument:(SWDocument *)doc
{
	if ((self = [super initWithNibName:nil bundle:nil]))
	{
		document = [doc retain];
		[self setModalPresentationStyle:UIModalPresentationFullScreen];
	}
	return self;
}

- (void)dealloc
{
	[chrome release];
	[paintView release];
	[document release];
	[onClose release];
	[super dealloc];
}

- (void)loadView
{
	UIView *root = [[[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]] autorelease];
	[root setBackgroundColor:[UIColor systemBackgroundColor]];
	paintView = [[SWPaintView alloc] initWithFrame:[root bounds]];
	[paintView setAutoresizingMask:UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight];
	[root addSubview:paintView];
	[self setView:root];
}

- (void)viewDidLayoutSubviews
{
	[super viewDidLayoutSubviews];
	// The canvas needs its size before the first canvas is shown on it
	if (!attached && CGRectGetWidth([paintView bounds]) > 0)
	{
		attached = YES;
		chrome = [[SWCanvasChrome alloc] initWithDocument:document controller:self hostView:[self view]];
		[document attachPaintView:paintView chrome:chrome];
		[[SWToolboxController sharedToolboxPanelController] setActiveDocument:document];
		__block SWBoardViewController *me = self;
		[document setTextEntryHandler:^(void (^enter)(NSString *)) {
			[me askForText:enter];
		}];
	}
}

- (void)viewDidAppear:(BOOL)animated
{
	[super viewDidAppear:animated];
	[[SWToolboxController sharedToolboxPanelController] setActiveDocument:document];
	[self becomeFirstResponder];
}

- (BOOL)prefersStatusBarHidden
{
	return YES;
}

- (BOOL)prefersHomeIndicatorAutoHidden
{
	return YES;
}

- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures
{
	return UIRectEdgeAll;
}

- (BOOL)canBecomeFirstResponder
{
	return YES;
}

- (void)askForText:(void (^)(NSString *))enter
{
	void (^done)(NSString *) = [[enter copy] autorelease];
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Text", nil) message:nil
															 preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:nil];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel
											handler:^(UIAlertAction *a) { done(nil); }]];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Place", nil) style:UIAlertActionStyleDefault
											handler:^(UIAlertAction *a) { done([[[alert textFields] firstObject] text]); }]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)closeBoard
{
	[[SWToolboxController sharedToolboxPanelController] setActiveDocument:nil];
	[document detachFromScreen];
	[chrome release];
	chrome = nil;
	SWDocument *doc = [[document retain] autorelease];
	void (^done)(SWBoardViewController *) = [[onClose copy] autorelease];
	[self retain];
	// A cloud board lives on the server: closing it stops syncing, and its
	// local copy isn't kept as a board of its own
	SWShareSession *session = [doc shareSession];
	BOOL cloud = [session isCloud];
	if (session)
		[session stop];
	void (^finish)(BOOL) = ^(BOOL ok) {
		if (done)
			done(self);
		[self release];
	};
	// So does a board joined from someone else (a friend's, or one on a linked
	// Mac): it was read from what they sent and never opened from a file, and
	// a document that was never opened never says it has closed
	BOOL neverOpened = ([doc documentState] & UIDocumentStateClosed) != 0;
	if (cloud || neverOpened)
	{
		[doc closeWithCompletionHandler:nil];
		finish(YES);
	}
	else
		[doc closeWithCompletionHandler:finish];
}

- (void)presentPanel:(UIViewController *)panel from:(UIView *)source
{
	if ([self presentedViewController])
		[self dismissViewControllerAnimated:NO completion:nil];
	UINavigationController *nav = [panel isKindOfClass:[UINavigationController class]] ? (UINavigationController *)panel
		: [[[UINavigationController alloc] initWithRootViewController:panel] autorelease];
	if ([[self traitCollection] horizontalSizeClass] == UIUserInterfaceSizeClassRegular)
	{
		[nav setModalPresentationStyle:UIModalPresentationPopover];
		[[nav popoverPresentationController] setSourceView:source];
		[[nav popoverPresentationController] setSourceRect:[source bounds]];
		[[nav popoverPresentationController] setDelegate:self];
	}
	else
	{
		[nav setModalPresentationStyle:UIModalPresentationPageSheet];
		UISheetPresentationController *sheet = [nav sheetPresentationController];
		[sheet setDetents:@[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]]];
		[sheet setPrefersGrabberVisible:YES];
	}
	[self presentViewController:nav animated:YES completion:nil];
}


#pragma mark A hardware keyboard

- (NSArray *)keyCommands
{
	NSMutableArray *commands = [NSMutableArray array];
	UIKeyCommand *(^cmd)(NSString *, UIKeyModifierFlags, SEL, NSString *) = ^UIKeyCommand *(NSString *key, UIKeyModifierFlags flags, SEL action, NSString *title) {
		UIKeyCommand *k = [UIKeyCommand commandWithTitle:title ? title : @"" image:nil action:action input:key modifierFlags:flags propertyList:key];
		[k setWantsPriorityOverSystemBehavior:YES];
		return k;
	};
	[commands addObject:cmd(@"z", UIKeyModifierCommand, @selector(undoKey:), NSLocalizedString(@"Undo", nil))];
	[commands addObject:cmd(@"z", UIKeyModifierCommand | UIKeyModifierShift, @selector(redoKey:), NSLocalizedString(@"Redo", nil))];
	[commands addObject:cmd(@"c", UIKeyModifierCommand, @selector(copyKey:), NSLocalizedString(@"Copy", nil))];
	[commands addObject:cmd(@"x", UIKeyModifierCommand, @selector(cutKey:), NSLocalizedString(@"Cut", nil))];
	[commands addObject:cmd(@"v", UIKeyModifierCommand, @selector(pasteKey:), NSLocalizedString(@"Paste", nil))];
	[commands addObject:cmd(@"a", UIKeyModifierCommand, @selector(selectAllKey:), NSLocalizedString(@"Select All", nil))];
	[commands addObject:cmd(@"o", UIKeyModifierCommand | UIKeyModifierShift, @selector(makeObjectKey:), NSLocalizedString(@"Make Object", nil))];
	[commands addObject:cmd(UIKeyInputUpArrow, UIKeyModifierCommand, @selector(upKey:), NSLocalizedString(@"Enclosing Canvas", nil))];
	[commands addObject:cmd(UIKeyInputEscape, 0, @selector(escapeKey:), nil)];
	[commands addObject:cmd(@"\b", 0, @selector(deleteKey:), nil)];
	[commands addObject:cmd(UIKeyInputDelete, 0, @selector(deleteKey:), nil)];
	for (NSString *key in @[@"b", @"e", @"s", @"a", @"g", @"l", @"r", @"o", @"u", @"i", @"d", @"x"])
		[commands addObject:cmd(key, 0, @selector(toolKey:), nil)];
	return commands;
}

- (void)undoKey:(UIKeyCommand *)k		{ [[document toolbox] tieUpLooseEndsForCurrentTool]; if ([[document undoManager] canUndo]) [[document undoManager] undo]; [chrome undoChanged]; }
- (void)redoKey:(UIKeyCommand *)k		{ if ([[document undoManager] canRedo]) [[document undoManager] redo]; [chrome undoChanged]; }
- (void)copyKey:(UIKeyCommand *)k		{ [document copy:nil]; }
- (void)cutKey:(UIKeyCommand *)k		{ [document cut:nil]; }
- (void)pasteKey:(UIKeyCommand *)k		{ [document paste:nil]; }
- (void)selectAllKey:(UIKeyCommand *)k	{ [(id)document selectAll:nil]; }
- (void)makeObjectKey:(UIKeyCommand *)k	{ [document makeObject:nil]; }
- (void)upKey:(UIKeyCommand *)k			{ [document goUpOneLevel:nil]; }
- (void)escapeKey:(UIKeyCommand *)k		{ [paintView cancelCurrentAction]; }
- (void)deleteKey:(UIKeyCommand *)k		{ [paintView delete:nil]; }

- (void)toolKey:(UIKeyCommand *)k
{
	NSDictionary *tools = @{ @"b": @"Brush", @"e": @"Eraser", @"s": @"Selection", @"a": @"Airbrush", @"g": @"Fill",
							 @"l": @"Line", @"r": @"Rectangle", @"o": @"Ellipse", @"u": @"Rounded Rectangle",
							 @"i": @"Eyedropper", @"d": @"Dream" };
	NSString *key = [[k input] lowercaseString];
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	if ([key isEqualToString:@"x"])
		[tc flipColors:nil];
	else if ([tools objectForKey:key])
	{
		[[document toolbox] returnBorrowedTool];
		[tc selectToolNamed:[tools objectForKey:key]];
	}
}


#pragma mark Popovers

- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller
											traitCollection:(UITraitCollection *)traits
{
	return UIModalPresentationNone;
}

@end
