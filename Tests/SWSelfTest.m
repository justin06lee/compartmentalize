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

// An end-to-end self test, compiled only into the `make selftest` build.
// It drives a real document window with synthetic events (sent straight to
// the window, so the user's own pointer is never touched), checks the
// results, and saves screenshots of each stage to $SELFTEST_OUT.

#import <Cocoa/Cocoa.h>
#import "SWDocument.h"
#import "SWPaintView.h"
#import "SWLayer.h"
#import "SWImageDataSource.h"
#import "SWToolboxController.h"
#import "SWCanvasChrome.h"
#import "SWNotchView.h"
#import "SWIcons.h"
#import <objc/runtime.h>
#import "SWToolList.h"
#import "SWToolbox.h"
#import "SWShareSession.h"
#import "SWSharePanel.h"
#import "SWBoardSync.h"
#import "SWAccount.h"
#import "SWCloudLink.h"
#import "SWMacLink.h"
#import <CoreImage/CoreImage.h>
#import "SWLinkPanel.h"
#import "SWObject.h"
#import "SWObjectSelection.h"
#import "SWSelectionTool.h"
#import "SWObjectUses.h"
#import "SWObjectsPanel.h"

// Private to the panel: opening a board in a window, waiting for a session
@interface SWSharePanel (SelfTest)
+ (SWDocument *)documentForBoard:(NSData *)board named:(NSString *)name session:(SWShareSession *)s;
+ (void)follow:(SWShareSession *)session completion:(void (^)(NSString *))done;
@end

@interface SWSwatchGrid : NSView
- (id)initWithColors:(NSArray *)c current:(NSColor *)cur target:(id)t action:(SEL)a;
@end

@interface SWSelfTest : NSObject
{
	NSMutableArray *steps;
	NSString *outDir;
	NSInteger failures;
	NSInteger shot;
	NSMutableArray *samples;
	NSArray *lastShapes;
	NSTimer *sampler;
	CFTimeInterval waitStart;
@public
	BOOL zoomsOnDoubleClick;
	NSRect frameBeforeZoom;
}
@end

static SWSelfTest *gSelfTest;

// The test window is never focused (the test mustn't take focus from you),
// so it stands in for a focused window; the unfocused case is tested apart
static BOOL gPretendFocused = YES;
static IMP gRealWindowIsFocused;
static BOOL SWTestWindowIsFocused(id self, SEL _cmd)
{
	return gPretendFocused ? YES : ((BOOL (*)(id, SEL))gRealWindowIsFocused)(self, _cmd);
}
static IMP gRealAcceptsFirstMouse;
static BOOL SWTestAcceptsFirstMouse(id self, SEL _cmd, NSEvent *e)
{
	// A focused window never asks; standing in for one, take every click
	return gPretendFocused ? YES : ((BOOL (*)(id, SEL, NSEvent *))gRealAcceptsFirstMouse)(self, _cmd, e);
}

@implementation SWSelfTest

- (void)dealloc
{
	[sampler invalidate];
	sampler = nil;
	[outDir release];
	[steps release];
	[samples release];
	[lastShapes release];
	[super dealloc];
}

+ (void)load
{
	// make linkcheck (ios/): this copy only stands in for the Mac a simulated
	// phone is linked to. The boards in a folder, a given code, loopback only,
	// and the port it listens on written beside them
	NSDictionary *env = [[NSProcessInfo processInfo] environment];
	NSString *serve = [env objectForKey:@"LINKTEST_SERVE"];
	if ([serve length])
	{
		[SWMacLink setKeepsNothing:YES];
		[SWLinkHost setStaysQuiet:YES];
		[SWShareSession setSkipsPortMapping:YES];
		[SWShareSession setPreferredPort:0];
		[SWShareSession setInvitesStayHere:YES];
		[SWLinkHost setLingerTime:3];
		[[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil
													  usingBlock:^(NSNotification *n) {
			[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
			NSData *secret = nil;
			[SWMacLink parseLink:[env objectForKey:@"LINKTEST_LINK"] secret:&secret name:NULL];
			[SWMacLink storeData:secret for:@"mac"];
		}];
		[[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:nil
													  usingBlock:^(NSNotification *n) {
			NSMutableArray *urls = [NSMutableArray array];
			NSString *dir = [serve stringByAppendingPathComponent:@"boards"];
			for (NSString *name in [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)])
				if ([[name pathExtension] isEqualToString:@"compartment"])
					[urls addObject:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]]];
			SWLinkHost *host = [SWLinkHost shared];
			[host setTestBoards:urls];
			[host turnOn];
			__block id token = [[NSNotificationCenter defaultCenter] addObserverForName:SWLinkHostDidChangeNotification object:host queue:nil
																			 usingBlock:^(NSNotification *note) {
				if (![host port])
					return;
				[[NSString stringWithFormat:@"%u", (unsigned)[host port]] writeToFile:[serve stringByAppendingPathComponent:@"port"]
																			atomically:YES encoding:NSUTF8StringEncoding error:NULL];
				printf("serving %lu board(s) to a linked phone on port %u\n", (unsigned long)[urls count], (unsigned)[host port]);
				fflush(stdout);
				[[NSNotificationCenter defaultCenter] removeObserver:token];
			}];
			// What the Mac sees, as it changes, for whoever reads mac.log after a failure
			__block NSString *last = nil;
			[NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
				NSMutableString *now = [NSMutableString stringWithFormat:@"phones %lu", (unsigned long)[[host phoneNames] count]];
				for (SWDocument *doc in [[NSDocumentController sharedDocumentController] documents])
				{
					SWShareSession *s = [doc shareSession];
					[now appendFormat:@" · %@: %@, %lu on it, %lu changes from the phone%@", [doc displayName],
						(!s ? @"not shared" : [s state] == SWShareEnded ? @"sharing ended" : [s inviteLink] ? @"shared" : @"starting to share"),
						(unsigned long)[[s people] count], (unsigned long)[s changesFromOthers], [doc isDocumentEdited] ? @", unsaved" : @""];
				}
				if (![now isEqualToString:last])
				{
					printf("%s\n", [now UTF8String]);
					fflush(stdout);
					[last release];
					last = [now copy];
				}
			}];
		}];
		return;
	}
	if (![[[NSProcessInfo processInfo] environment] objectForKey:@"SELFTEST_OUT"])
		return;
	// Never the real app's keychain: the phone link keeps its secrets in memory here
	[SWMacLink setKeepsNothing:YES];
	[SWLinkHost setStaysQuiet:YES];
	// Stay out of the user's way: no Dock icon, no stolen focus
	[[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillFinishLaunchingNotification
													  object:nil
													   queue:nil
												  usingBlock:^(NSNotification *n) {
		[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
	}];
	[[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationDidFinishLaunchingNotification
													  object:nil
													   queue:nil
												  usingBlock:^(NSNotification *n) {
		Method m = class_getInstanceMethod([SWPaintView class], @selector(windowIsFocused));
		gRealWindowIsFocused = method_setImplementation(m, (IMP)SWTestWindowIsFocused);
		Method fm = class_getInstanceMethod([SWPaintView class], @selector(acceptsFirstMouse:));
		gRealAcceptsFirstMouse = method_setImplementation(fm, (IMP)SWTestAcceptsFirstMouse);
		gSelfTest = [[SWSelfTest alloc] init];
		[gSelfTest performSelector:@selector(start) withObject:nil afterDelay:1.0];
	}];
}

- (SWDocument *)doc
{
	return [[[NSDocumentController sharedDocumentController] documents] lastObject];
}

- (SWPaintView *)view
{
	return [[self doc] paintView];
}

- (NSWindow *)window
{
	return [[self view] window];
}

- (void)check:(BOOL)ok what:(NSString *)what
{
	printf("%s %s\n", ok ? "  ok  " : "  FAIL", [what UTF8String]);
	fflush(stdout);
	if (!ok)
		failures++;
}

- (void)snap:(NSString *)name
{
	[self snap:name of:[self window]];
}

- (void)snap:(NSString *)name of:(NSWindow *)window
{
	NSView *content = [window contentView];
	NSBitmapImageRep *rep = [content bitmapImageRepForCachingDisplayInRect:[content bounds]];
	[content cacheDisplayInRect:[content bounds] toBitmapImageRep:rep];
	NSString *path = [outDir stringByAppendingPathComponent:
					  [NSString stringWithFormat:@"%02ld-%@.png", (long)++shot, name]];
	[[rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]] writeToFile:path atomically:YES];
	printf("  shot %s\n", [path UTF8String]);
	fflush(stdout);
}

- (void)snapView:(NSView *)v name:(NSString *)name
{
	NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:[v bounds]];
	[v cacheDisplayInRect:[v bounds] toBitmapImageRep:rep];
	NSString *path = [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%02ld-%@.png", (long)++shot, name]];
	[[rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]] writeToFile:path atomically:YES];
	printf("  shot %s\n", [path UTF8String]);
	fflush(stdout);
}

#pragma mark Synthetic input

- (NSPoint)windowPoint:(NSPoint)viewPoint
{
	return [[self view] convertPoint:viewPoint toView:nil];
}

- (void)mouse:(NSEventType)type at:(NSPoint)viewPoint flags:(NSEventModifierFlags)flags
{
	NSEvent *e = [NSEvent mouseEventWithType:type
									location:[self windowPoint:viewPoint]
							   modifierFlags:flags
								   timestamp:[[NSProcessInfo processInfo] systemUptime]
								windowNumber:[[self window] windowNumber]
									 context:nil
								 eventNumber:0
								  clickCount:1
									pressure:1.0];
	[[self window] sendEvent:e];
}

// Real input arrives through the event loop, which closes undo groups at the
// end of each event; synthetic events skip that, so push one through it
- (void)finishEventCycle
{
	NSEvent *nudge = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
									   timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
	[NSApp postEvent:nudge atStart:NO];
}

- (void)click:(NSPoint)p flags:(NSEventModifierFlags)flags
{
	[self mouse:NSEventTypeLeftMouseDown at:p flags:flags];
	[self mouse:NSEventTypeLeftMouseUp at:p flags:flags];
	[self finishEventCycle];
}

- (void)drag:(NSArray *)points flags:(NSEventModifierFlags)flags
{
	NSPoint first = [[points objectAtIndex:0] pointValue];
	[self mouse:NSEventTypeLeftMouseDown at:first flags:flags];
	NSPoint last = first;
	for (NSValue *v in points)
	{
		NSPoint p = [v pointValue];
		// Fill in long segments the way a real mouse would report them
		NSInteger n = MAX(1, (NSInteger)(hypot(p.x - last.x, p.y - last.y) / 6));
		for (NSInteger i = 1; i <= n; i++)
			[self mouse:NSEventTypeLeftMouseDragged
					 at:NSMakePoint(last.x + (p.x - last.x) * i / n, last.y + (p.y - last.y) * i / n)
				  flags:flags];
		last = p;
	}
	[self mouse:NSEventTypeLeftMouseUp at:last flags:flags];
	[self finishEventCycle];
}

- (void)rightDrag:(NSArray *)points
{
	NSPoint first = [[points objectAtIndex:0] pointValue];
	[self mouse:NSEventTypeRightMouseDown at:first flags:0];
	NSPoint last = first;
	for (NSValue *v in points)
	{
		NSPoint p = [v pointValue];
		NSInteger n = MAX(1, (NSInteger)(hypot(p.x - last.x, p.y - last.y) / 6));
		for (NSInteger i = 1; i <= n; i++)
			[self mouse:NSEventTypeRightMouseDragged
					 at:NSMakePoint(last.x + (p.x - last.x) * i / n, last.y + (p.y - last.y) * i / n)
				  flags:0];
		last = p;
	}
	[self mouse:NSEventTypeRightMouseUp at:last flags:0];
	[self finishEventCycle];
}

// Move with the button already down (pressed earlier with mouse:at:), then let go
- (void)continueDrag:(NSArray *)points from:(NSPoint)start
{
	NSPoint last = start;
	for (NSValue *v in points)
	{
		NSPoint p = [v pointValue];
		NSInteger n = MAX(1, (NSInteger)(hypot(p.x - last.x, p.y - last.y) / 6));
		for (NSInteger i = 1; i <= n; i++)
			[self mouse:NSEventTypeLeftMouseDragged
					 at:NSMakePoint(last.x + (p.x - last.x) * i / n, last.y + (p.y - last.y) * i / n)
				  flags:0];
		last = p;
	}
	[self mouse:NSEventTypeLeftMouseUp at:last flags:0];
	[self finishEventCycle];
}

// Every icon, big, on a sheet, for looking at
- (void)iconSheet:(NSArray *)names name:(NSString *)name dark:(BOOL)dark
{
	CGFloat cell = 56, icon = 32;
	NSInteger cols = 8, rows = ([names count] + cols - 1) / cols;
	NSSize size = NSMakeSize(cols * cell, rows * cell);
	NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size.width * 2 pixelsHigh:size.height * 2
		bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:32] autorelease];
	[rep setSize:size];
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
	[(dark ? [NSColor blackColor] : [NSColor whiteColor]) setFill];
	NSRectFill(NSMakeRect(0, 0, size.width, size.height));
	for (NSUInteger i = 0; i < [names count]; i++)
	{
		NSImage *img = SWIcon([names objectAtIndex:i], icon);
		NSImage *tinted = [NSImage imageWithSize:NSMakeSize(icon, icon) flipped:NO drawingHandler:^BOOL(NSRect r) {
			[img drawInRect:r];
			[(dark ? [NSColor whiteColor] : [NSColor blackColor]) set];
			NSRectFillUsingOperation(r, NSCompositingOperationSourceAtop);
			return YES;
		}];
		NSInteger c = i % cols, r = i / cols;
		[tinted drawInRect:NSMakeRect(c * cell + (cell - icon) / 2, size.height - (r + 1) * cell + (cell - icon) / 2, icon, icon)];
	}
	[NSGraphicsContext restoreGraphicsState];
	NSString *path = [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%02ld-%@.png", (long)++shot, name]];
	[[rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]] writeToFile:path atomically:YES];
	printf("  shot %s\n", [path UTF8String]);
	fflush(stdout);
}

- (void)key:(NSString *)chars code:(unsigned short)code down:(BOOL)down
{
	NSEvent *e = [NSEvent keyEventWithType:(down ? NSEventTypeKeyDown : NSEventTypeKeyUp)
								  location:NSZeroPoint
							 modifierFlags:0
								 timestamp:[[NSProcessInfo processInfo] systemUptime]
							  windowNumber:[[self window] windowNumber]
								   context:nil
								characters:chars
			   charactersIgnoringModifiers:chars
								 isARepeat:NO
								   keyCode:code];
	[[self window] sendEvent:e];
}

// A wobbly hand-drawn closed quadrilateral
- (NSArray *)handBoxFrom:(NSPoint)a to:(NSPoint)b
{
	NSMutableArray *pts = [NSMutableArray array];
	NSPoint corners[5] = { a, NSMakePoint(b.x + 4, a.y - 3), NSMakePoint(b.x + 9, b.y + 2), NSMakePoint(a.x - 2, b.y), a };
	for (int c = 0; c < 4; c++)
	{
		NSPoint p = corners[c], q = corners[c + 1];
		for (int i = 0; i <= 12; i++)
		{
			CGFloat t = i / 12.0;
			CGFloat wobble = sin(t * M_PI * 2 + c) * 2.5;
			CGFloat dx = q.x - p.x, dy = q.y - p.y, len = hypot(dx, dy);
			[pts addObject:[NSValue valueWithPoint:NSMakePoint(p.x + dx * t - dy / len * wobble,
															   p.y + dy * t + dx / len * wobble)]];
		}
	}
	return pts;
}

- (NSArray *)scribbleAt:(NSPoint)o width:(CGFloat)w
{
	NSMutableArray *pts = [NSMutableArray array];
	for (int i = 0; i <= 40; i++)
	{
		CGFloat t = i / 40.0;
		[pts addObject:[NSValue valueWithPoint:NSMakePoint(o.x + w * t, o.y + sin(t * 18) * 9 + (i % 7 == 0 ? 3 : 0))]];
	}
	return pts;
}

- (NSUInteger)darkPixelsInViewRect:(NSRect)r
{
	return [self darkPixelsInViewRect:r layer:-1];
}

// Ink on one layer (-1: the active one); clear pixels on a layer aren't ink
- (NSUInteger)darkPixelsInViewRect:(NSRect)r layer:(NSInteger)index
{
	SWImageDataSource *ds = [[[self view] canvasLayer] dataSource];
	NSBitmapImageRep *img = (index < 0) ? [ds mainImage] : [[[ds paintLayers] objectAtIndex:index] bitmap];
	NSRect world = NSMakeRect([[self view] visibleWorldRect].origin.x + r.origin.x / [[self view] scaleFactor],
							  [[self view] visibleWorldRect].origin.y + r.origin.y / [[self view] scaleFactor],
							  r.size.width / [[self view] scaleFactor], r.size.height / [[self view] scaleFactor]);
	NSUInteger count = 0;
	NSInteger h = [img pixelsHigh];
	for (NSInteger y = (NSInteger)NSMinY(world); y < NSMaxY(world); y++)
		for (NSInteger x = (NSInteger)NSMinX(world); x < NSMaxX(world); x++)
		{
			NSInteger ix = x - (NSInteger)[ds origin].x, iy = y - (NSInteger)[ds origin].y;
			if (ix < 0 || iy < 0 || ix >= [img pixelsWide] || iy >= h)
				continue;
			unsigned char *px = [img bitmapData] + (h - 1 - iy) * [img bytesPerRow] + ix * 4;
			if (px[0] < 128 && px[1] < 128 && px[2] < 128 && px[3] > 128)
				count++;
		}
	return count;
}

// What's actually on screen: render the paint view (tiles, canvas colour and
// all) and count the dark pixels in a rect of it
- (NSUInteger)renderedDarkPixelsInViewRect:(NSRect)r
{
	SWPaintView *v = [self view];
	NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:[v bounds]];
	[v cacheDisplayInRect:[v bounds] toBitmapImageRep:rep];
	CGFloat scale = [rep pixelsWide] / NSWidth([v bounds]);
	NSUInteger count = 0;
	for (NSInteger y = (NSInteger)NSMinY(r); y < NSMaxY(r); y++)
		for (NSInteger x = (NSInteger)NSMinX(r); x < NSMaxX(r); x++)
		{
			NSColor *c = [[rep colorAtX:(NSInteger)(x * scale) y:(NSInteger)(y * scale)]
						  colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
			if (c && [c redComponent] < 0.5 && [c greenComponent] < 0.5 && [c blueComponent] < 0.5)
				count++;
		}
	return count;
}

- (BOOL)color:(NSColor *)a is:(NSColor *)b
{
	a = [a colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	b = [b colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	return a && b && fabs([a redComponent] - [b redComponent]) < 0.02 && fabs([a greenComponent] - [b greenComponent]) < 0.02
		&& fabs([a blueComponent] - [b blueComponent]) < 0.02;
}

- (SWCanvasChrome *)chrome
{
	return [[self doc] valueForKey:@"chrome"];
}

- (NSEvent *)windowEvent:(NSEventType)type at:(NSPoint)windowPoint clicks:(NSInteger)clicks
{
	return [NSEvent mouseEventWithType:type location:windowPoint modifierFlags:0
							 timestamp:[[NSProcessInfo processInfo] systemUptime]
						  windowNumber:[[self window] windowNumber] context:nil eventNumber:0 clickCount:clicks pressure:1.0];
}

- (void)windowMouse:(NSEventType)type at:(NSPoint)windowPoint clicks:(NSInteger)clicks
{
	[[self window] sendEvent:[self windowEvent:type at:windowPoint clicks:clicks]];
}

- (void)windowMouse:(NSEventType)type at:(NSPoint)windowPoint
{
	[self windowMouse:type at:windowPoint clicks:1];
}

// The middle of the notch, in window coordinates
- (NSPoint)notchPoint
{
	NSView *notch = [[self chrome] toolbar];
	NSRect b = [notch bounds];
	return [notch convertPoint:NSMakePoint(NSMidX(b), NSMidY(b)) toView:nil];
}

// Record the notch's shape every frame while it moves
- (void)startSampling
{
	[samples release];
	samples = [[NSMutableArray alloc] init];
	[sampler invalidate];
	sampler = [NSTimer timerWithTimeInterval:1.0 / 60.0 target:self selector:@selector(sample:) userInfo:nil repeats:YES];
	[[NSRunLoop currentRunLoop] addTimer:sampler forMode:NSRunLoopCommonModes];
}

- (void)sample:(NSTimer *)timer
{
	SWNotchView *notch = [[self chrome] toolbar];
	NSRect f = [notch frame];
	// Width, height, and the shoulders/corners packed alongside
	[samples addObject:[NSValue valueWithRect:f]];
	[samples addObject:[NSValue valueWithPoint:NSMakePoint([notch flare], [notch bottomRadius])]];
}

- (NSArray *)stopSampling
{
	[sampler invalidate];
	sampler = nil;
	NSMutableArray *frames = [NSMutableArray array];
	NSRect last = NSZeroRect;
	for (NSUInteger i = 0; i + 1 < [samples count]; i += 2)
	{
		NSRect f = [[samples objectAtIndex:i] rectValue];
		if (NSEqualRects(f, last) && [frames count] > 0)
			continue;	// still
		last = f;
		[frames addObject:[samples objectAtIndex:i]];
		[frames addObject:[samples objectAtIndex:i + 1]];
	}
	// Just the frames for the caller; the shape details stay for the filmstrip
	[lastShapes release];
	lastShapes = [frames retain];
	NSMutableArray *rects = [NSMutableArray array];
	for (NSUInteger i = 0; i < [frames count]; i += 2)
		[rects addObject:[frames objectAtIndex:i]];
	return rects;
}

// Every few frames of the notch's shape, one under another
- (void)filmstrip:(NSArray *)frames name:(NSString *)name
{
	NSUInteger n = [lastShapes count] / 2, step = MAX(1, n / 14);
	CGFloat maxW = 0;
	for (NSValue *v in frames) maxW = MAX(maxW, NSWidth([v rectValue]));
	NSUInteger rows = (n + step - 1) / step;
	NSSize size = NSMakeSize(maxW + 40, rows * 64 + 10);
	NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:size.width * 2 pixelsHigh:size.height * 2
		bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:32] autorelease];
	[rep setSize:size];
	NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:ctx];
	[[NSColor colorWithCalibratedWhite:0.12 alpha:1] setFill];
	NSRectFill(NSMakeRect(0, 0, size.width, size.height));
	SWNotchView *notch = [[[SWNotchView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10) capsule:NO] autorelease];
	for (NSUInteger r = 0; r < rows; r++)
	{
		NSUInteger i = MIN(n - 1, r * step);
		if (r == rows - 1) i = n - 1;
		NSRect f = [[lastShapes objectAtIndex:i * 2] rectValue];
		NSPoint shape = [[lastShapes objectAtIndex:i * 2 + 1] pointValue];
		[notch setFrame:NSMakeRect(0, 0, NSWidth(f), NSHeight(f))];
		[notch setFlare:shape.x bottomRadius:shape.y];
		CGFloat top = size.height - 6 - r * 64;
		[[NSColor colorWithCalibratedWhite:0.3 alpha:1] setFill];
		NSRectFill(NSMakeRect(0, top, size.width, 1));
		CGContextRef cg = [ctx CGContext];
		CGContextSaveGState(cg);
		CGContextTranslateCTM(cg, round((size.width - NSWidth(f)) / 2), top - NSHeight(f));
		CAShapeLayer *fillLayer = [[[notch layer] sublayers] objectAtIndex:0];
		[fillLayer setFillColor:[[NSColor whiteColor] CGColor]];
		[fillLayer renderInContext:cg];
		CGContextRestoreGState(cg);
	}
	[NSGraphicsContext restoreGraphicsState];
	NSString *path = [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%02ld-%@.png", (long)++shot, name]];
	[[rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]] writeToFile:path atomically:YES];
	printf("  shot %s\n", [path UTF8String]);
	fflush(stdout);
}

