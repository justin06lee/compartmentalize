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


#import <UIKit/UIKit.h>

// The boards: the ones on this device (in the app's folder in Files), and
// the cloud boards of the account. Opens them, makes new ones, joins friends'.
@interface SWBoardsViewController : UICollectionViewController
+ (SWBoardsViewController *)shared;
- (void)newBoard;
- (void)openFileURL:(NSURL *)url;		// a board or a picture from elsewhere: copied in, then opened
- (void)joinInvite:(NSString *)invite;	// compartment://join/…, compartment://board/…, https://…/join/…
- (void)openCloudBoard:(NSDictionary *)board;
- (BOOL)connectMac:(NSString *)link;		// compartment://mac/…, the code a Mac shows: its boards join the list
@end
