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


#import "SWSharePanel.h"
#import "SWDocument.h"
#import "SWShareSession.h"
#import "SWIcons.h"

#define kSWShareWidth	288.0
#define kSWSharePad		16.0
#define kSWPersonRow	26.0


#pragma mark - Pieces

@interface SWShareButton : NSButton
@end

@implementation SWShareButton
- (void)resetCursorRects
{
	if ([self isEnabled])
		[self addCursorRect:[self bounds] cursor:[NSCursor pointingHandCursor]];
}
- (void)setEnabled:(BOOL)flag
{
	[super setEnabled:flag];
	[[self window] invalidateCursorRectsForView:self];
}
@end


@interface SWShareRoot : NSView
@end

@implementation SWShareRoot
- (BOOL)isFlipped { return YES; }
@end


// A recessed well: a tone, not a border
@interface SWShareWell : NSView
@end

@implementation SWShareWell
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect
{
	[[NSColor quaternaryLabelColor] setFill];
	[[NSBezierPath bezierPathWithRoundedRect:[self bounds] xRadius:7 yRadius:7] fill];
}
@end


static NSColor *SWPersonColor(NSUInteger i)
{
	NSArray *colors = [NSArray arrayWithObjects:[NSColor systemBlueColor], [NSColor systemOrangeColor], [NSColor systemGreenColor],
					   [NSColor systemPinkColor], [NSColor systemPurpleColor], [NSColor systemTealColor], [NSColor systemYellowColor], nil];
	return [colors objectAtIndex:i % [colors count]];
}


@interface SWPersonDot : NSView
{
	NSColor *color;
}
- (id)initWithFrame:(NSRect)frame color:(NSColor *)c;
@end

@implementation SWPersonDot
- (id)initWithFrame:(NSRect)frame color:(NSColor *)c
{
	self = [super initWithFrame:frame];
	if (self)
		color = [c retain];
	return self;
}
- (void)dealloc
{
	[color release];
	[super dealloc];
}
- (void)drawRect:(NSRect)dirtyRect
{
	[color setFill];
	[[NSBezierPath bezierPathWithOvalInRect:NSInsetRect([self bounds], 0.5, 0.5)] fill];
}
@end


static NSMutableSet *sJoining = nil;	// sessions on their way in


@implementation SWSharePanel

- (id)initWithDocument:(SWDocument *)doc
{
	self = [super init];
	if (self)
	{
		document = doc;
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionChanged:)
													 name:SWShareSessionDidChangeNotification object:nil];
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
	[joinField setDelegate:nil];
	document = nil;
}


- (void)dealloc
{
	[self teardown];
	[popover release];
	[root release];
	[joinText release];
	[joinProblem release];
	[super dealloc];
}


- (void)sessionChanged:(NSNotification *)note
{
	if ([note object] == [document shareSession] || ![document shareSession])
		[self reload];
}


#pragma mark Building

- (NSTextField *)label:(NSString *)text size:(CGFloat)size weight:(NSFontWeight)weight color:(NSColor *)color
{
	NSTextField *l = [NSTextField labelWithString:text ? text : @""];
	[l setFont:[NSFont systemFontOfSize:size weight:weight]];
	[l setTextColor:color];
	[l setLineBreakMode:NSLineBreakByWordWrapping];
	[l setMaximumNumberOfLines:0];
	[l setPreferredMaxLayoutWidth:kSWShareWidth - 2 * kSWSharePad];
	return l;
}


- (CGFloat)place:(NSView *)v atY:(CGFloat)y
{
	NSSize fit = [v fittingSize];
	[v setFrame:NSMakeRect(kSWSharePad, y, kSWShareWidth - 2 * kSWSharePad, ceil(fit.height))];
	[root addSubview:v];
	return y + ceil(fit.height);
}


