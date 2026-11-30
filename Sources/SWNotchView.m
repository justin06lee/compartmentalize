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
- (void)mouseDown:(NSEvent *)event {}
@end


@implementation SWNotchView

@synthesize contentView;
@synthesize flare;
@synthesize bottomRadius;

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
	CGFloat W = NSWidth(b), H = NSHeight(b);
	if (capsule)
		return CGPathCreateWithRoundedRect(CGRectMake(0, 0, W, H), MIN(H / 2, W / 2), MIN(H / 2, W / 2), NULL);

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


- (void)setFrameSize:(NSSize)newSize
{
	[super setFrameSize:newSize];
	[contentView setFrame:[self bounds]];
	[self updateShape];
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


// Clicks on the shape itself don't drag the window or reach the canvas
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)mouseDown:(NSEvent *)event {}
- (void)rightMouseDown:(NSEvent *)event {}

@end
