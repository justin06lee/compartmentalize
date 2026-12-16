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
#import "SWObject.h"
#import "SWLayer.h"
#import "SWPaintView.h"
#import "SWImageDataSource.h"
#import "SWImageTools.h"
#import "SWToolbox.h"
#import "SWSelectionTool.h"
#import "SWCanvasChrome.h"
#import "SWObjectUses.h"

NSString * const SWObjectsDidChangeNotification = @"SWObjectsDidChange";
static NSString * const kSWObjectPasteboardType = @"dev.justin06lee.compartmentalize.object";

#define kSWEditMargin	48.0


// Implemented in SWDocument.m
@interface SWDocument (ObjectsPrivate)
- (void)showLayer:(SWLayer *)layer state:(SWViewState)state;
- (void)forEachLayer:(void (^)(SWLayer *))block;
- (void)viewStateDidChange;
@end


@implementation SWDocument (Objects)

- (SWObjectLibrary *)objectLibrary
{
	return [rootLayer objectLibrary];
}


- (SWObject *)editingObject
{
	return editingObject;
}


- (void)objectsChanged
{
	[[NSNotificationCenter defaultCenter] postNotificationName:SWObjectsDidChangeNotification object:self];
}


- (void)redrawObjects
{
	[paintView redisplay];
}


#pragma mark Making

- (BOOL)canMakeObject
{
	SWTool *tool = [toolbox currentTool];
	return !editingObject && [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected];
}


- (IBAction)makeObject:(id)sender
{
	if (editingObject)
	{
		NSBeep();
		[self showToast:NSLocalizedString(@"Objects can't go inside objects", nil)];
		return;
	}
	if (![self canMakeObject])
	{
		NSBeep();
		[self showToast:NSLocalizedString(@"Select a drawing first", nil)];
		return;
	}
	SWSelectionTool *sel = (SWSelectionTool *)[toolbox currentTool];
	NSPoint off = NSZeroPoint;
	NSBitmapImageRep *art = [SWObject newTrimmedImage:[sel inkImage] offset:&off];
	if (!art)
	{
		NSBeep();
		[self showToast:NSLocalizedString(@"There's nothing drawn in the selection", nil)];
		return;
	}
	NSRect r = [sel clippingRect];
	NSPoint o = [dataSource origin];
	NSPoint at = NSMakePoint(o.x + NSMinX(r) + off.x, o.y + NSMinY(r) + off.y);

	// The selection goes without being put back: its drawing is the object now
	[sel deleteKey];
	[toolbox tieUpLooseEndsForCurrentTool];
	if ([toolbox isBorrowing])
		[toolbox returnBorrowedTool];

	SWObject *object = [[[SWObject alloc] initWithImage:art name:[[self objectLibrary] nextName]] autorelease];
	[art release];
	[self insertObjectInLibrary:object atIndex:[[[self objectLibrary] objects] count]];
	SWObjectInstance *instance = [[[SWObjectInstance alloc] initWithObjectUID:[object uid] origin:at] autorelease];
	[self addInstance:instance toCanvas:currentLayer atIndex:[[currentLayer instances] count]];
	[[self undoManager] setActionName:NSLocalizedString(@"Make Object", nil)];
	[paintView setNeedsDisplay:YES];
	[paintView selectInstance:instance];
	[self showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ made", nil), [object name]]];
}


- (void)insertObjectInLibrary:(SWObject *)object atIndex:(NSUInteger)index
{
	[[self objectLibrary] insertObject:object atIndex:index];
	[[self undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me removeObjectFromLibrary:object];
	}];
	[self objectsChanged];
}


- (void)removeObjectFromLibrary:(SWObject *)object
{
	NSUInteger index = [[[self objectLibrary] objects] indexOfObjectIdenticalTo:object];
	if (index == NSNotFound)
		return;
	[[object retain] autorelease];
	[[self objectLibrary] removeObject:object];
	[[self undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me insertObjectInLibrary:object atIndex:index];
	}];
	[self objectsChanged];
	[self redrawObjects];
}


#pragma mark Placing, moving, removing

- (void)placeObject:(SWObject *)object
{
	NSRect visible = [paintView visibleWorldRect];
	[self placeObject:object atWorldPoint:NSMakePoint(NSMidX(visible), NSMidY(visible))];
}