- (NSButton *)wideButton:(NSString *)title action:(SEL)action prominent:(BOOL)prominent
{
	NSButton *b = [[[SWShareButton alloc] initWithFrame:NSZeroRect] autorelease];
	[b setTitle:title];
	[b setBezelStyle:NSBezelStyleRounded];
	[b setControlSize:NSControlSizeLarge];
	[b setFont:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]];
	[b setTarget:self];
	[b setAction:action];
	if (prominent)
		[b setKeyEquivalent:@"\r"];
	return b;
}


- (CGFloat)placePeople:(NSArray *)list atY:(CGFloat)y
{
	NSUInteger i = 0;
	for (NSDictionary *person in list)
	{
		if (![person isKindOfClass:[NSDictionary class]])
			continue;
		NSString *name = [person objectForKey:@"name"];
		if (![name isKindOfClass:[NSString class]])
			name = NSLocalizedString(@"Someone", nil);
		BOOL you = [[person objectForKey:@"you"] boolValue];
		BOOL host = [[person objectForKey:@"host"] boolValue];

		SWPersonDot *dot = [[[SWPersonDot alloc] initWithFrame:NSMakeRect(kSWSharePad + 1, y + 9, 8, 8)
														  color:SWPersonColor(i)] autorelease];
		[root addSubview:dot];

		NSMutableAttributedString *line = [[[NSMutableAttributedString alloc] initWithString:name attributes:
			[NSDictionary dictionaryWithObjectsAndKeys:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium], NSFontAttributeName,
			 [NSColor labelColor], NSForegroundColorAttributeName, nil]] autorelease];
		NSString *note = you && host ? NSLocalizedString(@"you · host", nil)
			: you ? NSLocalizedString(@"you", nil) : host ? NSLocalizedString(@"host", nil) : nil;
		if (note)
			[line appendAttributedString:[[[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:note] attributes:
				[NSDictionary dictionaryWithObjectsAndKeys:[NSFont systemFontOfSize:12], NSFontAttributeName,
				 [NSColor secondaryLabelColor], NSForegroundColorAttributeName, nil]] autorelease]];
		NSTextField *l = [NSTextField labelWithAttributedString:line];
		[l setLineBreakMode:NSLineBreakByTruncatingTail];
		[l setFrame:NSMakeRect(kSWSharePad + 18, y + 4, kSWShareWidth - 2 * kSWSharePad - 18, 18)];
		[root addSubview:l];
		y += kSWPersonRow;
		i++;
	}
	return y;
}


