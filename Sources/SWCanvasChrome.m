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


#import "SWCanvasChrome.h"
#import "SWGlassView.h"
#import "SWDocument.h"
#import "SWLayer.h"
#import "SWToolbox.h"
#import "SWToolList.h"
#import "SWToolboxController.h"
#import <QuartzCore/QuartzCore.h>

#define kSWBarHeight		46.0
#define kSWBarTopInset		8.0
#define kSWPillSize			NSMakeSize(96, 10)
#define kSWPillTopInset		5.0
#define kSWHotZoneDepth		34.0
#define kSWPillHeight		32.0
#define kSWEdgeInset		12.0
#define kSWLightsClearance	84.0	// keep the toolbar right of the window's traffic lights

static CGFloat SWClampF(CGFloat v, CGFloat lo, CGFloat hi) { return MAX(lo, MIN(hi, v)); }
static CGFloat SWSmooth(CGFloat a, CGFloat b, CGFloat x) { CGFloat t = SWClampF((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); }

// A damped spring from 0 to 1: the liquid overshoot of the morph
static CGFloat SWSpring(CGFloat t, CGFloat period, CGFloat damping)
{
	CGFloat w = 2 * M_PI / period;
	CGFloat wd = w * sqrt(1 - damping * damping);
	return 1 - exp(-damping * w * t) * (cos(wd * t) + (damping * w / wd) * sin(wd * t));
}


#pragma mark - A toolbar button

// Borderless symbol button that shows "selected" as an accent-coloured chip
@interface SWChromeButton : NSButton
{
	BOOL chosen;
	BOOL hovering;
}
@property (nonatomic) BOOL chosen;
@end

@implementation SWChromeButton

@synthesize chosen;

- (void)setChosen:(BOOL)flag
{
	chosen = flag;
	[self setContentTintColor:flag ? [NSColor whiteColor] : [NSColor labelColor]];
	[self setNeedsDisplay:YES];
}

- (void)updateTrackingAreas
{
	for (NSTrackingArea *a in [self trackingAreas])
		[self removeTrackingArea:a];
	[self addTrackingArea:[[[NSTrackingArea alloc] initWithRect:NSZeroRect
														options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
														  owner:self userInfo:nil] autorelease]];
	[super updateTrackingAreas];
}

- (void)mouseEntered:(NSEvent *)e { hovering = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)e { hovering = NO; [self setNeedsDisplay:YES]; }

- (void)drawRect:(NSRect)dirtyRect
{
	NSRect chip = NSInsetRect([self bounds], 2, 2);
	if (chosen)
	{
		[[NSColor controlAccentColor] setFill];
		[[NSBezierPath bezierPathWithRoundedRect:chip xRadius:9 yRadius:9] fill];
	}
	else if (hovering || [[self cell] isHighlighted])
	{
		[[[NSColor labelColor] colorWithAlphaComponent:0.10] setFill];
		[[NSBezierPath bezierPathWithRoundedRect:chip xRadius:9 yRadius:9] fill];
	}
	[super drawRect:dirtyRect];
}

- (BOOL)mouseDownCanMoveWindow { return NO; }

@end


#pragma mark - The chrome

@interface SWCanvasChrome (Private)
- (void)buildToolbar;
- (NSImage *)symbol:(NSString *)name;
- (void)morphToExpanded:(BOOL)expand;
- (NSRect)expandedFrame;
- (NSRect)collapsedFrame;
- (void)refreshFromToolbox;
- (void)layoutPills;
- (void)updateToastPill;
@end


@implementation SWCanvasChrome

@synthesize pinned;
@synthesize expanded;
@synthesize toolbar;

// Toolbox order, the SF Symbol for each, and its one-key shortcut
+ (NSArray *)toolSpecs
{
	return [NSArray arrayWithObjects:
			@[@"Brush", @"paintbrush.pointed", @"B"],
			@[@"Eraser", @"eraser", @"E"],
			@[@"Selection", @"rectangle.dashed", @"S"],
			@[@"Airbrush", @"aqi.medium", @"A"],
			@[@"Fill", @"", @"G"],
			@[@"Bomb", @"burst", @"K"],
			@[@"Line", @"line.diagonal", @"L"],
			@[@"Curve", @"point.topleft.down.to.point.bottomright.curvepath", @"C"],
			@[@"Rectangle", @"rectangle", @"R"],
			@[@"Ellipse", @"oval", @"O"],
			@[@"Rounded Rectangle", @"app", @"U"],
			@[@"Text", @"textformat", @"T"],
			@[@"Eyedropper", @"eyedropper", @"I"],
			@[@"Zoom", @"plus.magnifyingglass", @"Z"],
			@[@"Dream", @"moon.stars", @"D"], nil];
}


- (id)initWithDocument:(SWDocument *)doc window:(NSWindow *)aWindow
{
	self = [super init];
	if (self)
	{
		document = doc;
		window = aWindow;
		toolButtons = [[NSMutableDictionary alloc] init];
		NSView *content = [window contentView];
		
		[self buildToolbar];
		
		// Breadcrumbs
		crumbs = [[SWGlassView alloc] initWithFrame:NSMakeRect(kSWEdgeInset, kSWEdgeInset, 160, kSWPillHeight)
									   cornerRadius:kSWPillHeight / 2 interactive:YES];
		[crumbs setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
		pathControl = [[NSPathControl alloc] initWithFrame:NSMakeRect(10, 4, 140, kSWPillHeight - 8)];
		[pathControl setPathStyle:NSPathStyleStandard];
		[pathControl setBackgroundColor:[NSColor clearColor]];
		[pathControl setFont:[NSFont systemFontOfSize:12 weight:NSFontWeightMedium]];
		[pathControl setFocusRingType:NSFocusRingTypeNone];
		[pathControl setRefusesFirstResponder:YES];
		[pathControl setTarget:self];
		[pathControl setAction:@selector(pathClicked:)];
		[[crumbs contentView] addSubview:pathControl];
		[content addSubview:crumbs];
		
		// Zoom
		NSRect cb = [content bounds];
		zoomPill = [[SWGlassView alloc] initWithFrame:NSMakeRect(NSMaxX(cb) - kSWEdgeInset - 66, kSWEdgeInset, 66, kSWPillHeight)
										 cornerRadius:kSWPillHeight / 2 interactive:YES];
		[zoomPill setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
		zoomButton = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 66, kSWPillHeight)];
		[zoomButton setBordered:NO];
		[zoomButton setFont:[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium]];
		[zoomButton setTitle:@"100%"];
		[zoomButton setToolTip:NSLocalizedString(@"Zoom: click for actual size", nil)];
		[zoomButton setTarget:self];
		[zoomButton setAction:@selector(zoomClicked:)];
		[zoomButton setRefusesFirstResponder:YES];
		[zoomButton setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		[[zoomPill contentView] addSubview:zoomButton];
		[content addSubview:zoomPill];
		
		// Messages
		toast = [[SWGlassView alloc] initWithFrame:NSMakeRect(0, kSWEdgeInset, 200, kSWPillHeight)
									  cornerRadius:kSWPillHeight / 2 interactive:NO];
		[toast setAutoresizingMask:NSViewMinXMargin | NSViewMaxXMargin | NSViewMaxYMargin];
		toastLabel = [[NSTextField labelWithString:@""] retain];
		[toastLabel setFont:[NSFont systemFontOfSize:12 weight:NSFontWeightMedium]];
		[toastLabel setAlignment:NSTextAlignmentCenter];
		[toastLabel setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin];
		[[toast contentView] addSubview:toastLabel];
		[toast setAlphaValue:0];
		[toast setHidden:YES];
		[content addSubview:toast];
		
		SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
		for (NSString *key in [NSArray arrayWithObjects:@"currentTool", @"foregroundColor", @"backgroundColor",
							   @"lineWidth", @"fillStyle", @"selectionTransparency", nil])
			[tc addObserver:self forKeyPath:key options:0 context:NULL];
		observing = YES;
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowDidResize:)
													 name:NSWindowDidResizeNotification object:window];
		[self refreshFromToolbox];
		
		pinned = [[NSUserDefaults standardUserDefaults] boolForKey:@"KeepToolsVisible"];
		expanded = pinned;
		[(SWChromeButton *)pinButton setChosen:pinned];
		[pinButton setImage:[self symbol:pinned ? @"pin.fill" : @"pin"]];
		[toolbar setFrame:expanded ? [self expandedFrame] : [self collapsedFrame]];
		[toolbar setCornerRadius:NSHeight([toolbar frame]) / 2];
		[toolStack layoutSubtreeIfNeeded];
		[self centerToolbarContent];
		[toolbarContent setAlphaValue:expanded ? 1 : 0];
		[toolbarContent setHidden:!expanded];
	}
	return self;
}