#pragma mark Shared boards

// A pixel as the board means it: untouched Background is 0 (each Mac shows its own paper)
static uint32_t SWBoardPixel(SWImageDataSource *ds, SWPaintLayer *l, NSInteger wx, NSInteger wy)
{
	NSRect f = [ds worldFrame];
	NSInteger x = wx - (NSInteger)f.origin.x, y = wy - (NSInteger)f.origin.y;
	NSBitmapImageRep *rep = [l bitmap];
	if (x < 0 || y < 0 || x >= [rep pixelsWide] || y >= [rep pixelsHigh])
		return 0;
	uint32_t v = *(uint32_t *)([rep bitmapData] + ([rep pixelsHigh] - 1 - y) * [rep bytesPerRow] + x * 4);
	if ([[ds paintLayers] indexOfObjectIdenticalTo:l] == 0 && v == [ds canvasPixel])
		return 0;
	return v;
}

// nil if two copies of a canvas (and the canvases in its boxes) are the same board
- (NSString *)differenceBetween:(SWLayer *)a and:(SWLayer *)b
{
	SWImageDataSource *da = [a dataSource], *db = [b dataSource];
	if ([da canvasPixel] != [db canvasPixel])
		return @"canvas colour";
	if ([da layerCount] != [db layerCount])
		return [NSString stringWithFormat:@"layer count %lu vs %lu", (unsigned long)[da layerCount], (unsigned long)[db layerCount]];
	NSRect u = NSUnionRect([da worldFrame], [db worldFrame]);
	for (NSUInteger i = 0; i < [da layerCount]; i++)
	{
		SWPaintLayer *la = [[da paintLayers] objectAtIndex:i], *lb = [[db paintLayers] objectAtIndex:i];
		if (![[la uid] isEqualToString:[lb uid]])
			return [NSString stringWithFormat:@"layer %lu is %@ vs %@", (unsigned long)i, [la uid], [lb uid]];
		if ([la visible] != [lb visible] || ![[la name] isEqualToString:[lb name]])
			return [NSString stringWithFormat:@"layer %@'s name or visibility", [la name]];
		NSUInteger diffs = 0;
		for (NSInteger y = (NSInteger)NSMinY(u); y < (NSInteger)NSMaxY(u); y++)
			for (NSInteger x = (NSInteger)NSMinX(u); x < (NSInteger)NSMaxX(u); x++)
				if (SWBoardPixel(da, la, x, y) != SWBoardPixel(db, lb, x, y))
					diffs++;
		if (diffs)
			return [NSString stringWithFormat:@"%lu pixels differ on %@", (unsigned long)diffs, [la name]];
	}
	if ([[a portals] count] != [[b portals] count])
		return [NSString stringWithFormat:@"%lu boxes vs %lu", (unsigned long)[[a portals] count], (unsigned long)[[b portals] count]];
	for (SWPortal *p in [a portals])
	{
		SWPortal *q = [b portalWithUID:[p uid]];
		if (!q)
			return [NSString stringWithFormat:@"box %@ missing", [p name]];
		if (!NSEqualRects([p bounds], [q bounds]))
			return [NSString stringWithFormat:@"box %@ moved", [p name]];
		if ([p child] && [q child])
		{
			NSString *inside = [self differenceBetween:[p child] and:[q child]];
			if (inside)
				return [NSString stringWithFormat:@"inside %@: %@", [p name], inside];
		}
	}
	return nil;
}

// Paint a rectangle straight into a document's active layer (undoably, as a tool does)
- (void)paintRect:(NSRect)world color:(NSColor *)color inDocument:(SWDocument *)d
{
	SWImageDataSource *ds = [d dataSource];
	[ds ensureCoversWorldRect:world];
	[d handleUndoWithImageData:nil frame:NSZeroRect];
	NSBitmapImageRep *rep = [ds mainImage];
	NSRect f = [ds worldFrame];
	SWLockFocus(rep);
	[color setFill];
	// Stored pre-flipped, so drawing coordinates are image coordinates
	NSRect r = NSMakeRect(NSMinX(world) - NSMinX(f), NSMinY(world) - NSMinY(f), NSWidth(world), NSHeight(world));
	NSRectFillUsingOperation(r, NSCompositingOperationCopy);
	SWUnlockFocus(rep);
	[[d paintView] setNeedsDisplay:YES];
}

- (void)snapPopover:(NSString *)name of:(SWDocument *)d
{
	NSPopover *pop = [[[d valueForKey:@"chrome"] valueForKey:@"sharePanel"] valueForKey:@"popover"];
	NSView *v = [[pop contentViewController] view];
	[self check:[pop isShown] what:[NSString stringWithFormat:@"the people popover opens (%@)", name]];
	NSView *frame = [[[v window] contentView] superview] ? [[[v window] contentView] superview] : v;
	[self snapView:frame name:name];
}

- (void)testSharingAfter:(SWDocument *)hostDoc
{
	__block SWSelfTest *t = self;
	__block SWDocument *guestDoc = nil;
	__block NSString *joinProblem = nil;
	__block BOOL joinDone = NO;
	__block NSString *badProblem = nil;
	__block BOOL badDone = NO;
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];

	[self then:0.1 do:^{
		// Invites survive a round trip, and junk isn't one
		NSData *secret = [[SWShareConnection newSecret] autorelease];
		NSArray *ends = [NSArray arrayWithObjects:@[@"192.168.1.20", @47817], @[@"73.12.4.200", @50123], @[@"2001:db8::7", @47817], nil];
		NSString *invite = [SWShareSession inviteForSecret:secret endpoints:ends];
		NSData *s2 = nil;
		NSArray *e2 = nil;
		BOOL parsed = [SWShareSession parseInvite:[NSString stringWithFormat:@"join me: %@.", invite] secret:&s2 endpoints:&e2];
		[t check:parsed && [s2 isEqualToData:secret] && [e2 isEqualToArray:ends] what:@"an invite link carries the secret and every address"];
		[t check:![SWShareSession parseInvite:@"compartment://join/hello" secret:NULL endpoints:NULL] &&
					![SWShareSession parseInvite:@"https://example.com" secret:NULL endpoints:NULL]
			 what:@"text that isn't an invite is refused"];

		[SWShareSession setSkipsPortMapping:YES];
		[SWShareSession setPreferredPort:0];	// never the real app's port
		[[hostDoc valueForKey:@"chrome"] showSharePanel];
	}];
	[self then:0.6 do:^{
		[t snapPopover:@"share-panel-idle" of:hostDoc];
		[hostDoc startSharing:nil];
	}];
	[self waitUntil:^BOOL{ return [[hostDoc shareSession] state] == SWShareLive && [[hostDoc shareSession] inviteLink]; } timeout:5];
	[self then:0.3 do:^{
		SWShareSession *host = [hostDoc shareSession];
		[t check:[host isHost] && [host state] == SWShareLive what:@"sharing a board opens it to others"];
		[t snap:@"share-hosting" of:[[hostDoc paintView] window]];
		NSData *secret = nil;
		NSArray *ends = nil;
		[t check:[SWShareSession parseInvite:[host inviteLink] secret:&secret endpoints:&ends] what:@"the host's invite link parses"];
		NSNumber *port = [[ends objectAtIndex:0] objectAtIndex:1];

		// The wrong secret gets nowhere
		NSMutableData *wrong = [[secret mutableCopy] autorelease];
		((unsigned char *)[wrong mutableBytes])[0] ^= 0xFF;
		[SWSharePanel joinInvite:[SWShareSession inviteForSecret:wrong endpoints:@[@[@"127.0.0.1", port]]] completion:^(NSString *problem) {
			badProblem = [problem copy];
			badDone = YES;
		}];
		// The right one, over loopback (no Local Network prompt in a test)
		[SWSharePanel joinInvite:[SWShareSession inviteForSecret:secret endpoints:@[@[@"127.0.0.1", port]]] completion:^(NSString *problem) {
			joinProblem = [problem copy];
			joinDone = YES;
		}];
	}];
	[self waitUntil:^BOOL{ return joinDone && badDone; } timeout:15];
	[self then:0.5 do:^{
		[t check:badDone && badProblem != nil what:[NSString stringWithFormat:@"a wrong invite secret is turned away (%@)", badProblem]];
		[t check:joinDone && joinProblem == nil what:[NSString stringWithFormat:@"joining over the network works%@",
													   joinProblem ? [@": " stringByAppendingString:joinProblem] : @""]];
		for (SWDocument *d in [[NSDocumentController sharedDocumentController] documents])
			if (d != hostDoc && [d shareSession] && ![[d shareSession] isHost])
				guestDoc = d;
		[t check:guestDoc != nil && [t doc] == guestDoc what:@"the board opens in a window of its own"];
		NSString *diff = [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"the guest gets the whole board, boxes and all%@", diff ? [@": " stringByAppendingString:diff] : @""]];
		[t check:[[[hostDoc shareSession] people] count] == 2 what:@"the host sees two people on the board"];
		[t snap:@"share-guest-joined"];
		[[hostDoc valueForKey:@"chrome"] showSharePanel];
	}];
	[self then:0.6 do:^{
		[t snapPopover:@"share-panel-hosting" of:hostDoc];
		[[[hostDoc valueForKey:@"chrome"] valueForKey:@"sharePanel"] close];
		[[guestDoc valueForKey:@"chrome"] showSharePanel];
	}];
	[self then:0.6 do:^{
		[t snapPopover:@"share-panel-guest" of:guestDoc];
		[[[guestDoc valueForKey:@"chrome"] valueForKey:@"sharePanel"] close];
	}];

	// The guest draws with the brush: it shows up for the host
	[self then:0.2 do:^{
		[[guestDoc paintView] setViewState:[[hostDoc paintView] viewState]];
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:6];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(700, 120)],
				 [NSValue valueWithPoint:NSMakePoint(820, 160)], [NSValue valueWithPoint:NSMakePoint(900, 120)], nil] flags:0];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]] == nil; } timeout:5];
	[self then:0.2 do:^{
		NSString *diff = [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"a guest's brush stroke reaches the host%@", diff ? [@": " stringByAppendingString:diff] : @""]];
	}];

	// The host adds a layer and paints on it
	[self then:0.1 do:^{
		[hostDoc newLayer:nil];
		[t finishEventCycle];
	}];
	[self then:0.1 do:^{
		[t paintRect:NSMakeRect(40, 40, 60, 30) color:[NSColor systemRedColor] inDocument:hostDoc];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]] == nil; } timeout:5];
	[self then:0.2 do:^{
		NSString *diff = [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]];
		[t check:diff == nil && [[[guestDoc rootLayer] dataSource] layerCount] == [[[hostDoc rootLayer] dataSource] layerCount]
			 what:[NSString stringWithFormat:@"a new layer and what's on it reach the guest%@", diff ? [@": " stringByAppendingString:diff] : @""]];
	}];

	// Both paint the same spot at once: every copy ends up the same
	[self then:0.1 do:^{
		[[[guestDoc rootLayer] dataSource] setActiveLayerIndex:0];
		[[[hostDoc rootLayer] dataSource] setActiveLayerIndex:0];
		[t paintRect:NSMakeRect(300, 60, 50, 50) color:[NSColor systemBlueColor] inDocument:hostDoc];
		[t paintRect:NSMakeRect(320, 80, 50, 50) color:[NSColor systemGreenColor] inDocument:guestDoc];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]] == nil; } timeout:6];
	[self then:0.4 do:^{
		NSString *diff = [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"painting the same pixels at once still converges%@", diff ? [@": " stringByAppendingString:diff] : @""]];
	}];

	// Undo only takes back your own stroke, not one that came in after it
	__block uint32_t hostMark = 0;
	[self then:0.1 do:^{
		[t paintRect:NSMakeRect(500, 60, 40, 40) color:[NSColor systemPurpleColor] inDocument:guestDoc];
		[t finishEventCycle];
	}];
	[self then:0.4 do:^{
		[t paintRect:NSMakeRect(600, 60, 40, 40) color:[NSColor systemOrangeColor] inDocument:hostDoc];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]] == nil; } timeout:5];
	[self then:0.2 do:^{
		SWImageDataSource *gds = [[guestDoc rootLayer] dataSource];
		hostMark = SWBoardPixel(gds, [[gds paintLayers] objectAtIndex:0], 620, 80);
		[t check:hostMark != 0 what:@"(the host's square reached the guest)"];
		[[guestDoc undoManager] undo];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]] == nil; } timeout:5];
	[self then:0.3 do:^{
		SWImageDataSource *gds = [[guestDoc rootLayer] dataSource], *hds = [[hostDoc rootLayer] dataSource];
		SWPaintLayer *gbg = [[gds paintLayers] objectAtIndex:0], *hbg = [[hds paintLayers] objectAtIndex:0];
		[t check:SWBoardPixel(gds, gbg, 520, 80) == 0 && SWBoardPixel(hds, hbg, 520, 80) == 0
			 what:@"a guest's undo takes their square away for everyone"];
		[t check:SWBoardPixel(gds, gbg, 620, 80) == hostMark && SWBoardPixel(hds, hbg, 620, 80) == hostMark
			 what:@"... and leaves the host's later square alone"];
	}];

	// Boxes: deleting one takes it (and what's inside) away; undo brings it all back
	__block NSString *boxID = nil;
	[self then:0.1 do:^{
		if ([hostDoc currentLayer] != [hostDoc rootLayer])
			[hostDoc jumpToLayer:[hostDoc rootLayer]];
	}];
	[self waitUntil:^BOOL{ return [hostDoc currentLayer] == [hostDoc rootLayer] && ![[hostDoc paintView] isTransitioning]; } timeout:4];
	[self then:0.1 do:^{
		SWPortal *withChild = nil;
		for (SWPortal *p in [[hostDoc rootLayer] portals])
			if ([p child])
				withChild = p;
		boxID = [[withChild uid] copy];
		[t check:withChild != nil && [[guestDoc rootLayer] portalWithUID:boxID] != nil what:@"(a box with drawings inside is on both)"];
		[hostDoc deletePortal:withChild];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [[guestDoc rootLayer] portalWithUID:boxID] == nil; } timeout:5];
	[self then:0.2 do:^{
		[t check:[[guestDoc rootLayer] portalWithUID:boxID] == nil what:@"a box the host deletes goes for the guest"];
		[[hostDoc undoManager] undo];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]] == nil &&
		[[[guestDoc rootLayer] portalWithUID:boxID] child] != nil; } timeout:6];
	[self then:0.2 do:^{
		NSString *diff = [t differenceBetween:[hostDoc rootLayer] and:[guestDoc rootLayer]];
		[t check:diff == nil && [[[guestDoc rootLayer] portalWithUID:boxID] child] != nil
			 what:[NSString stringWithFormat:@"undoing it brings the box back, drawings inside and all%@", diff ? [@": " stringByAppendingString:diff] : @""]];
		[t snap:@"share-guest-synced"];
		[t snap:@"share-host-synced" of:[[hostDoc paintView] window]];
	}];

	// The guest leaves: the host is alone again; the guest keeps a copy
	[self then:0.1 do:^{
		[guestDoc stopSharing:nil];
	}];
	[self waitUntil:^BOOL{ return [[[hostDoc shareSession] people] count] == 1; } timeout:5];
	[self then:0.2 do:^{
		[t check:[[[hostDoc shareSession] people] count] == 1 what:@"when the guest leaves, the host sees them go"];
		[t check:[guestDoc shareSession] == nil && [[[guestDoc rootLayer] dataSource] layerCount] > 1
			 what:@"the guest keeps their copy of the board"];
		[hostDoc stopSharing:nil];
		[t check:[hostDoc shareSession] == nil what:@"the host can stop sharing"];
		[guestDoc updateChangeCount:NSChangeCleared];
		[guestDoc close];
		[SWShareSession setPreferredPort:47817];
	}];
}

#pragma mark Your phone, linked to this Mac

