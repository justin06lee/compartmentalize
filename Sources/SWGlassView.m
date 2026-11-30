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


#import "SWGlassView.h"

@implementation SWGlassView

@synthesize contentView;

- (id)initWithFrame:(NSRect)frame cornerRadius:(CGFloat)radius interactive:(BOOL)interactive
{
	self = [super initWithFrame:frame];
	if (self)
	{
		NSRect inner = (NSRect) { NSZeroPoint, frame.size };
		contentView = [[NSView alloc] initWithFrame:inner];
		[contentView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		[contentView setClipsToBounds:YES];
		
		if (@available(macOS 26.0, *))
		{
			NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:inner];
			[glass setContentView:contentView];
			if (@available(macOS 27.0, *))
				[glass setEffectIsInteractive:interactive];
			effectView = glass;
		}
		else
		{
			NSVisualEffectView *blur = [[NSVisualEffectView alloc] initWithFrame:inner];
			[blur setMaterial:NSVisualEffectMaterialHUDWindow];
			[blur setBlendingMode:NSVisualEffectBlendingModeWithinWindow];
			[blur setState:NSVisualEffectStateActive];
			[blur setWantsLayer:YES];
			[[blur layer] setMasksToBounds:YES];
			[[blur layer] setBorderWidth:0.5];
			[[blur layer] setBorderColor:[[NSColor colorWithCalibratedWhite:1 alpha:0.18] CGColor]];
			[blur addSubview:contentView];
			effectView = blur;
		}
		[effectView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		[self addSubview:effectView];
		[self setCornerRadius:radius];
	}
	return self;
}


- (void)dealloc
{
	[effectView release];
	[contentView release];
	[super dealloc];
}


// Keep the glass and its content exactly our size, frame by frame (the
// toolbox morph resizes us 120 times a second)
- (void)setFrameSize:(NSSize)newSize
{
	[super setFrameSize:newSize];
	[effectView setFrame:[self bounds]];
	[contentView setFrame:[self bounds]];
}


- (CGFloat)cornerRadius
{
	return cornerRadius;
}


- (void)setCornerRadius:(CGFloat)radius
{
	cornerRadius = radius;
	if (@available(macOS 26.0, *))
	{
		if ([effectView isKindOfClass:[NSGlassEffectView class]])
		{
			[(NSGlassEffectView *)effectView setCornerRadius:radius];
			return;
		}
	}
	[[effectView layer] setCornerRadius:radius];
	[[contentView layer] setCornerRadius:radius];
}


- (BOOL)mouseDownCanMoveWindow
{
	return NO;
}

// Glass is chrome: a click between its buttons isn't a brush stroke
- (void)mouseDown:(NSEvent *)event
{
}

@end