- (void)rebuild
{
	if (!root)
		return;
	[joinField setDelegate:nil];
	joinField = nil;
	for (NSView *v in [[[root subviews] copy] autorelease])
		[v removeFromSuperview];

	SWShareSession *session = [document shareSession];
	CGFloat y = kSWSharePad;

	if (!session)
	{
		NSButton *share = [self wideButton:NSLocalizedString(@"Share this board", nil) action:@selector(startSharing:) prominent:NO];
		[share setFrame:NSMakeRect(kSWSharePad, y, kSWShareWidth - 2 * kSWSharePad, 32)];
		[root addSubview:share];
		y += 32 + 14;

		// The input at the bottom, with its action beside it
		NSRect fieldRect = NSMakeRect(kSWSharePad, y, kSWShareWidth - 2 * kSWSharePad - 62, 28);
		joinField = [[[NSTextField alloc] initWithFrame:fieldRect] autorelease];
		[joinField setPlaceholderString:NSLocalizedString(@"Paste an invite link", nil)];
		[joinField setFont:[NSFont systemFontOfSize:13]];
		[joinField setBezelStyle:NSTextFieldRoundedBezel];
		[joinField setStringValue:joinText ? joinText : @""];
		[joinField setDelegate:self];
		[joinField setTarget:self];
		[joinField setAction:@selector(join:)];
		[joinField setEnabled:!joining];
		[[joinField cell] setScrollable:YES];
		[[joinField cell] setLineBreakMode:NSLineBreakByTruncatingTail];
		[root addSubview:joinField];

		if (joining)
		{
			NSProgressIndicator *spin = [[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(kSWShareWidth - kSWSharePad - 38, y + 6, 16, 16)] autorelease];
			[spin setStyle:NSProgressIndicatorStyleSpinning];
			[spin setControlSize:NSControlSizeSmall];
			[spin startAnimation:nil];
			[root addSubview:spin];
		}
		else
		{
			NSButton *go = [[[SWShareButton alloc] initWithFrame:NSMakeRect(kSWShareWidth - kSWSharePad - 56, y - 1, 58, 30)] autorelease];
			[go setTitle:NSLocalizedString(@"Join", nil)];
			[go setBezelStyle:NSBezelStyleRounded];
			[go setTarget:self];
			[go setAction:@selector(join:)];
			[go setEnabled:[[joinField stringValue] length] > 0];
			[go setTag:7];
			[root addSubview:go];
		}
		y += 28;
		if (joinProblem)
		{
			y += 8;
			y = [self place:[self label:joinProblem size:12 weight:NSFontWeightRegular color:[NSColor systemRedColor]] atY:y];
		}
	}
	else
	{
		y = [self placePeople:[session people] atY:y - 4];

		if ([session isHost])
		{
			y += 10;
			NSString *link = [session inviteLink];
			SWShareWell *well = [[[SWShareWell alloc] initWithFrame:NSMakeRect(kSWSharePad, y, kSWShareWidth - 2 * kSWSharePad, 30)] autorelease];
			[root addSubview:well];
			NSTextField *linkField = [NSTextField labelWithString:link ? link : NSLocalizedString(@"Opening the board…", nil)];
			[linkField setFont:[NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular]];
			[linkField setTextColor:link ? [NSColor labelColor] : [NSColor secondaryLabelColor]];
			[linkField setSelectable:YES];
			[linkField setLineBreakMode:NSLineBreakByTruncatingMiddle];
			[linkField setFrame:NSMakeRect(10, 7, NSWidth([well bounds]) - 44, 16)];
			[well addSubview:linkField];
			NSButton *copy = [[[SWShareButton alloc] initWithFrame:NSMakeRect(NSWidth([well bounds]) - 32, 3, 28, 24)] autorelease];
			[copy setBordered:NO];
			[copy setImagePosition:NSImageOnly];
			[copy setImage:SWIcon(copied ? @"check" : @"copy", 15)];
			[copy setContentTintColor:copied ? [NSColor systemGreenColor] : [NSColor secondaryLabelColor]];
			[copy setToolTip:NSLocalizedString(@"Copy invite link", nil)];
			[copy setTarget:self];
			[copy setAction:@selector(copyLink:)];
			[copy setEnabled:link != nil];
			[well addSubview:copy];
			y += 30 + 8;

			NSString *reach = [session reachability];
			if (reach)
				y = [self place:[self label:reach size:11 weight:NSFontWeightRegular color:[NSColor secondaryLabelColor]] atY:y];
		}

		y += 14;
		NSButton *stop = [self wideButton:[session isHost] ? NSLocalizedString(@"Stop sharing", nil) : NSLocalizedString(@"Leave", nil)
								   action:@selector(stopSharing:) prominent:NO];
		[stop setFrame:NSMakeRect(kSWSharePad, y, kSWShareWidth - 2 * kSWSharePad, 32)];
		[root addSubview:stop];
		y += 32;
	}

	y += kSWSharePad;
	[root setFrame:NSMakeRect(0, 0, kSWShareWidth, y)];
	[popover setContentSize:NSMakeSize(kSWShareWidth, y)];
}