// The Mac's side and the phone's side in this one process, over loopback:
// the code, the list of boards, their pictures, and a board opened for the
// phone with no window, drawn on, saved and put away
- (void)testMacLink
{
	__block SWSelfTest *t = self;
	__block SWLinkedMac *mac = nil, *stranger = nil;
	__block NSData *picture = nil;
	__block BOOL pictureDone = NO;
	__block NSString *invite = nil, *openProblem = nil;
	__block SWDocument *guestDoc = nil, *macDoc = nil;
	__block NSString *joinProblem = nil;
	__block BOOL joinDone = NO;
	__block NSDate *savedBefore = nil;
	NSDocumentController *dc = [NSDocumentController sharedDocumentController];
	SWLinkHost *host = [SWLinkHost shared];
	NSString *dir = [outDir stringByAppendingPathComponent:@"link"];
	NSURL *plans = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"Plans.compartment"]];
	NSURL *older = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"Older.compartment"]];

	// Joins the board an invite is for, over loopback (no Local Network question in a test)
	void (^joinLocally)(NSString *) = ^(NSString *link) {
		NSData *secret = nil;
		NSArray *ends = nil;
		[SWShareSession parseInvite:link secret:&secret endpoints:&ends];
		NSNumber *port = [[ends firstObject] objectAtIndex:1];
		joinDone = NO;
		[SWSharePanel joinInvite:[SWShareSession inviteForSecret:secret endpoints:@[@[@"127.0.0.1", port]]] completion:^(NSString *problem) {
			joinProblem = [problem copy];
			joinDone = YES;
		}];
	};

	[self then:0.1 do:^{
		// The code survives a scan, and isn't mistaken for an invite (or an invite for it)
		NSData *secret = [[SWShareConnection newSecret] autorelease];
		NSString *link = [SWMacLink linkForSecret:secret name:@"Justin's MacBook Pro"];
		NSData *s2 = nil;
		NSString *n2 = nil;
		BOOL parsed = [SWMacLink parseLink:[NSString stringWithFormat:@"scan: %@\n", link] secret:&s2 name:&n2];
		[t check:parsed && [s2 isEqualToData:secret] && [n2 isEqualToString:@"Justin's MacBook Pro"]
			what:@"link: the code carries the secret and the Mac's name"];
		[t check:![SWMacLink parseLink:@"compartment://mac/hello" secret:NULL name:NULL]
					&& ![SWMacLink parseLink:[SWShareSession inviteForSecret:secret endpoints:@[@[@"10.0.0.2", @47817]]] secret:NULL name:NULL]
					&& ![SWShareSession parseInvite:link secret:NULL endpoints:NULL]
			what:@"link: an invite isn't a code, and a code isn't an invite"];
		// A code can say where the Mac is, for a phone that can't find it by looking
		NSArray *h2 = nil;
		uint16_t p2 = 0;
		NSString *far = [SWMacLink linkForSecret:secret name:@"Justin's MacBook Pro" hosts:@[@"192.168.0.34", @"100.71.90.33", @"2001:db8::1"] port:51234];
		[t check:[SWMacLink parseLink:far secret:&s2 name:&n2 hosts:&h2 port:&p2] && [s2 isEqualToData:secret]
					&& [n2 isEqualToString:@"Justin's MacBook Pro"] && p2 == 51234
					&& [h2 isEqualToArray:@[@"192.168.0.34", @"100.71.90.33", @"2001:db8::1"]]
			what:@"link: a code carries the Mac's addresses and port"];
		[t check:[SWMacLink parseLink:link secret:NULL name:NULL hosts:&h2 port:&p2] && [h2 count] == 0 && p2 == 0
					&& [SWMacLink parseLink:[link stringByAppendingString:@"&port=51234&at=example.com,10.0.0.5"] secret:NULL name:NULL hosts:&h2 port:&p2]
					&& [h2 isEqualToArray:@[@"10.0.0.5"]] && p2 == 51234
					&& [SWMacLink parseLink:[link stringByAppendingString:@"&port=99999&at=10.0.0.5"] secret:NULL name:NULL hosts:&h2 port:&p2]
					&& [h2 count] == 0 && p2 == 0
			what:@"link: a code without addresses has none, and only addresses count as addresses"];
		[t check:[SWMacLink portForSecret:secret] == [SWMacLink portForSecret:secret] && [SWMacLink portForSecret:secret] >= 49152
			what:@"link: a code always stands for the same port"];
		[t check:![[SWMacLink serviceNameForSecret:secret] isEqualToString:[SWMacLink serviceNameForSecret:[[SWShareConnection newSecret] autorelease]]]
					&& [[SWMacLink serviceNameForSecret:secret] length] == 16
			what:@"link: each code has its own name on the network"];

		// Two boards on this Mac, one changed more lately than the other
		[[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
		NSData *board = [[t doc] dataOfType:kSWCanvasDocumentType error:NULL];
		[board writeToURL:plans atomically:YES];
		[board writeToURL:older atomically:YES];
		[[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate: [NSDate dateWithTimeIntervalSinceNow:-86400]}
										 ofItemAtPath:[older path] error:NULL];
		[SWShareSession setSkipsPortMapping:YES];
		[SWShareSession setPreferredPort:0];
		[SWLinkHost setLingerTime:1.5];
		[host setTestBoards:@[plans, older]];
		[t check:![host isOn] what:@"link: nothing listens before the code is shown"];
		[[SWLinkPanel shared] show];
	}];
	[self waitUntil:^BOOL{ return [host port] != 0; } timeout:5];
	[self then:0.1 do:^{
		[t check:[host isOn] && [host port] != 0 && [host link] what:@"link: showing the code turns the link on"];
		mac = [[[SWLinkedMacs shared] addLink:[host link]] retain];
		[t check:mac != nil && [[[SWLinkedMacs shared] macs] count] == 1 && [[SWLinkedMacs shared] addLink:[host link]] == mac
			what:@"link: the phone keeps the Mac it scanned, once"];
		// The code said where the Mac is: that's how this phone gets there (nothing is looked for on the network here)
		NSData *hostSecret = nil;
		[SWMacLink parseLink:[host link] secret:&hostSecret name:NULL];
		[t check:[[mac hosts] isEqualToArray:@[@"127.0.0.1"]] && [mac port] == [host port]
			what:[NSString stringWithFormat:@"link: the phone knows where the Mac is from its code (%@)",
				  [host port] == [SWMacLink portForSecret:hostSecret] ? @"on the code's own port" : @"on another port: its own was taken"]];
		[mac connectToHost:[[mac hosts] firstObject] port:[mac port]];
		// Someone with another code gets nowhere
		stranger = [[[SWLinkedMacs shared] addLink:[SWMacLink linkForSecret:[[SWShareConnection newSecret] autorelease] name:@"Not mine"]] retain];
		[stranger connectToHost:@"127.0.0.1" port:[host port]];
	}];
	[self waitUntil:^BOOL{ return [mac isConnected] && [[mac boards] count] == 2; } timeout:8];
	[self then:1.5 do:^{
		NSArray *boards = [mac boards];
		[t check:[mac isConnected] && [boards count] == 2 what:@"link: the phone reaches the Mac and gets its boards"];
		[t check:[boards count] == 2 && [[[boards objectAtIndex:0] objectForKey:@"name"] isEqualToString:@"Plans"]
					&& [[[boards objectAtIndex:1] objectForKey:@"name"] isEqualToString:@"Older"]
					&& [[[boards objectAtIndex:0] objectForKey:@"where"] isEqualToString:@"link"]
			what:@"link: boards come newest first, with their names and folders"];
		[t check:[[host phoneNames] count] == 1 what:@"link: the Mac knows which phone is connected"];
	}];
	[self then:0.3 do:^{
		[t check:![stranger isConnected] && [[stranger boards] count] == 0 && [[host phoneNames] count] == 1
			what:@"link: a phone with the wrong code is turned away"];
		[[SWLinkedMacs shared] forget:stranger];
		[t snapView:[[[[SWLinkPanel shared] window] contentView] superview] name:@"link-panel"];
		// What a camera reads off the window is the link itself
		NSView *content = [[[SWLinkPanel shared] window] contentView];
		NSBitmapImageRep *seen = [content bitmapImageRepForCachingDisplayInRect:[content bounds]];
		[content cacheDisplayInRect:[content bounds] toBitmapImageRep:seen];
		CIDetector *reader = [CIDetector detectorOfType:CIDetectorTypeQRCode context:nil options:@{CIDetectorAccuracy: CIDetectorAccuracyHigh}];
		NSArray *found = [reader featuresInImage:[[[CIImage alloc] initWithBitmapImageRep:seen] autorelease]];
		NSString *read = [found count] ? [(CIQRCodeFeature *)[found firstObject] messageString] : nil;
		[t check:[read isEqualToString:[host link]] what:[NSString stringWithFormat:@"link: the code in the window scans as the link (%@)", read ? @"read" : @"nothing read"]];
		[mac pictureOfBoard:[[mac boards] objectAtIndex:0] handler:^(NSData *png) {
			picture = [png retain];
			pictureDone = YES;
		}];
	}];
	[self waitUntil:^BOOL{ return pictureDone; } timeout:8];
	[self then:0.1 do:^{
		NSBitmapImageRep *rep = picture ? [NSBitmapImageRep imageRepWithData:picture] : nil;
		[t check:rep && [rep pixelsWide] <= 480 && [rep pixelsWide] > 100 && labs([rep pixelsWide] * 3 - [rep pixelsHigh] * 4) <= 4
			what:[NSString stringWithFormat:@"link: a board's picture arrives, 4:3 (%ldx%ld)", (long)[rep pixelsWide], (long)[rep pixelsHigh]]];
		[picture writeToFile:[outDir stringByAppendingPathComponent:@"link-picture.png"] atomically:YES];
		__block BOOL again = NO;
		[mac pictureOfBoard:[[mac boards] objectAtIndex:0] handler:^(NSData *png) { again = [png isEqualToData:picture]; }];
		[t check:again what:@"link: the phone keeps the picture, and doesn't ask twice"];

		// Opening one: the Mac opens it with no window, on this network only
		[t check:[dc documentForURL:plans] == nil what:@"(the board isn't open on the Mac)"];
		[mac openBoard:[[mac boards] objectAtIndex:0] handler:^(NSString *link, NSString *problem) {
			invite = [link copy];
			openProblem = [problem copy];
		}];
	}];
	[self waitUntil:^BOOL{ return invite || openProblem; } timeout:8];
	[self then:0.1 do:^{
		macDoc = [(SWDocument *)[dc documentForURL:plans] retain];
		[t check:invite != nil what:[NSString stringWithFormat:@"link: asking for a board gets an invite to it%@",
									  openProblem ? [@": " stringByAppendingString:openProblem] : @""]];
		[t check:[macDoc isKindOfClass:[SWDocument class]] && [[macDoc windowControllers] count] == 0
			what:@"link: the Mac opens the board without a window"];
		[t check:[[macDoc shareSession] isHost] && [[macDoc shareSession] staysOnThisNetwork]
			what:@"link: it's shared on this network only"];
		savedBefore = [[[[NSFileManager defaultManager] attributesOfItemAtPath:[plans path] error:NULL] fileModificationDate] retain];
		if (invite)
			joinLocally(invite);
	}];
	[self waitUntil:^BOOL{ return joinDone; } timeout:15];
	[self then:0.4 do:^{
		for (SWDocument *d in [dc documents])
			if (d != macDoc && [d shareSession] && ![[d shareSession] isHost])
				guestDoc = d;
		[t check:joinDone && joinProblem == nil && guestDoc != nil what:@"link: the phone joins the board"];
		NSString *diff = [t differenceBetween:[macDoc rootLayer] and:[guestDoc rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"link: the phone gets the whole board%@", diff ? [@": " stringByAppendingString:diff] : @""]];
		// The phone draws
		[t paintRect:NSMakeRect(-140, -90, 70, 50) color:[NSColor systemPurpleColor] inDocument:guestDoc];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[macDoc rootLayer] and:[guestDoc rootLayer]] == nil
		&& [[macDoc shareSession] changesFromOthers] > 0; } timeout:8];
	[self waitUntil:^BOOL{
		NSDate *now = [[[NSFileManager defaultManager] attributesOfItemAtPath:[plans path] error:NULL] fileModificationDate];
		return now && ![now isEqualToDate:savedBefore];
	} timeout:8];
	[self then:0.2 do:^{
		NSString *diff = [t differenceBetween:[macDoc rootLayer] and:[guestDoc rootLayer]];
		[t check:diff == nil && [[macDoc shareSession] changesFromOthers] > 0
			what:[NSString stringWithFormat:@"link: what the phone draws lands on the Mac's board%@", diff ? [@": " stringByAppendingString:diff] : @""]];
		// …and in its file, with nobody at the Mac saving
		SWDocument *onDisk = [[[SWDocument alloc] init] autorelease];
		BOOL read = [onDisk readFromData:[NSData dataWithContentsOfURL:plans] ofType:kSWCanvasDocumentType error:NULL];
		NSString *fileDiff = read ? [t differenceBetween:[onDisk rootLayer] and:[guestDoc rootLayer]] : @"unreadable";
		[t check:fileDiff == nil what:[NSString stringWithFormat:@"link: the Mac saves it to the board's file by itself%@",
										fileDiff ? [@": " stringByAppendingString:fileDiff] : @""]];
		[onDisk close];

		// Opened on the Mac meanwhile: the same board gets its window
		[dc openDocumentWithContentsOfURL:plans display:YES completionHandler:^(NSDocument *d, BOOL was, NSError *e) {}];
	}];
	[self waitUntil:^BOOL{ return [[macDoc windowControllers] count] > 0; } timeout:5];
	[self then:0.3 do:^{
		[t check:[dc documentForURL:plans] == macDoc && [[macDoc windowControllers] count] == 1
			what:@"link: opening that board on the Mac shows the one the phone is on"];
		[t snap:@"link-open-on-both" of:[[macDoc paintView] window]];
		[guestDoc stopSharing:nil];
		[guestDoc updateChangeCount:NSChangeCleared];
		[guestDoc close];
		guestDoc = nil;
	}];
	// The phone has left: sharing stops by itself; the window stays, it's the person's
	[self waitUntil:^BOOL{ return [macDoc shareSession] == nil; } timeout:8];
	[self then:0.2 do:^{
		[t check:[macDoc shareSession] == nil && [dc documentForURL:plans] == macDoc
			what:@"link: when the phone leaves, sharing stops and the Mac's window stays"];
		[macDoc updateChangeCount:NSChangeCleared];
		[macDoc close];
		[macDoc release];
		macDoc = nil;
		[invite release];
		invite = nil;
		// Again, with no window this time: the Mac puts it away afterwards
		[mac openBoard:[[mac boards] objectAtIndex:0] handler:^(NSString *link, NSString *problem) {
			invite = [link copy];
		}];
	}];
	[self waitUntil:^BOOL{ return invite != nil; } timeout:8];
	[self then:0.1 do:^{
		[t check:[dc documentForURL:plans] != nil && [[[dc documentForURL:plans] windowControllers] count] == 0
			what:@"(open for the phone again, no window)"];
	}];
	[self waitUntil:^BOOL{ return [dc documentForURL:plans] == nil; } timeout:8];
	[self then:0.1 do:^{
		[t check:[dc documentForURL:plans] == nil what:@"link: a board nobody is on any more is put away"];

		// A new code: the phone that scanned the old one is out
		NSString *before = [[[host link] copy] autorelease];
		[host forgetPhones];
		[t check:![[host link] isEqualToString:before] what:@"link: forgetting phones makes a new code"];
	}];
	[self waitUntil:^BOOL{ return [host port] != 0 && ![mac isConnected]; } timeout:5];
	[self then:2.0 do:^{
		[mac connectToHost:@"127.0.0.1" port:[host port]];
	}];
	[self then:0.1 do:^{
		[t check:![mac isConnected] && [[host phoneNames] count] == 0 what:@"link: a forgotten phone can't get back in"];
		[[SWLinkedMacs shared] forget:mac];
		[t check:[[[SWLinkedMacs shared] macs] count] == 0 what:@"link: the phone can forget a Mac"];
		[[[SWLinkPanel shared] window] close];
		[SWLinkHost setLingerTime:20];
		[SWShareSession setPreferredPort:47817];
		[mac release];
		[stranger release];
	}];
}

#pragma mark Cloud boards

// Against a throwaway copy of the website (make cloudtest starts one): a
// document goes up as a cloud board, a second window opens the same board,
// and changes go both ways through the server
- (void)testCloud
{
	NSDictionary *env = [[NSProcessInfo processInfo] environment];
	NSString *server = [env objectForKey:@"SELFTEST_SYNC_SERVER"], *token = [env objectForKey:@"SELFTEST_SYNC_TOKEN"];
	if (![server length] || ![token length])
		return;
	__block SWSelfTest *t = self;
	__block SWDocument *a = nil, *b = nil, *c = nil;
	__block NSString *boardID = nil;
	__block BOOL opened = NO;
	__block NSString *openProblem = nil;

	[self then:0.1 do:^{
		[SWAccount useTestServer:[NSURL URLWithString:server] token:token];
		a = [[t doc] retain];
		[t check:[[SWAccount shared] isSignedIn] what:@"cloud: signed in with the test account"];
		[[[a rootLayer] dataSource] setActiveLayerIndex:0];
		[t paintRect:NSMakeRect(20, 20, 80, 40) color:[NSColor systemTealColor] inDocument:a];
		[t finishEventCycle];
	}];
	[self then:0.1 do:^{
		[a saveToCloud:nil];
	}];
	[self waitUntil:^BOOL{ return [[a shareSession] isCloud] && [[a shareSession] state] == SWShareLive; } timeout:20];
	[self then:0.2 do:^{
		SWShareSession *s = [a shareSession];
		boardID = [[s cloudBoardID] copy];
		[t check:[s isCloud] && [s state] == SWShareLive && boardID
			 what:[NSString stringWithFormat:@"cloud: Save to cloud puts the board up%@", [s problem] ? [@": " stringByAppendingString:[s problem]] : @""]];
		[t check:![a isDocumentEdited] what:@"cloud: a cloud board doesn't ask to be saved"];
		[s cloudInviteLink];
		[[a valueForKey:@"chrome"] showSharePanel];
	}];
	[self waitUntil:^BOOL{ return [[a shareSession] cloudInviteLink] != nil; } timeout:10];
	[self then:0.6 do:^{
		NSString *link = [[a shareSession] cloudInviteLink];
		[t check:[SWSharePanel cloudInviteToken:link] != nil what:[NSString stringWithFormat:@"cloud: the board has an invite link (%@)", link]];
		[t check:[SWSharePanel cloudInviteToken:@"compartment://join/abc"] == nil && [SWSharePanel cloudInviteToken:[link stringByAppendingString:@"."]] != nil
			 what:@"cloud: invite links are told apart from peer-to-peer ones"];
		[t snapPopover:@"cloud-panel-synced" of:a];
		[[[a valueForKey:@"chrome"] valueForKey:@"sharePanel"] close];

		// The same board in a second window, as another Mac would open it
		NSDictionary *board = [NSDictionary dictionaryWithObjectsAndKeys:boardID, @"id", @"Board", @"name", nil];
		SWShareSession *s = [[SWShareSession alloc] initOpeningCloudBoard:board whenJoined:^(SWShareSession *session, NSData *data) {
			b = [[SWSharePanel documentForBoard:data named:[session boardName] session:session] retain];
		}];
		[SWSharePanel follow:s completion:^(NSString *problem) {
			openProblem = [problem copy];
			opened = YES;
		}];
		[s release];
	}];
	[self waitUntil:^BOOL{ return opened; } timeout:20];
	[self then:0.3 do:^{
		[t check:opened && !openProblem && b what:[NSString stringWithFormat:@"cloud: another window opens the board%@", openProblem ? [@": " stringByAppendingString:openProblem] : @""]];
		NSString *diff = [t differenceBetween:[a rootLayer] and:[b rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"cloud: it opens with everything on it%@", diff ? [@": " stringByAppendingString:diff] : @""]];
	}];

	// Each side draws; it reaches the other through the server
	[self then:0.1 do:^{
		[t paintRect:NSMakeRect(200, 40, 50, 50) color:[NSColor systemRedColor] inDocument:a];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[a rootLayer] and:[b rootLayer]] == nil; } timeout:15];
	[self then:0.1 do:^{
		NSString *diff = [t differenceBetween:[a rootLayer] and:[b rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"cloud: a stroke reaches the other Mac%@", diff ? [@": " stringByAppendingString:diff] : @""]];
		[b newLayer:nil];
		[t finishEventCycle];
	}];
	[self then:0.1 do:^{
		[t paintRect:NSMakeRect(260, 120, 40, 30) color:[NSColor systemYellowColor] inDocument:b];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[a rootLayer] and:[b rootLayer]] == nil; } timeout:15];
	[self then:0.1 do:^{
		NSString *diff = [t differenceBetween:[a rootLayer] and:[b rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"cloud: a new layer and its drawing come back the other way%@", diff ? [@": " stringByAppendingString:diff] : @""]];
		// Both at once, on the same pixels
		[[[a rootLayer] dataSource] setActiveLayerIndex:0];
		[[[b rootLayer] dataSource] setActiveLayerIndex:0];
		[t paintRect:NSMakeRect(400, 60, 50, 50) color:[NSColor systemBlueColor] inDocument:a];
		[t paintRect:NSMakeRect(420, 80, 50, 50) color:[NSColor systemGreenColor] inDocument:b];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[a rootLayer] and:[b rootLayer]] == nil
		&& ![[a shareSession] hasUnsentChanges] && ![[b shareSession] hasUnsentChanges]; } timeout:20];
	[self then:0.5 do:^{
		NSString *diff = [t differenceBetween:[a rootLayer] and:[b rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"cloud: drawing on the same spot at once converges%@", diff ? [@": " stringByAppendingString:diff] : @""]];
		// More than the server takes in one go: sent in pieces
		[t paintRect:NSMakeRect(-1200, -1200, 1500, 1500) color:[NSColor systemPinkColor] inDocument:b];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[a rootLayer] and:[b rootLayer]] == nil && ![[b shareSession] hasUnsentChanges]; } timeout:40];
	[self then:0.2 do:^{
		NSString *diff = [t differenceBetween:[a rootLayer] and:[b rootLayer]];
		[t check:diff == nil what:[NSString stringWithFormat:@"cloud: a 9 MB change goes up in pieces and arrives whole%@", diff ? [@": " stringByAppendingString:diff] : @""]];
		[t snap:@"cloud-a" of:[[a paintView] window]];
		[[b undoManager] undo];
		[t finishEventCycle];
	}];
	[self waitUntil:^BOOL{ return [t differenceBetween:[a rootLayer] and:[b rootLayer]] == nil && ![[b shareSession] hasUnsentChanges]; } timeout:40];
	[self then:0.2 do:^{
		SWImageDataSource *ads = [[a rootLayer] dataSource];
		[t check:[t differenceBetween:[a rootLayer] and:[b rootLayer]] == nil && SWBoardPixel(ads, [[ads paintLayers] objectAtIndex:0], -1000, -1000) == 0
			 what:@"cloud: undo on one Mac takes it away on the other"];
		// Closing: the last state goes up as the snapshot
		[b stopSharing:nil];
		[a stopSharing:nil];
		[t check:[a shareSession] == nil && [b shareSession] == nil what:@"cloud: Stop syncing leaves both copies"];
	}];
	[self waitUntil:^BOOL{ return ![SWCloudLink isFinishing]; } timeout:20];
	[self then:0.1 do:^{
		opened = NO;
		[openProblem release];
		openProblem = nil;
		[SWSharePanel openCloudBoard:[NSDictionary dictionaryWithObjectsAndKeys:boardID, @"id", @"Board", @"name", nil] completion:^(NSString *problem) {
			openProblem = [problem copy];
			opened = YES;
		}];
	}];
	[self waitUntil:^BOOL{ return opened; } timeout:20];
	[self then:0.3 do:^{
		c = [[t doc] retain];
		NSString *diff = [t differenceBetween:[a rootLayer] and:[c rootLayer]];
		[t check:!openProblem && c != a && c != b && [[c shareSession] isCloud] && diff == nil
			 what:[NSString stringWithFormat:@"cloud: opening it later starts from the snapshot%@%@",
				   openProblem ? [@": " stringByAppendingString:openProblem] : @"", diff ? [@": " stringByAppendingString:diff] : @""]];
		[t check:[SWSharePanel openDocumentForCloudBoard:boardID] == c what:@"cloud: an open board is found again rather than opened twice"];
		[c stopSharing:nil];
		[b close];
		[c close];
		[b release];
		[c release];
		[a release];
	}];
	[self waitUntil:^BOOL{ return ![SWCloudLink isFinishing]; } timeout:20];
}

#pragma mark Objects

static NSUInteger SWInkPixels(SWImageDataSource *ds, NSRect world)
{
	NSUInteger n = 0;
	SWPaintLayer *bg = [[ds paintLayers] objectAtIndex:0];
	for (NSInteger y = (NSInteger)NSMinY(world); y < (NSInteger)NSMaxY(world); y++)
		for (NSInteger x = (NSInteger)NSMinX(world); x < (NSInteger)NSMaxX(world); x++)
			if (SWBoardPixel(ds, bg, x, y))
				n++;
	return n;
}

- (NSUInteger)instancesOf:(SWObject *)o inDocument:(SWDocument *)d
{
	return [[d usesOfObject:o] count];
}

