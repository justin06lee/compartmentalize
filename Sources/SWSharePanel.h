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


#import <Cocoa/Cocoa.h>

@class SWDocument;

// Drawing together, in a popover under the people button (bottom right):
//  - not shared: "Share this board", and a field to paste a friend's invite
//  - hosting: who's here, the invite link to copy, who can reach it, Stop
//  - joined: who's here, Leave
@interface SWSharePanel : NSObject <NSPopoverDelegate, NSTextFieldDelegate>
{
	SWDocument *document;	// weak
	NSPopover *popover;
	NSView *root;
	NSTextField *joinField;
	NSString *joinText;
	NSString *joinProblem;
	BOOL joining;
	BOOL copied;
	BOOL tornDown;
}

- (id)initWithDocument:(SWDocument *)doc;
- (void)teardown;
- (void)showRelativeToView:(NSView *)view focusingJoin:(BOOL)focusJoin;
- (void)close;
- (BOOL)isShown;
- (void)reload;

// Join a board from an invite link: a new window opens with it once the
// host has sent it. The handler gets nil, or what went wrong.
+ (void)joinInvite:(NSString *)invite completion:(void (^)(NSString *problem))done;

@end
