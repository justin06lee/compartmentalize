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
//  - a cloud board: its name, whether it's synced, the invite link, Stop syncing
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
// Cloud invites (https://…/join/<token>, compartment://board/<token>) too.
+ (void)joinInvite:(NSString *)invite completion:(void (^)(NSString *problem))done;

// Cloud boards: open one from /api/boards (or bring its window forward), or
// join one from an invite's token (signing in first)
+ (void)openCloudBoard:(NSDictionary *)board completion:(void (^)(NSString *problem))done;
+ (void)joinCloudInvite:(NSString *)token completion:(void (^)(NSString *problem))done;
+ (NSString *)cloudInviteToken:(NSString *)text;
+ (SWDocument *)openDocumentForCloudBoard:(NSString *)boardID;

@end