// Make an object from a drawing, place it again (here and inside a box),
// zoom out to every place it's used and jump to one, edit its drawing (all
// copies change), drag one, delete, copy and paste, save and reopen, and
// send it all to another copy of the board
- (void)testObjects
{
	__block SWSelfTest *t = self;
	__block SWDocument *d = nil;
	__block SWObject *o = nil;
	__block SWPortal *box = nil;
	__block SWObjectInstance *first = nil, *second = nil, *inside = nil;
	__block SWLayer *top = nil;
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];

	[self then:0.3 do:^{
		[[NSDocumentController sharedDocumentController] openUntitledDocumentAndDisplay:YES error:NULL];
		d = [[t doc] retain];
		[[t window] setAlphaValue:0.0];
		top = [d rootLayer];
		[tc selectToolNamed:@"Brush"];
		[t paintRect:NSMakeRect(100, 100, 60, 40) color:[NSColor systemRedColor] inDocument:d];
	}];
	[self then:0.2 do:^{
		[t finishEventCycle];
		[(id)d selectAll:nil];
	}];
	[self then:0.2 do:^{
		[t check:[d canMakeObject] what:@"objects: a selection can be made an object"];
		NSMenuItem *item = nil;
		for (NSMenuItem *m in [[[[NSApp mainMenu] itemWithTitle:@"Edit"] submenu] itemArray])
			if ([m action] == @selector(makeObject:))
				item = m;
		[t check:item != nil && [[item keyEquivalent] isEqualToString:@"o"] what:@"objects: Edit ▸ Make Object (⇧⌘O) is there"];
		[d makeObject:nil];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		o = [[[[d objectLibrary] objects] firstObject] retain];
		first = [[[top instances] firstObject] retain];
		[t check:o && [o size].width == 60 && [o size].height == 40 what:@"objects: Make Object keeps just the drawing (60×40)"];
		[t check:first && NSEqualPoints([first origin], NSMakePoint(100, 100)) what:@"objects: it stays where it was drawn"];
		[t check:SWInkPixels([top dataSource], NSMakeRect(100, 100, 60, 40)) == 0 what:@"objects: the drawing leaves the layer (it's the object now)"];
		[t check:[[t view] selectedInstance] == first what:@"objects: the new object is picked"];
		[d placeObject:o atWorldPoint:NSMakePoint(430, 320)];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		second = [[[top instances] lastObject] retain];
		[t check:[[top instances] count] == 2 && [[second objectUID] isEqualToString:[o uid]] what:@"objects: placing it again adds a second copy"];
		// A dream box to put one inside
		[t paintRect:NSMakeRect(600, 100, 200, 4) color:[NSColor blackColor] inDocument:d];
		[t paintRect:NSMakeRect(600, 296, 200, 4) color:[NSColor blackColor] inDocument:d];
		[t paintRect:NSMakeRect(600, 100, 4, 200) color:[NSColor blackColor] inDocument:d];
		[t paintRect:NSMakeRect(796, 100, 4, 200) color:[NSColor blackColor] inDocument:d];
		NSPoint io = [[d dataSource] origin];
		[d dreamClickAtImagePoint:NSMakePoint(700 - io.x, 200 - io.y) removing:NO];
		box = [[[top portals] lastObject] retain];
		[t check:box != nil what:@"objects: (a dream box to go inside)"];
		[d enterPortal:box];
	}];
	[self waitUntil:^BOOL{ return [d currentLayer] != top && ![[d paintView] isTransitioning]; } timeout:5];
	[self then:0.2 do:^{
		[d placeObject:o];
		inside = [[[[d currentLayer] instances] lastObject] retain];
		[t check:inside != nil && [[d usesOfObject:o] count] == 3 what:@"objects: placed inside a box too: used in 3 places"];
		[d jumpToLayer:top];
	}];
	[self waitUntil:^BOOL{ return [d currentLayer] == top && ![[d paintView] isTransitioning]; } timeout:5];

	// ⌘-click: everywhere it's used
	[self then:0.3 do:^{
		[[t view] selectInstance:nil];
		NSRect r = [[t view] viewRectForWorldRect:[top worldRectOfInstance:first]];
		[t click:NSMakePoint(NSMidX(r), NSMidY(r)) flags:NSEventModifierFlagCommand];
	}];
	[self waitUntil:^BOOL{ return [SWObjectUsesView shownInView:[[t window] contentView]] != nil; } timeout:3];
	[self then:0.6 do:^{
		SWObjectUsesView *uses = [SWObjectUsesView shownInView:[[t window] contentView]];
		[t check:[[uses tiles] count] == 3 what:@"objects: ⌘-click zooms out to all 3 places it's used"];
		[[t window] setAlphaValue:1.0];
		[t snap:@"objects-uses"];
		[[t window] setAlphaValue:0.0];
		NSUInteger target = NSNotFound;
		for (NSUInteger i = 0; i < [[uses tiles] count]; i++)
			if ([[[uses tiles] objectAtIndex:i] instance] == inside)
				target = i;
		[t check:target != NSNotFound what:@"objects: (the copy in the box has a cutout)"];
		[uses choose:target];
	}];
	[self waitUntil:^BOOL{ return [SWObjectUsesView shownInView:[[t window] contentView]] == nil && [d currentLayer] == [box child]; } timeout:4];
	[self then:0.3 do:^{
		[t check:[d currentLayer] == [box child] && [[t view] selectedInstance] == inside
			 what:@"objects: clicking a cutout takes you there, at any depth"];
		NSRect r = [[box child] worldRectOfInstance:inside];
		NSRect v = [[t view] visibleWorldRect];
		[t check:fabs(NSMidX(v) - NSMidX(r)) < 2 && fabs(NSMidY(v) - NSMidY(r)) < 2 what:@"objects: ... centred on it"];
		[d jumpToLayer:top];
	}];
	[self waitUntil:^BOOL{ return [d currentLayer] == top && ![[d paintView] isTransitioning]; } timeout:5];

	// Editing the drawing changes every copy, and the copies stay put
	[self then:0.2 do:^{
		[d editObject:o];
	}];
	[self then:0.3 do:^{
		[t check:[d editingObject] == o && [[d currentLayer] parent] == nil && [d currentLayer] != top
			 what:@"objects: the pencil opens the drawing on a canvas of its own"];
		[t paintRect:NSMakeRect(-20, 0, 20, 40) color:[NSColor systemBlueColor] inDocument:d];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[t window] setAlphaValue:1.0];
		[t snap:@"objects-editing"];
		[[t window] setAlphaValue:0.0];
		[d finishEditingObject:nil];
		[t finishEventCycle];
	}];
	[self then:0.3 do:^{
		[t check:[d currentLayer] == top && ![d editingObject] what:@"objects: Done goes back where you were"];
		[t check:[o size].width == 80 && NSEqualPoints([first origin], NSMakePoint(80, 100)) && NSEqualPoints([second origin], NSMakePoint(380, 300))
			 what:[NSString stringWithFormat:@"objects: every copy grows to the left, in place (size %.0f, at %.0f,%.0f)", [o size].width, [first origin].x, [first origin].y]];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:[o size].width == 60 && NSEqualPoints([first origin], NSMakePoint(100, 100)) what:@"objects: undo takes the edit back"];
		// Dragging one with the brush moves it and paints nothing
		NSRect r = [[t view] viewRectForWorldRect:[top worldRectOfInstance:second]];
		NSPoint a = NSMakePoint(NSMidX(r), NSMidY(r));
		CGFloat k = [[t view] scaleFactor];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:a], [NSValue valueWithPoint:NSMakePoint(a.x + 50 * k, a.y + 30 * k)], nil] flags:0];
	}];
	[self then:0.2 do:^{
		[t check:NSEqualPoints([second origin], NSMakePoint(450, 330)) && SWInkPixels([top dataSource], NSMakeRect(380, 280, 160, 120)) == 0
			 what:[NSString stringWithFormat:@"objects: a brush drag on one moves it and draws nothing (at %.0f,%.0f)", [second origin].x, [second origin].y]];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:NSEqualPoints([second origin], NSMakePoint(400, 300)) what:@"objects: undo puts it back"];
		[[t view] selectInstance:second];
		[[t view] delete:nil];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:[[top instances] count] == 1 && [[[d objectLibrary] objects] count] == 1 what:@"objects: Delete removes the copy, not the object"];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:[[top instances] count] == 2 what:@"objects: undo brings the copy back"];
		[[t view] selectInstance:first];
		[d copy:nil];
		[d paste:nil];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWObjectInstance *pasted = [[top instances] lastObject];
		[t check:[[top instances] count] == 3 && [[pasted objectUID] isEqualToString:[o uid]] && [[[d objectLibrary] objects] count] == 1
			 what:@"objects: copy and paste places another copy of the same object"];
		[[t view] selectInstance:pasted];
		[[t view] delete:nil];
		[t finishEventCycle];

		// The objects popover
		[[d valueForKey:@"chrome"] showObjectsPanel];
	}];
	[self then:0.6 do:^{
		NSPopover *pop = [[[d valueForKey:@"chrome"] valueForKey:@"objectsPanel"] valueForKey:@"popover"];
		[t check:[pop isShown] what:@"objects: the objects button opens the list"];
		NSView *v = [[pop contentViewController] view];
		[t snapView:[[[v window] contentView] superview] ? [[[v window] contentView] superview] : v name:@"objects-panel"];
		[pop close];

		// Saved and opened again: objects and every copy come back
		NSData *data = [d sharedBoardArchive];
		NSDictionary *file = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
		SWLayer *again = [SWLayer layerWithArchive:[file objectForKey:@"root"]];
		SWObject *o2 = [[again objectLibrary] objectWithUID:[o uid]];
		SWPortal *box2 = [again portalWithUID:[box uid]];
		[t check:o2 && [o2 size].width == 60 && [[again instances] count] == 2 && [[[box2 child] instances] count] == 1
			 what:@"objects: saving and opening keeps the objects and every copy, at every depth"];
	}];

	// Another copy of the board gets them too
	__block SWDocument *other = nil;
	__block SWBoardSync *syncA = nil, *syncB = nil;
	[self then:0.2 do:^{
		NSData *before = [d sharedBoardArchive];
		other = [[[NSDocumentController sharedDocumentController] makeUntitledDocumentOfType:kSWCanvasDocumentType error:NULL] retain];
		[other readFromData:before ofType:kSWCanvasDocumentType error:NULL];
		syncA = [[SWBoardSync alloc] initWithDocument:d];
		syncB = [[SWBoardSync alloc] initWithDocument:other];
		[syncA takeBaseline];
		[syncB takeBaseline];
		[d moveInstance:first onCanvas:top to:NSMakePoint(140, 160)];
		[d editObject:o];
	}];
	[self then:0.2 do:^{
		[t paintRect:NSMakeRect(0, 40, 60, 10) color:[NSColor systemGreenColor] inDocument:d];
		[d finishEditingObject:nil];
		[d placeObject:o atWorldPoint:NSMakePoint(300, 500)];
	}];
	[self then:0.2 do:^{
		NSArray *ops = [syncA collectLocalChangesComparingPixels:YES];
		[syncB applyOps:ops];
		SWObject *ob = [[[other rootLayer] objectLibrary] objectWithUID:[o uid]];
		NSArray *ia = [[d rootLayer] instances], *ib = [[other rootLayer] instances];
		BOOL same = [ia count] == [ib count];
		for (NSUInteger i = 0; same && i < [ia count]; i++)
			same = [[[ia objectAtIndex:i] uid] isEqualToString:[[ib objectAtIndex:i] uid]] && NSEqualPoints([[ia objectAtIndex:i] origin], [[ib objectAtIndex:i] origin]);
		[t check:ob && NSEqualSizes([ob size], [o size]) && same
			 what:[NSString stringWithFormat:@"objects: a shared board gets the edit, the move and the new copy (%lu ops)", (unsigned long)[ops count]]];
		[t check:[[syncA collectLocalChangesComparingPixels:YES] count] == 0 && [[syncB collectLocalChangesComparingPixels:YES] count] == 0
			 what:@"objects: ... and nothing echoes back"];

		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		// Deleting the object takes every copy with it, at every depth; undo brings them back
		[d deleteObject:o];
		[t check:[[d usesOfObject:o] count] == 0 && ![[d objectLibrary] objectWithUID:[o uid]] what:@"objects: deleting an object removes every copy"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[d undoManager] undo];
		[t check:[[d usesOfObject:o] count] == 4 && [[d objectLibrary] objectWithUID:[o uid]] what:@"objects: undo brings them all back"];

		[syncA release];
		[syncB release];
		[other close];
		[other release];
		[d updateChangeCount:NSChangeCleared];
		[d close];
		[d release];
		[o release];
		[box release];
		[first release];
		[second release];
		[inside release];
	}];
}


- (NSPoint)viewPointOfWorld:(NSPoint)w
{
	NSRect r = [[self view] viewRectForWorldRect:NSMakeRect(w.x, w.y, 0, 0)];
	return r.origin;
}

- (NSArray *)dragFromWorld:(NSPoint)a to:(NSPoint)b
{
	return [NSArray arrayWithObjects:[NSValue valueWithPoint:[self viewPointOfWorld:a]],
			[NSValue valueWithPoint:[self viewPointOfWorld:b]], nil];
}