- (void)placeObject:(SWObject *)object atWorldPoint:(NSPoint)center
{
	if (!object)
		return;
	if (editingObject)
	{
		NSBeep();
		[self showToast:NSLocalizedString(@"Objects can't go inside objects", nil)];
		return;
	}
	[toolbox tieUpLooseEndsForCurrentTool];
	if ([toolbox isBorrowing])
		[toolbox returnBorrowedTool];
	NSSize s = [object size];
	SWObjectInstance *instance = [[[SWObjectInstance alloc] initWithObjectUID:[object uid]
																	   origin:NSMakePoint(round(center.x - s.width / 2), round(center.y - s.height / 2))] autorelease];
	[self addInstance:instance toCanvas:currentLayer atIndex:[[currentLayer instances] count]];
	[[self undoManager] setActionName:NSLocalizedString(@"Place Object", nil)];
	[paintView selectInstance:instance];
}


- (void)addInstance:(SWObjectInstance *)instance toCanvas:(SWLayer *)canvas atIndex:(NSUInteger)index
{
	if (!instance || !canvas || [[canvas instances] containsObject:instance])
		return;
	[canvas insertInstance:instance atIndex:index];
	[[canvas undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me removeInstance:instance fromCanvas:canvas];
	}];
	if (canvas == currentLayer)
		[self redrawObjects];
}


- (void)removeInstance:(SWObjectInstance *)instance fromCanvas:(SWLayer *)canvas
{
	NSUInteger index = [[canvas instances] indexOfObjectIdenticalTo:instance];
	if (index == NSNotFound)
		return;
	[[instance retain] autorelease];
	[canvas removeInstance:instance];
	[[canvas undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me addInstance:instance toCanvas:canvas atIndex:index];
	}];
	if (canvas == currentLayer)
	{
		if ([paintView selectedInstance] == instance)
			[paintView selectInstance:nil];
		[self redrawObjects];
	}
}


- (void)moveInstance:(SWObjectInstance *)instance onCanvas:(SWLayer *)canvas to:(NSPoint)origin
{
	NSPoint from = [instance origin];
	origin = NSMakePoint(round(origin.x), round(origin.y));
	if (NSEqualPoints(from, origin))
		return;
	[instance setOrigin:origin];
	[[canvas undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me moveInstance:instance onCanvas:canvas to:from];
	}];
	[[canvas undoManager] setActionName:NSLocalizedString(@"Move Object", nil)];
	if (canvas == currentLayer)
		[self redrawObjects];
}


- (NSArray *)usesOfObject:(SWObject *)object
{
	NSMutableArray *uses = [NSMutableArray array];
	[self forEachLayer:^(SWLayer *canvas) {
		for (SWObjectInstance *i in [canvas instances])
			if ([[i objectUID] isEqualToString:[object uid]])
				[uses addObject:[NSArray arrayWithObjects:canvas, i, nil]];
	}];
	return uses;
}


- (void)deleteObject:(SWObject *)object
{
	NSUInteger index = [[[self objectLibrary] objects] indexOfObjectIdenticalTo:object];
	if (index == NSNotFound)
		return;
	if (object == editingObject)
		[self finishEditingObject:nil];
	[[object retain] autorelease];
	NSMutableArray *placed = [NSMutableArray array];	// [canvas, instance, index]
	for (NSArray *use in [self usesOfObject:object])
	{
		SWLayer *canvas = [use objectAtIndex:0];
		SWObjectInstance *i = [use objectAtIndex:1];
		[placed addObject:[NSArray arrayWithObjects:canvas, i,
						   [NSNumber numberWithUnsignedInteger:[[canvas instances] indexOfObjectIdenticalTo:i]], nil]];
	}
	for (NSArray *p in placed)
		[[p objectAtIndex:0] removeInstance:[p objectAtIndex:1]];
	if ([placed count] && [paintView selectedInstance] && ![[currentLayer instances] containsObject:[paintView selectedInstance]])
		[paintView selectInstance:nil];
	[[self objectLibrary] removeObject:object];
	[[self undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me restoreObject:object atIndex:index placed:placed];
	}];
	[[self undoManager] setActionName:NSLocalizedString(@"Delete Object", nil)];
	[self objectsChanged];
	[self redrawObjects];
}