- (void)teardown
{
	if (observing)
	{
		SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
		for (NSString *key in [NSArray arrayWithObjects:@"currentTool", @"foregroundColor", @"backgroundColor",
							   @"lineWidth", @"fillStyle", @"selectionTransparency", nil])
			[tc removeObserver:self forKeyPath:key];
		observing = NO;
	}
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[morphTimer invalidate]; morphTimer = nil;
	[collapseTimer invalidate]; collapseTimer = nil;
	[toastTimer invalidate]; toastTimer = nil;
}


- (void)dealloc
{
	[self teardown];
	[toolbar release];
	[toolbarContent release];
	[toolStack release];
	[toolButtons release];
	[fillControl release];
	[transparencyButton release];
	[strokeSlider release];
	[strokeLabel release];
	[frontWell release];
	[backWell release];
	[pinButton release];
	[crumbs release];
	[pathControl release];
	[layers release];
	[zoomPill release];
	[zoomButton release];
	[toast release];
	[toastLabel release];
	[toastText release];
	[hintText release];
	[super dealloc];
}


- (NSImage *)symbol:(NSString *)name
{
	NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightMedium];
	if ([name length] == 0)
	{
		// There's no paint-bucket symbol; draw one in the same spirit
		NSImage *bucket = [NSImage imageWithSize:NSMakeSize(19, 18) flipped:YES drawingHandler:^BOOL(NSRect r) {
			[[NSColor blackColor] set];
			NSAffineTransform *tilt = [NSAffineTransform transform];
			[tilt translateXBy:8 yBy:9];
			[tilt rotateByDegrees:-35];
			NSBezierPath *body = [NSBezierPath bezierPath];
			[body moveToPoint:NSMakePoint(-5.5, -3.5)];
			[body lineToPoint:NSMakePoint(5.5, -3.5)];
			[body lineToPoint:NSMakePoint(4.5, 6)];
			[body curveToPoint:NSMakePoint(-4.5, 6) controlPoint1:NSMakePoint(2.5, 7.5) controlPoint2:NSMakePoint(-2.5, 7.5)];
			[body closePath];
			[body transformUsingAffineTransform:tilt];
			[body setLineWidth:1.6];
			[body setLineJoinStyle:NSLineJoinStyleRound];
			[body stroke];
			NSBezierPath *handle = [NSBezierPath bezierPath];
			[handle appendBezierPathWithArcWithCenter:NSMakePoint(0, -3.5) radius:4.2 startAngle:180 endAngle:0 clockwise:NO];
			[handle transformUsingAffineTransform:tilt];
			[handle setLineWidth:1.4];
			[handle stroke];
			NSBezierPath *drip = [NSBezierPath bezierPath];
			[drip moveToPoint:NSMakePoint(15.5, 9)];
			[drip curveToPoint:NSMakePoint(15.5, 16) controlPoint1:NSMakePoint(13, 12.5) controlPoint2:NSMakePoint(13, 16)];
			[drip curveToPoint:NSMakePoint(15.5, 9) controlPoint1:NSMakePoint(18, 16) controlPoint2:NSMakePoint(18, 12.5)];
			[drip fill];
			return YES;
		}];
		[bucket setTemplate:YES];
		return bucket;
	}
	NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
	return [image imageWithSymbolConfiguration:config];
}