// Picking several objects (⇧-click, a drawn selection), dragging them
// together, resizing one by a corner, a selection that carries objects and
// drawing together, copying and pasting groups, renaming objects and boxes,
// and all of it saved and sent to another copy of the board
- (void)testObjectEditing
{
	__block SWSelfTest *t = self;
	__block SWDocument *d = nil;
	__block SWObject *o = nil;
	__block SWObjectInstance *first = nil, *second = nil;
	__block SWLayer *top = nil;
	__block SWPortal *box = nil;
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];

	[self then:0.3 do:^{
		[[NSDocumentController sharedDocumentController] openUntitledDocumentAndDisplay:YES error:NULL];
		d = [[t doc] retain];
		[[t window] setAlphaValue:0.0];
		top = [d rootLayer];
		[tc selectToolNamed:@"Brush"];
		[t paintRect:NSMakeRect(100, 100, 60, 40) color:[NSColor systemRedColor] inDocument:d];
	}];
	[self then:0.2 do:^{
		[t finishEventCycle];
		[(id)d selectAll:nil];
	}];
	[self then:0.2 do:^{
		[d makeObject:nil];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		o = [[[[d objectLibrary] objects] firstObject] retain];
		first = [[[top instances] firstObject] retain];
		[d placeObject:o atWorldPoint:NSMakePoint(430, 320)];
		second = [[[top instances] lastObject] retain];
		[t finishEventCycle];
	}];

	// ⇧-click picks a second one; a drag moves both, as one undo
	[self then:0.2 do:^{
		[t click:[t viewPointOfWorld:NSMakePoint(130, 120)] flags:NSEventModifierFlagShift];
	}];
	[self then:0.2 do:^{
		NSArray *picked = [[t view] selectedInstances];
		[t check:[picked count] == 2 && [picked containsObject:first] && [picked containsObject:second]
			 what:@"objects: ⇧-click picks another object too"];
		[t drag:[t dragFromWorld:NSMakePoint(130, 120) to:NSMakePoint(180, 150)] flags:0];
	}];
	[self then:0.2 do:^{
		[t check:NSEqualPoints([first origin], NSMakePoint(150, 130)) && NSEqualPoints([second origin], NSMakePoint(450, 330))
			 what:[NSString stringWithFormat:@"objects: dragging one of the picked moves them all (%.0f,%.0f and %.0f,%.0f)",
				   [first origin].x, [first origin].y, [second origin].x, [second origin].y]];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:NSEqualPoints([first origin], NSMakePoint(100, 100)) && NSEqualPoints([second origin], NSMakePoint(400, 300))
			 what:@"objects: one undo puts them both back"];

		// A corner handle resizes the one picked, keeping its shape
		[[t view] selectInstance:second];
		[[t window] setAlphaValue:1.0];
		[t snap:@"objects-handles"];
		[[t window] setAlphaValue:0.0];
		[t drag:[t dragFromWorld:NSMakePoint(460, 340) to:NSMakePoint(520, 380)] flags:0];
	}];
	[self then:0.2 do:^{
		NSRect r = [top worldRectOfInstance:second];
		[t check:fabs([second scale] - 2.0) < 0.01 && NSEqualPoints([second origin], NSMakePoint(400, 300)) && NSWidth(r) == 120 && NSHeight(r) == 80
			 what:[NSString stringWithFormat:@"objects: dragging the corner resizes it, from the opposite corner (×%.2f, %.0f×%.0f)",
				   [second scale], NSWidth(r), NSHeight(r)]];
		[t check:[top instanceAtWorldPoint:NSMakePoint(510, 370) slop:0] == second && SWInkPixels([top dataSource], NSMakeRect(400, 300, 120, 80)) == 0
			 what:@"objects: the bigger copy is picked up anywhere on it, and nothing was drawn"];
		[[t window] setAlphaValue:1.0];
		[t snap:@"objects-resized"];
		[[t window] setAlphaValue:0.0];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:[second scale] == 1.0 && NSEqualPoints([second origin], NSMakePoint(400, 300)) what:@"objects: undo puts its size back"];

		// A selection drawn round only objects picks them, and leaves nothing selected on the canvas
		[[t view] selectInstance:nil];
		[tc selectToolNamed:@"Selection"];
		[t drag:[t dragFromWorld:NSMakePoint(60, 60) to:NSMakePoint(520, 400)] flags:0];
	}];
	[self then:0.2 do:^{
		SWTool *tool = [[d toolbox] currentTool];
		[t check:[[[t view] selectedInstances] count] == 2 && !([tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected])
			 what:@"objects: a selection round objects alone picks them (no drawing selected)"];

		// With drawing inside too: both are selected, and move together
		[t paintRect:NSMakeRect(200, 200, 30, 30) color:[NSColor systemBlueColor] inDocument:d];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[t view] selectInstance:nil];
		[t drag:[t dragFromWorld:NSMakePoint(60, 60) to:NSMakePoint(520, 400)] flags:0];
	}];
	[self then:0.2 do:^{
		SWTool *tool = [[d toolbox] currentTool];
		[t check:[[[t view] selectedInstances] count] == 2 && [(SWSelectionTool *)tool isSelected]
			 what:@"objects: a selection round drawing and objects selects both"];
		[t drag:[t dragFromWorld:NSMakePoint(215, 215) to:NSMakePoint(315, 265)] flags:0];
	}];
	[self then:0.2 do:^{
		[t check:NSEqualPoints([first origin], NSMakePoint(200, 150)) && NSEqualPoints([second origin], NSMakePoint(500, 350))
			 what:[NSString stringWithFormat:@"objects: moving the selection carries its objects (%.0f,%.0f)", [first origin].x, [first origin].y]];
		[[d toolbox] tieUpLooseEndsForCurrentTool];
		[[t view] activeLayerDidChange];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:SWInkPixels([top dataSource], NSMakeRect(300, 250, 30, 30)) == 900 && NSEqualPoints([second origin], NSMakePoint(500, 350))
			 what:@"objects: putting the selection down leaves drawing and objects where they went"];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:SWInkPixels([top dataSource], NSMakeRect(200, 200, 30, 30)) == 900 && NSEqualPoints([first origin], NSMakePoint(100, 100))
			 && NSEqualPoints([second origin], NSMakePoint(400, 300))
			 what:[NSString stringWithFormat:@"objects: one undo takes back the drawing's move and the objects' (%.0f,%.0f)", [first origin].x, [first origin].y]];

		// Copy and paste two: two more copies, the same distance apart
		[tc selectToolNamed:@"Brush"];
		[[t view] selectInstances:[NSArray arrayWithObjects:first, second, nil]];
		[d copy:nil];
		[d paste:nil];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		NSArray *all = [top instances];
		NSArray *pasted = [[t view] selectedInstances];
		SWObjectInstance *a = [pasted count] == 2 ? [pasted objectAtIndex:0] : nil, *b = [pasted count] == 2 ? [pasted objectAtIndex:1] : nil;
		[t check:[all count] == 4 && a && b && ![pasted containsObject:first] && [[[d objectLibrary] objects] count] == 1
			 && [b origin].x - [a origin].x == 300 && [b origin].y - [a origin].y == 200
			 what:@"objects: copying two and pasting gives two more, as far apart, picked"];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:[[top instances] count] == 2 what:@"objects: undo takes the pasted pair away"];

		// Copying a selection with drawing and objects: pasting brings both back, together
		[tc selectToolNamed:@"Selection"];
		[[t view] selectInstance:nil];
		[t drag:[t dragFromWorld:NSMakePoint(60, 60) to:NSMakePoint(520, 400)] flags:0];
	}];
	[self then:0.2 do:^{
		[d copy:nil];
		[[d toolbox] tieUpLooseEndsForCurrentTool];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[d paste:nil];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWTool *tool = [[d toolbox] currentTool];
		NSArray *pasted = [[t view] selectedInstances];
		BOOL ok = [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected] && [pasted count] == 2;
		if (ok)
		{
			NSRect clip = [(SWSelectionTool *)tool clippingRect];
			NSPoint so = [[d dataSource] origin];
			// Copied from (60,60): the first copy sat 40,40 in from the corner
			SWObjectInstance *a = [pasted objectAtIndex:0];
			ok = [a origin].x - (NSMinX(clip) + so.x) == 40 && [a origin].y - (NSMinY(clip) + so.y) == 40;
		}
		[t check:ok && [[top instances] count] == 4 what:@"objects: pasting drawing and objects together keeps them in place round each other"];
		[[d toolbox] tieUpLooseEndsForCurrentTool];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[d undoManager] undo];
		[tc selectToolNamed:@"Brush"];
		[t finishEventCycle];
	}];

	// The same with a selection made by pressing and holding (a borrowed
	// selection tool), pasted while it's still up: the copied objects stay
	// where they are
	__block NSPoint heldFirst, heldSecond;
	[self then:0.2 do:^{
		[t check:[[top instances] count] == 2 what:@"objects: (undo takes the paste away)"];
		heldFirst = [first origin];
		heldSecond = [second origin];
		[[t view] selectInstance:nil];
		[t mouse:NSEventTypeLeftMouseDown at:[t viewPointOfWorld:NSMakePoint(60, 60)] flags:0];
	}];
	[self waitUntil:^BOOL{ return [[d toolbox] isBorrowing]; } timeout:3];
	[self then:0.1 do:^{
		[t continueDrag:[NSArray arrayWithObjects:[NSValue valueWithPoint:[t viewPointOfWorld:NSMakePoint(520, 60)]],
						 [NSValue valueWithPoint:[t viewPointOfWorld:NSMakePoint(520, 400)]],
						 [NSValue valueWithPoint:[t viewPointOfWorld:NSMakePoint(60, 400)]],
						 [NSValue valueWithPoint:[t viewPointOfWorld:NSMakePoint(61, 62)]], nil]
				   from:[t viewPointOfWorld:NSMakePoint(60, 60)]];
	}];
	[self then:0.2 do:^{
		[t check:[[d toolbox] isBorrowing] && [[[t view] selectedInstances] count] == 2 what:@"objects: (a held selection takes in the two objects)"];
		[d copy:nil];
		[d paste:nil];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		NSArray *pasted = [[t view] selectedInstances];
		[t check:NSEqualPoints([first origin], heldFirst) && NSEqualPoints([second origin], heldSecond)
			what:[NSString stringWithFormat:@"objects: pasting over a held selection leaves the copied objects where they were (%.0f,%.0f)", [first origin].x, [first origin].y]];
		[t check:[[top instances] count] == 4 && [pasted count] == 2 && ![pasted containsObject:first] && ![pasted containsObject:second]
			what:@"objects: ...and the pasted ones are new, picked with the pasted drawing"];
		[[d toolbox] tieUpLooseEndsForCurrentTool];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[d undoManager] undo];
		[tc selectToolNamed:@"Brush"];
		[t finishEventCycle];
	}];

	// Turning: the round handle above the one picked object turns it about
	// its middle (dragged from straight up round to the right: a quarter
	// turn clockwise, which it catches on exactly)
	[self then:0.2 do:^{
		[t check:[[top instances] count] == 2 what:@"objects: (undo takes the paste away)"];
		[[t view] selectInstance:second];
		CGFloat vs = [[t view] scaleFactor];
		[t drag:[t dragFromWorld:NSMakePoint(430, 300 - 25 / vs) to:NSMakePoint(475, 321)] flags:0];
	}];
	[self then:0.2 do:^{
		NSRect r = [top worldRectOfInstance:second];
		[t check:[second rotation] == (CGFloat)M_PI_2 && NSEqualPoints([second origin], NSMakePoint(400, 300)) && NSEqualRects(r, NSMakeRect(410, 290, 40, 60))
			 what:[NSString stringWithFormat:@"objects: dragging the round handle turns it about its middle (%.2f°, %@)",
				   [second rotation] * 180 / M_PI, NSStringFromRect(r)]];
		[t check:[top instanceAtWorldPoint:NSMakePoint(430, 294) slop:0] == second && [top instanceAtWorldPoint:NSMakePoint(404, 320) slop:0] == nil
			 what:@"objects: it's picked up where it shows now, not where it used to be"];
		[[t window] setAlphaValue:1.0];
		[t snap:@"objects-turned"];
		[[t window] setAlphaValue:0.0];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:[second rotation] == 0 && NSEqualPoints([second origin], NSMakePoint(400, 300)) what:@"objects: undo turns it back"];
		// With Shift it goes in steps of 15°: let go at about 58°, get 60°
		CGFloat vs = [[t view] scaleFactor];
		[t drag:[t dragFromWorld:NSMakePoint(430, 300 - 25 / vs) to:NSMakePoint(470, 295)] flags:NSEventModifierFlagShift];
	}];
	[self then:0.2 do:^{
		[t check:fabs([second rotation] - M_PI / 3) < 1e-9
			 what:[NSString stringWithFormat:@"objects: with Shift it turns in steps of 15° (%.2f°)", [second rotation] * 180 / M_PI]];
		// Copied and pasted, the copy's turned too
		[d copy:nil];
		[d paste:nil];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWObjectInstance *pasted = [[t view] selectedInstance];
		[t check:pasted && pasted != second && fabs([pasted rotation] - M_PI / 3) < 1e-9 what:@"objects: a copy of a turned one is turned as far"];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[t view] selectInstance:second];
		[d straightenObject:nil];
		[t check:[second rotation] == 0 && [[top instances] count] == 2 what:@"objects: Straighten puts it the right way up"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:fabs([second rotation] - M_PI / 3) < 1e-9 what:@"objects: (undo of Straighten turns it again)"];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];

	// Turning a drawn selection by its handle: a bar with a foot at its left
	// end, a quarter turn clockwise. The foot ends up at the top, on the left.
	[self then:0.2 do:^{
		[t check:[second rotation] == 0 what:@"objects: (undo takes the turn away)"];
		[[t view] selectInstance:nil];
		[t paintRect:NSMakeRect(250, 300, 80, 20) color:[NSColor blackColor] inDocument:d];
		[t paintRect:NSMakeRect(250, 320, 20, 10) color:[NSColor blackColor] inDocument:d];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Selection"];
		[t drag:[t dragFromWorld:NSMakePoint(240, 290) to:NSMakePoint(340, 340)] flags:0];
	}];
	[self then:0.2 do:^{
		SWSelectionTool *sel = (SWSelectionTool *)[[d toolbox] currentTool];
		NSPoint so = [[d dataSource] origin], knob = [sel turnHandle];
		[t check:[sel isSelected] && [sel isOnSelection:knob] && fabs(knob.x + so.x - 290) < 1 && knob.y + so.y < 290
			 what:@"selection: a round handle stands above it"];
		[[t window] setAlphaValue:1.0];
		[t snap:@"selection-turn-handle"];
		[[t window] setAlphaValue:0.0];
		[t drag:[t dragFromWorld:NSMakePoint(knob.x + so.x, knob.y + so.y) to:NSMakePoint(350, 316)] flags:0];
	}];
	[self then:0.2 do:^{
		SWSelectionTool *sel = (SWSelectionTool *)[[d toolbox] currentTool];
		NSPoint so = [[d dataSource] origin];
		NSRect r = NSOffsetRect([sel clippingRect], so.x, so.y);
		[t check:[sel isSelected] && NSEqualRects(r, NSMakeRect(265, 265, 50, 100))
			 what:[NSString stringWithFormat:@"selection: dragging the handle round turns the selection (%@)", NSStringFromRect(r)]];
		[[t window] setAlphaValue:1.0];
		[t snap:@"selection-turned"];
		[[t window] setAlphaValue:0.0];
		[tc selectToolNamed:@"Brush"];	// puts it down
		[[t view] activeLayerDidChange];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [top dataSource];
		NSUInteger bar = SWInkPixels(ds, NSMakeRect(285, 275, 20, 80)), foot = SWInkPixels(ds, NSMakeRect(275, 275, 10, 20));
		NSUInteger all = SWInkPixels(ds, NSMakeRect(235, 255, 120, 120));
		[t check:bar == 1600 && foot == 200 && all == 1800
			 what:[NSString stringWithFormat:@"selection: a quarter turn moves the drawing pixel for pixel, clockwise (bar %lu, foot %lu, all %lu)",
				   (unsigned long)bar, (unsigned long)foot, (unsigned long)all]];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [top dataSource];
		[t check:SWInkPixels(ds, NSMakeRect(250, 300, 80, 20)) == 1600 && SWInkPixels(ds, NSMakeRect(250, 320, 20, 10)) == 200
			 && SWInkPixels(ds, NSMakeRect(235, 255, 120, 120)) == 1800
			 what:@"selection: one undo turns it back"];
		// Any other angle: the drawing is still all there, just tilted
		[tc selectToolNamed:@"Selection"];
		[t drag:[t dragFromWorld:NSMakePoint(240, 290) to:NSMakePoint(340, 340)] flags:0];
	}];
	[self then:0.2 do:^{
		SWSelectionTool *sel = (SWSelectionTool *)[[d toolbox] currentTool];
		NSPoint so = [[d dataSource] origin], knob = [sel turnHandle];
		[t drag:[t dragFromWorld:NSMakePoint(knob.x + so.x, knob.y + so.y) to:NSMakePoint(330, 280)] flags:0];
	}];
	[self then:0.2 do:^{
		// ...and turned again, back the other way, to where it started: the
		// handle's above it again, and the drawing comes back exactly
		SWSelectionTool *sel = (SWSelectionTool *)[[d toolbox] currentTool];
		NSPoint so = [[d dataSource] origin], knob = [sel turnHandle];
		CGFloat turned = atan2(280 - 315, 330 - 290) + M_PI_2;	// how far the first drag went
		NSRect r = NSOffsetRect([sel clippingRect], so.x, so.y);
		[t check:NSWidth(r) > 100 && NSHeight(r) > 50 && fabs(NSMidX(r) - 290) <= 1 && fabs(NSMidY(r) - 315) <= 1
			 what:[NSString stringWithFormat:@"selection: tilted, it takes up more room about the same middle (%@)", NSStringFromRect(r)]];
		[[t window] setAlphaValue:1.0];
		[t snap:@"selection-tilted"];
		[[t window] setAlphaValue:0.0];
		NSPoint c = NSMakePoint(290, 315);
		NSPoint back = NSMakePoint(c.x + 60 * cos(-M_PI_2 - turned), c.y + 60 * sin(-M_PI_2 - turned));
		[t drag:[t dragFromWorld:NSMakePoint(knob.x + so.x, knob.y + so.y) to:back] flags:0];
	}];
	[self then:0.2 do:^{
		SWSelectionTool *sel = (SWSelectionTool *)[[d toolbox] currentTool];
		NSPoint so = [[d dataSource] origin];
		NSRect r = NSOffsetRect([sel clippingRect], so.x, so.y);
		[t check:NSEqualRects(r, NSMakeRect(240, 290, 100, 50))
			 what:[NSString stringWithFormat:@"selection: turned back, it's the size it was (%@)", NSStringFromRect(r)]];
		[tc selectToolNamed:@"Brush"];
		[[t view] activeLayerDidChange];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [top dataSource];
		[t check:SWInkPixels(ds, NSMakeRect(250, 300, 80, 20)) == 1600 && SWInkPixels(ds, NSMakeRect(250, 320, 20, 10)) == 200
			 && SWInkPixels(ds, NSMakeRect(235, 255, 120, 120)) == 1800
			 what:@"selection: turning there and back again loses nothing (no blur from turning twice)"];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];

	// Objects inside a selection go round with it, and turn as far; moving it
	// afterwards still carries them; one undo takes it all back
	[self then:0.2 do:^{
		[[d undoManager] undo];		// the bar and its foot
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:SWInkPixels([top dataSource], NSMakeRect(235, 255, 120, 120)) == 0 what:@"selection: (the bar is undone)"];
		[t paintRect:NSMakeRect(380, 360, 20, 20) color:[NSColor blackColor] inDocument:d];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Selection"];
		[t drag:[t dragFromWorld:NSMakePoint(370, 290) to:NSMakePoint(470, 390)] flags:0];
	}];
	[self then:0.2 do:^{
		SWSelectionTool *sel = (SWSelectionTool *)[[d toolbox] currentTool];
		NSPoint so = [[d dataSource] origin], knob = [sel turnHandle];
		[t check:[sel isSelected] && [[[t view] selectedInstances] isEqualToArray:[NSArray arrayWithObject:second]]
			 what:@"selection: (a selection round a drawing and an object)"];
		[t drag:[t dragFromWorld:NSMakePoint(knob.x + so.x, knob.y + so.y) to:NSMakePoint(490, 341)] flags:0];
	}];
	[self then:0.2 do:^{
		[t check:[second rotation] == (CGFloat)M_PI_2 && NSEqualPoints([second origin], NSMakePoint(410, 330))
			 what:[NSString stringWithFormat:@"selection: an object inside goes round with it and turns as far (%.1f°, at %.0f,%.0f)",
				   [second rotation] * 180 / M_PI, [second origin].x, [second origin].y]];
		[[t window] setAlphaValue:1.0];
		[t snap:@"selection-turned-with-object"];
		[[t window] setAlphaValue:0.0];
		[t drag:[t dragFromWorld:NSMakePoint(420, 340) to:NSMakePoint(430, 340)] flags:0];
	}];
	[self then:0.2 do:^{
		[t check:[second rotation] == (CGFloat)M_PI_2 && NSEqualPoints([second origin], NSMakePoint(420, 330))
			 what:[NSString stringWithFormat:@"selection: moved after turning, it still carries the object (%.0f,%.0f)", [second origin].x, [second origin].y]];
		[tc selectToolNamed:@"Brush"];
		[[t view] activeLayerDidChange];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [top dataSource];
		[t check:SWInkPixels(ds, NSMakeRect(390, 300, 20, 20)) == 400 && SWInkPixels(ds, NSMakeRect(380, 360, 20, 20)) == 0
			 && [second rotation] == (CGFloat)M_PI_2
			 what:@"selection: put down, the drawing and the object stay turned"];
		[[d undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [top dataSource];
		[t check:SWInkPixels(ds, NSMakeRect(380, 360, 20, 20)) == 400 && [second rotation] == 0 && NSEqualPoints([second origin], NSMakePoint(400, 300))
			 what:[NSString stringWithFormat:@"selection: one undo puts the drawing and the object back (%.1f°, %.0f,%.0f)",
				   [second rotation] * 180 / M_PI, [second origin].x, [second origin].y]];
		[[d undoManager] undo];		// the little square
		[t finishEventCycle];
	}];

	// Names
	[self then:0.2 do:^{
		[t check:[[top instances] count] == 2 && SWInkPixels([top dataSource], NSMakeRect(370, 290, 100, 100)) == 0 what:@"objects: (back to two objects and no stray drawing)"];
		[d renameObject:o to:@"  Cat\n"];
		[t check:[[o name] isEqualToString:@"Cat"] what:@"objects: an object can be renamed (trimmed to one line)"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[d undoManager] undo];
		[t check:[[o name] isEqualToString:@"Object 1"] what:@"objects: undo gives it its old name"];
		[[t view] selectInstance:first];
		[d renameSelection:nil];
	}];
	[self then:0.6 do:^{
		id panel = [[d valueForKey:@"chrome"] valueForKey:@"objectsPanel"];
		NSTextField *field = [panel valueForKey:@"renameField"];
		[t check:field != nil && [[field stringValue] isEqualToString:@"Object 1"] what:@"objects: Edit ▸ Rename… opens the list with its name ready to type over"];
		[field setStringValue:@"Lamp"];
		[[field window] makeFirstResponder:nil];
	}];
	[self then:0.3 do:^{
		[t check:[[o name] isEqualToString:@"Lamp"] what:@"objects: typing a new name renames it"];
		[[[d valueForKey:@"chrome"] valueForKey:@"objectsPanel"] close];

		// A box to rename
		[t paintRect:NSMakeRect(600, 100, 200, 4) color:[NSColor blackColor] inDocument:d];
		[t paintRect:NSMakeRect(600, 296, 200, 4) color:[NSColor blackColor] inDocument:d];
		[t paintRect:NSMakeRect(600, 100, 4, 200) color:[NSColor blackColor] inDocument:d];
		[t paintRect:NSMakeRect(796, 100, 4, 200) color:[NSColor blackColor] inDocument:d];
		NSPoint io = [[d dataSource] origin];
		[d dreamClickAtImagePoint:NSMakePoint(700 - io.x, 200 - io.y) removing:NO];
		box = [[[top portals] lastObject] retain];
		[[t view] selectInstance:nil];
		[d enterPortal:box];
	}];
	[self waitUntil:^BOOL{ return [d currentLayer] != top && ![[d paintView] isTransitioning]; } timeout:5];
	[self then:0.3 do:^{
		[d renameSelection:nil];
		NSTextField *field = [[d valueForKey:@"chrome"] valueForKey:@"crumbField"];
		[t check:field != nil && [[field stringValue] isEqualToString:[box name]] what:@"boxes: inside one, Rename… turns its name at the bottom into a text field"];
		[field setStringValue:@"Kitchen"];
		[[field window] makeFirstResponder:nil];
	}];
	[self then:0.3 do:^{
		[t check:[[box name] isEqualToString:@"Kitchen"] && [[d valueForKey:@"chrome"] valueForKey:@"crumbField"] == nil
			 what:@"boxes: typing a new name renames the box"];
		[[t window] setAlphaValue:1.0];
		[t snap:@"boxes-renamed"];
		[[t window] setAlphaValue:0.0];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[d undoManager] undo];
		[t check:![[box name] isEqualToString:@"Kitchen"] what:@"boxes: undo gives it its old name"];
		[[d undoManager] redo];
		[d jumpToLayer:top];
	}];
	[self waitUntil:^BOOL{ return [d currentLayer] == top && ![[d paintView] isTransitioning]; } timeout:5];

	// Saved, and sent to another copy of the board
	__block SWDocument *other = nil;
	__block SWBoardSync *syncA = nil, *syncB = nil;
	[self then:0.2 do:^{
		NSData *before = [d sharedBoardArchive];
		other = [[[NSDocumentController sharedDocumentController] makeUntitledDocumentOfType:kSWCanvasDocumentType error:NULL] retain];
		[other readFromData:before ofType:kSWCanvasDocumentType error:NULL];
		syncA = [[SWBoardSync alloc] initWithDocument:d];
		syncB = [[SWBoardSync alloc] initWithDocument:other];
		[syncA takeBaseline];
		[syncB takeBaseline];
		[d setInstanceStates:[NSArray arrayWithObject:SWMakeInstanceState(second, NSMakePoint(390, 290), 1.5, 0.5)] onCanvas:top];
		[d renamePortal:box to:@"Attic"];
		[d renameObject:o to:@"Chair"];
		NSArray *ops = [syncA collectLocalChangesComparingPixels:YES];
		[syncB applyOps:ops];
		SWObjectInstance *b2 = [[other rootLayer] instanceWithUID:[second uid]];
		SWPortal *box2 = [[other rootLayer] portalWithUID:[box uid]];
		SWObject *o2 = [[[other rootLayer] objectLibrary] objectWithUID:[o uid]];
		[t check:b2 && [b2 scale] == 1.5 && [b2 rotation] == 0.5 && NSEqualPoints([b2 origin], NSMakePoint(390, 290)) && [[box2 name] isEqualToString:@"Attic"]
			 && [[o2 name] isEqualToString:@"Chair"]
			 what:[NSString stringWithFormat:@"objects: a shared board gets the new size and turn, the box's and the object's names (%lu ops)", (unsigned long)[ops count]]];
		[t check:[[syncA collectLocalChangesComparingPixels:YES] count] == 0 && [[syncB collectLocalChangesComparingPixels:YES] count] == 0
			 what:@"objects: ... and nothing echoes back"];

		NSData *data = [d sharedBoardArchive];
		NSDictionary *file = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
		SWLayer *again = [SWLayer layerWithArchive:[file objectForKey:@"root"]];
		SWObjectInstance *b3 = [again instanceWithUID:[second uid]];
		[t check:b3 && [b3 scale] == 1.5 && [b3 rotation] == 0.5 && [[[again portalWithUID:[box uid]] name] isEqualToString:@"Attic"]
			 what:@"objects: saving and opening keeps sizes, turns and names"];
		// Turned back upright, the other board hears that too
		[d setInstanceStates:[NSArray arrayWithObject:SWMakeInstanceState(second, NSMakePoint(390, 290), 1.5, 0)] onCanvas:top];
		[syncB applyOps:[syncA collectLocalChangesComparingPixels:YES]];
		[t check:[b2 rotation] == 0 && [b2 scale] == 1.5 what:@"objects: ...and hears when it's straightened again"];

		[syncA release];
		[syncB release];
		[other close];
		[other release];
		[d updateChangeCount:NSChangeCleared];
		[d close];
		[d release];
		[o release];
		[box release];
		[first release];
		[second release];
	}];
}

#pragma mark The script

- (void)then:(NSTimeInterval)delay do:(void (^)(void))block
{
	[steps addObject:[NSArray arrayWithObjects:[NSNumber numberWithDouble:delay], [[block copy] autorelease], nil]];
}

// A step that waits, up to a deadline, for something to become true.
// Animations are timer-driven, and macOS runs the timers of this hidden test
// window in bursts, so waiting on the outcome is steadier than a fixed delay.
- (void)waitUntil:(BOOL (^)(void))condition timeout:(NSTimeInterval)timeout
{
	[steps addObject:[NSArray arrayWithObjects:[NSNumber numberWithDouble:0], [[^{} copy] autorelease],
					  [[condition copy] autorelease], [NSNumber numberWithDouble:timeout], nil]];
}

- (BOOL)morphSettled
{
	return [[self chrome] valueForKey:@"morphTimer"] == nil;
}

- (void)runNext
{
	if ([steps count] > 0 && [[steps objectAtIndex:0] count] > 2)
	{
		NSArray *wait = [steps objectAtIndex:0];
		BOOL (^condition)(void) = [wait objectAtIndex:2];
		CFTimeInterval now = CACurrentMediaTime();
		if (waitStart == 0)
			waitStart = now;
		if (!condition() && now - waitStart < [[wait objectAtIndex:3] doubleValue])
		{
			[self performSelector:@selector(runNext) withObject:nil afterDelay:0.05];
			return;
		}
		waitStart = 0;
		[steps removeObjectAtIndex:0];
	}
	if ([steps count] == 0)
	{
		NSInteger failed = failures;
		printf("selftest finished: %ld failure(s)\n", (long)failed);
		fflush(stdout);
		// Don't leave a crash-looking quit behind for state restoration
		[[NSUserDefaults standardUserDefaults] synchronize];
		SWSelfTest *done = gSelfTest;
		gSelfTest = nil;
		[done release];
		exit(failed ? 1 : 0);
	}
	NSArray *step = [[[steps objectAtIndex:0] retain] autorelease];
	[steps removeObjectAtIndex:0];
	void (^block)(void) = [step objectAtIndex:1];
	block();
	[self performSelector:@selector(runNext) withObject:nil afterDelay:[[step objectAtIndex:0] doubleValue]];
}