- (void)restoreObject:(SWObject *)object atIndex:(NSUInteger)index placed:(NSArray *)placed
{
	[[self objectLibrary] insertObject:object atIndex:index];
	for (NSArray *p in placed)
		[[p objectAtIndex:0] insertInstance:[p objectAtIndex:1] atIndex:[[p objectAtIndex:2] unsignedIntegerValue]];
	[[self undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me deleteObject:object];
	}];
	[self objectsChanged];
	[self redrawObjects];
}


#pragma mark Every place it's used

- (IBAction)showUsesOfSelectedObject:(id)sender
{
	SWObjectInstance *i = [paintView selectedInstance];
	if (i)
		[self showUsesOfInstance:i];
	else
		NSBeep();
}


- (void)showUsesOfInstance:(SWObjectInstance *)instance
{
	SWObject *object = [[self objectLibrary] objectWithUID:[instance objectUID]];
	if (!object || [paintView isTransitioning] || editingObject)
		return;
	[toolbox tieUpLooseEndsForCurrentTool];
	CGFloat backing = [[paintView window] backingScaleFactor] ?: 2.0;
	NSMutableArray *tiles = [NSMutableArray array];
	NSUInteger start = 0;
	for (NSArray *use in [self usesOfObject:object])
	{
		SWLayer *canvas = [use objectAtIndex:0];
		SWObjectInstance *i = [use objectAtIndex:1];
		if (i == instance)
			start = [tiles count];
		NSRect r = [canvas worldRectOfInstance:i];
		CGFloat side = MAX(NSWidth(r), NSHeight(r));
		side = round(side + 2 * MAX(48.0, side * 0.35));
		NSRect square = NSMakeRect(round(NSMidX(r) - side / 2), round(NSMidY(r) - side / 2), side, side);
		NSMutableArray *names = [NSMutableArray array];
		for (SWLayer *l in [canvas pathFromRoot])
			[names addObject:[l parent] ? [l displayName] : [[self displayName] stringByDeletingPathExtension]];
		[tiles addObject:[SWObjectUseTile tileWithCanvas:canvas instance:i worldRect:square
												   title:[names componentsJoinedByString:@" › "] backing:backing]];
	}
	if (![tiles count])
		return;
	NSRect startSquare = [[tiles objectAtIndex:start] worldRect];
	NSView *host = [[paintView window] contentView];
	NSRect startFrame = [host convertRect:[paintView viewRectForWorldRect:startSquare] fromView:paintView];
	[paintView selectInstance:nil];
	[SWObjectUsesView showTiles:tiles startingAt:start fromFrame:startFrame inView:host
						 chosen:^(SWObjectUseTile *tile, CGFloat side) {
		// side: how big the cutout ends up on screen, so the canvas lands there
		[self goToInstance:[tile instance] onCanvas:[tile canvas] scale:MAX(kSWMinScale, MIN(kSWMaxScale, side / NSWidth([tile worldRect])))];
	}];
}


- (void)goToInstance:(SWObjectInstance *)instance onCanvas:(SWLayer *)canvas scale:(CGFloat)scale
{
	if (!canvas || ![[canvas instances] containsObject:instance])
		return;
	[toolbox tieUpLooseEndsForCurrentTool];
	NSRect r = [canvas worldRectOfInstance:instance];
	SWViewState state;
	state.center = NSMakePoint(NSMidX(r), NSMidY(r));
	state.scale = scale;
	if (canvas != currentLayer)
	{
		[currentLayer setViewState:[paintView viewState]];
		[currentLayer setHasViewState:YES];
		[self showLayer:canvas state:state];
	}
	else
	{
		[paintView setViewState:state];
		[self viewStateDidChange];
	}
	[paintView selectInstance:instance];
}


#pragma mark Editing an object's drawing

