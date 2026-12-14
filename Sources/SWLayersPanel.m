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


#import "SWLayersPanel.h"
#import "SWDocument.h"
#import "SWImageDataSource.h"
#import "SWIcons.h"

#define kSWPanelWidth	252.0
#define kSWRowHeight	34.0
#define kSWListPad		6.0
#define kSWFooterHeight	38.0
#define kSWMaxRows		7

static NSImage *SWPanelSymbol(NSString *name, CGFloat size)
{
	return SWIcon(name, size + 4);
}


#pragma mark - A footer button: a pointing hand when it can be clicked

@interface SWPanelButton : NSButton
@end

@implementation SWPanelButton
- (void)resetCursorRects
{
	if ([self isEnabled])
		[self addCursorRect:[self bounds] cursor:[NSCursor pointingHandCursor]];
}
- (void)setEnabled:(BOOL)flag
{
	[super setEnabled:flag];
	[[self window] invalidateCursorRectsForView:self];
}
@end


#pragma mark - One layer's row

@class SWLayerRow;

@interface SWLayersPanel (RowCallbacks)
- (SWDocument *)activeDocument;
- (void)selectRow:(SWLayerRow *)row;
@end

@interface SWLayerRow : NSView <NSTextFieldDelegate>
{
	SWDocument *document;	// weak
	SWLayersPanel *panel;	// weak
	SWPaintLayer *sheet;
	NSInteger index;
	BOOL active;
	BOOL hovering;
	BOOL cancelledRename;
	NSButton *eye;
	NSTextField *label;
}
- (id)initWithFrame:(NSRect)frame document:(SWDocument *)doc panel:(SWLayersPanel *)p sheet:(SWPaintLayer *)s index:(NSInteger)i active:(BOOL)a;
- (void)detach;
- (NSInteger)layerIndex;
- (void)setActive:(BOOL)flag;
@end

@implementation SWLayerRow

- (id)initWithFrame:(NSRect)frame document:(SWDocument *)doc panel:(SWLayersPanel *)p sheet:(SWPaintLayer *)s index:(NSInteger)i active:(BOOL)a
{
	self = [super initWithFrame:frame];
	if (self)
	{
		document = doc;
		panel = p;
		sheet = [s retain];
		index = i;
		active = a;

		eye = [[NSButton alloc] initWithFrame:NSMakeRect(8, round((NSHeight(frame) - 24) / 2), 26, 24)];
		[eye setBordered:NO];
		[eye setImagePosition:NSImageOnly];
		[eye setImage:SWPanelSymbol([sheet visible] ? @"eye" : @"eye-off", 12)];
		[eye setContentTintColor:[sheet visible] ? [NSColor secondaryLabelColor] : [NSColor tertiaryLabelColor]];
		[eye setTarget:self];
		[eye setAction:@selector(eyeClicked:)];
		[eye setRefusesFirstResponder:YES];
		[eye setToolTip:[sheet visible] ? NSLocalizedString(@"Hide this layer", nil) : NSLocalizedString(@"Show this layer", nil)];
		[self addSubview:eye];

		label = [[NSTextField alloc] initWithFrame:NSMakeRect(38, round((NSHeight(frame) - 18) / 2), NSWidth(frame) - 50, 18)];
		[label setStringValue:[sheet name] ? [sheet name] : @""];
		[label setBezeled:NO];
		[label setDrawsBackground:NO];
		[label setEditable:NO];
		[label setSelectable:NO];
		[label setFocusRingType:NSFocusRingTypeNone];
		[label setLineBreakMode:NSLineBreakByTruncatingTail];
		[label setFont:[NSFont systemFontOfSize:13 weight:active ? NSFontWeightSemibold : NSFontWeightRegular]];
		[label setTextColor:[sheet visible] ? [NSColor labelColor] : [NSColor tertiaryLabelColor]];
		[label setDelegate:self];
		[self addSubview:label];

		[self setToolTip:(i == 0) ? NSLocalizedString(@"The Background is the canvas itself", nil)
						 : NSLocalizedString(@"Double-click to rename", nil)];
		[self addTrackingArea:[[[NSTrackingArea alloc] initWithRect:NSZeroRect
															options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
															  owner:self userInfo:nil] autorelease]];
	}
	return self;
}

