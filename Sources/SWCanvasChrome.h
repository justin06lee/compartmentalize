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
@class SWGlassView;
@class SWLayer;

// Everything floating over a document's canvas, in glass:
//  - the toolbox, a small pill at the top edge that morphs open into the full
//    toolbar when the pointer comes near it (or stays open when pinned)
//  - the breadcrumbs of nested canvases, bottom left
//  - the zoom, bottom right
//  - messages and hover hints, bottom centre
@interface SWCanvasChrome : NSObject
{
	NSWindow *window;		// weak
	SWDocument *document;	// weak
	
	// The toolbox
	SWGlassView *toolbar;
	NSView *toolbarContent;
	NSStackView *toolStack;
	NSMutableDictionary *toolButtons;
	NSButton *fillControl;	// one button that cycles outline → filled → both
	NSButton *transparencyButton;
	NSSlider *strokeSlider;
	NSTextField *strokeLabel;
	NSColorWell *frontWell;
	NSColorWell *backWell;
	NSButton *pinButton;
	BOOL expanded;
	BOOL pinned;
	NSTimer *morphTimer;
	NSTimer *collapseTimer;
	CFTimeInterval morphStart;
	NSRect morphFrom;
	CGFloat contentAlphaFrom;
	BOOL observing;
	
	// The rest
	SWGlassView *crumbs;
	NSPathControl *pathControl;
	NSArray *layers;
	SWGlassView *zoomPill;
	NSButton *zoomButton;
	SWGlassView *toast;
	NSTextField *toastLabel;
	NSString *toastText;
	NSString *hintText;
	NSTimer *toastTimer;
}

- (id)initWithDocument:(SWDocument *)doc window:(NSWindow *)aWindow;
- (void)teardown;	// before the document goes away

- (void)setPath:(NSArray *)layersFromRoot;
- (void)setZoom:(CGFloat)scale;
- (void)showToast:(NSString *)text;
- (void)setHint:(NSString *)text;

// The pointer moved over the canvas (window coordinates)
- (void)pointerMovedTo:(NSPoint)windowPoint;

@property (nonatomic) BOOL pinned;
@property (readonly) BOOL expanded;
@property (readonly) SWGlassView *toolbar;

@end
