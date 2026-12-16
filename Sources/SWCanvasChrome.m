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
#import "SWLayersPanel.h"
#import "SWSharePanel.h"
#import "SWObjectsPanel.h"
#import "SWObject.h"
#import "SWShareSession.h"
#import "SWIcons.h"
#import "SWImageDataSource.h"
#import "SWNotchView.h"
#import "SWDocument.h"
#import "SWLayer.h"
#import "SWToolbox.h"
#import "SWToolList.h"
#import "SWToolboxController.h"
#import "SWPaintView.h"
#import <QuartzCore/QuartzCore.h>

// The notch, folded and open
#define kSWFoldedWidth		120.0
#define kSWFoldedHeight		11.0
#define kSWFoldedFlare		6.0
#define kSWFoldedRadius		6.0
#define kSWOpenHeight		42.0
#define kSWOpenFlare		12.0
#define kSWOpenRadius		18.0
#define kSWOpenPadding		9.0

#define kSWEdgeInset		14.0
#define kSWToastHeight		30.0
#define kSWLightsClearance	84.0	// keep the toolbox right of the window's traffic lights

static CGFloat SWClampF(CGFloat v, CGFloat lo, CGFloat hi) { return MAX(lo, MIN(hi, v)); }
static CGFloat SWSmooth(CGFloat a, CGFloat b, CGFloat x) { CGFloat t = SWClampF((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); }

static void *kSWChromeKVOContext = &kSWChromeKVOContext;
static SWCanvasChrome *sColorPanelOwner = nil;
static NSString * const kSWSelectionLassoDidChangeNotification = @"SWSelectionLassoDidChange";

// Ease out from 0 to 1 over a duration: fast to start, gliding to a stop
// exactly at the end, never past it
static CGFloat SWEaseOut(CGFloat t, CGFloat duration)
{
	CGFloat u = 1 - SWClampF(t / duration, 0, 1);
	return 1 - u * u * u * u;
}


#pragma mark - A toolbar button

// Borderless symbol button; chosen shows as a solid round chip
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
	if (flag == chosen)
		return;
	chosen = flag;
	[self setContentTintColor:flag ? SWNotchFillColor() : [NSColor labelColor]];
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
	NSRect b = [self bounds];
	NSBezierPath *chip = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(round(NSMidX(b) - 14), round(NSMidY(b) - 14), 28, 28)];
	if (chosen)
	{
		[[NSColor labelColor] setFill];
		[chip fill];
	}
	else if (hovering || [[self cell] isHighlighted])
	{
		[[[NSColor labelColor] colorWithAlphaComponent:0.09] setFill];
		[chip fill];
	}
	[super drawRect:dirtyRect];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

@end


#pragma mark - The ink and background colours

@interface SWColorDots : NSView
{
	NSColor *front;
	NSColor *back;
	SWCanvasChrome *chrome;	// weak
}
- (id)initWithChrome:(SWCanvasChrome *)c;
- (void)setChrome:(SWCanvasChrome *)c;
- (void)setFront:(NSColor *)f back:(NSColor *)b;
@end

@interface SWCanvasChrome (Colors)
- (void)showColorMenuForInk:(BOOL)ink from:(NSView *)view;
- (BOOL)shouldIgnoreToolbarHitsAtWindowPoint:(NSPoint)winPt;
@end

@implementation SWColorDots

- (id)initWithChrome:(SWCanvasChrome *)c
{
	self = [super initWithFrame:NSMakeRect(0, 0, 34, 32)];
	if (self)
	{
		chrome = c;
		[[self widthAnchor] constraintEqualToConstant:34].active = YES;
		[[self heightAnchor] constraintEqualToConstant:32].active = YES;
	}
	return self;
}

- (void)setChrome:(SWCanvasChrome *)c
{
	chrome = c;
}

- (void)dealloc
{
	[front release];
	[back release];
	[super dealloc];
}

- (void)setFront:(NSColor *)f back:(NSColor *)b
{
	[f retain];
	[front release];
	front = f;
	[b retain];
	[back release];
	back = b;
	[self setNeedsDisplay:YES];
}

- (NSRect)frontRect { return NSMakeRect(4, 5, 17, 17); }
- (NSRect)backRect  { return NSMakeRect(14, 12, 15, 15); }

- (void)drawDot:(NSRect)r color:(NSColor *)c
{
	NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:r];
	// A ring in the notch's colour separates the dots, a hairline keeps a dot
	// the same colour as the notch visible
	[SWNotchFillColor() setFill];
	[[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, -2, -2)] fill];
	[(c ? c : [NSColor clearColor]) setFill];
	[dot fill];
	[[[NSColor labelColor] colorWithAlphaComponent:0.28] setStroke];
	NSBezierPath *edge = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, 0.5, 0.5)];
	[edge setLineWidth:1];
	[edge stroke];
}

- (void)drawRect:(NSRect)dirtyRect
{
	[self drawDot:[self backRect] color:back];
	[self drawDot:[self frontRect] color:front];
}

