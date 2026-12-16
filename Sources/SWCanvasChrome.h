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


#import "SWPlatform.h"

#if TARGET_OS_IPHONE
// The iPhone and iPad app has its own (ios/Compartmentalize)
#import "SWCanvasChromeIOS.h"
#else


@class SWDocument;
@class SWNotchView;
@class SWLayer;
@class SWColorDots;
@class SWLayersPanel;
@class SWSharePanel;
@class SWObjectsPanel;
@class SWObject;

// Everything over a document's canvas:
//  - the toolbox, a small notch hanging from the top edge of the window that
//    grows into the full toolbar when the pointer comes near (or stays open
//    when pinned)
//  - the breadcrumbs of nested canvases, bottom left
//  - the zoom and the layers, bottom right
//  - messages and hover hints, bottom centre
@interface SWCanvasChrome : NSObject <NSTextFieldDelegate>
{
	NSWindow *window;		// weak
	SWDocument *document;	// weak

	// The toolbox
	SWNotchView *toolbar;
	NSView *toolbarContent;
	NSStackView *toolStack;
	NSMutableDictionary *toolButtons;
	NSButton *fillControl;	// one button that cycles outline → filled → both
	NSButton *transparencyButton;
	NSButton *lassoButton;	// rectangle or freehand selections
	NSButton *strokeButton;
	SWColorDots *colorDots;
	NSButton *pinButton;
	BOOL expanded;
	BOOL pinned;
	BOOL observing;
	BOOL editingInk;		// which colour the Colors panel is changing
	BOOL ownsColorPanel;
	NSInteger openMenuCount;
	NSInteger lastFillStyle;
	NSInteger lastLineWidthDisplay;

	// The notch's shape, as it is and where it's going
	id morphTimer;			// a display link (macOS 14+) or a timer; either way, -invalidate
	NSTimer *collapseTimer;
	CFTimeInterval morphStart;
	CFTimeInterval openedAt;
	NSPoint openedAtPoint;
	CGFloat bodyW, bodyH, flareNow, radiusNow, alphaNow;
	CGFloat fromW, fromH, fromFlare, fromRadius, fromAlpha;

	// The rest
	NSStackView *crumbs;
	NSArray *layers;
	NSButton *zoomButton;
	NSButton *layersButton;
	SWLayersPanel *layersPanel;
	NSButton *shareButton;		// drawing together: who's here, invite, join
	SWSharePanel *sharePanel;
	NSButton *objectsButton;	// the document's objects
	SWObjectsPanel *objectsPanel;
	SWObject *editingObject;	// the crumbs say so while one is being edited
	NSTextField *crumbField;	// renaming the box you're in, in place of its crumb
	BOOL cancelledCrumbRename;
	SWNotchView *toast;
	NSTextField *toastLabel;
	NSString *toastText;
	NSString *hintText;
	NSTimer *toastTimer;
}

- (id)initWithDocument:(SWDocument *)doc window:(NSWindow *)aWindow;
- (void)teardown;	// before the document goes away

- (void)setPath:(NSArray *)layersFromRoot;
- (void)setZoom:(CGFloat)scale;
- (void)layersChanged;		// the canvas on screen, or its layers, changed
- (IBAction)toggleLayersPanel:(id)sender;
- (BOOL)layersPanelShown;
- (void)showSharePanel;
- (void)showJoinField;
- (IBAction)toggleSharePanel:(id)sender;
- (void)shareChanged;
- (IBAction)toggleObjectsPanel:(id)sender;
- (void)showObjectsPanel;
- (void)renameObject:(SWObject *)object;		// the objects popover, its name ready to type over
- (void)beginRenamingBox;						// the box you're in: its crumb becomes a text field
- (void)setEditingObject:(SWObject *)object;	// nil when done		// the board started or stopped being shared, or people came and went
- (void)showToast:(NSString *)text;
- (void)setHint:(NSString *)text;

// The pointer moved over the canvas (window coordinates)
- (void)pointerMovedTo:(NSPoint)windowPoint;

// The cursor for the controls floating over the canvas: a pointing hand on
// anything clickable, an arrow on the rest; nil where it's the canvas itself
- (NSCursor *)cursorAtWindowPoint:(NSPoint)windowPoint;

@property (nonatomic) BOOL pinned;
@property (readonly) BOOL expanded;
@property (readonly) SWNotchView *toolbar;

@end

#endif
