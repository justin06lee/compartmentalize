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


#import "SWObjectsPanel.h"
#import "SWDocument.h"
#import "SWObject.h"
#import "SWIcons.h"

#define kSWPanelWidth	288.0
#define kSWPanelPad		16.0
#define kSWColumns		4
#define kSWTileGap		8.0
#define kSWNameHeight	18.0


@interface SWObjectsPanelRoot : NSView
@end

@implementation SWObjectsPanelRoot
- (BOOL)isFlipped { return YES; }
@end


// One object: its drawing on a recessed square, its name under it, and a
// pencil in the corner
@interface SWObjectTile : NSControl
{
	SWObject *object;
	NSImage *thumb;
	BOOL hovering, pressed;
	NSButton *pencil;
}
@property (readonly) SWObject *object;
- (id)initWithFrame:(NSRect)frame object:(SWObject *)o;
@end

@implementation SWObjectTile

@synthesize object;

- (id)initWithFrame:(NSRect)frame object:(SWObject *)o
{
	self = [super initWithFrame:frame];
	if (self)
	{
		object = [o retain];
		CGFloat side = NSWidth(frame);
		thumb = [[o thumbnailOfSize:side - 12] retain];
		pencil = [[NSButton alloc] initWithFrame:NSMakeRect(side - 24, 2, 22, 22)];
		[pencil setBordered:NO];
		[pencil setImagePosition:NSImageOnly];
		[pencil setImage:SWIcon(@"pencil", 12)];
		[pencil setContentTintColor:[NSColor secondaryLabelColor]];
		[pencil setToolTip:NSLocalizedString(@"Edit this object", nil)];
		[pencil setHidden:YES];
		[self addSubview:pencil];
		[self setToolTip:[o name]];
		[self addTrackingArea:[[[NSTrackingArea alloc] initWithRect:NSZeroRect
															options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
															  owner:self userInfo:nil] autorelease]];
	}
	return self;
}

- (void)dealloc
{
	[object release];
	[thumb release];
	[pencil release];
	[super dealloc];
}

- (BOOL)isFlipped { return YES; }
- (NSButton *)pencil { return pencil; }

- (void)mouseEntered:(NSEvent *)e { hovering = YES; [pencil setHidden:NO]; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)e { hovering = NO; [pencil setHidden:YES]; [self setNeedsDisplay:YES]; }

- (void)resetCursorRects
{
	[self addCursorRect:[self bounds] cursor:[NSCursor pointingHandCursor]];
}

- (void)drawRect:(NSRect)dirtyRect
{
	CGFloat side = NSWidth([self bounds]);
	NSRect well = NSMakeRect(0, 0, side, side);
	[[NSColor quaternaryLabelColor] setFill];
	[[NSBezierPath bezierPathWithRoundedRect:well xRadius:8 yRadius:8] fill];
	if (hovering || pressed)
	{
		[[[NSColor labelColor] colorWithAlphaComponent:pressed ? 0.12 : 0.06] setFill];
		[[NSBezierPath bezierPathWithRoundedRect:well xRadius:8 yRadius:8] fill];
	}
	[thumb drawInRect:NSInsetRect(well, 6, 6) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
			 fraction:1 respectFlipped:YES hints:nil];
	NSMutableParagraphStyle *para = [[[NSMutableParagraphStyle alloc] init] autorelease];
	[para setAlignment:NSTextAlignmentCenter];
	[para setLineBreakMode:NSLineBreakByTruncatingTail];
	NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:[NSFont systemFontOfSize:11], NSFontAttributeName,
						   [NSColor secondaryLabelColor], NSForegroundColorAttributeName, para, NSParagraphStyleAttributeName, nil];
	[[object name] drawInRect:NSMakeRect(-2, side + 3, side + 4, kSWNameHeight - 4) withAttributes:attrs];
}

- (void)mouseDown:(NSEvent *)event
{
	pressed = YES;
	[self setNeedsDisplay:YES];
	NSEvent *up = [[self window] nextEventMatchingMask:NSEventMaskLeftMouseUp];
	pressed = NO;
	[self setNeedsDisplay:YES];
	if (NSPointInRect([self convertPoint:[up locationInWindow] fromView:nil], [self bounds]))
		[self sendAction:[self action] to:[self target]];
}

- (NSMenu *)menuForEvent:(NSEvent *)event
{
	NSMenu *menu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
	NSMenuItem *edit = [menu addItemWithTitle:NSLocalizedString(@"Edit", nil) action:[pencil action] keyEquivalent:@""];
	[edit setTarget:[pencil target]];
	[edit setRepresentedObject:object];
	NSMenuItem *del = [menu addItemWithTitle:NSLocalizedString(@"Delete", nil) action:@selector(deleteObject:) keyEquivalent:@""];
	[del setTarget:[self target]];
	[del setRepresentedObject:object];
	return menu;
}

