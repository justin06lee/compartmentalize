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


#import "SWDocument.h"

@class SWBoardViewController;
@class SWCanvasChrome;

// What the Mac does when a document's window loads, and the few things iOS
// does its own way (the clipboard aside, which the shared code handles)
@interface SWDocument (iOS)
- (void)attachPaintView:(SWPaintView *)view chrome:(SWCanvasChrome *)chrome;	// shows the top canvas
- (void)detachFromScreen;
- (SWCanvasChrome *)chrome;
- (UIImage *)imageOfCurrentCanvas;		// what you see of it (no box tint), cropped to the drawing; nil if blank
- (UIImage *)thumbnailOfSize:(CGFloat)side;	// the top canvas, for the boards list
- (void)setTextEntryHandler:(void (^)(void (^enter)(NSString *text)))handler;
@end
