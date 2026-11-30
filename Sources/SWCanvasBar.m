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


#import "SWCanvasBar.h"
#import "SWLayer.h"

@implementation SWCanvasBar

- (id)initWithFrame:(NSRect)frame
{
	self = [super initWithFrame:frame];
	if (self)
	{
		CGFloat h = NSHeight(frame);
		
		pathControl = [[NSPathControl alloc] initWithFrame:NSMakeRect(6, 3, 360, h - 6)];
		[pathControl setPathStyle:NSPathStyleStandard];
		[pathControl setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
		[pathControl setFocusRingType:NSFocusRingTypeNone];
		[pathControl setTarget:self];
		[pathControl setAction:@selector(pathClicked:)];
		[pathControl setAutoresizingMask:NSViewMaxXMargin];
		[pathControl setRefusesFirstResponder:YES];
		[self addSubview:pathControl];
		
		zoomButton = [[NSButton alloc] initWithFrame:NSMakeRect(NSWidth(frame) - 66, 4, 60, h - 8)];
		[zoomButton setBezelStyle:NSBezelStyleInline];
		[zoomButton setBordered:NO];
		[zoomButton setFont:[NSFont monospacedDigitSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular]];
		[zoomButton setAlignment:NSTextAlignmentRight];
		[zoomButton setTitle:@"100%"];
		[zoomButton setToolTip:NSLocalizedString(@"Zoom (click for actual size)", nil)];
		[zoomButton setTarget:self];
		[zoomButton setAction:@selector(zoomClicked:)];
		[zoomButton setAutoresizingMask:NSViewMinXMargin];
		[zoomButton setRefusesFirstResponder:YES];
		[self addSubview:zoomButton];
		
		hintLabel = [[NSTextField labelWithString:@""] retain];
		[hintLabel setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
		[hintLabel setTextColor:[NSColor tertiaryLabelColor]];
		[hintLabel setAlignment:NSTextAlignmentRight];
		[hintLabel setLineBreakMode:NSLineBreakByTruncatingHead];
		[hintLabel setFrame:NSMakeRect(370, 6, NSWidth(frame) - 370 - 76, h - 12)];
		[hintLabel setAutoresizingMask:NSViewWidthSizable];
		[self addSubview:hintLabel];
	}
	return self;
}


- (void)dealloc
{
	[pathControl release];
	[hintLabel release];
	[zoomButton release];
	[layers release];
	[super dealloc];
}


- (void)drawRect:(NSRect)dirtyRect
{
	[[NSColor windowBackgroundColor] setFill];
	NSRectFill(dirtyRect);
	[[NSColor separatorColor] setFill];
	NSRectFill(NSMakeRect(0, NSHeight([self bounds]) - 1, NSWidth([self bounds]), 1));
}


- (void)setTarget:(id)aTarget
{
	target = aTarget;
}


- (void)setPath:(NSArray *)layersFromRoot
{
	[layersFromRoot retain];
	[layers release];
	layers = layersFromRoot;
	
	NSMutableArray *items = [NSMutableArray array];
	NSUInteger i = 0;
	for (SWLayer *l in layers)
	{
		NSPathControlItem *item = [[[NSPathControlItem alloc] init] autorelease];
		NSString *symbol = (i == 0) ? @"square.dashed" : @"square.on.square.dashed";
		[item setImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]];
		[item setTitle:[l displayName]];
		[items addObject:item];
		i++;
	}
	[pathControl setPathItems:items];
	
	if ([layers count] > 1)
		[hintLabel setStringValue:NSLocalizedString(@"⌘↑ to go back up  ·  space-drag to pan", nil)];
	else
		[hintLabel setStringValue:NSLocalizedString(@"Draw a closed box, dream it with the Dream tool, then click it  ·  space-drag to pan", nil)];
	
	// Room for the crumbs, the rest goes to the hint
	NSRect pf = [pathControl frame];
	pf.size.width = MIN(MAX(160, 120 * [layers count] + 40), NSWidth([self bounds]) * 0.6);
	[pathControl setFrame:pf];
	NSRect hf = [hintLabel frame];
	hf.origin.x = NSMaxX(pf) + 8;
	hf.size.width = NSMinX([zoomButton frame]) - 8 - hf.origin.x;
	[hintLabel setFrame:hf];
}


- (void)setZoom:(CGFloat)scale
{
	[zoomButton setTitle:[NSString stringWithFormat:@"%.0f%%", scale * 100]];
}


- (void)pathClicked:(id)sender
{
	NSPathControlItem *clicked = [pathControl clickedPathItem];
	NSUInteger index = [[pathControl pathItems] indexOfObject:clicked];
	if (index != NSNotFound && index < [layers count] && [target respondsToSelector:@selector(canvasBar:didSelectLayer:)])
		[target canvasBar:self didSelectLayer:[layers objectAtIndex:index]];
}


- (void)zoomClicked:(id)sender
{
	if ([target respondsToSelector:@selector(canvasBarDidClickZoom:)])
		[target canvasBarDidClickZoom:self];
}

@end