- (void)detach
{
	cancelledRename = YES;
	document = nil;
	panel = nil;
	[label setDelegate:nil];
	[eye setTarget:nil];
}

- (void)dealloc
{
	[self detach];
	[sheet release];
	[eye release];
	[label release];
	[super dealloc];
}

- (NSInteger)layerIndex { return index; }

- (void)setActive:(BOOL)flag
{
	if (active == flag)
		return;
	active = flag;
	[label setFont:[NSFont systemFontOfSize:13 weight:active ? NSFontWeightSemibold : NSFontWeightRegular]];
	[self setNeedsDisplay:YES];
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

// The whole row is clickable, except while its name is being edited
- (void)resetCursorRects
{
	if ([label isEditable])
		[self addCursorRect:[eye frame] cursor:[NSCursor pointingHandCursor]];
	else
		[self addCursorRect:[self bounds] cursor:[NSCursor pointingHandCursor]];
}

- (void)mouseEntered:(NSEvent *)e { hovering = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)e { hovering = NO; [self setNeedsDisplay:YES]; }

- (void)drawRect:(NSRect)dirtyRect
{
	NSRect chip = NSInsetRect([self bounds], 2, 1);
	if (active)
		[[[NSColor labelColor] colorWithAlphaComponent:0.12] setFill];
	else if (hovering)
		[[[NSColor labelColor] colorWithAlphaComponent:0.05] setFill];
	else
		return;
	[[NSBezierPath bezierPathWithRoundedRect:chip xRadius:8 yRadius:8] fill];
}

- (void)mouseDown:(NSEvent *)event
{
	if (!document)
		return;
	if ([event clickCount] == 2)
	{
		if (index == 0)
			return;
		cancelledRename = NO;
		[label setEditable:YES];
		[label setSelectable:YES];
		[label setDrawsBackground:YES];
		[label setBackgroundColor:[NSColor textBackgroundColor]];
		[[self window] makeFirstResponder:label];
		[[label currentEditor] selectAll:nil];
		[[self window] invalidateCursorRectsForView:self];
		return;
	}
	[panel selectRow:self];
}

- (void)eyeClicked:(id)sender
{
	if (document)
		[document setLayer:sheet visible:![sheet visible]];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector
{
	if (commandSelector == @selector(cancelOperation:))
	{
		cancelledRename = YES;
		[label setStringValue:[sheet name] ? [sheet name] : @""];
		[[self window] makeFirstResponder:nil];
		return YES;
	}
	return NO;
}

- (void)controlTextDidEndEditing:(NSNotification *)note
{
	NSString *name = [[[label stringValue] copy] autorelease];
	[label setEditable:NO];
	[label setSelectable:NO];
	[label setDrawsBackground:NO];
	[[self window] invalidateCursorRectsForView:self];
	if (cancelledRename || !document || !panel)
	{
		cancelledRename = NO;
		[label setStringValue:[sheet name] ? [sheet name] : @""];
		return;
	}
	// Renaming reloads the panel, which removes this row: not while it's
	// still inside its own text field's notification
	SWLayersPanel *p = panel;
	SWPaintLayer *s = sheet;
	dispatch_async(dispatch_get_main_queue(), ^{
		SWDocument *doc = [p activeDocument];
		if (doc && [[[doc dataSource] paintLayers] containsObject:s])
			[doc renameLayer:s to:name];
	});
}

@end


#pragma mark - The list (flipped, so the top layer is at the top)

@interface SWLayerList : NSView
@end

@implementation SWLayerList
- (BOOL)isFlipped { return YES; }
@end


#pragma mark - The panel

@implementation SWLayersPanel

- (id)initWithDocument:(SWDocument *)doc
{
	self = [super init];
	if (self)
		document = doc;
	return self;
}


- (SWDocument *)activeDocument
{
	return tornDown ? nil : document;
}


- (void)teardown
{
	tornDown = YES;
	for (NSView *v in [[[listView subviews] copy] autorelease])
	{
		if ([v isKindOfClass:[SWLayerRow class]])
			[(SWLayerRow *)v detach];
	}
	if (popover)
	{
		[popover setAnimates:NO];
		[popover setDelegate:nil];
		NSWindow *popWin = [[[popover contentViewController] view] window];
		if (popWin)
			[popWin endEditingFor:nil];
		[popover close];
	}
	for (NSView *v in [[[listView subviews] copy] autorelease])
		[v removeFromSuperview];
	for (NSButton *b in footerButtons)
		[b setTarget:nil];
	document = nil;
}


- (void)dealloc
{
	[self teardown];
	[popover release];
	[listView release];
	[scroller release];
	[footerButtons release];
	[super dealloc];
}


- (NSButton *)footerButton:(NSString *)symbol action:(SEL)action tip:(NSString *)tip
{
	NSButton *b = [[[SWPanelButton alloc] initWithFrame:NSMakeRect(0, 0, 30, 28)] autorelease];
	[b setBordered:NO];
	[b setImagePosition:NSImageOnly];
	NSImage *image = SWPanelSymbol(symbol, 13);
	[b setImage:image];
	[b setContentTintColor:[NSColor labelColor]];
	[b setTarget:document];
	[b setAction:action];
	[b setToolTip:tip];
	[b setRefusesFirstResponder:YES];
	return b;
}


- (void)build
{
	NSViewController *vc = [[[NSViewController alloc] init] autorelease];
	NSView *root = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, kSWPanelWidth, 200)] autorelease];
	[vc setView:root];

	listView = [[SWLayerList alloc] initWithFrame:NSMakeRect(0, 0, kSWPanelWidth, 100)];
	scroller = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, kSWFooterHeight + 1, kSWPanelWidth, 100)];
	[scroller setDrawsBackground:NO];
	[scroller setHasVerticalScroller:YES];
	[scroller setAutohidesScrollers:YES];
	[scroller setBorderType:NSNoBorder];
	[scroller setDocumentView:listView];
	[root addSubview:scroller];

	NSBox *line = [[[NSBox alloc] initWithFrame:NSMakeRect(10, kSWFooterHeight, kSWPanelWidth - 20, 1)] autorelease];
	[line setBoxType:NSBoxSeparator];
	[root addSubview:line];

	NSArray *specs = [NSArray arrayWithObjects:
					  @[@"plus", @"newLayer:", NSLocalizedString(@"New Layer (⌥⌘N)", nil)],
					  @[@"copy", @"duplicateLayer:", NSLocalizedString(@"Duplicate Layer (⌘J)", nil)],
					  @[@"arrow-up", @"moveLayerUp:", NSLocalizedString(@"Move Up (⌘])", nil)],
					  @[@"arrow-down", @"moveLayerDown:", NSLocalizedString(@"Move Down (⌘[)", nil)],
					  @[@"merge", @"mergeLayerDown:", NSLocalizedString(@"Merge Down (⌘E)", nil)],
					  @[@"trash", @"deleteLayer:", NSLocalizedString(@"Delete Layer", nil)], nil];
	NSMutableArray *buttons = [NSMutableArray array];
	CGFloat x[6] = { 8, 38, 92, 122, 152, kSWPanelWidth - 38 };
	for (NSUInteger i = 0; i < [specs count]; i++)
	{
		NSArray *spec = [specs objectAtIndex:i];
		NSButton *b = [self footerButton:[spec objectAtIndex:0] action:NSSelectorFromString([spec objectAtIndex:1])
									 tip:[spec objectAtIndex:2]];
		[b setFrameOrigin:NSMakePoint(x[i], round((kSWFooterHeight - 28) / 2))];
		[root addSubview:b];
		[buttons addObject:b];
	}
	footerButtons = [buttons retain];

	popover = [[NSPopover alloc] init];
	[popover setContentViewController:vc];
	[popover setBehavior:NSPopoverBehaviorTransient];
	[popover setAnimates:YES];
	[popover setDelegate:self];
}