- (void)editObject:(SWObject *)object
{
	if (!object || [paintView isTransitioning])
		return;
	if (editingObject == object)
		return;
	if (editingObject)
		[self finishEditingObject:nil];
	[toolbox tieUpLooseEndsForCurrentTool];
	if ([toolbox isBorrowing])
		[toolbox returnBorrowedTool];

	NSSize s = [object size];
	NSRect frame = NSMakeRect(-256, -256, s.width + 512, s.height + 512);
	SWImageDataSource *ds = [[SWImageDataSource alloc] initWithWorldRect:frame canvasColor:[[rootLayer dataSource] canvasColor]];
	if (!ds)
		return;
	// The drawing on a layer of its own, over plain canvas, where it sits in
	// the world: top-left at 0,0
	SWPaintLayer *sheet = [ds makeLayerNamed:[object name]];
	NSBitmapImageRep *dst = [sheet bitmap], *src = [object image];
	if (!dst || ![dst bitmapData] || ![src bitmapData])
	{
		[ds release];
		return;
	}
	NSPoint o = [ds origin];
	NSInteger H = [dst pixelsHigh], dbpr = [dst bytesPerRow], h = [src pixelsHigh], w = [src pixelsWide], sbpr = [src bytesPerRow];
	NSInteger ox = -(NSInteger)o.x, oy = -(NSInteger)o.y;
	for (NSInteger y = 0; y < h; y++)
		memcpy([dst bitmapData] + (H - 1 - (oy + y)) * dbpr + ox * 4, [src bitmapData] + (h - 1 - y) * sbpr, (size_t)w * 4);
	[ds insertLayer:sheet atIndex:1];
	[ds setActiveLayerIndex:1];
	SWLayer *canvas = [[[SWLayer alloc] initWithDataSource:ds] autorelease];
	[ds release];

	editingObject = [object retain];
	editReturnCanvas = [currentLayer retain];
	editReturnState = [paintView viewState];
	[currentLayer setViewState:editReturnState];
	[currentLayer setHasViewState:YES];

	SWViewState state = [paintView viewStateFittingWorldRect:NSInsetRect(NSMakeRect(0, 0, s.width, s.height), -kSWEditMargin, -kSWEditMargin)];
	state.scale = MIN(state.scale, 8.0);
	[self showLayer:canvas state:state];
	[chrome setEditingObject:object];
	[self objectsChanged];
}


// Everything drawn while editing, Background ink and layers above, as one
// clear-backed bitmap the size of the editing canvas
- (NSBitmapImageRep *)newFlattenedEditImage
{
	SWImageDataSource *ds = [currentLayer dataSource];
	NSArray *sheets = [ds paintLayers];
	NSBitmapImageRep *bg = [[sheets objectAtIndex:0] bitmap];
	NSInteger W = [bg pixelsWide], H = [bg pixelsHigh];
	NSBitmapImageRep *out = nil;
	[SWImageTools initImageRep:&out withSize:NSMakeSize(W, H)];
	if (!out || ![out bitmapData] || ![bg bitmapData])
	{
		[out release];
		return nil;
	}
	if ([[sheets objectAtIndex:0] visible])
	{
		uint32_t paper = [ds canvasPixel];
		for (NSInteger y = 0; y < H; y++)
		{
			const uint32_t *srow = (const uint32_t *)([bg bitmapData] + y * [bg bytesPerRow]);
			uint32_t *drow = (uint32_t *)([out bitmapData] + y * [out bytesPerRow]);
			for (NSInteger x = 0; x < W; x++)
				if (srow[x] != paper)
					drow[x] = srow[x];
		}
	}
	for (NSUInteger i = 1; i < [sheets count]; i++)
		if ([[sheets objectAtIndex:i] visible])
			[SWImageTools drawToImage:out fromImage:[[sheets objectAtIndex:i] bitmap] withComposition:YES];
	return out;
}


- (IBAction)finishEditingObject:(id)sender
{
	if (!editingObject || [paintView isTransitioning])
		return;
	[toolbox tieUpLooseEndsForCurrentTool];
	if ([toolbox isBorrowing])
		[toolbox returnBorrowedTool];

	NSPoint origin = [[currentLayer dataSource] origin];
	NSBitmapImageRep *flat = [self newFlattenedEditImage];
	NSPoint off = NSZeroPoint;
	NSBitmapImageRep *art = flat ? [SWObject newTrimmedImage:flat offset:&off] : nil;
	[flat release];

	SWObject *object = [editingObject autorelease];
	SWLayer *back = [editReturnCanvas autorelease];
	editingObject = nil;
	editReturnCanvas = nil;
	[self showLayer:back state:editReturnState];
	[chrome setEditingObject:nil];

	if (!art)
		[self showToast:NSLocalizedString(@"An object needs something drawn in it. It's unchanged.", nil)];
	else
	{
		// Where the drawing's top-left went, so every copy stays put
		NSPoint shift = NSMakePoint(origin.x + off.x, origin.y + off.y);
		if (![self image:art isSameAs:[object image]] || !NSEqualPoints(shift, NSZeroPoint))
		{
			[self setImage:art ofObject:object shift:shift];
			[[self undoManager] setActionName:NSLocalizedString(@"Edit Object", nil)];
		}
		[art release];
	}
	[self objectsChanged];
}


