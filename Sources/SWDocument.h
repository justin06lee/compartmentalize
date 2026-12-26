/**
 * Paintbrush
 * Copyright (C) 2007-2019  Michael Schreiber
 * Compartmentalize changes Copyright (C) 2026  the Compartmentalize authors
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
#import "SWLayer.h"	// SWViewState

@class SWPaintView;
@class SWTool;
@class SWToolbox;
@class SWToolboxController;
@class SWTextToolWindowController;
@class SWImageDataSource;
@class SWLayer;
@class SWPortal;
@class SWCanvasChrome;
@class SWPaintLayer;
@class SWShareSession;
@class SWObject;
@class SWObjectInstance;
@class SWObjectLibrary;

// Posted (object: the document) when its objects change: made, edited,
// deleted, renamed, or arriving from someone else on a shared board
extern NSString * const SWObjectsDidChangeNotification;

// The native document type: a tree of infinite canvases
extern NSString * const kSWCanvasDocumentType;

@interface SWDocument : NSDocument
{
	IBOutlet SWPaintView *paintView;
	IBOutlet NSScrollView *scrollView;	// Paintbrush's scroller, removed at load

	// The tree of canvases, and the one on screen
	SWLayer *rootLayer;
	SWLayer *currentLayer;

	// The current canvas's pixels
	SWImageDataSource * dataSource;

	// A bunch of controllers and one view
	SWToolboxController *toolboxController;
	SWToolbox *toolbox;
	SWTextToolWindowController *textController;
	SWCanvasChrome *chrome;

	// Misc other member variables
	NSNotificationCenter *nc;

	// Drawing on this board together with others
	SWShareSession *shareSession;
	BOOL replacesBlankWindow;
	BOOL undoTrimPending;

	// Editing an object's drawing on a canvas of its own
	SWObject *editingObject;
	SWLayer *editReturnCanvas;
	SWViewState editReturnState;
}

// Properties
@property (readonly) SWToolbox *toolbox;
@property (readonly) SWPaintView *paintView;
@property (readonly) SWLayer *currentLayer;
@property (readonly) SWImageDataSource *dataSource;	// the current canvas's pixels


// Methods called by menu items
- (IBAction)cut:(id)sender;
- (IBAction)copy:(id)sender;
- (IBAction)paste:(id)sender;
- (BOOL)placeImageData:(NSData *)data centeredAt:(const NSPoint *)worldCenter;	// NULL: near the top left
- (IBAction)zoomIn:(id)sender;
- (IBAction)zoomOut:(id)sender;
- (IBAction)actualSize:(id)sender;
- (IBAction)goUpOneLevel:(id)sender;
- (IBAction)goToTopLevel:(id)sender;
- (IBAction)exportLayerAsImage:(id)sender;
- (void)showTextSheet:(NSNotification *)n;

// Dream layering
- (void)dreamClickAtImagePoint:(NSPoint)point removing:(BOOL)removing;
- (void)enterPortal:(SWPortal *)portal;
- (void)jumpToLayer:(SWLayer *)layer;
- (void)deletePortal:(SWPortal *)portal;
- (void)deletePortalsInsideImageRect:(NSRect)rect;	// boxes wholly inside it

// The paint view tells us when the zoom or position changes
- (void)viewStateDidChange;

// The glass chrome over the canvas
- (void)showToast:(NSString *)text;
- (void)hoverHintChanged:(NSString *)hint;
- (void)pointerMovedInWindow:(NSPoint)windowPoint;
- (NSCursor *)chromeCursorAtWindowPoint:(NSPoint)windowPoint;	// nil over the canvas
- (IBAction)togglePinnedTools:(id)sender;

// The paint bucket is about to fill at this point of what you see (seen):
// returns the bitmap to fill. If that's the open, endless canvas, the canvas
// itself takes the colour (undoably), and the fill goes on the Background
// whichever layer is active.
- (NSBitmapImageRep *)bitmapToFillAtImagePoint:(NSPoint)point color:(NSColor *)color seen:(NSBitmapImageRep *)seen;
- (void)setCanvasColor:(NSColor *)color;

// Layers (of the canvas on screen). All undoable except choosing one.
- (IBAction)newLayer:(id)sender;
- (IBAction)deleteLayer:(id)sender;
- (IBAction)duplicateLayer:(id)sender;
- (IBAction)moveLayerUp:(id)sender;
- (IBAction)moveLayerDown:(id)sender;
- (IBAction)mergeLayerDown:(id)sender;
- (IBAction)toggleActiveLayerVisible:(id)sender;
- (IBAction)showLayers:(id)sender;
- (IBAction)selectLayerAbove:(id)sender;
- (IBAction)selectLayerBelow:(id)sender;
- (void)selectLayerAtIndex:(NSInteger)index;
- (void)setLayer:(SWPaintLayer *)sheet visible:(BOOL)visible;
- (void)renameLayer:(SWPaintLayer *)sheet to:(NSString *)name;
- (BOOL)isDrawingOnBackground;

// Undo: tools call this with nil before they change the active layer's pixels
- (void)handleUndoWithImageData:(NSData *)mainImageData
						  frame:(NSRect)frame;

// For copy-and-paste
- (void)writeImageToPasteboard:(NSPasteboard *)pb;

+ (void)setWillShowSheet:(BOOL)showSheet;

// An untitled document with nothing on it (even if things were drawn and
// erased again): opening a file takes its place instead of adding a window
- (BOOL)isBlank;
@property (assign) BOOL replacesBlankWindow;	// as an opened file does

// Shared boards (SWShareSession): hosting this one, or a board joined
@property (readonly) SWLayer *rootLayer;
@property (readonly) SWShareSession *shareSession;
- (IBAction)showSharing:(id)sender;		// the people popover
- (IBAction)showJoinField:(id)sender;
- (IBAction)startSharing:(id)sender;
- (IBAction)stopSharing:(id)sender;
- (IBAction)saveToCloud:(id)sender;		// a new cloud board, kept in step (needs Sync)
- (void)adoptShareSession:(SWShareSession *)session;	// a board just joined
// Opens the board to this network only, showing nothing: a linked phone
// asked for it (SWLinkHost). Nil if it's someone else's board or a cloud one
- (SWShareSession *)shareOnThisNetwork;
- (void)shareSessionChanged:(NSNotification *)note;

// What the sync needs from the document
- (SWLayer *)canvasInsidePortal:(SWPortal *)portal of:(SWLayer *)parent;	// made on first use
- (NSData *)sharedBoardArchive;		// the whole board, for someone joining
- (BOOL)isBusyForSharing;			// mid-stroke or mid-dive: changes from others wait
- (void)sharedBoardChangedCurrentCanvasStructure:(BOOL)structural;
- (void)sharedBoardWillRemovePortal:(SWPortal *)portal fromCanvas:(SWLayer *)canvas;
- (void)sharedBoardWillGrowCanvas:(SWLayer *)canvas;

@end

// Objects: drawings kept once and placed anywhere (SWDocument+Objects.m)
@interface SWDocument (Objects)
- (SWObjectLibrary *)objectLibrary;
- (BOOL)canMakeObject;							// there's a selection with a drawing in it
- (IBAction)makeObject:(id)sender;				// the selection becomes an object, placed where it was
- (void)placeObject:(SWObject *)object;			// a new copy in the middle of the view
- (void)placeObject:(SWObject *)object atWorldPoint:(NSPoint)center;
- (void)addInstance:(SWObjectInstance *)instance toCanvas:(SWLayer *)canvas atIndex:(NSUInteger)index;	// undoable
- (void)removeInstance:(SWObjectInstance *)instance fromCanvas:(SWLayer *)canvas;	// undoable
- (void)moveInstance:(SWObjectInstance *)instance onCanvas:(SWLayer *)canvas to:(NSPoint)origin;	// undoable
- (void)deleteObject:(SWObject *)object;		// and every copy of it; undoable
- (NSArray *)usesOfObject:(SWObject *)object;	// [canvas, instance] pairs, top canvas first
- (IBAction)showUsesOfSelectedObject:(id)sender;
- (void)showUsesOfInstance:(SWObjectInstance *)instance;	// zoom out to every place it's used
- (void)goToInstance:(SWObjectInstance *)instance onCanvas:(SWLayer *)canvas scale:(CGFloat)scale;
- (void)editObject:(SWObject *)object;			// its drawing alone, on a canvas of its own
- (IBAction)finishEditingObject:(id)sender;		// back where you were, every copy updated
- (SWObject *)editingObject;
- (void)objectsChanged;
- (void)setInstanceStates:(NSArray *)states onCanvas:(SWLayer *)canvas;	// [instance, origin, scale, rotation] each; undoable
- (void)commitInstanceChanges:(NSArray *)before onCanvas:(SWLayer *)canvas actionName:(NSString *)name;	// already changed on screen
- (void)removeInstances:(NSArray *)list fromCanvas:(SWLayer *)canvas;	// undoable, one step
- (IBAction)resetObjectSize:(id)sender;		// the picked copies back to their drawing's own size
- (IBAction)straightenObject:(id)sender;	// ...and the right way up again
- (void)gatherObjectsIntoSelection;			// a drawn selection takes in the copies inside it
- (void)copyObjectInstance:(SWObjectInstance *)instance;
- (void)copyObjectInstances:(NSArray *)list relativeTo:(const NSPoint *)anchor addingToPasteboard:(BOOL)adding;
- (BOOL)pasteObjectFromPasteboard:(NSPasteboard *)pb;	// NO if there isn't one on it
// Names: undoable; the board's other people see them
- (void)renameObject:(SWObject *)object to:(NSString *)name;
- (void)renamePortal:(SWPortal *)portal to:(NSString *)name;
- (IBAction)renameSelection:(id)sender;		// the picked object, or the box you're in
// Shared boards
- (void)sharedBoardChangedObjects;
- (void)sharedBoardWillChangeInstance:(SWObjectInstance *)instance onCanvas:(SWLayer *)canvas;
- (void)sharedBoardRenamedPortal:(SWPortal *)portal onCanvas:(SWLayer *)canvas;
@end