- (void)start
{
	outDir = [[[[NSProcessInfo processInfo] environment] objectForKey:@"SELFTEST_OUT"] retain];

	[[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:NULL];
	steps = [[NSMutableArray alloc] init];
	if ([[[[NSProcessInfo processInfo] environment] objectForKey:@"SELFTEST_ONLY"] isEqualToString:@"cloud"])
	{
		[self testCloud];
		[self runNext];
		return;
	}
	if ([[[[NSProcessInfo processInfo] environment] objectForKey:@"SELFTEST_ONLY"] isEqualToString:@"link"])
	{
		[self then:0.5 do:^{ [gSelfTest paintRect:NSMakeRect(40, 40, 120, 80) color:[NSColor systemOrangeColor] inDocument:[gSelfTest doc]]; }];
		[self testMacLink];
		[self runNext];
		return;
	}
	if ([[[[NSProcessInfo processInfo] environment] objectForKey:@"SELFTEST_ONLY"] isEqualToString:@"objects"])
	{
		[self testObjects];
		[self testObjectEditing];
		[self runNext];
		return;
	}
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	__block SWSelfTest *t = self;
	__block SWPortal *box1 = nil;

	if (![self doc])
		[[NSDocumentController sharedDocumentController] openUntitledDocumentAndDisplay:YES error:NULL];
	printf("selftest: driving %s\n", [[[self doc] displayName] UTF8String]);
	fflush(stdout);

	[self then:0.2 do:^{
		[t check:[t doc] != nil what:@"a document window opened"];
		[t check:[[[t view] canvasLayer] parent] == nil what:@"starts on the top-level canvas"];
		// Invisible, but still drawing and taking events
		[[t window] setAlphaValue:0.0];
		if ([tc respondsToSelector:@selector(window)])
			[[(id)tc window] setAlphaValue:0.0];
		[t check:[[t doc] isBlank] what:@"a new window starts blank (opening a file would replace it)"];
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:2];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(60, 60)],
				 [NSValue valueWithPoint:NSMakePoint(90, 60)], nil] flags:0];
		[t check:![[t doc] isBlank] what:@"...not once something's drawn"];
		[tc selectToolNamed:@"Eraser"];
		[tc setLineWidthDisplay:10];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(50, 60)],
				 [NSValue valueWithPoint:NSMakePoint(100, 60)], nil] flags:0];
		[t check:[[t doc] isBlank] what:@"...and blank again once it's all erased"];
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:2];

		// The hand-drawn closed square from the sketch, with writing inside
		[t drag:[t handBoxFrom:NSMakePoint(380, 170) to:NSMakePoint(620, 330)] flags:0];
		[t drag:[t scribbleAt:NSMakePoint(420, 230) width:150] flags:0];
		[t drag:[t scribbleAt:NSMakePoint(440, 280) width:110] flags:0];
		// ...and an open shape next to it
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(700, 180)],
				 [NSValue valueWithPoint:NSMakePoint(860, 185)], [NSValue valueWithPoint:NSMakePoint(860, 320)],
				 [NSValue valueWithPoint:NSMakePoint(720, 320)], nil] flags:0];
		[t check:[t darkPixelsInViewRect:NSMakeRect(370, 160, 270, 190)] > 400 what:@"the brush draws the box"];
		[t check:[t renderedDarkPixelsInViewRect:NSMakeRect(370, 160, 270, 190)] > 400 what:@"the tiles show the ink on screen"];
		[t check:[t renderedDarkPixelsInViewRect:NSMakeRect(40, 500, 200, 150)] == 0 what:@"empty canvas renders as canvas colour"];
	}];
	[self then:0.3 do:^{
		[t check:[[t doc] isDocumentEdited] what:@"drawing marks the document as edited"];
		[t snap:@"drawn"];
	}];

	// The toolbox: a small notch hanging from the top edge, which grows into
	// the toolbar when it's clicked
	[self then:0.1 do:^{
		NSRect bar = [[[t chrome] toolbar] frame], content = [[[t window] contentView] bounds];
		[t check:![[t chrome] expanded] && NSWidth(bar) < 160 && NSHeight(bar) < 16 what:@"the toolbox starts as a small notch"];
		[t check:NSMaxY(bar) == NSMaxY(content) && fabs(NSMidX(bar) - NSMidX(content)) <= 1 what:@"...hanging from the middle of the top edge"];
		// Hovering at the top edge isn't enough
		[t mouse:NSEventTypeMouseMoved at:NSMakePoint(NSMidX([[t view] bounds]) + 10, 4) flags:0];
	}];
	[self then:0.4 do:^{
		[t check:![[t chrome] expanded] && [t morphSettled] what:@"hovering the notch doesn't open it"];
		// A drag on the notch moves the window instead of opening it
		NSPoint at = [t notchPoint];
		[NSApp postEvent:[t windowEvent:NSEventTypeLeftMouseDragged at:NSMakePoint(at.x + 40, at.y - 10) clicks:1] atStart:NO];
		[t windowMouse:NSEventTypeLeftMouseDown at:at];
		[t windowMouse:NSEventTypeLeftMouseUp at:NSMakePoint(at.x + 40, at.y - 10)];
	}];
	[self then:0.4 do:^{
		[t check:![[t chrome] expanded] what:@"dragging the notch doesn't open it"];
		[t startSampling];
		NSPoint at = [t notchPoint];
		[t windowMouse:NSEventTypeLeftMouseDown at:at];
		[t windowMouse:NSEventTypeLeftMouseUp at:at];
	}];
	[self waitUntil:^BOOL{ return [[t chrome] expanded] && [t morphSettled]; } timeout:4];
	[self then:0.1 do:^{
		NSArray *frames = [t stopSampling];
		NSRect bar = [[[t chrome] toolbar] frame], content = [[[t window] contentView] bounds];
		printf("  toolbar %.0f x %.0f in a %.0f-wide window (min %.0f)\n", NSWidth(bar), NSHeight(bar),
			   NSWidth(content), [[t window] contentMinSize].width);
		[t check:[[t chrome] expanded] && NSHeight(bar) >= 40 && NSMaxY(bar) == NSMaxY(content) what:@"clicking the notch grows it into the toolbar"];
		[t check:fabs(NSMidX(bar) - NSMidX(content)) <= 1 what:@"...still centred"];
		CGFloat maxW = 0, maxH = 0;
		for (NSValue *v in frames) { maxW = MAX(maxW, NSWidth([v rectValue])); maxH = MAX(maxH, NSHeight([v rectValue])); }
		printf("  opening: %lu frames, widest %.0f (settles at %.0f), deepest %.1f (settles at %.0f)\n",
			   (unsigned long)[frames count], maxW, NSWidth(bar), maxH, NSHeight(bar));
		[t check:maxW <= NSWidth(bar) + 0.5 && maxH <= NSHeight(bar) + 0.5 what:@"...without overshooting"];
		[t filmstrip:frames name:@"notch-opening"];
		[t snap:@"toolbar-open"];
		
		// A click on a tool in the notch, through the window: the notch
		// sits under the invisible title bar, which mustn't eat it
		NSButton *eraser = [[[t chrome] valueForKey:@"toolButtons"] objectForKey:@"Eraser"];
		NSPoint at = [eraser convertPoint:NSMakePoint(NSMidX([eraser bounds]), NSMidY([eraser bounds])) toView:nil];
		[t windowMouse:NSEventTypeLeftMouseDown at:at];
		[t windowMouse:NSEventTypeLeftMouseUp at:at];
		[t check:[[tc currentTool] isEqualToString:@"Eraser"] what:@"clicking a tool in the notch picks it"];
		
		// A double-click on the notch is the title bar's double-click
		NSString *action = [[NSUserDefaults standardUserDefaults] stringForKey:@"AppleActionOnDoubleClick"];
		zoomsOnDoubleClick = !action || [action isEqualToString:@"Maximize"] || [action isEqualToString:@"Fill"];
		frameBeforeZoom = [[t window] frame];
		if (zoomsOnDoubleClick)
		{
			NSView *notch = [[t chrome] toolbar];
			NSPoint edge = [notch convertPoint:NSMakePoint(NSMinX([notch bounds]) + [[[t chrome] toolbar] flare] + 4, NSMidY([notch bounds])) toView:nil];
			[t windowMouse:NSEventTypeLeftMouseDown at:edge clicks:2];
			[t windowMouse:NSEventTypeLeftMouseUp at:edge clicks:2];
		}
	}];
	[self waitUntil:^BOOL{ return !t->zoomsOnDoubleClick || !NSEqualRects([[t window] frame], t->frameBeforeZoom); } timeout:3];
	[self then:0.3 do:^{
		if (t->zoomsOnDoubleClick)
		{
			[t check:!NSEqualRects([[t window] frame], t->frameBeforeZoom) && [[t chrome] expanded]
				what:@"double-clicking the open toolbar's edge zooms the window, like a title bar"];
			[[t window] setFrame:t->frameBeforeZoom display:YES];
		}
		else
			printf("  (title-bar double-click is set to something other than zoom here; not checked)\n");
		// The widest it gets: a shape tool adds its fill-style button
		[tc selectToolNamed:@"Rectangle"];
		[[t chrome] setPinned:YES];
	}];
	[self waitUntil:^BOOL{ return [t morphSettled]; } timeout:4];
	[self then:0.1 do:^{
		NSRect bar = [[[t chrome] toolbar] frame];
		printf("  toolbar with a shape tool: %.0f wide\n", NSWidth(bar));
		[t check:NSWidth(bar) + 84 + 12 <= [[t window] contentMinSize].width what:@"...even with a shape tool's options, clear of the traffic lights"];
		// Squeeze the window to its narrowest: the toolbar slides clear of the traffic lights
		NSRect oldFrame = [[t window] frame];
		NSRect narrow = oldFrame;
		narrow.size.width = [[t window] frameRectForContentRect:NSMakeRect(0, 0, [[t window] contentMinSize].width, 100)].size.width;
		[[t window] setFrame:narrow display:YES];
		NSRect squeezed = [[[t chrome] toolbar] frame];
		[t check:NSMinX(squeezed) >= 84 && NSMaxX(squeezed) <= NSWidth([[[t window] contentView] bounds])
			what:@"in the narrowest window the toolbar clears the traffic lights"];
		[[t window] setFrame:oldFrame display:YES];
		[t check:fabs(NSMidX([[[t chrome] toolbar] frame]) - NSMidX([[[t window] contentView] bounds])) <= 1
			what:@"...and re-centres when the window widens"];
		NSUInteger style = [tc fillStyle];
		NSButton *styleButton = [[t chrome] valueForKey:@"fillControl"];
		[styleButton performClick:nil];
		[t check:[tc fillStyle] == (style + 1) % 3 what:@"the shape-style button cycles the fill style"];
		[tc setFillStyle:(SWFillStyle)style];
		[t snap:@"toolbar-shape-tool"];
		[tc selectToolNamed:@"Brush"];
		[[t chrome] setPinned:NO];
		[t startSampling];
		[[t chrome] pointerMovedTo:NSMakePoint(40, 40)];
	}];
	[self waitUntil:^BOOL{ return ![[t chrome] expanded] && [t morphSettled]; } timeout:4];
	[self then:0.1 do:^{
		NSArray *frames = [t stopSampling];
		[t filmstrip:frames name:@"notch-closing"];
		[t check:![[t chrome] expanded] && NSWidth([[[t chrome] toolbar] frame]) < 160 what:@"unpinned and left alone, it folds back into the notch"];
		[t snap:@"toolbar-folded"];
		
		// The colour swatches and the stroke widths (their menus are just
		// containers; what they do is checked here, and the swatches pictured)
		SWCanvasChrome *chrome = [t chrome];
		NSColor *ink = [[[tc foregroundColor] retain] autorelease];
		NSArray *swatches = [NSClassFromString(@"SWCanvasChrome") performSelector:@selector(swatches)];
		[chrome setValue:[NSNumber numberWithBool:YES] forKey:@"editingInk"];
		[chrome performSelector:@selector(swatchChosen:) withObject:[swatches objectAtIndex:5]];
		[t check:[t color:[tc foregroundColor] is:[swatches objectAtIndex:5]] what:@"picking a swatch sets the ink"];
		[tc setForegroundColor:ink];
		NSView *grid = [[(SWSwatchGrid *)[NSClassFromString(@"SWSwatchGrid") alloc]
			initWithColors:swatches current:ink target:nil action:NULL] autorelease];
		[t snapView:grid name:@"swatches"];
		NSMenuItem *five = [[[NSMenuItem alloc] initWithTitle:@"5" action:NULL keyEquivalent:@""] autorelease];
		[five setTag:5];
		NSInteger width = [tc lineWidthDisplay];
		[chrome performSelector:@selector(strokeChosen:) withObject:five];
		[t check:[tc lineWidthDisplay] == 5 what:@"the stroke menu sets the width"];
		[tc setLineWidthDisplay:width];
	}];

	[self then:0.2 do:^{
		[tc selectToolNamed:@"Dream"];
		[t click:NSMakePoint(780, 250) flags:0];
		[t check:[[[[t view] canvasLayer] portals] count] == 0 what:@"an open shape can't become a dream box"];
	}];
	[self then:0.4 do:^{ [t snap:@"open-shape-refused"]; }];

	[self then:3.0 do:^{}];	// let the message fade
	[self then:0.2 do:^{
		[t click:NSMakePoint(400, 200) flags:0];
		NSArray *portals = [[[t view] canvasLayer] portals];
		[t check:[portals count] == 1 what:@"clicking inside the closed box makes it a dream box"];
		box1 = [portals lastObject];
		[t check:[box1 containsWorldPoint:[[t view] worldPointFromImagePoint:NSZeroPoint]] == NO what:@"the box doesn't cover the rest of the canvas"];
		NSRect vis = [[t view] visibleWorldRect];
		NSPoint insideText = NSMakePoint(NSMinX(vis) + 470, NSMinY(vis) + 232);
		[t check:[box1 containsWorldPoint:insideText] what:@"writing inside the box is part of the box"];
		[t mouse:NSEventTypeMouseMoved at:NSMakePoint(500, 300) flags:0];
	}];
	[self then:0.4 do:^{ [t snap:@"dreamed-hover"]; }];

	[self then:0.08 do:^{
		[t click:NSMakePoint(500, 300) flags:0];
		[t check:[[t view] isTransitioning] what:@"clicking the dream box starts the dive"];
	}];
	[self then:0.25 do:^{ [t snap:@"diving-early"]; }];
	[self then:0.0 do:^{ [t snap:@"diving-late"]; }];
	[self waitUntil:^BOOL{ return ![[t view] isTransitioning]; } timeout:4];
	[self then:0.2 do:^{
		SWLayer *l = [[t view] canvasLayer];
		[t check:[l parent] != nil && [l portal] == box1 what:@"we're inside Box 1's own canvas"];
		[t check:[[l dataSource] contentBounds].size.width == 0 what:@"the new canvas starts empty"];

		[tc selectToolNamed:@"Ellipse"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(120, 120)],
				 [NSValue valueWithPoint:NSMakePoint(330, 300)], nil] flags:0];
		// The paint bucket fills closed shapes, but not the endless outside
		[tc selectToolNamed:@"Fill"];
		[t click:NSMakePoint(225, 210) flags:0];
		[t check:[t darkPixelsInViewRect:NSMakeRect(205, 190, 40, 40)] == 1600 what:@"the paint bucket fills inside a closed ellipse"];
	}];
	// Pouring into the open, endless canvas colours the whole canvas
	[self then:0.2 do:^{
		[t click:NSMakePoint(900, 600) flags:0];
		NSColor *cc = [[[[t view] canvasLayer] dataSource] canvasColor];
		[t check:[t color:cc is:[tc foregroundColor]] what:@"the paint bucket on open canvas colours the infinite canvas"];
		[t check:[t renderedDarkPixelsInViewRect:NSMakeRect(860, 40, 120, 120)] == 120 * 120 what:@"...and it shows everywhere, beyond the drawing"];
	}];
	[self then:0.3 do:^{ [t snap:@"infinite-fill"]; }];
	[self then:0.2 do:^{
		[[[t doc] undoManager] undo];
		NSColor *cc = [[[[t view] canvasLayer] dataSource] canvasColor];
		[t check:[t color:cc is:[NSColor whiteColor]] what:@"undo gives the canvas its colour back"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(205, 190, 40, 40)] == 1600 what:@"...and leaves the ellipse's fill alone"];
		
		[tc selectToolNamed:@"Brush"];
		[t drag:[t handBoxFrom:NSMakePoint(520, 200) to:NSMakePoint(760, 420)] flags:0];
		[t drag:[t scribbleAt:NSMakePoint(560, 300) width:150] flags:0];
		[tc selectToolNamed:@"Dream"];
		[t click:NSMakePoint(540, 240) flags:0];
		[t check:[[[[t view] canvasLayer] portals] count] == 1 what:@"boxes can be dreamed inside a dream"];
	}];
	[self then:0.4 do:^{ [t snap:@"inside-box1"]; }];

	[self then:0.25 do:^{ [t click:NSMakePoint(600, 260) flags:0]; }];
	[self then:0.0 do:^{ [t snap:@"diving-second"]; }];
	[self waitUntil:^BOOL{ return ![[t view] isTransitioning]; } timeout:4];
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		[t drag:[t scribbleAt:NSMakePoint(200, 300) width:500] flags:0];
		[t check:[[[[t view] canvasLayer] pathFromRoot] count] == 3 what:@"two levels deep"];
	}];
	[self then:0.3 do:^{ [t snap:@"two-deep"]; }];

	// Space-drag pans; drawing far away grows the canvas
	[self then:0.2 do:^{
		SWViewState before = [[t view] viewState];
		[t key:@" " code:49 down:YES];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(800, 500)],
				 [NSValue valueWithPoint:NSMakePoint(100, 100)], nil] flags:0];
		[t key:@" " code:49 down:NO];
		SWViewState after = [[t view] viewState];
		[t check:fabs((after.center.x - before.center.x) - 700) < 1 && fabs((after.center.y - before.center.y) - 400) < 1
			what:@"space-drag pans the view"];
		NSRect frameBefore = [[[[t view] canvasLayer] dataSource] worldFrame];
		for (int i = 0; i < 4; i++)
		{
			[t key:@" " code:49 down:YES];
			[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(900, 600)],
					 [NSValue valueWithPoint:NSMakePoint(100, 100)], nil] flags:0];
			[t key:@" " code:49 down:NO];
		}
		[t drag:[t scribbleAt:NSMakePoint(300, 300) width:300] flags:0];
		NSRect frameAfter = [[[[t view] canvasLayer] dataSource] worldFrame];
		[t check:NSWidth(frameAfter) > NSWidth(frameBefore) && NSHeight(frameAfter) > NSHeight(frameBefore)
			what:@"drawing far away grows the canvas"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(290, 280, 320, 40)] > 100 what:@"far-away ink lands where it was drawn"];

		// Scroll-wheel pan and pinch zoom
		CGEventRef cg = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, -50, -30);
		NSEvent *scroll = [NSEvent eventWithCGEvent:cg];
		CFRelease(cg);
		SWViewState s0 = [[t view] viewState];
		[[t view] scrollWheel:scroll];
		SWViewState s1 = [[t view] viewState];
		[t check:s1.center.y != s0.center.y || s1.center.x != s0.center.x what:@"scrolling pans"];
	}];
	[self then:0.3 do:^{ [t snap:@"panned-far"]; }];

	// Back up two levels, with the zoom-out
	[self then:0.25 do:^{ [[t doc] goUpOneLevel:nil]; }];
	[self then:0.0 do:^{ [t snap:@"surfacing"]; }];
	[self waitUntil:^BOOL{ return ![[t view] isTransitioning]; } timeout:4];
	[self then:0.0 do:^{
		[t check:[[[[t view] canvasLayer] pathFromRoot] count] == 2 what:@"⌘↑ goes up one level"];
		[[t doc] goUpOneLevel:nil];
	}];
	[self waitUntil:^BOOL{ return ![[t view] isTransitioning]; } timeout:4];
	[self then:0.2 do:^{
		[t check:[[[t view] canvasLayer] parent] == nil what:@"back on the top-level canvas"];
		[t check:[[box1 child] parent] != nil && [[[box1 child] dataSource] contentBounds].size.width > 0
			what:@"Box 1 keeps what was drawn inside it"];
		// On screen, the box holds only its own ink and a faint tint: nothing from inside
		NSRect boxRect = NSMakeRect(370, 160, 270, 190);
		NSUInteger ink = [t darkPixelsInViewRect:boxRect], shown = [t renderedDarkPixelsInViewRect:boxRect];
		[t check:ink > 400 && shown <= ink * 1.05 + 20 what:@"the box doesn't show a preview of its insides"];
	}];
	[self then:0.2 do:^{ [t snap:@"back-on-top"]; }];

	// Undo / redo of the dream box itself
	[self then:0.0 do:^{
		NSUndoManager *undo = [[t doc] undoManager];
		[undo undo];
		[t check:[[[[t view] canvasLayer] portals] count] == 0 what:@"undo turns the dream box back into a plain shape"];
		[undo redo];
		[t check:[[[[t view] canvasLayer] portals] count] == 1 what:@"redo brings it back"];

		// ⌘-click with an ordinary tool dives too
		[tc selectToolNamed:@"Brush"];
		[t click:NSMakePoint(500, 300) flags:NSEventModifierFlagCommand];
		[t check:[[t view] isTransitioning] what:@"⌘-click with the brush dives in"];
	}];
	[self waitUntil:^BOOL{ return ![[t view] isTransitioning]; } timeout:4];
	[self then:0.0 do:^{
		[t check:[[[t view] canvasLayer] portal] == box1 what:@"...into Box 1"];
		[t check:[[[[[t view] canvasLayer] portals] lastObject] name] != nil &&
			[[[[[[t view] canvasLayer] portals] lastObject] name] isEqualToString:@"Box 1.1"] what:@"nested boxes are numbered under their parent"];
		[[t doc] goToTopLevel:nil];
	}];
	[self waitUntil:^BOOL{ return ![[t view] isTransitioning]; } timeout:4];
	[self then:0.2 do:^{
		[t check:[[[t view] canvasLayer] parent] == nil what:@"Go to Top Level"];

		// Save, reopen, compare
		NSString *savedPath = [t->outDir stringByAppendingPathComponent:@"selftest.compartment"];
		NSError *error = nil;
		BOOL ok = [[t doc] writeToURL:[NSURL fileURLWithPath:savedPath] ofType:kSWCanvasDocumentType error:&error];
		[t check:ok what:@"saves as a .compartment file"];

		SWDocument *copy = [[SWDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:savedPath]
															  ofType:kSWCanvasDocumentType
															   error:&error];
		[t check:copy != nil what:@"the file opens again"];
		SWLayer *root = [copy valueForKey:@"rootLayer"];
		SWPortal *p = [[root portals] lastObject];
		[t check:[[root portals] count] == 1 && [[[p child] portals] count] == 1 what:@"the nested boxes survive the round trip"];
		[t check:[[[[p child] portals] lastObject] child] != nil what:@"the innermost canvas survives too"];
		[t check:NSEqualRects([p bounds], [box1 bounds]) what:@"box shape and position are preserved"];
		[copy release];
		
		// Plain images open as the corner of a new infinite canvas
		NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:50 pixelsHigh:40
			bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
			bytesPerRow:0 bitsPerPixel:32] autorelease];
		NSString *pngPath = [t->outDir stringByAppendingPathComponent:@"image.png"];
		[[rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]] writeToFile:pngPath atomically:YES];
		SWDocument *image = [[SWDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:pngPath] ofType:@"public.png" error:&error];
		SWLayer *imageRoot = [image valueForKey:@"rootLayer"];
		[t check:NSEqualSizes([[imageRoot dataSource] worldFrame].size, NSMakeSize(50, 40)) what:@"a PNG opens as a canvas"];
		[t check:[[image writableTypesForSaveOperation:NSSaveOperation] isEqual:[NSArray arrayWithObject:kSWCanvasDocumentType]]
			what:@"...which saves as a .compartment"];
		[image release];
	}];
	// Resizing a selection by its corner handle
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:2];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(100, 450)],
				 [NSValue valueWithPoint:NSMakePoint(180, 450)], nil] flags:0];
		[t check:[t darkPixelsInViewRect:NSMakeRect(200, 450, 60, 20)] == 0 what:@"(nothing drawn yet where the resize will reach)"];
		[tc selectToolNamed:@"Selection"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(90, 440)],
				 [NSValue valueWithPoint:NSMakePoint(190, 460)], nil] flags:0];
	}];
	[self then:0.3 do:^{
		// Drag the corner where the selection ended to twice the size
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(190, 460)],
				 [NSValue valueWithPoint:NSMakePoint(290, 480)], nil] flags:0];
	}];
	[self then:0.3 do:^{
		[t snap:@"selection-resized"];
		[tc selectToolNamed:@"Brush"];	// lets go of the selection
	}];
	[self then:0.3 do:^{
		[t check:[t darkPixelsInViewRect:NSMakeRect(200, 450, 60, 20)] > 40 what:@"dragging a selection's corner handle resizes it"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(95, 445, 90, 10)] < 20 what:@"...leaving nothing behind at the old size"];
	}];

	// Dragging a selection past where the canvas ends: the canvas grows under
	// it instead of cutting it off (zoomed far out, the end is on screen)
	__block SWViewState edgeSavedView;
	__block NSRect edgeFrame;
	__block CGFloat edgeShift = 0;
	[self then:0.2 do:^{
		edgeSavedView = [[t view] viewState];
		[[t view] setScaleFactor:0.1];
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:10];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(300, 400)],
				 [NSValue valueWithPoint:NSMakePoint(340, 400)], nil] flags:0];
		[tc setLineWidthDisplay:2];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		edgeFrame = [ds worldFrame];
		NSRect vis = [[t view] visibleWorldRect];
		CGFloat k = [[t view] scaleFactor];
		CGFloat edgeX = (NSMaxX(edgeFrame) - NSMinX(vis)) * k;
		edgeShift = edgeX - 300 + 30;	// the stroke's left end lands 30pt past the end
		[t check:[t darkPixelsInViewRect:NSMakeRect(295, 395, 50, 10)] > 100 && 340 + edgeShift < NSWidth([[t view] bounds]) - 20
			what:@"(a stroke, and the canvas's end on screen to its right)"];
		[tc selectToolNamed:@"Selection"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(290, 390)],
				 [NSValue valueWithPoint:NSMakePoint(350, 410)], nil] flags:0];
	}];
	[self then:0.2 do:^{
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(320, 400)],
				 [NSValue valueWithPoint:NSMakePoint(320 + edgeShift, 400)], nil] flags:0];
	}];
	[self then:0.2 do:^{
		[t snap:@"selection-past-edge"];
		[tc selectToolNamed:@"Brush"];	// lets go of the selection
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[t check:NSMaxX([ds worldFrame]) > NSMaxX(edgeFrame) what:@"dragging a selection past the canvas's end grows the canvas"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(295 + edgeShift, 395, 50, 10)] > 100
			what:@"...and the whole selection lands there, nothing cut off"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(295, 395, 50, 10)] == 0 what:@"...leaving nothing where it was"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[[t doc] undoManager] undo];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		NSRect grown = NSMakeRect(NSMaxX(edgeFrame), NSMinY([ds worldFrame]), NSMaxX([ds worldFrame]) - NSMaxX(edgeFrame), NSHeight([ds worldFrame]));
		[t check:[t darkPixelsInViewRect:NSMakeRect(295, 395, 50, 10)] > 100 && SWInkPixels(ds, grown) == 0
			what:@"...and undo puts it back, with the new canvas left blank"];
		[[[t doc] undoManager] redo];
	}];
	// ...and so does a stroke that runs past it: a brush stroke off the right
	// end, then a line off the top
	__block NSPoint edgeTarget;
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:10];
		NSPoint start = NSMakePoint(700, 300);
		[t mouse:NSEventTypeLeftMouseDown at:start flags:0];
		edgeFrame = [ds worldFrame];
		edgeTarget = NSMakePoint((NSMaxX(edgeFrame) - NSMinX([[t view] visibleWorldRect])) * [[t view] scaleFactor] + 60, 300);
		[t check:edgeTarget.x > 760 && edgeTarget.x < NSWidth([[t view] bounds]) - 10
				&& [t darkPixelsInViewRect:NSMakeRect(690, 290, edgeTarget.x - 690, 20)] == 0
			what:@"(the canvas's end on screen to the right of a stroke's start, nothing drawn there)"];
		[t continueDrag:[NSArray arrayWithObject:[NSValue valueWithPoint:edgeTarget]] from:start];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[t snap:@"stroke-past-edge"];
		[t check:NSMaxX([ds worldFrame]) > NSMaxX(edgeFrame) what:@"a brush stroke that runs past the canvas's end grows the canvas"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(edgeTarget.x - 45, 295, 40, 10)] > 2000
			what:@"...and the stroke is all there, to its far end"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(720, 295, 40, 10)] > 2000 && [t darkPixelsInViewRect:NSMakeRect(720, 310, 40, 10)] == 0
			what:@"...with the part drawn before the canvas grew still where it was drawn"];
		[[[t doc] undoManager] undo];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[t check:[t darkPixelsInViewRect:NSMakeRect(690, 290, edgeTarget.x - 690, 20)] == 0 what:@"...and undo takes the whole stroke away"];
		[tc selectToolNamed:@"Line"];
		NSPoint start = NSMakePoint(200, 400);
		[t mouse:NSEventTypeLeftMouseDown at:start flags:0];
		edgeFrame = [ds worldFrame];
		edgeTarget = NSMakePoint(200, (NSMaxY(edgeFrame) - NSMinY([[t view] visibleWorldRect])) * [[t view] scaleFactor] + 40);
		[t check:edgeTarget.y > 460 && edgeTarget.y < NSHeight([[t view] bounds]) - 10
				&& [t darkPixelsInViewRect:NSMakeRect(190, 390, 20, edgeTarget.y - 390)] == 0
			what:@"(the canvas's end on screen above a line's start, nothing drawn there)"];
		[t continueDrag:[NSArray arrayWithObject:[NSValue valueWithPoint:edgeTarget]] from:start];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[t check:NSMaxY([ds worldFrame]) > NSMaxY(edgeFrame)
				&& [t darkPixelsInViewRect:NSMakeRect(195, edgeTarget.y - 35, 10, 30)] > 2000
				&& [t darkPixelsInViewRect:NSMakeRect(195, 410, 10, 30)] > 2000
			what:@"a line dragged past the canvas's end is drawn whole"];
		// By now the canvas was as big as one gets: it let go of blank
		// canvas elsewhere to reach
		NSRect was = edgeFrame, now = [ds worldFrame];
		[t check:NSWidth(now) * NSHeight(now) <= 64.0 * 1024 * 1024 && (NSMinX(now) > NSMinX(was) || NSMaxX(now) < NSMaxX(was) || NSMinY(now) > NSMinY(was))
			what:@"...a full canvas lets go of blank canvas elsewhere to grow"];
		[[[t doc] undoManager] undo];
	}];
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:2];
		[[t view] setViewState:edgeSavedView];
		[t finishEventCycle];
	}];

	// Undo goes back as far as you like: 30 strokes, 30 undos, 30 redos, and
	// the history costs what the strokes changed, not 30 copies of the layer
	__block NSUInteger manyBase = 0, manyFull = 0, manyBytes = 0;
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:2];
		manyBase = [t darkPixelsInViewRect:NSMakeRect(140, 60, 80, 320)];
		manyBytes = [SWLayerSnapshot totalBytes];
	}];
	for (NSInteger i = 0; i < 30; i++)
		[self then:0.03 do:^{
			[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(150, 70 + i * 10)],
					 [NSValue valueWithPoint:NSMakePoint(200, 70 + i * 10)], nil] flags:0];
			// From after the first: it clears whatever was left to redo
			if (i == 0)
				manyBytes = [SWLayerSnapshot totalBytes];
		}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		manyFull = [t darkPixelsInViewRect:NSMakeRect(140, 60, 80, 320)];
		NSUInteger now = [SWLayerSnapshot totalBytes];
		NSUInteger grew = now > manyBytes ? now - manyBytes : 0;
		NSUInteger layerBytes = (NSUInteger)([ds size].width * [ds size].height * 4);
		[t check:manyFull >= manyBase + 30 * 50 what:@"(30 strokes drawn)"];
		[t check:grew < layerBytes / 4 && grew < 4 * 1024 * 1024
			what:[NSString stringWithFormat:@"29 more undo steps take %lu KB, %lu KB in all (one copy of the layer is %lu KB)",
				  (unsigned long)(grew / 1024), (unsigned long)(now / 1024), (unsigned long)(layerBytes / 1024)]];
		for (NSInteger i = 0; i < 30; i++)
			[[[t doc] undoManager] undo];
	}];
	[self then:0.2 do:^{
		[t check:[t darkPixelsInViewRect:NSMakeRect(140, 60, 80, 320)] == manyBase what:@"30 undos in a row take all 30 strokes away"];
		[t check:[[[t doc] undoManager] canUndo] what:@"...and there's still more to undo before them"];
		for (NSInteger i = 0; i < 30; i++)
			[[[t doc] undoManager] redo];
	}];
	[self then:0.2 do:^{
		[t check:[t darkPixelsInViewRect:NSMakeRect(140, 60, 80, 320)] == manyFull what:@"...and 30 redos bring them all back"];
		for (NSInteger i = 0; i < 30; i++)
			[[[t doc] undoManager] undo];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t check:[t darkPixelsInViewRect:NSMakeRect(140, 60, 80, 320)] == manyBase what:@"(the 30 strokes undone again)"];
	}];

	// Layers (each action in a step of its own, so each is its own undo,
	// the way real input would be)
	__block NSUInteger baseInk = 0;
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:3];
		baseInk = [t darkPixelsInViewRect:NSMakeRect(90, 550, 200, 30) layer:0];
		[[t doc] newLayer:nil];
		[t check:[ds layerCount] == 2 && [ds activeLayerIndex] == 1 && [[[ds activeLayer] name] isEqualToString:@"Layer 1"]
			what:@"New Layer adds Layer 1 on top and makes it the one you draw on"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(100, 560)],
				 [NSValue valueWithPoint:NSMakePoint(280, 565)], nil] flags:0];
		[t check:[t darkPixelsInViewRect:NSMakeRect(90, 550, 200, 30) layer:1] > 100 what:@"the brush draws on the new layer"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(90, 550, 200, 30) layer:0] == baseInk what:@"...and not on the Background"];
		[t check:[t renderedDarkPixelsInViewRect:NSMakeRect(90, 550, 200, 30)] > 100 what:@"the layer shows on screen"];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[[t doc] setLayer:[ds activeLayer] visible:NO];
		[t check:[t renderedDarkPixelsInViewRect:NSMakeRect(90, 550, 200, 30)] == 0 what:@"hiding the layer hides its ink"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[t snap:@"layer-hidden"];
		// Drawing on a hidden layer is refused rather than done blind
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(100, 615)],
				 [NSValue valueWithPoint:NSMakePoint(280, 615)], nil] flags:0];
		[t check:[t darkPixelsInViewRect:NSMakeRect(90, 600, 200, 30) layer:1] == 0 what:@"a hidden layer can't be drawn on"];
	}];
	[self then:0.2 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[[t doc] setLayer:[ds activeLayer] visible:YES];
		[t check:[t renderedDarkPixelsInViewRect:NSMakeRect(90, 550, 200, 30)] > 100 what:@"showing it brings the ink back"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWDocument *doc = [t doc];
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[[doc undoManager] undo];
		[t check:![[ds activeLayer] visible] what:@"undo hides it again"];
		[[doc undoManager] undo];
		[t check:[[ds activeLayer] visible] what:@"...and again shows it"];
		// Undo the stroke with the Background chosen: it comes off Layer 1
		[doc selectLayerAtIndex:0];
		[[doc undoManager] undo];
		[t check:[ds layerCount] == 2 && [t darkPixelsInViewRect:NSMakeRect(90, 550, 200, 30) layer:1] == 0
			what:@"undo takes the stroke off its own layer, whichever is chosen"];
		[t check:[ds activeLayerIndex] == 0 what:@"...without changing which layer is chosen"];
		[[doc undoManager] redo];
		[t check:[t darkPixelsInViewRect:NSMakeRect(90, 550, 200, 30) layer:1] > 100 what:@"...and redo puts it back there"];
	}];
	[self then:0.2 do:^{
		// The eraser on a layer makes it clear again
		SWDocument *doc = [t doc];
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[doc selectLayerAtIndex:1];
		[tc selectToolNamed:@"Eraser"];
		[tc setLineWidthDisplay:10];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(95, 562)],
				 [NSValue valueWithPoint:NSMakePoint(190, 562)], nil] flags:0];
		NSUInteger left = [t darkPixelsInViewRect:NSMakeRect(95, 550, 85, 30) layer:1];
		NSBitmapImageRep *bmp = [[ds activeLayer] bitmap];
		NSPoint o = [ds origin];
		NSRect vis = [[t view] visibleWorldRect];
		NSInteger ix = (NSInteger)(NSMinX(vis) + 140 - o.x), iy = (NSInteger)(NSMinY(vis) + 562 - o.y);
		NSInteger bw = [bmp pixelsWide], bh = [bmp pixelsHigh];
		BOOL cleared = NO;
		if (ix >= 0 && ix < bw && iy >= 0 && iy < bh)
		{
			unsigned char *px = [bmp bitmapData] + (bh - 1 - iy) * [bmp bytesPerRow] + ix * 4;
			cleared = (px[3] == 0);
		}
		[t check:left == 0 && cleared what:@"the eraser on a layer clears it, rather than painting"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(200, 550, 80, 30) layer:1] > 20 what:@"...only where it went"];
		[tc setLineWidthDisplay:3];

		// Saved and opened again: same layers, same ink
		NSString *path = [t->outDir stringByAppendingPathComponent:@"layers.compartment"];
		NSError *error = nil;
		[t check:[doc writeToURL:[NSURL fileURLWithPath:path] ofType:kSWCanvasDocumentType error:&error] what:@"a canvas with layers saves"];
		SWDocument *copy = [[SWDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] ofType:kSWCanvasDocumentType error:&error];
		SWImageDataSource *cds = [[copy valueForKey:@"rootLayer"] dataSource];
		SWPaintLayer *l1 = [cds layerCount] > 1 ? [[cds paintLayers] objectAtIndex:1] : nil;
		NSUInteger inkAfter = 0;
		NSBitmapImageRep *b2 = [l1 bitmap];
		if (b2)
		{
			NSInteger w2 = [b2 pixelsWide], h2 = [b2 pixelsHigh], bpr2 = [b2 bytesPerRow];
			unsigned char *d2 = [b2 bitmapData];
			for (NSInteger y = 0; y < h2; y++)
				for (NSInteger x = 0; x < w2; x++)
					if (d2[y * bpr2 + x * 4 + 3] > 128) inkAfter++;
		}
		NSUInteger inkBefore = 0;
		{
			NSInteger w1 = [bmp pixelsWide], h1 = [bmp pixelsHigh], bpr1 = [bmp bytesPerRow];
			unsigned char *d1 = [bmp bitmapData];
			for (NSInteger y = 0; y < h1; y++)
				for (NSInteger x = 0; x < w1; x++)
					if (d1[y * bpr1 + x * 4 + 3] > 128) inkBefore++;
		}
		[t check:[cds layerCount] == 2 && [[l1 name] isEqualToString:@"Layer 1"] && [cds activeLayerIndex] == 1
			what:@"...and opens with its layers, names and chosen layer"];
		[t check:inkBefore > 0 && inkAfter == inkBefore what:@"...and each layer's own ink"];
		[copy release];

		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWDocument *doc = [t doc];
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		// Merge down: one layer again, with the ink on the Background
		NSUInteger baseBefore = [t darkPixelsInViewRect:NSMakeRect(200, 550, 80, 30) layer:0];
		[doc mergeLayerDown:nil];
		[t check:[ds layerCount] == 1 && [t darkPixelsInViewRect:NSMakeRect(200, 550, 80, 30) layer:0] > baseBefore + 20
			what:@"Merge Down puts the layer's ink on the one below"];
		[[doc undoManager] undo];
		[t check:[ds layerCount] == 2 && [t darkPixelsInViewRect:NSMakeRect(200, 550, 80, 30) layer:0] == baseBefore
			what:@"undoing the merge splits them again"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		SWDocument *doc = [t doc];
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[doc deleteLayer:nil];
		[t check:[ds layerCount] == 1 && [ds activeLayerIndex] == 0 what:@"Delete Layer removes it"];
		[doc deleteLayer:nil];
		[t check:[ds layerCount] == 1 what:@"the Background can't be deleted"];
		[[doc undoManager] undo];
		[t check:[ds layerCount] == 2 what:@"undo brings a deleted layer back"];
		[[t chrome] toggleLayersPanel:nil];
	}];
	[self then:0.5 do:^{
		NSWindow *pop = nil;
		for (NSWindow *w in [NSApp windows])
			if ([w isVisible] && [NSStringFromClass([w class]) containsString:@"Popover"])
				pop = w;
		[t check:[[t chrome] layersPanelShown] && pop != nil what:@"the layers button opens the layers panel"];
		if (pop)
			[t snap:@"layers-panel" of:pop];
		[[t chrome] toggleLayersPanel:nil];
		[[t doc] deleteLayer:nil];	// back to one layer
		[t finishEventCycle];
	}];

	// Press and hold still with the brush: the press becomes a freehand selection
	[self then:0.4 do:^{
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		[t check:[ds layerCount] == 1 what:@"(back to just the Background)"];
		[tc selectToolNamed:@"Brush"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(580, 556)],
				 [NSValue valueWithPoint:NSMakePoint(600, 556)], nil] flags:0];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(720, 626)],
				 [NSValue valueWithPoint:NSMakePoint(740, 626)], nil] flags:0];
		[t mouse:NSEventTypeLeftMouseDown at:NSMakePoint(560, 540) flags:0];
		// a wobble too small to count as moving
		[t mouse:NSEventTypeLeftMouseDragged at:NSMakePoint(562, 541) flags:0];
	}];
	[self waitUntil:^BOOL{ return [[[t doc] toolbox] isBorrowing]; } timeout:3];
	[self then:0.1 do:^{
		[t check:[[[t doc] toolbox] isBorrowing] what:@"holding the press still switches it to selecting"];
		[t continueDrag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(760, 540)],
						 [NSValue valueWithPoint:NSMakePoint(560, 640)], [NSValue valueWithPoint:NSMakePoint(561, 541)], nil]
				   from:NSMakePoint(562, 541)];
		SWTool *tool = [[[t doc] toolbox] currentTool];
		[t check:[tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected]
			what:@"...and dragging on draws a freehand selection"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(555, 535, 12, 12)] == 0 what:@"...with no brush dot left where it was held"];
		[t check:[[tc currentTool] isEqualToString:@"Brush"] && [[[t doc] toolbox] isBorrowing]
			what:@"...borrowing the selection tool: the brush stays the chosen tool"];
	}];
	[self then:0.3 do:^{
		[t snap:@"lasso"];
		[t key:@"\x7f" code:51 down:YES];
		[t check:[t darkPixelsInViewRect:NSMakeRect(575, 548, 30, 16)] == 0 what:@"...a freehand one: deleting it clears inside the outline"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(715, 618, 30, 16)] > 20 what:@"...and keeps what's outside it, even inside its bounds"];
		[t check:![[[t doc] toolbox] isBorrowing] && [[[[t doc] toolbox] currentTool] isKindOfClass:[SWBrushTool class]]
			what:@"...and then the brush is back"];
		[t finishEventCycle];
	}];
	// Hold to select, move the selection by dragging it, click away: the
	// shape lands where it was dragged, and the click only drops it
	[self then:0.3 do:^{
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(820, 556)],
				 [NSValue valueWithPoint:NSMakePoint(840, 556)], nil] flags:0];
		[t mouse:NSEventTypeLeftMouseDown at:NSMakePoint(810, 540) flags:0];
	}];
	[self waitUntil:^BOOL{ return [[[t doc] toolbox] isBorrowing]; } timeout:3];
	[self then:0.1 do:^{
		[t continueDrag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(860, 540)],
						 [NSValue valueWithPoint:NSMakePoint(860, 575)], [NSValue valueWithPoint:NSMakePoint(810, 575)],
						 [NSValue valueWithPoint:NSMakePoint(811, 541)], nil]
				   from:NSMakePoint(810, 540)];
	}];
	[self then:0.2 do:^{
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(830, 556)],
				 [NSValue valueWithPoint:NSMakePoint(830, 606)], nil] flags:0];
		[t check:[[[t doc] toolbox] isBorrowing] what:@"dragging the borrowed selection moves it, still borrowed"];
	}];
	[self then:0.2 do:^{
		[t click:NSMakePoint(300, 690) flags:0];
		[t check:![[[t doc] toolbox] isBorrowing] && [[[[t doc] toolbox] currentTool] isKindOfClass:[SWBrushTool class]]
			what:@"clicking away drops the selection and gives the brush back"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(815, 600, 30, 14)] > 20 && [t darkPixelsInViewRect:NSMakeRect(815, 550, 30, 14)] == 0
			what:@"...with the shape where it was dragged"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(290, 680, 20, 20)] == 0 what:@"...and that click draws nothing"];
		[t finishEventCycle];
	}];
	// A right-drag erases, and leaves the brush chosen
	[self then:0.3 do:^{
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(250, 650)],
				 [NSValue valueWithPoint:NSMakePoint(350, 650)], nil] flags:0];
		[t check:[t darkPixelsInViewRect:NSMakeRect(260, 642, 80, 16)] > 100 what:@"(a stroke to erase)"];
		[tc setLineWidthDisplay:10];
		[t rightDrag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(240, 650)],
					  [NSValue valueWithPoint:NSMakePoint(360, 650)], nil]];
		[tc setLineWidthDisplay:3];
		[t check:[t darkPixelsInViewRect:NSMakeRect(260, 642, 80, 16)] == 0 what:@"right-dragging over it erases it"];
		[t check:![[[t doc] toolbox] isBorrowing] && [[[[t doc] toolbox] currentTool] isKindOfClass:[SWBrushTool class]]
				&& [[tc currentTool] isEqualToString:@"Brush"]
			what:@"...and the brush is still the tool afterwards"];
		[t finishEventCycle];
	}];

	// Deleting a dream box: point at it with the Dream tool and press delete
	[self then:0.3 do:^{
		[tc selectToolNamed:@"Dream"];
		[t mouse:NSEventTypeMouseMoved at:NSMakePoint(500, 300) flags:0];
		[t check:[[t view] valueForKey:@"hoveredPortal"] == box1 what:@"(pointing at Box 1)"];
		[t key:@"\x7f" code:51 down:YES];
		[t check:[[[[t view] canvasLayer] portals] count] == 0 what:@"delete with a box under the pointer deletes the box"];
		[t finishEventCycle];
	}];
	[self then:0.3 do:^{
		[[[t doc] undoManager] undo];
		[t check:[[[[t view] canvasLayer] portals] count] == 1 what:@"...and undo brings it back"];

		// The brush keeps the ordinary pointer; controls get the pointing hand
		[t check:[[[[t doc] toolbox] toolForLabel:@"Brush"] cursor] == [NSCursor arrowCursor] what:@"the brush keeps the normal pointer"];
		[[t chrome] setPinned:NO];
	}];
	[self waitUntil:^BOOL{ return ![[t chrome] expanded] && [t morphSettled]; } timeout:4];
	[self then:0.2 do:^{
		[t check:[[t doc] chromeCursorAtWindowPoint:[t notchPoint]] == [NSCursor pointingHandCursor]
			what:@"the pointer is a hand over the notch"];
		[t check:[[t doc] chromeCursorAtWindowPoint:[t windowPoint:NSMakePoint(300, 650)]] == nil
			what:@"...and the tool's own over the canvas"];
		NSArray *icons = [NSArray arrayWithObjects:@"square-dashed", @"paintbrush", @"eraser", @"spray-can", @"paint-bucket",
						  @"pipette", @"slash", @"spline", @"rectangle", @"rounded-rectangle", @"ellipse", @"type", @"bomb",
						  @"zoom-in", @"box", @"lasso", @"style-outline", @"style-filled", @"style-both", @"transparent",
						  @"pin", @"layers", @"eye", @"eye-off", @"plus", @"copy", @"arrow-up", @"arrow-down", @"merge", @"trash", nil];
		BOOL all = YES;
		for (NSString *n in icons)
			all = all && SWIcon(n, 18) != nil;
		[t check:all what:@"every icon is there"];
		[t iconSheet:icons name:@"icons" dark:NO];
	}];
	// Letting go of the mouse somewhere the press didn't start (as at the end
	// of dragging the window by the notch) mustn't draw anything
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(150, 680)],
				 [NSValue valueWithPoint:NSMakePoint(200, 680)], nil] flags:0];
		NSRect between = NSMakeRect(210, 100, 400, 560);
		NSUInteger before = [t darkPixelsInViewRect:between];
		NSEvent *up = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:[t windowPoint:NSMakePoint(550, 3)]
									modifierFlags:0 timestamp:[[NSProcessInfo processInfo] systemUptime]
									 windowNumber:[[t window] windowNumber] context:nil eventNumber:0 clickCount:1 pressure:1.0];
		NSEvent *drag = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:[t windowPoint:NSMakePoint(540, 4)]
									  modifierFlags:0 timestamp:[[NSProcessInfo processInfo] systemUptime]
									   windowNumber:[[t window] windowNumber] context:nil eventNumber:0 clickCount:1 pressure:1.0];
		[[t view] mouseDragged:drag];
		[[t view] mouseUp:up];
		[t check:[t darkPixelsInViewRect:between] == before
			what:@"a stray drag or button-up (like the end of a window drag) draws nothing"];
		[t finishEventCycle];
	}];
	// Click a drawing with the Selection tool: the whole drawing, and only it
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		// a squiggle, and a separate dash close by
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(620, 470)],
				 [NSValue valueWithPoint:NSMakePoint(660, 490)], [NSValue valueWithPoint:NSMakePoint(700, 470)], nil] flags:0];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(720, 480)],
				 [NSValue valueWithPoint:NSMakePoint(740, 480)], nil] flags:0];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Selection"];
		[t click:NSMakePoint(661, 493) flags:0];	// near the squiggle, not on it
		SWSelectionTool *sel = (SWSelectionTool *)[[[t doc] toolbox] currentTool];
		NSRect r = [sel clippingRect];
		NSRect vis = [[t view] visibleWorldRect];
		NSPoint o = [[[[t view] canvasLayer] dataSource] origin];
		CGFloat left = NSMinX(r) + o.x - NSMinX(vis), right = NSMaxX(r) + o.x - NSMinX(vis);
		[t check:[sel isSelected] && left < 625 && right > 695 && right < 715
			what:@"clicking near a stroke selects the whole stroke (and not the dash beside it)"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(612, 462, 96, 36)] == 0 && [t darkPixelsInViewRect:NSMakeRect(715, 472, 30, 16)] > 20
			what:@"...lifting just its ink"];
	}];
	[self then:0.2 do:^{
		// Drag it over the dash: the dash still shows through around it
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(660, 488)],
				 [NSValue valueWithPoint:NSMakePoint(720, 488)], nil] flags:0];
		[tc selectToolNamed:@"Brush"];	// drops it
	}];
	[self then:0.2 do:^{
		[t snap:@"overlap"];
		[t check:[t darkPixelsInViewRect:NSMakeRect(722, 477, 16, 5)] > 20
			what:@"moving a selection over other ink doesn't cover it with a block of canvas"];
		[t finishEventCycle];
	}];

	// ⌘-drag pans with any tool, and draws nothing
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		SWViewState before = [[t view] viewState];
		NSUInteger ink = [t darkPixelsInViewRect:NSMakeRect(0, 0, 1100, 740)];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(500, 400)],
				 [NSValue valueWithPoint:NSMakePoint(400, 350)], nil] flags:NSEventModifierFlagCommand];
		SWViewState after = [[t view] viewState];
		[t check:fabs((after.center.x - before.center.x) - 100) < 1 && fabs((after.center.y - before.center.y) - 50) < 1
			what:@"⌘-drag pans the view"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(400, 350)],
				 [NSValue valueWithPoint:NSMakePoint(500, 400)], nil] flags:NSEventModifierFlagCommand];
		[t check:[t darkPixelsInViewRect:NSMakeRect(0, 0, 1100, 740)] == ink what:@"...without drawing"];
		[t finishEventCycle];
	}];

	// Dropping an image: it lands centred where it's dropped, at its own size
	[self then:0.2 do:^{
		NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:40 pixelsHigh:30
			bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
			bytesPerRow:0 bitsPerPixel:32] autorelease];
		[rep setSize:NSMakeSize(20, 15)];	// a "Retina" image: 2 pixels per point
		[NSGraphicsContext saveGraphicsState];
		[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
		[[NSColor blackColor] setFill];
		NSRectFill(NSMakeRect(0, 0, 20, 15));
		[NSGraphicsContext restoreGraphicsState];
		NSData *png = [rep representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];

		// First, a selection tool left holding a canvas bitmap that then gets
		// swapped out (what crashed a paste): settling it must be safe
		[tc selectToolNamed:@"Selection"];
		[t click:NSMakePoint(950, 120) flags:0];
		SWImageDataSource *ds = [[[t view] canvasLayer] dataSource];
		NSRect f = [ds worldFrame];
		[ds ensureCoversWorldRect:NSOffsetRect(f, NSWidth(f) + 600, 0)];

		NSRect vis = [[t view] visibleWorldRect];
		NSPoint at = NSMakePoint(NSMinX(vis) + 900, NSMinY(vis) + 150);
		BOOL placed = [[t doc] placeImageData:png centeredAt:&at];
		SWSelectionTool *sel = (SWSelectionTool *)[[[t doc] toolbox] currentTool];
		[t check:placed && [sel isSelected] && NSEqualSizes([sel clippingRect].size, NSMakeSize(40, 30))
			what:@"a dropped image becomes a selection at its full pixel size"];
		[tc selectToolNamed:@"Brush"];	// sets it down
		[t check:[t darkPixelsInViewRect:NSMakeRect(885, 140, 30, 20)] == 600 && [t darkPixelsInViewRect:NSMakeRect(925, 120, 20, 50)] == 0
			what:@"...centred where it was dropped"];
		[t finishEventCycle];
	}];

	// A window in the background: the click that focuses it draws nothing
	[self then:0.2 do:^{
		gPretendFocused = NO;
		[t check:![[t view] windowIsFocused] what:@"(the test window is in the background)"];
		NSRect spot = NSMakeRect(560, 640, 40, 30);
		NSUInteger before = [t darkPixelsInViewRect:spot];
		[t click:NSMakePoint(580, 655) flags:0];
		[t check:[t darkPixelsInViewRect:spot] == before what:@"clicking a window in the background only focuses it, no dot"];
		// AppKit may focus the window before asking about the click: even
		// then, the click that focused it mustn't draw
		[t check:![[t view] acceptsFirstMouse:nil] what:@"...whatever the window's focus is when AppKit asks"];
		[t mouse:NSEventTypeRightMouseDown at:NSMakePoint(580, 655) flags:0];
		[t check:![[[t doc] toolbox] isBorrowing] what:@"...and a right-click there doesn't start erasing"];
		[t mouse:NSEventTypeRightMouseUp at:NSMakePoint(580, 655) flags:0];
		gPretendFocused = YES;
		[t finishEventCycle];
	}];
	// Regression 1: malicious .compartment archives passed to [SWLayer layerWithArchive:]
	[self then:0.2 do:^{
		[t check:[SWLayer layerWithArchive:(id)@"not-a-dict"] == nil
			what:@"malicious archive: non-dictionary safely returns nil"];

		NSDictionary *wrongTypes = @{@"version": @"bad", @"portals": @123, @"frame": @"bad", @"layers": @42, @"view": @"bad"};
		SWLayer *wt = [SWLayer layerWithArchive:wrongTypes];
		[t check:wt == nil || [[wt portals] count] == 0
			what:@"malicious archive: wrong field types don't crash and yield no portals"];

		NSArray *nanRect = @[@(NAN), @(0), @(100), @(100)];
		NSArray *infRect = @[@(0), @(0), @(INFINITY), @(100)];
		SWLayer *nanFrame = [SWLayer layerWithArchive:@{@"frame": nanRect}];
		NSRect nwf = nanFrame ? [[nanFrame dataSource] worldFrame] : NSZeroRect;
		BOOL frameFinite = (!nanFrame) || (isfinite(nwf.origin.x) && isfinite(nwf.origin.y) &&
										   isfinite(nwf.size.width) && isfinite(nwf.size.height));
		[t check:frameFinite what:@"malicious archive: NaN frame safely rejected or finite"];

		NSData *m4x4 = [NSMutableData dataWithLength:16];
		NSDictionary *nanPortal = @{@"bounds": nanRect, @"home": @[@0, @0, @100, @100], @"mask": m4x4};
		NSDictionary *infPortal = @{@"bounds": infRect, @"home": @[@0, @0, @100, @100], @"mask": m4x4};
		NSDictionary *badHomePortal = @{@"bounds": @[@0, @0, @4, @4], @"home": nanRect, @"mask": m4x4};
		SWLayer *badPortals = [SWLayer layerWithArchive:@{@"portals": @[nanPortal, infPortal, badHomePortal]}];
		[t check:!badPortals || [[badPortals portals] count] == 0
			what:@"malicious archive: NaN/Inf portal bounds and home are rejected"];

		NSDictionary *bogusMask1 = @{@"bounds": @[@0, @0, @100, @100], @"home": @[@0, @0, @100, @100],
									 @"mask": [NSData dataWithBytes:"notzlib" length:7]};
		NSDictionary *bogusMask2 = @{@"bounds": @[@0, @0, @100000, @100000], @"home": @[@0, @0, @100, @100],
									 @"mask": m4x4};
		SWLayer *bogusMask = [SWLayer layerWithArchive:@{@"portals": @[bogusMask1, bogusMask2]}];
		[t check:!bogusMask || [[bogusMask portals] count] == 0
			what:@"malicious archive: bogus mask data/length is rejected"];

		NSDictionary *nested = @{};
		for (int depth = 0; depth < 100; depth++)
		{
			NSDictionary *pd = @{@"bounds": @[@0, @0, @4, @4], @"home": @[@0, @0, @4, @4], @"mask": m4x4, @"child": nested};
			nested = @{@"portals": @[pd]};
		}
		SWLayer *deep = [SWLayer layerWithArchive:nested];
		NSInteger actualDepth = 0;
		SWLayer *cur = deep;
		while (cur && [[cur portals] count] > 0 && actualDepth <= 100)
		{
			cur = [[[cur portals] objectAtIndex:0] child];
			actualDepth++;
		}
		[t check:actualDepth <= 64 what:@"malicious archive: deep portal recursion is capped (<= 64)"];
	}];

	// Regression 2: toast capsule hit-test passes through to paintView underneath
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:3];
		[[t chrome] showToast:@"Pass-through check"];
		NSView *toastView = [[t chrome] valueForKey:@"toast"];
		NSRect tb = [toastView bounds];
		NSPoint toastCenterWin = [toastView convertPoint:NSMakePoint(NSMidX(tb), NSMidY(tb)) toView:nil];
		NSView *content = [[t window] contentView];
		NSPoint toastCenterContent = [content convertPoint:toastCenterWin fromView:nil];
		NSView *hit = [content hitTest:toastCenterContent];
		[t check:hit != toastView && ![hit isDescendantOf:toastView] && (hit == [t view] || [hit isDescendantOf:[t view]])
			what:@"toast capsule hit-test passes through to paintView"];

		NSPoint toastInView = [[t view] convertPoint:toastCenterWin fromView:nil];
		NSRect underToast = NSMakeRect(toastInView.x - 30, toastInView.y - 10, 60, 20);
		NSUInteger beforeToast = [t darkPixelsInViewRect:underToast];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(toastInView.x - 20, toastInView.y)],
				 [NSValue valueWithPoint:NSMakePoint(toastInView.x + 20, toastInView.y)], nil] flags:0];
		[t check:[t darkPixelsInViewRect:underToast] > beforeToast + 20
			what:@"...and drawing right across the toast draws on the canvas"];
		[t finishEventCycle];
	}];

	// Regression 3: SWBombTool undo restores pre-bomb pixels
	__block NSUInteger preBombInk = 0;
	NSRect bombSpot = NSMakeRect(95, 355, 130, 30);
	[self then:0.2 do:^{
		[tc selectToolNamed:@"Brush"];
		[tc setLineWidthDisplay:4];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(105, 370)],
				 [NSValue valueWithPoint:NSMakePoint(215, 370)], nil] flags:0];
		preBombInk = [t darkPixelsInViewRect:bombSpot];
		[t check:preBombInk > 100 what:@"(a stroke ready for bomb undo test)"];
		[t finishEventCycle];
	}];
	[self then:0.1 do:^{
		[tc selectToolNamed:@"Bomb"];
		[t click:NSMakePoint(160, 370) flags:0];
	}];
	[self waitUntil:^BOOL{
		SWTool *cur = [[[t doc] toolbox] currentTool];
		return ![cur isKindOfClass:[SWBombTool class]] || ![[cur valueForKey:@"isExploding"] boolValue];
	} timeout:6];
	[self then:0.2 do:^{
		[t check:[t darkPixelsInViewRect:bombSpot] == 0 what:@"bomb tool clears the canvas"];
		[t finishEventCycle];
	}];
	[self then:0.2 do:^{
		[[[t doc] undoManager] undo];
		[t check:[t darkPixelsInViewRect:bombSpot] == preBombInk what:@"undo after bomb restores pre-bomb pixels"];
		[tc selectToolNamed:@"Brush"];
		[t finishEventCycle];
	}];

	// Regression 4: Shift-constrained Line / Rectangle / Ellipse with zero delta and H/V drag
	[self then:0.2 do:^{
		[tc setLineWidthDisplay:3];
		[tc setFillStyle:STROKE_ONLY];

		[tc selectToolNamed:@"Line"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(310, 370)],
				 [NSValue valueWithPoint:NSMakePoint(310, 370)], nil] flags:NSEventModifierFlagShift];
		NSRect hLineRect = NSMakeRect(330, 355, 100, 25);
		NSUInteger hBefore = [t darkPixelsInViewRect:hLineRect];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(335, 365)],
				 [NSValue valueWithPoint:NSMakePoint(420, 369)], nil] flags:NSEventModifierFlagShift];
		[t check:[t darkPixelsInViewRect:hLineRect] > hBefore + 20 what:@"Shift-constrained horizontal Line draws cleanly"];

		NSRect vLineRect = NSMakeRect(430, 345, 25, 85);
		NSUInteger vBefore = [t darkPixelsInViewRect:vLineRect];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(442, 350)],
				 [NSValue valueWithPoint:NSMakePoint(445, 420)], nil] flags:NSEventModifierFlagShift];
		[t check:[t darkPixelsInViewRect:vLineRect] > vBefore + 20 what:@"Shift-constrained vertical Line draws cleanly"];

		[tc selectToolNamed:@"Rectangle"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(465, 370)],
				 [NSValue valueWithPoint:NSMakePoint(465, 370)], nil] flags:NSEventModifierFlagShift];
		NSRect sqRect = NSMakeRect(465, 350, 65, 65);
		NSUInteger sqBefore = [t darkPixelsInViewRect:sqRect];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(470, 355)],
				 [NSValue valueWithPoint:NSMakePoint(520, 405)], nil] flags:NSEventModifierFlagShift];
		[t check:[t darkPixelsInViewRect:sqRect] > sqBefore + 40 what:@"Shift-constrained Rectangle (with zero-delta) draws cleanly"];

		[tc selectToolNamed:@"Ellipse"];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(545, 370)],
				 [NSValue valueWithPoint:NSMakePoint(545, 370)], nil] flags:NSEventModifierFlagShift];
		NSRect elRect = NSMakeRect(545, 350, 65, 65);
		NSUInteger elBefore = [t darkPixelsInViewRect:elRect];
		[t drag:[NSArray arrayWithObjects:[NSValue valueWithPoint:NSMakePoint(550, 355)],
				 [NSValue valueWithPoint:NSMakePoint(600, 405)], nil] flags:NSEventModifierFlagShift];
		[t check:[t darkPixelsInViewRect:elRect] > elBefore + 40 what:@"Shift-constrained Ellipse (with zero-delta) draws cleanly"];

		NSRect wf = [[[[t view] canvasLayer] dataSource] worldFrame];
		[t check:isfinite(wf.origin.x) && isfinite(wf.origin.y) && isfinite(wf.size.width) && isfinite(wf.size.height)
			what:@"Shift-constrained shapes keep canvas worldFrame finite"];
		[tc selectToolNamed:@"Brush"];
		[t finishEventCycle];
	}];

	[self then:0.2 do:^{ [t snap:@"final"]; }];

	// Drawing together, host and guest in this one process over loopback
	[self testSharingAfter:[self doc]];

	// Objects: made, placed anywhere, used, edited, synced
	[self testObjects];
	[self testObjectEditing];

	// Your phone, linked to this Mac
	[self testMacLink];

	// Cloud boards, when a test server is given
	[self testCloud];

	[self runNext];
}

@end