- (void)updateFooterForCount:(NSInteger)n active:(NSInteger)active
{
	BOOL enabled[6] = { YES, YES, active >= 1 && active + 1 < n, active >= 2, active >= 1, active >= 1 };
	for (NSUInteger i = 0; i < [footerButtons count] && i < 6; i++)
		[[footerButtons objectAtIndex:i] setEnabled:enabled[i]];
}


- (void)selectRow:(SWLayerRow *)row
{
	if (tornDown || !document)
		return;
	selectingRowInPlace = YES;
	[document selectLayerAtIndex:[row layerIndex]];
	selectingRowInPlace = NO;
}


- (void)reloadRows
{
	if (tornDown || !popover || !document)
		return;
	SWImageDataSource *ds = [document dataSource];
	NSArray *sheets = [ds paintLayers];
	NSInteger n = [sheets count], active = [ds activeLayerIndex];

	if (selectingRowInPlace && (NSInteger)[[listView subviews] count] == n)
	{
		for (NSView *v in [listView subviews])
			if ([v isKindOfClass:[SWLayerRow class]])
			{
				SWLayerRow *r = (SWLayerRow *)v;
				[r setActive:([r layerIndex] == active)];
			}
		[self updateFooterForCount:n active:active];
		return;
	}

	for (NSView *v in [[[listView subviews] copy] autorelease])
	{
		if ([v isKindOfClass:[SWLayerRow class]])
			[(SWLayerRow *)v detach];
		[v removeFromSuperview];
	}

	CGFloat listH = n * kSWRowHeight + 2 * kSWListPad;
	[listView setFrame:NSMakeRect(0, 0, kSWPanelWidth, listH)];
	for (NSInteger row = 0; row < n; row++)
	{
		NSInteger i = n - 1 - row;	// top layer first
		SWLayerRow *r = [[SWLayerRow alloc] initWithFrame:NSMakeRect(6, kSWListPad + row * kSWRowHeight, kSWPanelWidth - 12, kSWRowHeight)
												 document:document panel:self sheet:[sheets objectAtIndex:i] index:i active:(i == active)];
		[listView addSubview:r];
		[r release];
	}

	CGFloat visibleH = MIN(listH, kSWMaxRows * kSWRowHeight + 2 * kSWListPad);
	[scroller setFrame:NSMakeRect(0, kSWFooterHeight + 1, kSWPanelWidth, visibleH)];
	[popover setContentSize:NSMakeSize(kSWPanelWidth, visibleH + kSWFooterHeight + 1)];

	// Keep the active row in sight
	NSInteger activeRow = n - 1 - active;
	[listView scrollRectToVisible:NSMakeRect(0, kSWListPad + activeRow * kSWRowHeight, 10, kSWRowHeight)];

	[self updateFooterForCount:n active:active];
}


- (void)reload
{
	if (tornDown || !popover || ![popover isShown])
		return;
	[self reloadRows];
}


- (void)showRelativeToView:(NSView *)view
{
	if (tornDown || !document)
		return;
	if (!popover)
		[self build];
	[self reloadRows];
	[popover showRelativeToRect:[view bounds] ofView:view preferredEdge:NSRectEdgeMaxY];
}


- (void)close
{
	[popover close];
}


- (BOOL)isShown
{
	return [popover isShown];
}

@end