- (void)build
{
	NSViewController *vc = [[[NSViewController alloc] init] autorelease];
	root = [[SWShareRoot alloc] initWithFrame:NSMakeRect(0, 0, kSWShareWidth, 120)];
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


- (void)showRelativeToView:(NSView *)view focusingJoin:(BOOL)focusJoin
{
	if (tornDown || !document)
		return;
	if (!popover)
		[self build];
	copied = NO;
	[joinProblem release];
	joinProblem = nil;
	[self rebuild];
	if (![popover isShown])
		[popover showRelativeToRect:[view bounds] ofView:view preferredEdge:NSRectEdgeMaxY];
	if (focusJoin && joinField)
		[[joinField window] makeFirstResponder:joinField];
}


- (void)close
{
	[popover close];
}


- (BOOL)isShown
{
	return [popover isShown];
}


#pragma mark Actions

- (void)startSharing:(id)sender
{
	[document startSharing:sender];
	[self rebuild];
}


- (void)stopSharing:(id)sender
{
	[document stopSharing:sender];
}


- (void)copyLink:(id)sender
{
	NSString *link = [[document shareSession] inviteLink];
	if (!link)
		return;
	NSPasteboard *pb = [NSPasteboard generalPasteboard];
	[pb clearContents];
	[pb setString:link forType:NSPasteboardTypeString];
	copied = YES;
	[self rebuild];
	[self performSelector:@selector(uncopy) withObject:nil afterDelay:1.6];
}


- (void)uncopy
{
	copied = NO;
	[self reload];
}


- (void)controlTextDidChange:(NSNotification *)note
{
	[joinText release];
	joinText = [[joinField stringValue] copy];
	[[root viewWithTag:7] setEnabled:[joinText length] > 0];
}


- (void)join:(id)sender
{
	NSString *text = [joinField stringValue];
	if (joining || [text length] == 0)
		return;
	[joinText release];
	joinText = [text copy];
	[joinProblem release];
	joinProblem = nil;
	joining = YES;
	[self rebuild];
	[self retain];
	[SWSharePanel joinInvite:text completion:^(NSString *problem) {
		joining = NO;
		if (!problem)
		{
			[joinText release];
			joinText = nil;
			[self close];
		}
		else
		{
			joinProblem = [problem copy];
			[self reload];
		}
		[self release];
	}];
}


+ (void)joinInvite:(NSString *)invite completion:(void (^)(NSString *))done
{
	done = [[done copy] autorelease];
	SWShareSession *session = [[SWShareSession alloc] initJoiningInvite:invite whenJoined:^(SWShareSession *s, NSData *board) {
		NSDocumentController *dc = [NSDocumentController sharedDocumentController];
		NSError *error = nil;
		SWDocument *doc = [dc makeUntitledDocumentOfType:kSWCanvasDocumentType error:&error];
		if (![doc isKindOfClass:[SWDocument class]] || ![doc readFromData:board ofType:kSWCanvasDocumentType error:&error])
		{
			[s stop];
			return;
		}
		[doc setDisplayName:[NSString stringWithFormat:NSLocalizedString(@"%@'s board", nil), [s hostName]]];
		[doc setReplacesBlankWindow:YES];
		[dc addDocument:doc];
		[doc makeWindowControllers];
		[doc showWindows];
		[doc adoptShareSession:s];
	}];
	if (!session)
	{
		done(NSLocalizedString(@"That isn't an invite link", nil));
		return;
	}

	if (!sJoining)
		sJoining = [[NSMutableSet alloc] init];
	[sJoining addObject:session];
	__block id observer = nil;
	observer = [[NSNotificationCenter defaultCenter] addObserverForName:SWShareSessionDidChangeNotification object:session
		queue:nil usingBlock:^(NSNotification *note) {
			SWShareSession *s = [note object];
			if ([s state] == SWShareStarting)
				return;
			[[NSNotificationCenter defaultCenter] removeObserver:observer];
			[[s retain] autorelease];
			[sJoining removeObject:s];
			if ([s state] == SWShareLive && [s document])
				done(nil);
			else
				done([s problem] ? [s problem] : NSLocalizedString(@"Couldn't reach the board", nil));
		}];
	[session start];
	[session release];
}

@end