@end


@implementation SWObjectsPanel

- (id)initWithDocument:(SWDocument *)doc
{
	self = [super init];
	if (self)
	{
		document = doc;
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(objectsChanged:)
													 name:SWObjectsDidChangeNotification object:doc];
	}
	return self;
}


- (void)teardown
{
	tornDown = YES;
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	if (popover)
	{
		[popover setAnimates:NO];
		[popover setDelegate:nil];
		[popover close];
	}
	document = nil;
}


- (void)dealloc
{
	[self teardown];
	[popover release];
	[root release];
	[super dealloc];
}


- (void)objectsChanged:(NSNotification *)note
{
	[self reload];
}


- (void)rebuild
{
	if (!root)
		return;
	for (NSView *v in [[[root subviews] copy] autorelease])
		[v removeFromSuperview];
	CGFloat y = kSWPanelPad;
	CGFloat inner = kSWPanelWidth - 2 * kSWPanelPad;

	NSButton *make = [[[NSButton alloc] initWithFrame:NSMakeRect(kSWPanelPad, y, inner, 32)] autorelease];
	BOOL editing = [document editingObject] != nil;
	[make setTitle:editing ? NSLocalizedString(@"Done editing", nil) : NSLocalizedString(@"Make object", nil)];
	[make setBezelStyle:NSBezelStyleRounded];
	[make setControlSize:NSControlSizeLarge];
	[make setFont:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]];
	[make setTarget:self];
	[make setAction:editing ? @selector(finishEditing:) : @selector(makeObject:)];
	[make setEnabled:editing || [document canMakeObject]];
	[make setToolTip:editing ? nil : NSLocalizedString(@"Select a drawing, then make it an object (⇧⌘O)", nil)];
	[root addSubview:make];
	y += 32;

	NSArray *objects = [[document objectLibrary] objects];
	if ([objects count])
	{
		y += 16;
		CGFloat side = floor((inner - (kSWColumns - 1) * kSWTileGap) / kSWColumns);
		NSUInteger i = 0;
		for (SWObject *o in objects)
		{
			NSUInteger row = i / kSWColumns, col = i % kSWColumns;
			NSRect f = NSMakeRect(kSWPanelPad + col * (side + kSWTileGap), y + row * (side + kSWNameHeight + kSWTileGap),
								  side, side + kSWNameHeight);
			SWObjectTile *tile = [[[SWObjectTile alloc] initWithFrame:f object:o] autorelease];
			[tile setTarget:self];
			[tile setAction:@selector(place:)];
			[[tile pencil] setTarget:self];
			[[tile pencil] setAction:@selector(edit:)];
			[root addSubview:tile];
			i++;
		}
		NSUInteger rows = ([objects count] + kSWColumns - 1) / kSWColumns;
		y += rows * (side + kSWNameHeight) + (rows - 1) * kSWTileGap;
	}

	y += kSWPanelPad;
	[root setFrame:NSMakeRect(0, 0, kSWPanelWidth, y)];
	[popover setContentSize:NSMakeSize(kSWPanelWidth, y)];
}


- (void)build
{
	NSViewController *vc = [[[NSViewController alloc] init] autorelease];
	root = [[SWObjectsPanelRoot alloc] initWithFrame:NSMakeRect(0, 0, kSWPanelWidth, 100)];
	[vc setView:root];
	popover = [[NSPopover alloc] init];
	[popover setContentViewController:vc];
	[popover setBehavior:NSPopoverBehaviorTransient];
	[popover setAnimates:YES];
	[popover setDelegate:self];
}


- (void)reload
{
	if (tornDown || ![popover isShown])
		return;
	[self rebuild];
}


- (void)showRelativeToView:(NSView *)view
{
	if (tornDown || !document)
		return;
	if (!popover)
		[self build];
	[self rebuild];
	if (![popover isShown])
		[popover showRelativeToRect:[view bounds] ofView:view preferredEdge:NSRectEdgeMaxY];
}


- (void)close		{ [popover close]; }
- (BOOL)isShown		{ return [popover isShown]; }


#pragma mark Actions

- (void)makeObject:(id)sender
{
	[document makeObject:sender];
	[self rebuild];
}


- (void)finishEditing:(id)sender
{
	[self close];
	[document finishEditingObject:sender];
}


- (void)place:(id)sender
{
	SWObject *o = [(SWObjectTile *)sender object];
	[self close];
	[document placeObject:o];
}


- (void)edit:(id)sender
{
	SWObject *o = [sender isKindOfClass:[NSMenuItem class]] ? [sender representedObject] : [(SWObjectTile *)[sender superview] object];
	[self close];
	[document editObject:o];
}


- (void)deleteObject:(id)sender
{
	SWObject *o = [sender representedObject];
	if (o)
		[document deleteObject:o];
}

@end
