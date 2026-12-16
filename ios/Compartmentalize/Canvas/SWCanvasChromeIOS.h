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

@class SWDocument;
@class SWObject;
@class SWBoardViewController;

// Everything over the canvas on iOS: the way back and the nested canvases'
// names (top left), undo, layers, objects and sharing (top right), the tools,
// the colour and the stroke width (a bar at the bottom), messages, and the
// zoom. Same calls from the document as the Mac's chrome.
@interface SWCanvasChrome : NSObject
{
	SWDocument *document;					// weak
	SWBoardViewController *controller;		// weak
	UIView *host;							// weak: the board's view

	UIView *topLeft;
	UIButton *backButton;
	UIButton *pathButton;
	UIView *topRight;
	UIButton *undoButton, *redoButton, *layersButton, *objectsButton, *shareButton, *moreButton;
	UIView *toolBar;
	UIScrollView *toolScroll;
	NSMutableDictionary *toolButtons;
	UIColorWell *colorWell;
	UIButton *widthButton;
	UIButton *styleButton;
	UILabel *zoomLabel;
	UIView *toastView;
	UILabel *toastLabel;
	NSTimer *toastTimer;
	NSArray *path;
	SWObject *editingObject;
	BOOL observing;
}

- (id)initWithDocument:(SWDocument *)doc controller:(SWBoardViewController *)vc hostView:(UIView *)view;
- (void)teardown;

- (void)setPath:(NSArray *)layersFromRoot;
- (void)setZoom:(CGFloat)scale;
- (void)layersChanged;
- (IBAction)toggleLayersPanel:(id)sender;
- (void)showSharePanel;
- (void)showJoinField;
- (void)shareChanged;
- (IBAction)toggleObjectsPanel:(id)sender;
- (void)showObjectsPanel;
- (void)setEditingObject:(SWObject *)object;
- (void)renameObject:(SWObject *)object;		// asks for its new name
- (void)beginRenamingBox;						// the box you're in
- (void)showToast:(NSString *)text;
- (void)setHint:(NSString *)text;
- (void)pointerMovedTo:(NSPoint)windowPoint;
- (NSCursor *)cursorAtWindowPoint:(NSPoint)windowPoint;
- (void)undoChanged;		// the undo and redo buttons follow the canvas's history

@property (nonatomic) BOOL pinned;		// always: the tools are always there on iOS
@property (readonly) BOOL expanded;

@end