- (SWChromeButton *)buttonWithSymbol:(NSString *)name action:(SEL)action tip:(NSString *)tip
{
	SWChromeButton *b = [[[SWChromeButton alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)] autorelease];
	[b setBordered:NO];
	[b setButtonType:NSButtonTypeMomentaryChange];
	[b setImage:[self symbol:name]];
	[b setImagePosition:NSImageOnly];
	[b setContentTintColor:[NSColor labelColor]];
	[b setTarget:self];
	[b setAction:action];
	[b setToolTip:tip];
	[b setRefusesFirstResponder:YES];
	[[b widthAnchor] constraintEqualToConstant:32].active = YES;
	[[b heightAnchor] constraintEqualToConstant:32].active = YES;
	return b;
}


- (NSView *)divider
{
	NSView *line = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1, 22)] autorelease];
	[line setWantsLayer:YES];
	[[line layer] setBackgroundColor:[[[NSColor labelColor] colorWithAlphaComponent:0.16] CGColor]];
	[[line widthAnchor] constraintEqualToConstant:1].active = YES;
	[[line heightAnchor] constraintEqualToConstant:22].active = YES;
	return line;
}


- (void)buildToolbar
{
	toolStack = [[NSStackView alloc] initWithFrame:NSZeroRect];
	[toolStack setOrientation:NSUserInterfaceLayoutOrientationHorizontal];
	[toolStack setAlignment:NSLayoutAttributeCenterY];
	[toolStack setSpacing:1];
	[toolStack setEdgeInsets:NSEdgeInsetsMake(0, 7, 0, 7)];
	[toolStack setDetachesHiddenViews:YES];
	
	for (NSArray *spec in [SWCanvasChrome toolSpecs])
	{
		NSString *name = [spec objectAtIndex:0];
		NSString *label = [name isEqualToString:@"Fill"] ? @"Paint Bucket" : name;
		SWChromeButton *b = [self buttonWithSymbol:[spec objectAtIndex:1] action:@selector(toolClicked:)
											   tip:[NSString stringWithFormat:@"%@ (%@)", label, [spec objectAtIndex:2]]];
		[b setIdentifier:name];
		[toolButtons setObject:b forKey:name];
		[toolStack addArrangedSubview:b];
		if ([name isEqualToString:@"Eyedropper"])
			[toolStack setCustomSpacing:6 afterView:b];
	}
	[toolStack addArrangedSubview:[self divider]];
	
	// Shape fill style, only for the shape tools: one button that cycles
	fillControl = [[self buttonWithSymbol:@"square" action:@selector(fillStyleClicked:)
									  tip:NSLocalizedString(@"Shape style: outline, filled, or both (click to change)", nil)] retain];
	[toolStack addArrangedSubview:fillControl];
	
	// Selection transparency, only for the selection tool
	transparencyButton = [[self buttonWithSymbol:@"checkerboard.rectangle" action:@selector(transparencyClicked:)
											tip:NSLocalizedString(@"Transparent selection: the background colour drops out", nil)] retain];
	[toolStack addArrangedSubview:transparencyButton];
	
	// Stroke width
	NSImageView *weight = [NSImageView imageViewWithImage:[self symbol:@"lineweight"]];
	[weight setContentTintColor:[NSColor secondaryLabelColor]];
	[toolStack addArrangedSubview:weight];
	[toolStack setCustomSpacing:4 afterView:weight];
	strokeSlider = [[NSSlider sliderWithValue:3 minValue:1 maxValue:10 target:self action:@selector(strokeChanged:)] retain];
	[strokeSlider setControlSize:NSControlSizeSmall];
	[[strokeSlider widthAnchor] constraintEqualToConstant:64].active = YES;
	[strokeSlider setToolTip:NSLocalizedString(@"Stroke width (⌥↑ / ⌥↓)", nil)];
	[toolStack addArrangedSubview:strokeSlider];
	strokeLabel = [[NSTextField labelWithString:@"3"] retain];
	[strokeLabel setFont:[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium]];
	[strokeLabel setAlignment:NSTextAlignmentCenter];
	[[strokeLabel widthAnchor] constraintEqualToConstant:20].active = YES;
	[toolStack addArrangedSubview:strokeLabel];
	[toolStack addArrangedSubview:[self divider]];
	
	// Colours
	frontWell = [[NSColorWell alloc] initWithFrame:NSMakeRect(0, 0, 38, 24)];
	backWell = [[NSColorWell alloc] initWithFrame:NSMakeRect(0, 0, 38, 24)];
	for (NSColorWell *well in [NSArray arrayWithObjects:frontWell, backWell, nil])
	{
		[well setColorWellStyle:NSColorWellStyleMinimal];
		[well setTarget:self];
		[well setAction:@selector(wellChanged:)];
		[[well widthAnchor] constraintEqualToConstant:38].active = YES;
		[[well heightAnchor] constraintEqualToConstant:24].active = YES;
		[toolStack addArrangedSubview:well];
	}
	[frontWell setToolTip:NSLocalizedString(@"Ink", nil)];
	[backWell setToolTip:NSLocalizedString(@"Background: the eraser's colour, and right-click ink", nil)];
	[toolStack setCustomSpacing:4 afterView:frontWell];
	SWChromeButton *swap = [self buttonWithSymbol:@"arrow.left.arrow.right" action:@selector(swapClicked:)
											  tip:NSLocalizedString(@"Swap colours (X)", nil)];
	[toolStack addArrangedSubview:swap];
	[toolStack addArrangedSubview:[self divider]];
	
	pinButton = [[self buttonWithSymbol:@"pin" action:@selector(pinClicked:)
									tip:NSLocalizedString(@"Keep the toolbox open (⌥⌘T)", nil)] retain];
	[toolStack addArrangedSubview:pinButton];
	
	NSSize size = [toolStack fittingSize];
	size.height = kSWBarHeight;
	toolbarContent = [[NSView alloc] initWithFrame:(NSRect) { NSZeroPoint, size }];
	[toolStack setFrame:(NSRect) { NSZeroPoint, size }];
	[toolStack setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	[toolbarContent addSubview:toolStack];
	[toolbarContent setAutoresizingMask:NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin];
	
	toolbar = [[SWGlassView alloc] initWithFrame:[self collapsedFrame] cornerRadius:kSWPillSize.height / 2 interactive:YES];
	[toolbar setAutoresizingMask:NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin];
	[[toolbar contentView] addSubview:toolbarContent];
	[toolbar addTrackingArea:[[[NSTrackingArea alloc] initWithRect:NSZeroRect
														   options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
															 owner:self userInfo:nil] autorelease]];
	[[window contentView] addSubview:toolbar];
}


#pragma mark Geometry

- (NSSize)expandedSize
{
	NSSize size = [toolStack fittingSize];
	return NSMakeSize(ceil(size.width), kSWBarHeight);
}


// Centred, unless the window is so narrow that the open toolbar would run
// into the traffic lights: then nudged right just enough to clear them
- (CGFloat)toolbarMidX
{
	NSRect cb = [[window contentView] bounds];
	return MAX(NSMidX(cb), kSWLightsClearance + [self expandedSize].width / 2);
}


- (NSRect)expandedFrame
{
	NSRect cb = [[window contentView] bounds];
	NSSize s = [self expandedSize];
	return NSMakeRect(round([self toolbarMidX] - s.width / 2), NSMaxY(cb) - kSWBarTopInset - s.height, s.width, s.height);
}


- (NSRect)collapsedFrame
{
	NSRect cb = [[window contentView] bounds];
	NSSize s = kSWPillSize;
	return NSMakeRect(round([self toolbarMidX] - s.width / 2), NSMaxY(cb) - kSWPillTopInset - s.height, s.width, s.height);
}


- (void)windowDidResize:(NSNotification *)note
{
	if (morphTimer)
		return;	// the morph aims at the new frame on its own
	[toolbar setFrame:expanded ? [self expandedFrame] : [self collapsedFrame]];
	[self centerToolbarContent];
}


// The content keeps its full size, centred in the glass, so the controls are
// revealed from the middle as the glass grows around them
- (void)centerToolbarContent
{
	NSRect g = [toolbar bounds];
	NSSize s = [self expandedSize];
	[toolbarContent setFrame:NSMakeRect(round((NSWidth(g) - s.width) / 2), round((NSHeight(g) - s.height) / 2), s.width, s.height)];
}


#pragma mark The morph

- (void)morphToExpanded:(BOOL)expand
{
	[collapseTimer invalidate];
	collapseTimer = nil;
	if (expand == expanded && !morphTimer)
	{
		if (expand && !NSEqualRects([toolbar frame], [self expandedFrame]))
			; // the toolbox changed size while open: re-morph to the new size
		else
			return;
	}
	
	expanded = expand;
	morphFrom = [toolbar frame];
	contentAlphaFrom = [toolbarContent alphaValue];
	morphStart = CACurrentMediaTime();
	[toolbarContent setHidden:NO];
	
	if (!morphTimer)
	{
		morphTimer = [NSTimer timerWithTimeInterval:1.0 / 120.0 target:self selector:@selector(morphTick:) userInfo:nil repeats:YES];
		[[NSRunLoop currentRunLoop] addTimer:morphTimer forMode:NSRunLoopCommonModes];
	}
	[self morphTick:nil];
}


- (void)morphTick:(NSTimer *)timer
{
	CGFloat t = CACurrentMediaTime() - morphStart;
	NSRect target = expanded ? [self expandedFrame] : [self collapsedFrame];
	CGFloat duration = expanded ? 0.62 : 0.42;
	
	// Width leads and wobbles; height follows a beat later, like a droplet
	// stretching into a bar (or pulling back into a bead)
	CGFloat sw = expanded ? SWSpring(t, 0.46, 0.62) : SWSpring(t, 0.36, 0.9);
	CGFloat sh = expanded ? SWSpring(MAX(0, t - 0.05), 0.42, 0.7) : SWSpring(t, 0.3, 0.95);
	CGFloat w = NSWidth(morphFrom) + (NSWidth(target) - NSWidth(morphFrom)) * sw;
	CGFloat h = NSHeight(morphFrom) + (NSHeight(target) - NSHeight(morphFrom)) * sh;
	CGFloat fromTop = NSMaxY([[window contentView] bounds]) - NSMaxY(morphFrom);
	CGFloat toTop = NSMaxY([[window contentView] bounds]) - NSMaxY(target);
	CGFloat top = fromTop + (toTop - fromTop) * sh;
	w = MAX(w, 4);
	h = MAX(h, 4);
	
	NSRect cb = [[window contentView] bounds];
	[toolbar setFrame:NSMakeRect(round([self toolbarMidX] - w / 2), NSMaxY(cb) - top - h, round(w), h)];
	[toolbar setCornerRadius:MIN(h / 2, 23)];
	[self centerToolbarContent];
	
	CGFloat alpha = expanded ? contentAlphaFrom + (1 - contentAlphaFrom) * SWSmooth(0.12, 0.42, t)
							 : contentAlphaFrom * (1 - SWSmooth(0, 0.14, t));
	[toolbarContent setAlphaValue:alpha];
	
	if (t >= duration)
	{
		[morphTimer invalidate];
		morphTimer = nil;
		[toolbar setFrame:target];
		[toolbar setCornerRadius:NSHeight(target) / 2];
		[self centerToolbarContent];
		[toolbarContent setAlphaValue:expanded ? 1 : 0];
		[toolbarContent setHidden:!expanded];
	}
}


#pragma mark Showing and hiding

- (BOOL)isNearToolbar:(NSPoint)p
{
	NSRect cb = [[window contentView] bounds];
	NSRect open = [self expandedFrame];
	if (expanded)
		return NSPointInRect(p, NSInsetRect(open, -28, -28));
	// The hot zone: the top edge, above where the toolbox would open
	NSRect zone = NSMakeRect(NSMinX(open) - 24, NSMaxY(cb) - kSWHotZoneDepth, NSWidth(open) + 48, kSWHotZoneDepth);
	return NSPointInRect(p, zone);
}


- (void)pointerMovedTo:(NSPoint)windowPoint
{
	NSPoint p = [[window contentView] convertPoint:windowPoint fromView:nil];
	if ([self isNearToolbar:p])
	{
		[collapseTimer invalidate];
		collapseTimer = nil;
		if (!expanded)
			[self morphToExpanded:YES];
	}
	else if (expanded && !pinned && !collapseTimer)
	{
		collapseTimer = [NSTimer scheduledTimerWithTimeInterval:0.35 target:self selector:@selector(collapseIfAway:)
													   userInfo:nil repeats:NO];
	}
}


- (void)collapseIfAway:(NSTimer *)timer
{
	collapseTimer = nil;
	if (pinned || !expanded)
		return;
	
	// Not while a colour popover or menu from the toolbox is open
	if ([[window childWindows] count] > 0 || [frontWell isActive] || [backWell isActive])
	{
		collapseTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(collapseIfAway:)
													   userInfo:nil repeats:NO];
		return;
	}
	NSPoint p = [[window contentView] convertPoint:[window mouseLocationOutsideOfEventStream] fromView:nil];
	if ([self isNearToolbar:p] && [window isKeyWindow])
		return;
	[self morphToExpanded:NO];
}


