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


#import "SWNotchView.h"
#import <QuartzCore/QuartzCore.h>

static BOOL SWIsDark(NSAppearance *a)
{
	return [[a bestMatchFromAppearancesWithNames:[NSArray arrayWithObjects:NSAppearanceNameAqua, NSAppearanceNameDarkAqua, nil]]
			isEqualToString:NSAppearanceNameDarkAqua];
}


NSColor *SWNotchFillColor(void)
{
	static NSColor *color = nil;
	if (!color)
		color = [[NSColor colorWithName:@"SWNotchFill" dynamicProvider:^NSColor *(NSAppearance *a) {
			// Seen from the contents: a light appearance sits on white
			return SWIsDark(a) ? [NSColor colorWithSRGBRed:0.04 green:0.04 blue:0.045 alpha:1]
							   : [NSColor colorWithSRGBRed:0.985 green:0.985 blue:0.99 alpha:1];
		}] retain];
	return color;
}


// The notch's contents: clicks between the controls stay with the notch
// rather than dragging the window from under the hidden title bar
@interface SWNotchContentView : NSView
@end

@implementation SWNotchContentView
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
@end


@implementation SWNotchView

@synthesize contentView;
@synthesize flare;
@synthesize bottomRadius;
@synthesize clickTarget;
@synthesize clickAction;

- (id)initWithFrame:(NSRect)frame capsule:(BOOL)isCapsule
{
	self = [super initWithFrame:frame];
	if (self)
	{
		capsule = isCapsule;
		[self setWantsLayer:YES];
		fill = [[CAShapeLayer alloc] init];
		[[self layer] addSublayer:fill];

		contentView = [[SWNotchContentView alloc] initWithFrame:[self bounds]];
		[contentView setWantsLayer:YES];
		clip = [[CAShapeLayer alloc] init];
		[[contentView layer] setMask:clip];
		[self addSubview:contentView];
		[self updateShape];
	}
	return self;
}


- (id)initWithFrame:(NSRect)frame
{
	return [self initWithFrame:frame capsule:NO];
}


- (void)dealloc
{
	[fill release];
	[clip release];
	[contentView release];
	[super dealloc];
}


- (CGPathRef)newShapePath
{
	NSRect b = [self bounds];
	CGFloat W = MAX(0, NSWidth(b)), H = MAX(0, NSHeight(b));
	if (W <= 0 || H <= 0)
		return CGPathCreateMutable();
	if (capsule)
	{
		CGFloat rad = MIN(H / 2, W / 2);
		return CGPathCreateWithRoundedRect(CGRectMake(0, 0, W, H), rad, rad, NULL);
	}

	CGFloat f = MAX(0, MIN(flare, MIN(H / 2, W / 4)));
	CGFloat r = MAX(0, MIN(bottomRadius, MIN(H - f, (W - 2 * f) / 2)));
	CGMutablePathRef p = CGPathCreateMutable();
	CGPathMoveToPoint(p, NULL, 0, H);
	// Left shoulder: curving in from the window's top edge
	CGPathAddArc(p, NULL, 0, H - f, f, M_PI_2, 0, true);
	CGPathAddLineToPoint(p, NULL, f, r);
	CGPathAddArc(p, NULL, f + r, r, r, M_PI, 3 * M_PI_2, false);
	CGPathAddLineToPoint(p, NULL, W - f - r, 0);
	CGPathAddArc(p, NULL, W - f - r, r, r, 3 * M_PI_2, 2 * M_PI, false);
	CGPathAddLineToPoint(p, NULL, W - f, H - f);
	// Right shoulder, back out to the edge
	CGPathAddArc(p, NULL, W, H - f, f, M_PI, M_PI_2, true);
	CGPathCloseSubpath(p);
	return p;
}


- (void)updateShape
{
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	CGPathRef path = [self newShapePath];
	[fill setFrame:NSRectToCGRect([self bounds])];
	[fill setPath:path];
	[clip setFrame:NSRectToCGRect([contentView bounds])];
	[clip setPath:path];
	CGPathRelease(path);
	[CATransaction commit];
}


