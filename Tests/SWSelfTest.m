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

@interface SWSelfTest : NSObject
{
	NSMutableArray *steps;
	NSString *outDir;
	NSInteger failures;
	NSInteger shot;
}
@end

static SWSelfTest *gSelfTest;

@implementation SWSelfTest

+ (void)load
{
	if (![[[NSProcessInfo processInfo] environment] objectForKey:@"SELFTEST_OUT"])
		return;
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
	SWImageDataSource *ds = [[[self view] canvasLayer] dataSource];
	NSBitmapImageRep *img = [ds mainImage];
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
			if (px[0] < 128 && px[1] < 128 && px[2] < 128)
				count++;
		}
	return count;
}

#pragma mark The script

- (void)then:(NSTimeInterval)delay do:(void (^)(void))block
{
	[steps addObject:[NSArray arrayWithObjects:[NSNumber numberWithDouble:delay], [[block copy] autorelease], nil]];
}

- (void)runNext
{
	if ([steps count] == 0)
	{
		printf("selftest finished: %ld failure(s)\n", (long)failures);
		fflush(stdout);
		// Don't leave a crash-looking quit behind for state restoration
		[[NSUserDefaults standardUserDefaults] synchronize];
		exit(failures ? 1 : 0);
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
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	__block SWSelfTest *t = self;
	__block SWPortal *box1 = nil;
	__block NSString *savedPath = nil;

	if (![self doc])
		[[NSDocumentController sharedDocumentController] openUntitledDocumentAndDisplay:YES error:NULL];
	printf("selftest: driving %s\n", [[[self doc] displayName] UTF8String]);
	fflush(stdout);

	[self then:0.2 do:^{
		[t check:[t doc] != nil what:@"a document window opened"];
		[t check:[[[t view] canvasLayer] parent] == nil what:@"starts on the top-level canvas"];
		// Invisible, but still drawing and taking events
		[[t window] setAlphaValue:0.0];
		[[tc window] setAlphaValue:0.0];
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
	}];
	[self then:0.3 do:^{
		[t check:[[t doc] isDocumentEdited] what:@"drawing marks the document as edited"];
		[t snap:@"drawn"];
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

	[self then:0.25 do:^{
		[t click:NSMakePoint(500, 300) flags:0];
		[t check:[[t view] isTransitioning] what:@"clicking the dream box starts the dive"];
	}];
	[self then:0.01 do:^{ [t snap:@"diving-early"]; }];
	[self then:0.7 do:^{ [t snap:@"diving-late"]; }];
	[self then:0.6 do:^{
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
		[t click:NSMakePoint(900, 600) flags:0];
		[t check:[t darkPixelsInViewRect:NSMakeRect(880, 580, 40, 40)] == 0 what:@"the paint bucket won't flood the infinite outside"];
		
		[tc selectToolNamed:@"Brush"];
		[t drag:[t handBoxFrom:NSMakePoint(520, 200) to:NSMakePoint(760, 420)] flags:0];
		[t drag:[t scribbleAt:NSMakePoint(560, 300) width:150] flags:0];
		[tc selectToolNamed:@"Dream"];
		[t click:NSMakePoint(540, 240) flags:0];
		[t check:[[[[t view] canvasLayer] portals] count] == 1 what:@"boxes can be dreamed inside a dream"];
	}];
	[self then:0.4 do:^{ [t snap:@"inside-box1"]; }];

	[self then:0.9 do:^{ [t click:NSMakePoint(600, 260) flags:0]; }];
	[self then:0.25 do:^{ [t snap:@"diving-second"]; }];
	[self then:0.6 do:^{}];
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
	[self then:0.3 do:^{ [[t doc] goUpOneLevel:nil]; }];
	[self then:0.8 do:^{ [t snap:@"surfacing"]; }];
	[self then:1.0 do:^{
		[t check:[[[[t view] canvasLayer] pathFromRoot] count] == 2 what:@"⌘↑ goes up one level"];
		[[t doc] goUpOneLevel:nil];
	}];
	[self then:1.0 do:^{
		[t check:[[[t view] canvasLayer] parent] == nil what:@"back on the top-level canvas"];
		[t check:[box1 thumbnail] != NULL what:@"the box shows a preview of what's inside"];
	}];
	[self then:0.2 do:^{ [t snap:@"back-on-top"]; }];

	// Undo / redo of the dream box itself
	[self then:1.0 do:^{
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
	[self then:0.2 do:^{
		[t check:[[[t view] canvasLayer] portal] == box1 what:@"...into Box 1"];
		[t check:[[[[[t view] canvasLayer] portals] lastObject] name] != nil &&
			[[[[[[t view] canvasLayer] portals] lastObject] name] isEqualToString:@"Box 1.1"] what:@"nested boxes are numbered under their parent"];
	}];
	[self then:1.0 do:^{ [[t doc] goToTopLevel:nil]; }];
	[self then:0.2 do:^{
		[t check:[[[t view] canvasLayer] parent] == nil what:@"Go to Top Level"];

		// Save, reopen, compare
		savedPath = [[t->outDir stringByAppendingPathComponent:@"selftest.compartment"] retain];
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
	[self then:0.2 do:^{ [t snap:@"final"]; }];
	
	[self runNext];
}

@end