- (void)mouseEntered:(NSEvent *)event
{
	[collapseTimer invalidate];
	collapseTimer = nil;
	if (!expanded)
		[self morphToExpanded:YES];
}


- (void)mouseExited:(NSEvent *)event
{
	if (expanded && !pinned && !collapseTimer)
		collapseTimer = [NSTimer scheduledTimerWithTimeInterval:0.35 target:self selector:@selector(collapseIfAway:)
													   userInfo:nil repeats:NO];
}


- (void)setPinned:(BOOL)flag
{
	pinned = flag;
	[[NSUserDefaults standardUserDefaults] setBool:flag forKey:@"KeepToolsVisible"];
	[(SWChromeButton *)pinButton setChosen:flag];
	[pinButton setImage:[self symbol:flag ? @"pin.fill" : @"pin"]];
	if (flag)
		[self morphToExpanded:YES];
	else if (expanded && !collapseTimer)
		// Unpinned from the menu, with the pointer elsewhere: fold away
		collapseTimer = [NSTimer scheduledTimerWithTimeInterval:0.35 target:self selector:@selector(collapseIfAway:)
													   userInfo:nil repeats:NO];
}


#pragma mark Talking to the toolbox

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
	[self refreshFromToolbox];
}


- (void)refreshFromToolbox
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	NSString *current = [tc currentTool];
	for (NSString *name in toolButtons)
		[(SWChromeButton *)[toolButtons objectForKey:name] setChosen:[name isEqualToString:current]];
	
	SWTool *tool = [[document toolbox] toolForLabel:current ? current : @""];
	BOOL showFill = [tool shouldShowFillOptions];
	BOOL showTransparency = [tool shouldShowTransparencyOptions];
	BOOL changed = ([fillControl isHidden] == showFill) || ([transparencyButton isHidden] == showTransparency);
	[fillControl setHidden:!showFill];
	[transparencyButton setHidden:!showTransparency];
	NSString *styleSymbols[3] = { @"square", @"square.fill", @"square.inset.filled" };
	[fillControl setImage:[self symbol:styleSymbols[MIN(2, MAX(0, (int)[tc fillStyle]))]]];
	[(SWChromeButton *)transparencyButton setChosen:[tc selectionTransparency]];
	
	[strokeSlider setIntegerValue:[tc lineWidthDisplay]];
	[strokeLabel setStringValue:[NSString stringWithFormat:@"%ld", (long)[tc lineWidthDisplay]]];
	if ([tc foregroundColor] && ![[frontWell color] isEqual:[tc foregroundColor]])
		[frontWell setColor:[tc foregroundColor]];
	if ([tc backgroundColor] && ![[backWell color] isEqual:[tc backgroundColor]])
		[backWell setColor:[tc backgroundColor]];
	
	if (changed)
	{
		[toolStack layoutSubtreeIfNeeded];
		if (expanded)
			[self morphToExpanded:YES];
		else
			[self centerToolbarContent];
	}
}