- (BOOL)image:(NSBitmapImageRep *)a isSameAs:(NSBitmapImageRep *)b
{
	if ([a pixelsWide] != [b pixelsWide] || [a pixelsHigh] != [b pixelsHigh] || ![a bitmapData] || ![b bitmapData])
		return NO;
	for (NSInteger y = 0; y < [a pixelsHigh]; y++)
		if (memcmp([a bitmapData] + y * [a bytesPerRow], [b bitmapData] + y * [b bytesPerRow], (size_t)[a pixelsWide] * 4))
			return NO;
	return YES;
}


- (void)setImage:(NSBitmapImageRep *)image ofObject:(SWObject *)object shift:(NSPoint)shift
{
	NSBitmapImageRep *old = [[[object image] retain] autorelease];
	[object setImage:image];
	for (NSArray *use in [self usesOfObject:object])
	{
		SWObjectInstance *i = [use objectAtIndex:1];
		[i setOrigin:NSMakePoint([i origin].x + shift.x, [i origin].y + shift.y)];
	}
	[[self undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me setImage:old ofObject:object shift:NSMakePoint(-shift.x, -shift.y)];
	}];
	[self objectsChanged];
	[self redrawObjects];
}


#pragma mark Copy and paste

- (void)copyObjectInstance:(SWObjectInstance *)instance
{
	SWObject *object = [[self objectLibrary] objectWithUID:[instance objectUID]];
	if (!object)
		return;
	NSPasteboard *pb = [NSPasteboard generalPasteboard];
	[pb clearContents];
	NSData *plist = [NSPropertyListSerialization dataWithPropertyList:[object archive] format:NSPropertyListBinaryFormat_v1_0
															  options:0 error:NULL];
	if (plist)
		[pb setData:plist forType:kSWObjectPasteboardType];
	// Other apps get the drawing as a picture, the right way up
	NSBitmapImageRep *upright = nil;
	[SWImageTools initImageRep:&upright withSize:[object size]];
	if (upright)
	{
		[SWImageTools drawToImage:upright fromImage:[object image] withComposition:NO];
		[SWImageTools flipImageVertical:upright];
		[pb setData:[upright TIFFRepresentation] forType:NSPasteboardTypeTIFF];
		[upright release];
	}
}


- (BOOL)pasteObjectFromPasteboard:(NSPasteboard *)pb
{
	NSData *plist = [pb dataForType:kSWObjectPasteboardType];
	if (!plist)
		return NO;
	NSDictionary *archive = [NSPropertyListSerialization propertyListWithData:plist options:NSPropertyListImmutable format:NULL error:NULL];
	SWObject *incoming = [SWObject objectWithArchive:archive];
	if (!incoming)
		return NO;
	if (editingObject)
	{
		NSBeep();
		[self showToast:NSLocalizedString(@"Objects can't go inside objects", nil)];
		return YES;
	}
	// The same object if it's this document's (a reference); otherwise it
	// joins this document's objects
	SWObject *object = [[self objectLibrary] objectWithUID:[incoming uid]];
	if (!object)
	{
		object = incoming;
		[self insertObjectInLibrary:object atIndex:[[[self objectLibrary] objects] count]];
	}
	[self placeObject:object];
	[[self undoManager] setActionName:NSLocalizedString(@"Paste Object", nil)];
	return YES;
}


#pragma mark Shared boards

- (void)sharedBoardChangedObjects
{
	[self objectsChanged];
	[self redrawObjects];
}


- (void)sharedBoardWillChangeInstance:(SWObjectInstance *)instance onCanvas:(SWLayer *)canvas
{
	if (canvas == currentLayer)
		[self redrawObjects];
}

@end
