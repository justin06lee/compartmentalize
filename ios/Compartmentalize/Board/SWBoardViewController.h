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
@class SWPaintView;

// One board, full screen: the canvas and its controls
@interface SWBoardViewController : UIViewController
- (id)initWithDocument:(SWDocument *)doc;
@property (readonly) SWDocument *document;
@property (readonly) SWPaintView *paintView;
@property (copy) void (^onClose)(SWBoardViewController *controller);
- (void)closeBoard;		// saved, and back to the boards
// A panel: a popover on iPad, a sheet on iPhone
- (void)presentPanel:(UIViewController *)panel from:(UIView *)source;
@end