- (void)toolClicked:(NSButton *)sender
{
	[[SWToolboxController sharedToolboxPanelController] selectToolNamed:[sender identifier]];
}

- (void)fillStyleClicked:(id)sender
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	[tc setFillStyle:(SWFillStyle)(([tc fillStyle] + 1) % 3)];
}

- (void)transparencyClicked:(id)sender
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	[tc setSelectionTransparency:![tc selectionTransparency]];
}

- (void)strokeChanged:(NSSlider *)sender
{
	[[SWToolboxController sharedToolboxPanelController] setLineWidthDisplay:[sender integerValue]];
	[self refreshFromToolbox];
}

- (void)wellChanged:(NSColorWell *)sender
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	NSColor *c = [[sender color] colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (sender == frontWell)
		[tc setForegroundColor:c];
	else
		[tc setBackgroundColor:c];
}

- (void)swapClicked:(id)sender
{
	[[SWToolboxController sharedToolboxPanelController] flipColors:sender];
}

- (void)pinClicked:(id)sender
{
	[self setPinned:!pinned];
}


#pragma mark Breadcrumbs, zoom, messages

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
		NSString *title = (i == 0) ? [[document displayName] stringByDeletingPathExtension] : [l displayName];
		[item setTitle:title];
		[item setImage:[NSImage imageWithSystemSymbolName:(i == 0 ? @"square.dashed" : @"moon.stars")
								 accessibilityDescription:nil]];
		[items addObject:item];
		i++;
	}
	[pathControl setPathItems:items];
	
	CGFloat width = 0;
	for (NSPathControlItem *item in items)
		width += [[item title] sizeWithAttributes:[NSDictionary dictionaryWithObject:[pathControl font]
																			  forKey:NSFontAttributeName]].width + 40;
	width = MIN(MAX(110, width + 8), NSWidth([[window contentView] bounds]) * 0.55);
	NSRect f = [crumbs frame];
	f.size.width = width;
	[crumbs setFrame:f];
	[pathControl setFrame:NSMakeRect(10, 4, width - 16, kSWPillHeight - 8)];
}


