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


#import "SWLinkPanel.h"
#import "SWMacLink.h"
#import <CoreImage/CoreImage.h>

#define kSWLinkWidth	300.0
#define kSWLinkPad		24.0
#define kSWLinkCode		196.0


@interface SWLinkRoot : NSView
@end

@implementation SWLinkRoot
- (BOOL)isFlipped { return YES; }
@end


// The code on a white tile: a camera needs dark on light, whatever the appearance
@interface SWLinkCodeView : NSView
{
	CGImageRef code;
}
- (void)setText:(NSString *)text;
@end

@implementation SWLinkCodeView

- (void)dealloc
{
	CGImageRelease(code);
	[super dealloc];
}

- (void)setText:(NSString *)text
{
	CGImageRelease(code);
	code = NULL;
	CIFilter *qr = text ? [CIFilter filterWithName:@"CIQRCodeGenerator"] : nil;
	[qr setValue:[text dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
	[qr setValue:@"M" forKey:@"inputCorrectionLevel"];
	CIImage *out = [qr outputImage];
	if (out)
		code = [[CIContext contextWithOptions:nil] createCGImage:out fromRect:[out extent]];
	[self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect
{
	[[NSColor whiteColor] setFill];
	[[NSBezierPath bezierPathWithRoundedRect:[self bounds] xRadius:16 yRadius:16] fill];
	if (!code)
		return;
	// Whole pixels per square, so the edges stay sharp
	CGFloat room = NSWidth([self bounds]) - 28;
	size_t squares = CGImageGetWidth(code);
	CGFloat side = floor(room / squares) * squares;
	NSRect r = NSMakeRect(floor(NSMidX([self bounds]) - side / 2), floor(NSMidY([self bounds]) - side / 2), side, side);
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
	CGContextDrawImage(ctx, NSRectToCGRect(r), code);
}

- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityImageRole; }
- (NSString *)accessibilityLabel { return NSLocalizedString(@"Code for your iPhone to scan", nil); }

@end


@interface SWLinkButton : NSButton
@end

@implementation SWLinkButton
- (void)resetCursorRects
{
	[self addCursorRect:[self bounds] cursor:[NSCursor pointingHandCursor]];
}
@end


@implementation SWLinkPanel

+ (SWLinkPanel *)shared
{
	static SWLinkPanel *panel = nil;
	if (!panel)
		panel = [[SWLinkPanel alloc] init];
	return panel;
}


- (id)init
{
	if ((self = [super init]))
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(rebuild)
													 name:SWLinkHostDidChangeNotification object:nil];
	return self;
}


- (NSTextField *)label:(NSString *)text size:(CGFloat)size weight:(NSFontWeight)weight color:(NSColor *)color
{
	NSTextField *l = [NSTextField labelWithString:text ? text : @""];
	[l setFont:[NSFont systemFontOfSize:size weight:weight]];
	[l setTextColor:color];
	[l setAlignment:NSTextAlignmentCenter];
	[l setLineBreakMode:NSLineBreakByWordWrapping];
	[l setMaximumNumberOfLines:0];
	[l setPreferredMaxLayoutWidth:kSWLinkWidth - 2 * kSWLinkPad];
	return l;
}


- (CGFloat)place:(NSTextField *)l atY:(CGFloat)y
{
	NSSize fit = [l sizeThatFits:NSMakeSize(kSWLinkWidth - 2 * kSWLinkPad, CGFLOAT_MAX)];
	[l setFrame:NSMakeRect(kSWLinkPad, y, kSWLinkWidth - 2 * kSWLinkPad, ceil(fit.height))];
	[root addSubview:l];
	return y + ceil(fit.height);
}


- (void)rebuild
{
	if (!window)
		return;
	for (NSView *v in [[[root subviews] copy] autorelease])
		[v removeFromSuperview];
	SWLinkHost *host = [SWLinkHost shared];
	CGFloat y = 20;

	SWLinkCodeView *code = [[[SWLinkCodeView alloc] initWithFrame:
							 NSMakeRect(floor((kSWLinkWidth - kSWLinkCode) / 2), y, kSWLinkCode, kSWLinkCode)] autorelease];
	[code setText:[host link]];
	[root addSubview:code];
	y += kSWLinkCode + 20;

	y = [self place:[self label:NSLocalizedString(@"Scan with your iPhone", nil) size:15 weight:NSFontWeightSemibold
						  color:[NSColor labelColor]] atY:y];
	y = [self place:[self label:NSLocalizedString(@"Point its camera here. This Mac's boards show up on it whenever both are on the same Wi‑Fi, or a VPN that reaches this Mac.", nil)
						   size:12 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]] atY:y + 6];

	// Who's on it right now
	NSArray *names = [host phoneNames];
	if ([names count])
	{
		NSString *who = [names count] == 1
			? [NSString stringWithFormat:NSLocalizedString(@"%@ is connected", nil), [names firstObject]]
			: [NSString stringWithFormat:NSLocalizedString(@"%ld connected", nil), (long)[names count]];
		NSTextField *l = [self label:who size:12 weight:NSFontWeightMedium color:[NSColor systemGreenColor]];
		y = [self place:l atY:y + 14];
	}

	y += 20;
	CGFloat half = floor((kSWLinkWidth - 2 * kSWLinkPad - 10) / 2);
	NSArray *specs = [NSArray arrayWithObjects:
					  [NSArray arrayWithObjects:(copied ? NSLocalizedString(@"Copied", nil) : NSLocalizedString(@"Copy Link", nil)), @"copyLink:", nil],
					  [NSArray arrayWithObjects:NSLocalizedString(@"Forget iPhones", nil), @"forgetPhones:", nil], nil];
	for (NSUInteger i = 0; i < [specs count]; i++)
	{
		NSButton *b = [[[SWLinkButton alloc] initWithFrame:NSMakeRect(kSWLinkPad + i * (half + 10), y, half, 32)] autorelease];
		[b setTitle:[[specs objectAtIndex:i] objectAtIndex:0]];
		[b setBezelStyle:NSBezelStyleRounded];
		[b setControlSize:NSControlSizeLarge];
		[b setFont:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]];
		[b setTarget:self];
		[b setAction:NSSelectorFromString([[specs objectAtIndex:i] objectAtIndex:1])];
		[root addSubview:b];
	}
	y += 32 + 20;

	NSRect frame = [window frame];
	NSRect content = [window contentRectForFrameRect:frame];
	CGFloat grow = y - NSHeight(content);
	content.size = NSMakeSize(kSWLinkWidth, y);
	content.origin.y -= grow;		// the top stays where it is
	[window setFrame:[window frameRectForContentRect:content] display:YES];
	[root setFrame:NSMakeRect(0, 0, kSWLinkWidth, y)];
}


