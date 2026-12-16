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

@class SWDocument;

extern NSString * const SWLayersPanelShouldReloadNotification;	// object: the document
extern NSString * const SWSharePanelShouldReloadNotification;	// object: the document

// The canvas's layers: tap one to draw on it, the eye to hide it, swipe for
// more, drag to reorder; + makes a new one
@interface SWLayersPanel : UITableViewController
- (id)initWithDocument:(SWDocument *)doc;
@end

// The board's objects: tap one to place a copy in the middle of the view,
// hold for Edit and Delete
@interface SWObjectsPanel : UICollectionViewController
- (id)initWithDocument:(SWDocument *)doc;
@end

// Drawing together: the cloud board this is (or saving it to the cloud),
// joining a friend's board, and the account
@interface SWSharePanel : UITableViewController
- (id)initWithDocument:(SWDocument *)doc;
@end