- (void)setZoom:(CGFloat)scale
{
	[zoomButton setTitle:[NSString stringWithFormat:@"%.0f%%", scale * 100]];
}


- (void)pathClicked:(id)sender
{
	NSUInteger index = [[pathControl pathItems] indexOfObject:[pathControl clickedPathItem]];
	if (index != NSNotFound && index < [layers count])
		[document jumpToLayer:[layers objectAtIndex:index]];
}


- (void)zoomClicked:(id)sender
{
	[document actualSize:sender];
}


- (void)updateToastPill
{
	NSString *text = toastText ? toastText : hintText;
	if (text)
	{
		[toastLabel setStringValue:text];
		NSSize s = [toastLabel fittingSize];
		NSRect cb = [[window contentView] bounds];
		CGFloat w = ceil(s.width) + 32;
		[toast setFrame:NSMakeRect(round(NSMidX(cb) - w / 2), kSWEdgeInset, w, kSWPillHeight)];
		[toastLabel setFrame:NSMakeRect(16, round((kSWPillHeight - s.height) / 2), w - 32, ceil(s.height))];
		[toast setHidden:NO];
		[[toast animator] setAlphaValue:1];
	}
	else
	{
		[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
			[context setDuration:0.2];
			[[toast animator] setAlphaValue:0];
		} completionHandler:^{
			if (!toastText && !hintText)
				[toast setHidden:YES];
		}];
	}
}


- (void)showToast:(NSString *)text
{
	[toastText release];
	toastText = [text copy];
	[toastTimer invalidate];
	toastTimer = [NSTimer scheduledTimerWithTimeInterval:2.8 target:self selector:@selector(hideToast:) userInfo:nil repeats:NO];
	[self updateToastPill];
}


- (void)hideToast:(NSTimer *)timer
{
	toastTimer = nil;
	[toastText release];
	toastText = nil;
	[self updateToastPill];
}


- (void)setHint:(NSString *)text
{
	if (text == hintText || [text isEqualToString:hintText])
		return;
	[hintText release];
	hintText = [text copy];
	[self updateToastPill];
}

@end