- (void)mouseDown:(NSEvent *)event
{
	NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
	NSRect f = [self frontRect];
	BOOL ink = hypot(p.x - NSMidX(f), p.y - NSMidY(f)) <= NSWidth(f) / 2 + 2 || ![self mouse:p inRect:[self backRect]];
	[chrome showColorMenuForInk:ink from:self];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

@end


#pragma mark - Swatches, in a menu

@interface SWSwatchGrid : NSView
{
	NSArray *colors;
	NSColor *current;
	NSInteger hover;
	id target;
	SEL action;
}
- (id)initWithColors:(NSArray *)c current:(NSColor *)cur target:(id)t action:(SEL)a;
@end

#define kSWSwatchCols	8
#define kSWSwatchCell	26.0
#define kSWSwatchPad	12.0

@implementation SWSwatchGrid

- (id)initWithColors:(NSArray *)c current:(NSColor *)cur target:(id)t action:(SEL)a
{
	NSInteger rows = ([c count] + kSWSwatchCols - 1) / kSWSwatchCols;
	self = [super initWithFrame:NSMakeRect(0, 0, kSWSwatchCols * kSWSwatchCell + 2 * kSWSwatchPad, rows * kSWSwatchCell + 2 * 6)];
	if (self)
	{
		colors = [c retain];
		current = [[cur colorUsingColorSpace:[NSColorSpace sRGBColorSpace]] retain];
		target = t;
		action = a;
		hover = -1;
		[self addTrackingArea:[[[NSTrackingArea alloc] initWithRect:NSZeroRect
															options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
															  owner:self userInfo:nil] autorelease]];
	}
	return self;
}

- (void)dealloc
{
	[colors release];
	[current release];
	[super dealloc];
}

- (BOOL)isFlipped { return YES; }

- (NSRect)cellAt:(NSInteger)i
{
	return NSMakeRect(kSWSwatchPad + (i % kSWSwatchCols) * kSWSwatchCell, 6 + (i / kSWSwatchCols) * kSWSwatchCell,
					  kSWSwatchCell, kSWSwatchCell);
}

- (NSInteger)indexAt:(NSPoint)p
{
	for (NSUInteger i = 0; i < [colors count]; i++)
		if (NSPointInRect(p, [self cellAt:i]))
			return i;
	return -1;
}

- (BOOL)sameColor:(NSColor *)a as:(NSColor *)b
{
	a = [a colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
	return a && b && fabs([a redComponent] - [b redComponent]) < 0.01 && fabs([a greenComponent] - [b greenComponent]) < 0.01
		&& fabs([a blueComponent] - [b blueComponent]) < 0.01 && fabs([a alphaComponent] - [b alphaComponent]) < 0.02;
}

- (void)drawRect:(NSRect)dirtyRect
{
	for (NSUInteger i = 0; i < [colors count]; i++)
	{
		NSRect dot = NSInsetRect([self cellAt:i], 4, 4);
		if ((NSInteger)i == hover)
			dot = NSInsetRect(dot, -1.5, -1.5);
		[[colors objectAtIndex:i] setFill];
		[[NSBezierPath bezierPathWithOvalInRect:dot] fill];
		[[[NSColor labelColor] colorWithAlphaComponent:0.2] setStroke];
		[[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(dot, 0.5, 0.5)] stroke];
		if ([self sameColor:[colors objectAtIndex:i] as:current])
		{
			NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect([self cellAt:i], 1, 1)];
			[ring setLineWidth:1.5];
			[[NSColor labelColor] setStroke];
			[ring stroke];
		}
	}
}

- (void)mouseMoved:(NSEvent *)event
{
	NSInteger i = [self indexAt:[self convertPoint:[event locationInWindow] fromView:nil]];
	if (i != hover) { hover = i; [self setNeedsDisplay:YES]; }
}

- (void)mouseExited:(NSEvent *)event
{
	hover = -1;
	[self setNeedsDisplay:YES];
}

- (void)mouseUp:(NSEvent *)event
{
	NSInteger i = [self indexAt:[self convertPoint:[event locationInWindow] fromView:nil]];
	if (i < 0)
		return;
	[target performSelector:action withObject:[colors objectAtIndex:i]];
	[[[self enclosingMenuItem] menu] cancelTracking];
}

@end


#pragma mark - A thin divider

@interface SWChromeDivider : NSView
@end

@implementation SWChromeDivider
- (void)drawRect:(NSRect)dirtyRect
{
	[[[NSColor labelColor] colorWithAlphaComponent:0.14] setFill];
	NSRectFill(NSMakeRect(floor(NSMidX([self bounds])), 0, 1, NSHeight([self bounds])));
}
@end


#pragma mark - The strip the tools sit on

// Clicks between the tools pass up to the notch, which handles drags and
// double-clicks like a title bar
@interface SWToolbarStrip : NSView
{
	SWCanvasChrome *chrome;	// weak
}
- (void)setChrome:(SWCanvasChrome *)c;
@end

@implementation SWToolbarStrip
- (void)setChrome:(SWCanvasChrome *)c { chrome = c; }
- (NSView *)hitTest:(NSPoint)point
{
	if (chrome && [self superview])
	{
		NSPoint winPt = [[self superview] convertPoint:point toView:nil];
		if ([chrome shouldIgnoreToolbarHitsAtWindowPoint:winPt])
			return nil;
	}
	return [super hitTest:point];
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)mouseDownCanMoveWindow { return NO; }
@end


#pragma mark - The chrome

// The last crumb, when it's a box: a double-click renames it
@interface SWCrumbButton : NSButton
{
	SWCanvasChrome *chrome;	// weak
}
@property (assign) SWCanvasChrome *chrome;
@end

@implementation SWCrumbButton
@synthesize chrome;
- (void)mouseDown:(NSEvent *)event
{
	if ([event clickCount] == 2 && chrome)
		[chrome beginRenamingBox];
	else
		[super mouseDown:event];
}
@end


@interface SWCanvasChrome (Private)
- (void)buildToolbar;
- (NSImage *)symbol:(NSString *)name;
- (void)morphToExpanded:(BOOL)expand;
- (void)applyShape;
- (void)layoutCrumbs;
- (void)layoutToast;
- (void)refreshFromToolbox;
- (void)relinquishColorPanel;
- (void)updateToastPill;
- (CGFloat)openBodyWidth;
@end


@implementation SWCanvasChrome

@synthesize pinned;
@synthesize expanded;
@synthesize toolbar;

// The tools in their groups: name, SF Symbol (empty: drawn here), one-key shortcut
+ (NSArray *)toolGroups
{
	return [NSArray arrayWithObjects:
			[NSArray arrayWithObjects:
			 @[@"Selection", @"square-dashed", @"S"],
			 @[@"Brush", @"paintbrush", @"B"],
			 @[@"Eraser", @"eraser", @"E"],
			 @[@"Airbrush", @"spray-can", @"A"],
			 @[@"Fill", @"paint-bucket", @"G"],
			 @[@"Eyedropper", @"pipette", @"I"], nil],
			[NSArray arrayWithObjects:
			 @[@"Line", @"slash", @"L"],
			 @[@"Curve", @"spline", @"C"],
			 @[@"Rectangle", @"rectangle", @"R"],
			 @[@"Rounded Rectangle", @"rounded-rectangle", @"U"],
			 @[@"Ellipse", @"ellipse", @"O"],
			 @[@"Text", @"type", @"T"], nil],
			[NSArray arrayWithObjects:
			 @[@"Bomb", @"bomb", @"K"],
			 @[@"Zoom", @"zoom-in", @"Z"],
			 @[@"Dream", @"box", @"D"], nil], nil];
}


+ (NSArray *)swatches
{
	NSMutableArray *c = [NSMutableArray array];
	CGFloat rgb[16][3] = {
		{0, 0, 0}, {0.33, 0.33, 0.35}, {0.62, 0.62, 0.64}, {1, 1, 1},
		{0.55, 0.36, 0.22}, {1.0, 0.23, 0.19}, {1.0, 0.58, 0.0}, {1.0, 0.8, 0.0},
		{0.2, 0.78, 0.35}, {0.0, 0.78, 0.75}, {0.2, 0.68, 0.9}, {0.0, 0.48, 1.0},
		{0.35, 0.34, 0.84}, {0.69, 0.32, 0.87}, {1.0, 0.18, 0.33}, {0.098, 0.098, 0.11},
	};
	for (int i = 0; i < 16; i++)
		[c addObject:[NSColor colorWithSRGBRed:rgb[i][0] green:rgb[i][1] blue:rgb[i][2] alpha:1]];
	return c;
}


- (id)initWithDocument:(SWDocument *)doc window:(NSWindow *)aWindow
{
	self = [super init];
	if (self)
	{
		document = doc;
		window = aWindow;
		lastFillStyle = -1;
		lastLineWidthDisplay = -1;
		toolButtons = [[NSMutableDictionary alloc] init];
		NSView *content = [window contentView];

		[self buildToolbar];

		// Breadcrumbs: quiet text, bottom left
		crumbs = [[NSStackView alloc] initWithFrame:NSMakeRect(kSWEdgeInset, kSWEdgeInset - 4, 400, 24)];
		[crumbs setOrientation:NSUserInterfaceLayoutOrientationHorizontal];
		[crumbs setSpacing:2];
		[crumbs setAlignment:NSLayoutAttributeCenterY];
		[crumbs setAutoresizingMask:NSViewMaxXMargin | NSViewMaxYMargin];
		[content addSubview:crumbs];

		// Zoom: quiet text, bottom right
		zoomButton = [[NSButton alloc] initWithFrame:NSMakeRect(NSMaxX([content bounds]) - kSWEdgeInset - 52, kSWEdgeInset - 4, 52, 24)];
		[zoomButton setBordered:NO];
		[zoomButton setAlignment:NSTextAlignmentRight];
		[zoomButton setToolTip:NSLocalizedString(@"Zoom: click for actual size", nil)];
		[zoomButton setTarget:self];
		[zoomButton setAction:@selector(zoomClicked:)];
		[zoomButton setRefusesFirstResponder:YES];
		[zoomButton setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
		[self setZoom:1.0];
		[content addSubview:zoomButton];

		// Layers: the one you're drawing on, just left of the zoom
		layersButton = [[NSButton alloc] initWithFrame:NSMakeRect(NSMinX([zoomButton frame]) - 40, kSWEdgeInset - 4, 32, 24)];
		[layersButton setBordered:NO];
		[layersButton setImagePosition:NSImageLeading];
		[layersButton setImageHugsTitle:YES];
		[layersButton setImage:SWIcon(@"layers", 15)];
		[layersButton setContentTintColor:[NSColor secondaryLabelColor]];
		[layersButton setToolTip:NSLocalizedString(@"Layers (⌥⌘L)", nil)];
		[layersButton setTarget:self];
		[layersButton setAction:@selector(toggleLayersPanel:)];
		[layersButton setRefusesFirstResponder:YES];
		[layersButton setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
		[content addSubview:layersButton];
		layersPanel = [[SWLayersPanel alloc] initWithDocument:doc];

		// Drawing together: just left of the layers
		shareButton = [[NSButton alloc] initWithFrame:NSMakeRect(NSMinX([layersButton frame]) - 36, kSWEdgeInset - 4, 28, 24)];
		[shareButton setBordered:NO];
		[shareButton setImagePosition:NSImageOnly];
		[shareButton setImageHugsTitle:YES];
		[shareButton setImage:SWIcon(@"users", 15)];
		[shareButton setContentTintColor:[NSColor secondaryLabelColor]];
		[shareButton setToolTip:NSLocalizedString(@"Draw together", nil)];
		[shareButton setTarget:self];
		[shareButton setAction:@selector(toggleSharePanel:)];
		[shareButton setRefusesFirstResponder:YES];
		[shareButton setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
		[content addSubview:shareButton];
		sharePanel = [[SWSharePanel alloc] initWithDocument:doc];

		objectsButton = [[NSButton alloc] initWithFrame:NSMakeRect(NSMinX([shareButton frame]) - 34, kSWEdgeInset - 4, 28, 24)];
		[objectsButton setBordered:NO];
		[objectsButton setImagePosition:NSImageOnly];
		[objectsButton setImage:SWIcon(@"shapes", 15)];
		[objectsButton setContentTintColor:[NSColor secondaryLabelColor]];
		[objectsButton setToolTip:NSLocalizedString(@"Objects", nil)];
		[objectsButton setTarget:self];
		[objectsButton setAction:@selector(toggleObjectsPanel:)];
		[objectsButton setRefusesFirstResponder:YES];
		[objectsButton setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
		[content addSubview:objectsButton];
		objectsPanel = [[SWObjectsPanel alloc] initWithDocument:doc];

		// Messages: a small capsule, bottom centre
		toast = [[SWNotchView alloc] initWithFrame:NSMakeRect(0, kSWEdgeInset, 200, kSWToastHeight) capsule:YES];
		[toast setAutoresizingMask:NSViewMinXMargin | NSViewMaxXMargin | NSViewMaxYMargin];
		toastLabel = [[NSTextField labelWithString:@""] retain];
		[toastLabel setFont:[NSFont systemFontOfSize:12 weight:NSFontWeightMedium]];
		[toastLabel setTextColor:[NSColor labelColor]];
		[toastLabel setAlignment:NSTextAlignmentCenter];
		[toastLabel setLineBreakMode:NSLineBreakByTruncatingTail];
		[[toast contentView] addSubview:toastLabel];
		[toast setAlphaValue:0];
		[toast setHidden:YES];
		[content addSubview:toast];

		SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
		for (NSString *key in [NSArray arrayWithObjects:@"currentTool", @"foregroundColor", @"backgroundColor",
							   @"lineWidth", @"fillStyle", @"selectionTransparency", nil])
			[tc addObserver:self forKeyPath:key options:0 context:kSWChromeKVOContext];
		observing = YES;
		NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
		[nc addObserver:self selector:@selector(windowDidResize:)
				   name:NSWindowDidResizeNotification object:window];
		[nc addObserver:self selector:@selector(windowWillClose:)
				   name:NSWindowWillCloseNotification object:window];
		[nc addObserver:self selector:@selector(windowDidResignMain:)
				   name:NSWindowDidResignMainNotification object:window];
		[nc addObserver:self selector:@selector(windowWillBeginSheet:)
				   name:NSWindowWillBeginSheetNotification object:window];
		[nc addObserver:self selector:@selector(lassoDidChange:)
				   name:kSWSelectionLassoDidChangeNotification object:nil];
		[self refreshFromToolbox];

		pinned = [[NSUserDefaults standardUserDefaults] boolForKey:@"KeepToolsVisible"];
		expanded = pinned;
		[(SWChromeButton *)pinButton setChosen:pinned];
		[toolStack layoutSubtreeIfNeeded];
		bodyW = expanded ? [self openBodyWidth] : kSWFoldedWidth;
		bodyH = expanded ? kSWOpenHeight : kSWFoldedHeight;
		flareNow = expanded ? kSWOpenFlare : kSWFoldedFlare;
		radiusNow = expanded ? kSWOpenRadius : kSWFoldedRadius;
		alphaNow = expanded ? 1 : 0;
		[self applyShape];
		[toolbar setToolTip:expanded ? nil : NSLocalizedString(@"Tools: click to open, drag to move the window", nil)];
		
		// Draw the tools once now, offscreen, so the first time the notch
		// opens doesn't stall on laying out and rasterising every icon
		BOOL wasHidden = [toolbarContent isHidden];
		[toolbarContent setHidden:NO];
		[toolbarContent layoutSubtreeIfNeeded];
		NSBitmapImageRep *warm = [toolbarContent bitmapImageRepForCachingDisplayInRect:[toolbarContent bounds]];
		[toolbarContent cacheDisplayInRect:[toolbarContent bounds] toBitmapImageRep:warm];
		[toolbarContent setHidden:wasHidden];
	}
	return self;
}


- (void)relinquishColorPanel
{
	if (ownsColorPanel)
	{
		if (sColorPanelOwner == self)
		{
			NSColorPanel *panel = [NSColorPanel sharedColorPanelExists] ? [NSColorPanel sharedColorPanel] : nil;
			[panel setTarget:nil];
			sColorPanelOwner = nil;
		}
		ownsColorPanel = NO;
	}
}


- (void)windowWillClose:(NSNotification *)note
{
	[self relinquishColorPanel];
}


- (void)windowDidResignMain:(NSNotification *)note
{
	[self relinquishColorPanel];
}


- (void)windowWillBeginSheet:(NSNotification *)note
{
	[self relinquishColorPanel];
}


- (void)lassoDidChange:(NSNotification *)note
{
	[self refreshFromToolbox];
}


- (void)teardown
{
	if (observing)
	{
		SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
		for (NSString *key in [NSArray arrayWithObjects:@"currentTool", @"foregroundColor", @"backgroundColor",
							   @"lineWidth", @"fillStyle", @"selectionTransparency", nil])
			[tc removeObserver:self forKeyPath:key context:kSWChromeKVOContext];
		observing = NO;
	}
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[self relinquishColorPanel];
	[layersPanel teardown];
	[sharePanel teardown];
	[self endCrumbField];
	[objectsPanel teardown];
	[morphTimer invalidate]; morphTimer = nil;
	[collapseTimer invalidate]; collapseTimer = nil;
	[toastTimer invalidate]; toastTimer = nil;

	for (NSTrackingArea *a in [[[toolbar trackingAreas] copy] autorelease])
		[toolbar removeTrackingArea:a];
	[toolbar setClickTarget:nil];
	[toolbar setClickAction:NULL];
	[(SWToolbarStrip *)toolbarContent setChrome:nil];
	[colorDots setChrome:nil];

	for (NSButton *b in [toolButtons allValues])
		[b setTarget:nil];
	[fillControl setTarget:nil];
	[transparencyButton setTarget:nil];
	[lassoButton setTarget:nil];
	[strokeButton setTarget:nil];
	[pinButton setTarget:nil];
	[zoomButton setTarget:nil];
	[layersButton setTarget:nil];
	[shareButton setTarget:nil];
	[objectsButton setTarget:nil];
	for (NSView *v in [crumbs arrangedSubviews])
		if ([v isKindOfClass:[NSControl class]])
			[(NSControl *)v setTarget:nil];

	[toolbar removeFromSuperview];
	[crumbs removeFromSuperview];
	[zoomButton removeFromSuperview];
	[layersButton removeFromSuperview];
	[shareButton removeFromSuperview];
	[objectsButton removeFromSuperview];
	[toast removeFromSuperview];
	window = nil;
	document = nil;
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
	[lassoButton release];
	[strokeButton release];
	[colorDots release];
	[pinButton release];
	[crumbs release];
	[layers release];
	[zoomButton release];
	[layersButton release];
	[layersPanel release];
	[shareButton release];
	[sharePanel release];
	[objectsButton release];
	[objectsPanel release];
	[editingObject release];
	[toast release];
	[toastLabel release];
	[toastText release];
	[hintText release];
	[super dealloc];
}


#pragma mark Icons

- (NSImage *)symbol:(NSString *)name
{
	if (SWIconExists(name))
		return SWIcon(name, 18);
	NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
	NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
	return [image imageWithSymbolConfiguration:config];
}


// A stroke of the given width, as an icon
- (NSImage *)strokeImage:(NSInteger)width length:(CGFloat)length
{
	CGFloat t = 1 + (MIN(width, 10) - 1) * 0.62;
	NSImage *image = [NSImage imageWithSize:NSMakeSize(length, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
		[[NSColor blackColor] setFill];
		NSRect line = NSMakeRect(2, round(8 - t / 2), length - 4, t);
		[[NSBezierPath bezierPathWithRoundedRect:line xRadius:t / 2 yRadius:t / 2] fill];
		return YES;
	}];
	[image setTemplate:YES];
	return image;
}


- (SWChromeButton *)buttonWithImage:(NSImage *)image action:(SEL)action tip:(NSString *)tip
{
	SWChromeButton *b = [[[SWChromeButton alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)] autorelease];
	[b setBordered:NO];
	[b setButtonType:NSButtonTypeMomentaryChange];
	[b setImage:image];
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
	SWChromeDivider *line = [[[SWChromeDivider alloc] initWithFrame:NSMakeRect(0, 0, 9, 20)] autorelease];
	[[line widthAnchor] constraintEqualToConstant:9].active = YES;
	[[line heightAnchor] constraintEqualToConstant:20].active = YES;
	return line;
}


#pragma mark Building

- (void)buildToolbar
{
	toolStack = [[NSStackView alloc] initWithFrame:NSMakeRect(0, 0, 100, kSWOpenHeight)];
	[toolStack setOrientation:NSUserInterfaceLayoutOrientationHorizontal];
	[toolStack setAlignment:NSLayoutAttributeCenterY];
	[toolStack setSpacing:0];
	[toolStack setEdgeInsets:NSEdgeInsetsMake(0, 0, 0, 0)];
	[toolStack setDetachesHiddenViews:YES];

	NSArray *groups = [SWCanvasChrome toolGroups];
	for (NSArray *group in groups)
	{
		for (NSArray *spec in group)
		{
			NSString *name = [spec objectAtIndex:0];
			NSString *label = [name isEqualToString:@"Fill"] ? @"Paint Bucket" : name;
			SWChromeButton *b = [self buttonWithImage:[self symbol:[spec objectAtIndex:1]] action:@selector(toolClicked:)
												  tip:[NSString stringWithFormat:@"%@ (%@)", label, [spec objectAtIndex:2]]];
			[b setIdentifier:name];
			[toolButtons setObject:b forKey:name];
			[toolStack addArrangedSubview:b];
		}
		if (group != [groups lastObject])
			[toolStack setCustomSpacing:10 afterView:[[toolStack arrangedSubviews] lastObject]];
	}
	[toolStack addArrangedSubview:[self divider]];

	// Options for the current tool
	fillControl = [[self buttonWithImage:[self symbol:@"style-outline"] action:@selector(fillStyleClicked:)
									 tip:NSLocalizedString(@"Shape style: outline, filled, or both", nil)] retain];
	[toolStack addArrangedSubview:fillControl];
	transparencyButton = [[self buttonWithImage:[self symbol:@"transparent"] action:@selector(transparencyClicked:)
											tip:NSLocalizedString(@"Ink only: moving a selection leaves the canvas behind (off: take the canvas along)", nil)] retain];
	[toolStack addArrangedSubview:transparencyButton];
	lassoButton = [[self buttonWithImage:[self symbol:@"lasso"] action:@selector(lassoClicked:)
									 tip:NSLocalizedString(@"Freehand selection (or press and hold with a drawing tool)", nil)] retain];
	[toolStack addArrangedSubview:lassoButton];
	strokeButton = [[self buttonWithImage:[self strokeImage:3 length:20] action:@selector(strokeClicked:)
									  tip:NSLocalizedString(@"Stroke width (⌥↑ / ⌥↓)", nil)] retain];
	[toolStack addArrangedSubview:strokeButton];
	colorDots = [[SWColorDots alloc] initWithChrome:self];
	[colorDots setToolTip:NSLocalizedString(@"Ink and background colours (X swaps them)", nil)];
	[toolStack addArrangedSubview:colorDots];
	[toolStack addArrangedSubview:[self divider]];

	pinButton = [[self buttonWithImage:[self symbol:@"pin"] action:@selector(pinClicked:)
								   tip:NSLocalizedString(@"Keep the toolbox open (⌥⌘T)", nil)] retain];
	[toolStack addArrangedSubview:pinButton];

	toolbarContent = [[SWToolbarStrip alloc] initWithFrame:NSMakeRect(0, 0, 100, kSWOpenHeight)];
	[(SWToolbarStrip *)toolbarContent setChrome:self];
	[toolbarContent addSubview:toolStack];

	toolbar = [[SWNotchView alloc] initWithFrame:NSMakeRect(0, 0, kSWFoldedWidth + 2 * kSWFoldedFlare, kSWFoldedHeight) capsule:NO];
	[[toolbar contentView] addSubview:toolbarContent];
	[toolbar setClickTarget:self];
	[toolbar setClickAction:@selector(notchClicked:)];
	[toolbar addTrackingArea:[[[NSTrackingArea alloc] initWithRect:NSZeroRect
														   options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
															 owner:self userInfo:nil] autorelease]];
	[[window contentView] addSubview:toolbar positioned:NSWindowAbove relativeTo:nil];
}


#pragma mark Geometry

- (CGFloat)contentWidth
{
	return ceil([toolStack fittingSize].width);
}


- (CGFloat)openBodyWidth
{
	return [self contentWidth] + 2 * kSWOpenPadding;
}


// Centred, unless the window is so narrow that the open toolbox would run
// into the traffic lights: then nudged right just enough to clear them
- (CGFloat)toolbarMidX
{
	NSRect cb = [[window contentView] bounds];
	return MAX(NSMidX(cb), kSWLightsClearance + [self openBodyWidth] / 2 + kSWOpenFlare);
}


- (NSRect)expandedFrame
{
	NSRect cb = [[window contentView] bounds];
	CGFloat w = [self openBodyWidth] + 2 * kSWOpenFlare;
	return NSMakeRect(round([self toolbarMidX] - w / 2), NSMaxY(cb) - kSWOpenHeight, w, kSWOpenHeight);
}


// Lay the notch out from its current shape: hanging from the top edge, the
// toolbar riding its bottom edge, so the tools come down with it
- (void)applyShape
{
	if (!window)
		return;
	NSRect cb = [[window contentView] bounds];
	CGFloat w = bodyW + 2 * flareNow;
	[toolbar setFrame:NSMakeRect(round([self toolbarMidX] - w / 2), NSMaxY(cb) - bodyH, round(w), bodyH)
				flare:flareNow bottomRadius:radiusNow];

	CGFloat cw = [self contentWidth];
	[toolbarContent setFrame:NSMakeRect(round((NSWidth([toolbar bounds]) - cw) / 2), 0, cw, kSWOpenHeight)];
	[toolStack setFrame:[toolbarContent bounds]];
	[toolbarContent setAlphaValue:alphaNow];
	[toolbarContent setHidden:alphaNow <= 0.001];
}


- (void)windowDidResize:(NSNotification *)note
{
	if (!morphTimer)
		[self applyShape];
	[self layoutCrumbs];
	if (![toast isHidden])
		[self layoutToast];
}


#pragma mark The notch opening and closing

- (void)morphToExpanded:(BOOL)expand
{
	[collapseTimer invalidate];
	collapseTimer = nil;
	if (expand == expanded && !morphTimer)
	{
		// Already there, unless the toolbox changed width while open
		if (!expand || fabs(bodyW - [self openBodyWidth]) < 0.5)
			return;
	}
	expanded = expand;
	[toolbar setToolTip:expand ? nil : NSLocalizedString(@"Tools: click to open, drag to move the window", nil)];
	fromW = bodyW; fromH = bodyH; fromFlare = flareNow; fromRadius = radiusNow; fromAlpha = alphaNow;
	morphStart = CACurrentMediaTime();
	if (!morphTimer)
	{
		// Step on the display's own refresh where we can, so every frame
		// lands on a screen refresh; a 120 Hz timer otherwise
		if (@available(macOS 14.0, *))
		{
			CADisplayLink *link = [toolbar displayLinkWithTarget:self selector:@selector(morphTick:)];
			if (link)
			{
				[link addToRunLoop:[NSRunLoop currentRunLoop] forMode:NSRunLoopCommonModes];
				morphTimer = link;
			}
		}
		if (!morphTimer)
		{
			morphTimer = [NSTimer timerWithTimeInterval:1.0 / 120.0 target:self selector:@selector(morphTick:) userInfo:nil repeats:YES];
			[[NSRunLoop currentRunLoop] addTimer:morphTimer forMode:NSRunLoopCommonModes];
		}
	}
	[self morphTick:nil];
}


- (void)morphTick:(id)timer
{
	CGFloat t = CACurrentMediaTime() - morphStart;
	CGFloat toW = expanded ? [self openBodyWidth] : kSWFoldedWidth;
	CGFloat toH = expanded ? kSWOpenHeight : kSWFoldedHeight;
	CGFloat toFlare = expanded ? kSWOpenFlare : kSWFoldedFlare;
	CGFloat toRadius = expanded ? kSWOpenRadius : kSWFoldedRadius;

	// One curve for the whole shape, landing exactly on its new size
	CGFloat duration = expanded ? 0.3 : 0.22;
	CGFloat p = SWEaseOut(t, duration);
	bodyW = fromW + (toW - fromW) * p;
	bodyH = MAX(2, fromH + (toH - fromH) * p);
	flareNow = fromFlare + (toFlare - fromFlare) * p;
	radiusNow = fromRadius + (toRadius - fromRadius) * p;
	// The tools fade in once there's room for them, and out straight away
	alphaNow = expanded ? fromAlpha + (1 - fromAlpha) * SWSmooth(0.05, 0.18, t)
						: fromAlpha * (1 - SWSmooth(0, 0.06, t));

	if (t >= duration)
	{
		[morphTimer invalidate];
		morphTimer = nil;
		bodyW = toW; bodyH = toH; flareNow = toFlare; radiusNow = toRadius;
		alphaNow = expanded ? 1 : 0;
	}
	[self applyShape];
}


#pragma mark Showing and hiding

// Opened by a click on the notch; folded again once the pointer moves away
- (void)notchClicked:(id)sender
{
	if (expanded)
		return;
	openedAt = CACurrentMediaTime();
	NSEvent *ev = [NSApp currentEvent];
	openedAtPoint = ev ? [ev locationInWindow] : [window mouseLocationOutsideOfEventStream];
	[self morphToExpanded:YES];
}


- (BOOL)shouldIgnoreToolbarHitsAtWindowPoint:(NSPoint)winPt
{
	if (morphTimer && expanded)
		return YES;
	if (openedAt > 0 && (CACurrentMediaTime() - openedAt) < [NSEvent doubleClickInterval]
		&& hypot(winPt.x - openedAtPoint.x, winPt.y - openedAtPoint.y) <= 4.0)
		return YES;
	return NO;
}


// A double-click is the title bar's: if its first click opened the notch,
// fold it back
- (void)notchDoubleClicked:(id)sender
{
	if (!pinned && expanded && CACurrentMediaTime() - openedAt < [NSEvent doubleClickInterval] + 0.1)
		[self morphToExpanded:NO];
}


- (BOOL)isNearToolbar:(NSPoint)p
{
	if (!window)
		return NO;
	NSRect cb = [[window contentView] bounds];
	if (!NSPointInRect(p, cb))
		return NO;
	return NSPointInRect(p, NSInsetRect([self expandedFrame], -24, -24));
}


- (void)scheduleCollapse
{
	if (expanded && !pinned && !collapseTimer)
		collapseTimer = [NSTimer scheduledTimerWithTimeInterval:0.2 target:self selector:@selector(collapseIfAway:)
													   userInfo:nil repeats:NO];
}


- (void)pointerMovedTo:(NSPoint)windowPoint
{
	if (!expanded || !window)
		return;
	NSPoint p = [[window contentView] convertPoint:windowPoint fromView:nil];
	if ([self isNearToolbar:p])
	{
		[collapseTimer invalidate];
		collapseTimer = nil;
	}
	else
		[self scheduleCollapse];
}


- (NSCursor *)cursorAtWindowPoint:(NSPoint)windowPoint
{
	NSView *content = [window contentView];
	if (!content || ![content superview])
		return nil;
	NSView *hit = [content hitTest:[[content superview] convertPoint:windowPoint fromView:nil]];
	if (!hit || hit == content || [hit isDescendantOf:(NSView *)[document paintView]])
		return nil;

	for (NSView *v = hit; v && v != content; v = [v superview])
	{
		if ([v isKindOfClass:[NSControl class]])
		{
			NSControl *ctrl = (NSControl *)v;
			return ([ctrl isEnabled] && [ctrl action] != NULL) ? [NSCursor pointingHandCursor] : [NSCursor arrowCursor];
		}
		if ([v isKindOfClass:[SWColorDots class]])
			return [NSCursor pointingHandCursor];
		if (v == toolbar)
			// Folded, the notch opens on a click; open, its empty strip is
			// for dragging the window
			return expanded ? [NSCursor arrowCursor] : [NSCursor pointingHandCursor];
	}
	return [NSCursor arrowCursor];
}


- (void)collapseIfAway:(NSTimer *)timer
{
	collapseTimer = nil;
	if (pinned || !expanded || !window)
		return;

	// Not while a toolbar menu is open
	if (openMenuCount > 0)
		return;

	NSPoint p = [[window contentView] convertPoint:[window mouseLocationOutsideOfEventStream] fromView:nil];
	if ([self isNearToolbar:p] && [window isKeyWindow])
		return;
	[self morphToExpanded:NO];
}


- (void)mouseEntered:(NSEvent *)event
{
	[collapseTimer invalidate];
	collapseTimer = nil;
}


- (void)mouseExited:(NSEvent *)event
{
	[self scheduleCollapse];
}


- (void)setPinned:(BOOL)flag
{
	pinned = flag;
	[[NSUserDefaults standardUserDefaults] setBool:flag forKey:@"KeepToolsVisible"];
	[(SWChromeButton *)pinButton setChosen:flag];
	if (flag)
		[self morphToExpanded:YES];
	else
		// Unpinned from the menu, with the pointer elsewhere: fold away
		[self scheduleCollapse];
}


#pragma mark Talking to the toolbox

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
	if (context == kSWChromeKVOContext)
	{
		[self refreshFromToolbox];
		return;
	}
	[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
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
	[lassoButton setHidden:!showTransparency];
	[(SWChromeButton *)lassoButton setChosen:[[NSUserDefaults standardUserDefaults] boolForKey:kSWSelectionLassoKey]];
	NSInteger fillStyleNow = MIN(2, MAX(0, (int)[tc fillStyle]));
	if (fillStyleNow != lastFillStyle)
	{
		lastFillStyle = fillStyleNow;
		NSString *styleSymbols[3] = { @"style-outline", @"style-filled", @"style-both" };
		[fillControl setImage:[self symbol:styleSymbols[fillStyleNow]]];
	}
	[(SWChromeButton *)transparencyButton setChosen:[tc selectionTransparency]];
	NSInteger widthNow = [tc lineWidthDisplay];
	if (widthNow != lastLineWidthDisplay)
	{
		lastLineWidthDisplay = widthNow;
		[strokeButton setImage:[self strokeImage:widthNow length:20]];
	}
	[colorDots setFront:[tc foregroundColor] back:[tc backgroundColor]];

	if (changed)
	{
		[toolStack layoutSubtreeIfNeeded];
		if (expanded)
			[self morphToExpanded:YES];
		else if (!morphTimer)
			[self applyShape];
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

- (void)lassoClicked:(id)sender
{
	NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
	[d setBool:![d boolForKey:kSWSelectionLassoKey] forKey:kSWSelectionLassoKey];
	[[NSNotificationCenter defaultCenter] postNotificationName:kSWSelectionLassoDidChangeNotification object:nil];
}

- (void)pinClicked:(id)sender
{
	[self setPinned:!pinned];
}


// A menu dropping from below a control in the toolbox
- (void)popUpMenu:(NSMenu *)menu under:(NSView *)view
{
	openMenuCount++;
	[collapseTimer invalidate];
	collapseTimer = nil;
	NSPoint at = [view isFlipped] ? NSMakePoint(-6, NSMaxY([view bounds]) + 6) : NSMakePoint(-6, -6);
	[menu popUpMenuPositioningItem:nil atLocation:at inView:view];
	openMenuCount = MAX(0, openMenuCount - 1);
	if (openMenuCount == 0 && expanded && !pinned && window)
	{
		NSPoint p = [[window contentView] convertPoint:[window mouseLocationOutsideOfEventStream] fromView:nil];
		if (![self isNearToolbar:p] || ![window isKeyWindow])
			[self scheduleCollapse];
	}
}


- (void)strokeClicked:(NSButton *)sender
{
	NSInteger current = [[SWToolboxController sharedToolboxPanelController] lineWidthDisplay];
	NSMenu *menu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
	for (NSInteger w = 1; w <= 10; w++)
	{
		NSMenuItem *item = [menu addItemWithTitle:[NSString stringWithFormat:@"%ld", (long)w]
										   action:@selector(strokeChosen:) keyEquivalent:@""];
		[item setTarget:self];
		[item setTag:w];
		[item setImage:[self strokeImage:w length:44]];
		[item setState:(w == current) ? NSControlStateValueOn : NSControlStateValueOff];
	}
	[self popUpMenu:menu under:sender];
}

- (void)strokeChosen:(NSMenuItem *)item
{
	[[SWToolboxController sharedToolboxPanelController] setLineWidthDisplay:[item tag]];
}


- (void)showColorMenuForInk:(BOOL)ink from:(NSView *)view
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	editingInk = ink;
	NSMenu *menu = [[[NSMenu alloc] initWithTitle:@""] autorelease];
	NSMenuItem *heading = [menu addItemWithTitle:ink ? NSLocalizedString(@"Ink", nil) : NSLocalizedString(@"Background", nil)
										  action:NULL keyEquivalent:@""];
	[heading setEnabled:NO];
	NSMenuItem *grid = [[[NSMenuItem alloc] init] autorelease];
	[grid setView:[[[SWSwatchGrid alloc] initWithColors:[SWCanvasChrome swatches]
												current:ink ? [tc foregroundColor] : [tc backgroundColor]
												 target:self action:@selector(swatchChosen:)] autorelease]];
	[menu addItem:grid];
	[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem *swap = [menu addItemWithTitle:NSLocalizedString(@"Swap Colours", nil) action:@selector(swapClicked:) keyEquivalent:@"x"];
	[swap setKeyEquivalentModifierMask:0];
	[swap setTarget:self];
	NSMenuItem *more = [menu addItemWithTitle:NSLocalizedString(@"More Colours…", nil) action:@selector(moreColorsClicked:) keyEquivalent:@""];
	[more setTarget:self];
	[self popUpMenu:menu under:view];
}

- (void)setEditedColor:(NSColor *)color
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	NSColor *c = [color colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (!c)
		return;
	if (editingInk)
		[tc setForegroundColor:c];
	else
		[tc setBackgroundColor:c];
}

- (void)swatchChosen:(NSColor *)color
{
	[self setEditedColor:color];
}

- (void)swapClicked:(id)sender
{
	[[SWToolboxController sharedToolboxPanelController] flipColors:sender];
}

- (void)moreColorsClicked:(id)sender
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	NSColorPanel *panel = [NSColorPanel sharedColorPanel];
	if (sColorPanelOwner && sColorPanelOwner != self)
		sColorPanelOwner->ownsColorPanel = NO;
	[panel setTarget:nil];
	[panel setColor:editingInk ? [tc foregroundColor] : [tc backgroundColor]];
	[panel setTarget:self];
	[panel setAction:@selector(panelColorChanged:)];
	ownsColorPanel = YES;
	sColorPanelOwner = self;
	[panel orderFront:self];
}

- (void)panelColorChanged:(NSColorPanel *)panel
{
	if (sColorPanelOwner != self || !ownsColorPanel)
		return;
	[self setEditedColor:[panel color]];
}


#pragma mark Breadcrumbs, zoom, messages

- (NSButton *)crumbTitled:(NSString *)title current:(BOOL)isCurrent index:(NSUInteger)i
{
	title = title ? title : @"";
	NSButton *b = [SWCrumbButton buttonWithTitle:title target:isCurrent ? nil : self action:isCurrent ? NULL : @selector(crumbClicked:)];
	[b setBordered:NO];
	[b setTag:i];
	[b setRefusesFirstResponder:YES];
	NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
						   [NSFont systemFontOfSize:12 weight:isCurrent ? NSFontWeightSemibold : NSFontWeightMedium], NSFontAttributeName,
						   isCurrent ? [NSColor labelColor] : [NSColor secondaryLabelColor], NSForegroundColorAttributeName, nil];
	[b setAttributedTitle:[[[NSAttributedString alloc] initWithString:title attributes:attrs] autorelease]];
	if (!isCurrent)
		[b setToolTip:[NSString stringWithFormat:NSLocalizedString(@"Back up to %@", nil), title]];
	return b;
}


- (void)layoutCrumbs
{
	if (!window)
		return;
	NSRect f = [crumbs frame];
	CGFloat maxW = MAX(0, NSWidth([[window contentView] bounds]) * 0.6);
	f.size.width = MIN([crumbs fittingSize].width, maxW);
	[crumbs setFrame:f];
}


- (void)setPath:(NSArray *)layersFromRoot
{
	[self endCrumbField];
	[layersFromRoot retain];
	[layers release];
	layers = layersFromRoot;

	for (NSView *v in [[[crumbs arrangedSubviews] copy] autorelease])
	{
		if ([v isKindOfClass:[NSControl class]])
			[(NSControl *)v setTarget:nil];
		[crumbs removeArrangedSubview:v];
		[v removeFromSuperview];
	}
	if (editingObject)
	{
		// Editing an object: Done takes you back
		NSButton *done = [self crumbTitled:NSLocalizedString(@"Done", nil) current:NO index:0];
		[done setTarget:document];
		[done setAction:@selector(finishEditingObject:)];
		[done setToolTip:NSLocalizedString(@"Back to the canvas (⌘↑)", nil)];
		[crumbs addArrangedSubview:done];
		NSImageView *chevron = [NSImageView imageViewWithImage:
								[[NSImage imageWithSystemSymbolName:@"chevron.compact.right" accessibilityDescription:nil]
								 imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:10 weight:NSFontWeightSemibold]]];
		[chevron setContentTintColor:[NSColor tertiaryLabelColor]];
		[crumbs addArrangedSubview:chevron];
		[crumbs addArrangedSubview:[self crumbTitled:[editingObject name] current:YES index:1]];
		[self layoutCrumbs];
		return;
	}
	NSUInteger i = 0, n = [layers count];
	for (SWLayer *l in layers)
	{
		if (i > 0)
		{
			NSImageView *chevron = [NSImageView imageViewWithImage:
									[[NSImage imageWithSystemSymbolName:@"chevron.compact.right" accessibilityDescription:nil]
									 imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:10 weight:NSFontWeightSemibold]]];
			[chevron setContentTintColor:[NSColor tertiaryLabelColor]];
			[crumbs addArrangedSubview:chevron];
		}
		NSString *title = (i == 0) ? [[document displayName] stringByDeletingPathExtension] : [l displayName];
		title = title ? title : @"";
		NSButton *crumb = [self crumbTitled:title current:(i == n - 1) index:i];
		if (i == n - 1 && [l portal])
		{
			[(SWCrumbButton *)crumb setChrome:self];
			[crumb setToolTip:NSLocalizedString(@"Double-click to rename", nil)];
		}
		[crumbs addArrangedSubview:crumb];
		i++;
	}
	[self layoutCrumbs];
}


- (void)setZoom:(CGFloat)scale
{
	NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
						   [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium], NSFontAttributeName,
						   [NSColor secondaryLabelColor], NSForegroundColorAttributeName, nil];
	[zoomButton setAttributedTitle:[[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%.0f%%", scale * 100]
																	attributes:attrs] autorelease]];
}


- (void)layersChanged
{
	SWImageDataSource *ds = [document dataSource];
	NSString *title = @"";
	if ([ds layerCount] > 1)
		title = [[ds activeLayer] name] ? [[ds activeLayer] name] : @"";
	if ([title length] > 24)
	{
		NSRange r = [title rangeOfComposedCharacterSequenceAtIndex:23];
		title = [[title substringToIndex:r.location] stringByAppendingString:@"…"];
	}
	BOOL hidden = [ds layerCount] > 1 && ![[ds activeLayer] visible];
	NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
						   [NSFont systemFontOfSize:12 weight:NSFontWeightMedium], NSFontAttributeName,
						   hidden ? [NSColor tertiaryLabelColor] : [NSColor secondaryLabelColor], NSForegroundColorAttributeName, nil];
	[layersButton setAttributedTitle:[[[NSAttributedString alloc] initWithString:title attributes:attrs] autorelease]];
	[layersButton setImagePosition:[title length] ? NSImageLeading : NSImageOnly];
	CGFloat w = ceil([layersButton fittingSize].width) + 4;
	w = MAX(28, w);
	[layersButton setFrame:NSMakeRect(NSMinX([zoomButton frame]) - 8 - w, NSMinY([zoomButton frame]), w, NSHeight([zoomButton frame]))];
	[layersPanel reload];
	[self layoutShareButton];
}


- (IBAction)toggleLayersPanel:(id)sender
{
	if ([layersPanel isShown])
		[layersPanel close];
	else
		[layersPanel showRelativeToView:layersButton];
}


- (BOOL)layersPanelShown
{
	return [layersPanel isShown];
}


// While shared, the button says how many are on the board
- (void)layoutShareButton
{
	SWShareSession *session = [document shareSession];
	NSUInteger count = [session state] == SWShareLive ? [[session people] count] : 0;
	NSString *title = count > 1 ? [NSString stringWithFormat:@"%lu", (unsigned long)count] : @"";
	NSDictionary *attrs = [NSDictionary dictionaryWithObjectsAndKeys:
						   [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium], NSFontAttributeName,
						   session ? [NSColor labelColor] : [NSColor secondaryLabelColor], NSForegroundColorAttributeName, nil];
	[shareButton setAttributedTitle:[[[NSAttributedString alloc] initWithString:title attributes:attrs] autorelease]];
	[shareButton setImagePosition:[title length] ? NSImageLeading : NSImageOnly];
	[shareButton setContentTintColor:session ? [NSColor labelColor] : [NSColor secondaryLabelColor]];
	CGFloat w = MAX(28, ceil([shareButton fittingSize].width) + 4);
	[shareButton setFrame:NSMakeRect(NSMinX([layersButton frame]) - 6 - w, NSMinY([layersButton frame]), w, NSHeight([layersButton frame]))];
	[objectsButton setFrame:NSMakeRect(NSMinX([shareButton frame]) - 6 - 28, NSMinY([shareButton frame]), 28, NSHeight([shareButton frame]))];
}


- (IBAction)toggleObjectsPanel:(id)sender
{
	if ([objectsPanel isShown])
		[objectsPanel close];
	else
		[objectsPanel showRelativeToView:objectsButton];
}


- (void)showObjectsPanel
{
	[objectsPanel showRelativeToView:objectsButton];
}


- (void)setEditingObject:(SWObject *)object
{
	[object retain];
	[editingObject release];
	editingObject = object;
	[objectsButton setContentTintColor:object ? [NSColor labelColor] : [NSColor secondaryLabelColor]];
	[self setPath:layers];
}


- (void)shareChanged
{
	[self layoutShareButton];
	[sharePanel reload];
}


- (IBAction)toggleSharePanel:(id)sender
{
	if ([sharePanel isShown])
		[sharePanel close];
	else
		[sharePanel showRelativeToView:shareButton focusingJoin:NO];
}


- (void)showSharePanel
{
	[self layoutShareButton];
	[sharePanel showRelativeToView:shareButton focusingJoin:NO];
}


- (void)showJoinField
{
	[sharePanel showRelativeToView:shareButton focusingJoin:YES];
}


- (void)renameObject:(SWObject *)object
{
	[objectsPanel showRelativeToView:objectsButton];
	[objectsPanel beginRenamingObject:object];
}


- (void)endCrumbField
{
	if (!crumbField)
		return;
	[crumbField setDelegate:nil];
	[crumbField removeFromSuperview];
	[crumbField release];
	crumbField = nil;
}


- (void)beginRenamingBox
{
	SWLayer *here = [layers lastObject];
	SWPortal *portal = [here portal];
	NSView *crumb = [[crumbs arrangedSubviews] lastObject];
	if (!portal || editingObject || crumbField || !crumb || !window)
		return;
	crumbField = [[NSTextField alloc] initWithFrame:NSInsetRect([crumb frame], -4, -2)];
	[crumbField setStringValue:[portal name] ? [portal name] : @""];
	[crumbField setFont:[NSFont systemFontOfSize:12 weight:NSFontWeightSemibold]];
	[crumbField setFocusRingType:NSFocusRingTypeNone];
	[crumbField setBezelStyle:NSTextFieldRoundedBezel];
	[[crumbField cell] setScrollable:YES];
	[crumbField setDelegate:self];
	[[crumbField widthAnchor] constraintGreaterThanOrEqualToConstant:MAX(120, NSWidth([crumb frame]) + 24)].active = YES;
	[crumb setHidden:YES];
	[crumbs addArrangedSubview:crumbField];
	cancelledCrumbRename = NO;
	[self layoutCrumbs];
	[window makeFirstResponder:crumbField];
	[[crumbField currentEditor] selectAll:nil];
}


- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector
{
	if (control == crumbField && commandSelector == @selector(cancelOperation:))
	{
		cancelledCrumbRename = YES;
		[window makeFirstResponder:[document paintView]];
		return YES;
	}
	return NO;
}


- (void)controlTextDidEndEditing:(NSNotification *)note
{
	if ([note object] != crumbField)
		return;
	NSString *name = [[[crumbField stringValue] copy] autorelease];
	BOOL cancelled = cancelledCrumbRename;
	SWPortal *portal = [[layers lastObject] portal];
	SWDocument *doc = document;
	// Renaming redoes the crumbs, which removes this field: not from inside its own notification
	dispatch_async(dispatch_get_main_queue(), ^{
		if (!doc || ![self isKindOfClass:[SWCanvasChrome class]])
			return;
		if (!cancelled && portal)
			[doc renamePortal:portal to:name];
		else
			[self setPath:layers];
		if ([window firstResponder] == window || [window firstResponder] == nil)
			[window makeFirstResponder:[doc paintView]];
	});
}


- (void)crumbClicked:(NSButton *)sender
{
	NSUInteger index = [sender tag];
	if (index + 1 < [layers count])
		[document jumpToLayer:[layers objectAtIndex:index]];
}


- (void)zoomClicked:(id)sender
{
	[document actualSize:sender];
}


- (void)layoutToast
{
	if (!window)
		return;
	NSSize s = [toastLabel fittingSize];
	NSRect cb = [[window contentView] bounds];
	CGFloat maxW = MAX(40, NSWidth(cb) - 2 * kSWEdgeInset);
	CGFloat w = MIN(ceil(s.width) + 28, maxW);
	[toast setFrame:NSMakeRect(round(NSMidX(cb) - w / 2), kSWEdgeInset, w, kSWToastHeight)];
	[toastLabel setFrame:NSMakeRect(14, round((kSWToastHeight - s.height) / 2), MAX(0, w - 28), ceil(s.height))];
}


- (void)updateToastPill
{
	NSString *text = toastText ? toastText : hintText;
	if (text)
	{
		[toastLabel setStringValue:text];
		[self layoutToast];
		[toast setHidden:NO];
		[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
			[context setDuration:0.18];
			[[toast animator] setAlphaValue:1];
		} completionHandler:nil];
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
	NSString *copy = [text copy];
	[toastText release];
	toastText = copy;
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
	NSString *copy = [text copy];
	[hintText release];
	hintText = copy;
	[self updateToastPill];
}

@end
