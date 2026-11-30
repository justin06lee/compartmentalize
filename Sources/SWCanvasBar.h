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

@class SWLayer;

// The strip along the bottom of a document window: where you are in the
// tree of canvases (click a crumb to climb back up), a hint, and the zoom.
@interface SWCanvasBar : NSView
{
	NSPathControl *pathControl;
	NSTextField *hintLabel;
	NSButton *zoomButton;
	NSArray *layers;
	id target;	// weak
}

- (void)setTarget:(id)aTarget;
- (void)setPath:(NSArray *)layersFromRoot;
- (void)setZoom:(CGFloat)scale;

@end

@interface NSObject (SWCanvasBarTarget)
- (void)canvasBar:(SWCanvasBar *)bar didSelectLayer:(SWLayer *)layer;
- (void)canvasBarDidClickZoom:(SWCanvasBar *)bar;
@end