- (NSWindow *)window
{
	return window;
}


- (void)show
{
	[[SWLinkHost shared] turnOn];
	if (!window)
	{
		window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, kSWLinkWidth, 400)
											 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
											   backing:NSBackingStoreBuffered defer:YES];
		[window setTitle:NSLocalizedString(@"Connect iPhone", nil)];
		[window setReleasedWhenClosed:NO];
		root = [[SWLinkRoot alloc] initWithFrame:NSMakeRect(0, 0, kSWLinkWidth, 400)];
		[window setContentView:root];
		[self rebuild];
		[window center];
	}
	else
		[self rebuild];
	[window makeKeyAndOrderFront:nil];
}


- (void)copyLink:(id)sender
{
	NSString *link = [[SWLinkHost shared] link];
	if (!link)
		return;
	NSPasteboard *pb = [NSPasteboard generalPasteboard];
	[pb clearContents];
	[pb setString:link forType:NSPasteboardTypeString];
	copied = YES;
	[self rebuild];
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(uncopy) object:nil];
	[self performSelector:@selector(uncopy) withObject:nil afterDelay:1.6];
}


- (void)uncopy
{
	copied = NO;
	[self rebuild];
}


// A new code: whatever scanned the old one can't reach this Mac any more
- (void)forgetPhones:(id)sender
{
	NSAlert *alert = [[[NSAlert alloc] init] autorelease];
	[alert setMessageText:NSLocalizedString(@"Forget every iPhone?", nil)];
	[alert setInformativeText:NSLocalizedString(@"Each one has to scan a new code to see this Mac's boards again.", nil)];
	[alert addButtonWithTitle:NSLocalizedString(@"Forget", nil)];
	[alert addButtonWithTitle:NSLocalizedString(@"Cancel", nil)];
	[alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) {
		if (r == NSAlertFirstButtonReturn)
			[[SWLinkHost shared] forgetPhones];
	}];
}

@end