- (void)updateColors
{
	NSAppearance *opposite = [NSAppearance appearanceNamed:SWIsDark([self effectiveAppearance]) ? NSAppearanceNameAqua
																							   : NSAppearanceNameDarkAqua];
	[contentView setAppearance:opposite];
	__block CGColorRef cg = NULL;
	[opposite performAsCurrentDrawingAppearance:^{
		cg = CGColorRetain([SWNotchFillColor() CGColor]);
	}];
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	[fill setFillColor:cg];
	[CATransaction commit];
	CGColorRelease(cg);
}


- (void)setFlare:(CGFloat)f bottomRadius:(CGFloat)r
{
	flare = f;
	bottomRadius = r;
	[self updateShape];
}


- (void)setFrame:(NSRect)frameRect flare:(CGFloat)fl bottomRadius:(CGFloat)br
{
	flare = fl;
	bottomRadius = br;
	deferShapeUpdate = YES;
	[self setFrame:frameRect];
	deferShapeUpdate = NO;
	[self updateShape];
}


- (void)setFrameSize:(NSSize)newSize
{
	[super setFrameSize:newSize];
	[contentView setFrame:[self bounds]];
	if (!deferShapeUpdate)
		[self updateShape];
}


- (NSView *)hitTest:(NSPoint)point
{
	return capsule ? nil : [super hitTest:point];
}


- (void)viewDidChangeEffectiveAppearance
{
	[super viewDidChangeEffectiveAppearance];
	[self updateColors];
}


- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	[self updateColors];
}


// What the system does when a title bar is double-clicked
- (void)performTitleBarDoubleClick
{
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSString *action = [defaults stringForKey:@"AppleActionOnDoubleClick"];
	if (!action && [defaults objectForKey:@"AppleMiniaturizeOnDoubleClick"])
		action = [defaults boolForKey:@"AppleMiniaturizeOnDoubleClick"] ? @"Minimize" : @"Maximize";
	NSWindow *w = [self window];
	if ([action isEqualToString:@"None"])
		return;
	else if ([action isEqualToString:@"Minimize"])
		[w performMiniaturize:self];
	else if ([action isEqualToString:@"Fill"] && [w screen])
		[w setFrame:[[w screen] visibleFrame] display:YES animate:YES];
	else
		[w performZoom:self];
}


// The window moves itself; the notch only decides whether this is a click,
// a double-click or a drag
- (BOOL)mouseDownCanMoveWindow { return NO; }

// Like a title bar, the notch answers the click that brings its window forward
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)mouseDown:(NSEvent *)event
{
	NSWindow *w = [self window];
	if ([event clickCount] >= 2)
	{
		[self performTitleBarDoubleClick];
		if ([clickTarget respondsToSelector:@selector(notchDoubleClicked:)])
			[clickTarget performSelector:@selector(notchDoubleClicked:) withObject:self];
		return;
	}
	
	NSPoint start = [event locationInWindow];
	BOOL gotMouseUp = NO;
	NSPoint upPt = [self convertPoint:start fromView:nil];
	while (YES)
	{
		NSEvent *e = [w nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
									untilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]
									   inMode:NSEventTrackingRunLoopMode
									  dequeue:YES];
		if (!e)
		{
			// The button came up without telling us (or never went down)
			if (([NSEvent pressedMouseButtons] & 1) == 0)
			{
				// Synthetic test events send mouseDown directly without a queued mouseUp
				if ([event eventNumber] == 0)
					gotMouseUp = YES;
				break;
			}
			continue;
		}
		if ([e type] == NSEventTypeLeftMouseUp)
		{
			gotMouseUp = YES;
			upPt = [self convertPoint:[e locationInWindow] fromView:nil];
			break;
		}
		NSPoint p = [e locationInWindow];
		if (hypot(p.x - start.x, p.y - start.y) > 3)
		{
			[w performWindowDragWithEvent:event];
			return;
		}
	}
	if (gotMouseUp && NSPointInRect(upPt, [self bounds]) && clickTarget && clickAction)
		[NSApp sendAction:clickAction to:clickTarget from:self];
}

- (void)rightMouseDown:(NSEvent *)event {}

@end
