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
#import "SWObjectSelection.h"

NSString * const SWObjectsDidChangeNotification = @"SWObjectsDidChange";
static NSString * const kSWObjectPasteboardType = @"dev.justin06lee.compartmentalize.object";
// Several placed copies (and their objects), where they sit relative to one
// another; and whether a drawing copied with them is on the pasteboard too
static NSString * const kSWObjectsPasteboardType = @"dev.justin06lee.compartmentalize.objects";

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
		[paintView deselectInstance:instance];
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


// Put placed copies where (and how big, and how far turned) the states say,
// undoably: each state is [instance, NSValue origin, NSNumber scale, NSNumber
// rotation]
- (void)setInstanceStates:(NSArray *)states onCanvas:(SWLayer *)canvas
{
	NSMutableArray *before = [NSMutableArray array];
	for (NSArray *s in states)
	{
		[before addObject:SWInstanceState([s objectAtIndex:0])];
		SWApplyInstanceState(s);
	}
	[[canvas undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me setInstanceStates:before onCanvas:canvas];
	}];
	if (canvas == currentLayer)
		[self redrawObjects];
}


// Copies already moved or resized on screen (a drag): the states they were
// in before, made undoable as one step
- (void)commitInstanceChanges:(NSArray *)before onCanvas:(SWLayer *)canvas actionName:(NSString *)name
{
	if (![before count])
		return;
	NSMutableArray *after = [NSMutableArray array];
	for (NSArray *s in before)
	{
		[after addObject:SWInstanceState([s objectAtIndex:0])];
		SWApplyInstanceState(s);
	}
	[self setInstanceStates:after onCanvas:canvas];
	if (name)
		[[canvas undoManager] setActionName:name];
}


- (void)removeInstances:(NSArray *)list fromCanvas:(SWLayer *)canvas
{
	for (SWObjectInstance *i in [[list copy] autorelease])
		[self removeInstance:i fromCanvas:canvas];
	if ([list count])
		[[canvas undoManager] setActionName:[list count] > 1 ? NSLocalizedString(@"Delete Objects", nil)
											: NSLocalizedString(@"Delete Object", nil)];
}


// The picked copies the right way up again, turning about their middles
- (IBAction)straightenObject:(id)sender
{
	NSMutableArray *states = [NSMutableArray array];
	for (SWObjectInstance *i in [paintView selectedInstances])
		if ([i rotation] != 0)
			[states addObject:SWMakeInstanceState(i, [i origin], [i scale], 0)];
	if (![states count])
		return;
	[self setInstanceStates:states onCanvas:currentLayer];
	[[self undoManager] setActionName:NSLocalizedString(@"Straighten", nil)];
	[paintView redisplay];
}


// Back to the drawing's own size, staying centred where it is
- (IBAction)resetObjectSize:(id)sender
{
	NSMutableArray *states = [NSMutableArray array];
	for (SWObjectInstance *i in [paintView selectedInstances])
	{
		if ([i scale] == 1.0)
			continue;
		NSRect r = [currentLayer worldRectOfInstance:i];
		SWObject *o = [[self objectLibrary] objectWithUID:[i objectUID]];
		NSSize n = [o size];
		[states addObject:SWMakeInstanceState(i, NSMakePoint(round(NSMidX(r) - n.width / 2), round(NSMidY(r) - n.height / 2)), 1.0, [i rotation])];
	}
	if (![states count])
		return;
	[self setInstanceStates:states onCanvas:currentLayer];
	[[self undoManager] setActionName:NSLocalizedString(@"Actual Size", nil)];
	[paintView redisplay];
}


// A selection just drawn: the placed copies it takes in (their middles inside
// it) are picked with it, and ride along when it's moved or resized. One with
// only copies in it, no drawing, gives way to them.
- (void)gatherObjectsIntoSelection
{
	SWTool *tool = [toolbox currentTool];
	if (![tool isKindOfClass:[SWSelectionTool class]] || ![(SWSelectionTool *)tool isSelected] || editingObject)
		return;
	SWSelectionTool *sel = (SWSelectionTool *)tool;
	NSPoint o = [dataSource origin];
	NSMutableArray *inside = [NSMutableArray array];
	for (SWObjectInstance *i in [currentLayer instances])
	{
		NSRect r = [currentLayer worldRectOfInstance:i];
		if (NSIsEmptyRect(r))
			continue;
		// Inside the selection itself: its handles reach beyond it
		if (NSPointInRect(NSMakePoint(floor(NSMidX(r) - o.x), floor(NSMidY(r) - o.y)), [sel clippingRect]))
			[inside addObject:i];
	}
	if (![inside count])
		return;
	NSPoint off;
	NSBitmapImageRep *ink = [SWObject newTrimmedImage:[sel inkImage] offset:&off];
	BOOL hasInk = ink != nil;
	[ink release];
	if (!hasInk)
	{
		[sel cancelSelection];
		if ([toolbox isBorrowing])
			[toolbox returnBorrowedTool];
		[paintView activeLayerDidChange];
		[paintView selectInstances:inside];
		return;
	}
	[paintView selectInstances:inside];
	[paintView followPixelSelection:YES];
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
	for (NSArray *p in placed)
		[paintView deselectInstance:[p objectAtIndex:1]];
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
#if TARGET_OS_IPHONE
	NSView *host = [paintView superview];	// the board's view, over everything on it
#else
	NSView *host = [[paintView window] contentView];
#endif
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
	NSSize was = [object size];
	[object setImage:image];
	NSSize now = [object size];
	for (NSArray *use in [self usesOfObject:object])
	{
		// The drawing's corner moved by shift within the copy, which may be
		// bigger and turned: its middle moves by where the drawing's middle went
		SWObjectInstance *i = [use objectAtIndex:1];
		CGFloat k = [i scale];
		NSPoint middle = NSMakePoint([i origin].x + was.width * k / 2, [i origin].y + was.height * k / 2);
		NSPoint moved = SWTurnPoint(NSMakePoint((shift.x + (now.width - was.width) / 2) * k, (shift.y + (now.height - was.height) / 2) * k),
									NSZeroPoint, [i rotation]);
		[i setOrigin:NSMakePoint(round(middle.x + moved.x - now.width * k / 2), round(middle.y + moved.y - now.height * k / 2))];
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
	if (instance)
		[self copyObjectInstances:[NSArray arrayWithObject:instance] relativeTo:NULL addingToPasteboard:NO];
}


// The copies, their objects, and where they sit: from the top-left of
// anchor (a drawn selection copied with them) or of the copies themselves
- (void)copyObjectInstances:(NSArray *)list relativeTo:(const NSPoint *)anchor addingToPasteboard:(BOOL)adding
{
	NSMutableArray *objects = [NSMutableArray array], *placed = [NSMutableArray array];
	NSMutableSet *seen = [NSMutableSet set];
	NSRect bounds = NSZeroRect;
	for (SWObjectInstance *i in list)
	{
		NSRect r = [currentLayer worldRectOfInstance:i];
		if (!NSIsEmptyRect(r))
			bounds = NSIsEmptyRect(bounds) ? r : NSUnionRect(bounds, r);
	}
	NSPoint from = anchor ? *anchor : bounds.origin;
	for (SWObjectInstance *i in list)
	{
		SWObject *object = [[self objectLibrary] objectWithUID:[i objectUID]];
		if (!object)
			continue;
		if (![seen containsObject:[object uid]])
		{
			[seen addObject:[object uid]];
			[objects addObject:[object archive]];
		}
		[placed addObject:[NSDictionary dictionaryWithObjectsAndKeys:[object uid], @"object",
						   [NSNumber numberWithDouble:[i origin].x - from.x], @"x",
						   [NSNumber numberWithDouble:[i origin].y - from.y], @"y",
						   [NSNumber numberWithDouble:[i scale]], @"scale",
						   [NSNumber numberWithDouble:[i rotation]], @"rotation", nil]];
	}
	if (![placed count])
		return;
	NSDictionary *group = [NSDictionary dictionaryWithObjectsAndKeys:objects, @"objects", placed, @"placed",
						   [NSNumber numberWithBool:adding], @"withImage", nil];
	NSData *plist = [NSPropertyListSerialization dataWithPropertyList:group format:NSPropertyListBinaryFormat_v1_0
															  options:0 error:NULL];
	NSPasteboard *pb = [NSPasteboard generalPasteboard];
	if (!adding)
		[pb clearContents];
	if (plist)
		[pb setData:plist forType:kSWObjectsPasteboardType];
	if (adding || [placed count] != 1)
		return;
	// One copy alone: other apps get its drawing as a picture, the right way up
	SWObject *object = [[self objectLibrary] objectWithUID:[[list objectAtIndex:0] objectUID]];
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


- (SWObject *)objectForArchive:(NSDictionary *)archive
{
	SWObject *incoming = [SWObject objectWithArchive:archive];
	if (!incoming)
		return nil;
	// The same object if it's this document's (a reference); otherwise it
	// joins this document's objects
	SWObject *object = [[self objectLibrary] objectWithUID:[incoming uid]];
	if (!object)
	{
		if ([[[self objectLibrary] objects] count] >= kSWMaxObjects)
			return nil;
		object = incoming;
		[self insertObjectInLibrary:object atIndex:[[[self objectLibrary] objects] count]];
	}
	return object;
}


- (BOOL)pasteObjectFromPasteboard:(NSPasteboard *)pb
{
	NSData *groupData = [pb dataForType:kSWObjectsPasteboardType];
	NSData *plist = groupData ? nil : [pb dataForType:kSWObjectPasteboardType];
	if (!groupData && !plist)
		return NO;
	if (editingObject)
	{
		NSBeep();
		[self showToast:NSLocalizedString(@"Objects can't go inside objects", nil)];
		return YES;
	}
	if (plist)
	{
		// From before groups: one object
		NSDictionary *archive = [NSPropertyListSerialization propertyListWithData:plist options:NSPropertyListImmutable format:NULL error:NULL];
		SWObject *object = [archive isKindOfClass:[NSDictionary class]] ? [self objectForArchive:archive] : nil;
		if (!object)
			return NO;
		[self placeObject:object];
		[[self undoManager] setActionName:NSLocalizedString(@"Paste Object", nil)];
		return YES;
	}

	NSDictionary *group = [NSPropertyListSerialization propertyListWithData:groupData options:NSPropertyListImmutable format:NULL error:NULL];
	NSArray *objects = [group isKindOfClass:[NSDictionary class]] ? [group objectForKey:@"objects"] : nil;
	NSArray *placed = [group isKindOfClass:[NSDictionary class]] ? [group objectForKey:@"placed"] : nil;
	if (![objects isKindOfClass:[NSArray class]] || ![placed isKindOfClass:[NSArray class]] || ![placed count]
		|| [placed count] > kSWMaxInstancesPerCanvas || [objects count] > kSWMaxObjects)
		return NO;
	NSMutableDictionary *byUID = [NSMutableDictionary dictionary];
	for (NSDictionary *a in objects)
	{
		if (![a isKindOfClass:[NSDictionary class]])
			continue;
		SWObject *o = [self objectForArchive:a];
		if (o)
			[byUID setObject:o forKey:[o uid]];
	}

	// With a drawing copied alongside: it goes down first, as a selection, and
	// the copies sit where they were relative to it and ride along with it
	BOOL withImage = [[group objectForKey:@"withImage"] isKindOfClass:[NSNumber class]] && [[group objectForKey:@"withImage"] boolValue];
	NSData *picture = withImage ? [SWImageTools readImageFromPasteboard:pb] : nil;
	NSPoint anchor;
	if (picture && [self placeImageData:picture centeredAt:NULL] && [[toolbox currentTool] isKindOfClass:[SWSelectionTool class]])
	{
		NSRect r = [(SWSelectionTool *)[toolbox currentTool] clippingRect];
		anchor = NSMakePoint(NSMinX(r) + [dataSource origin].x, NSMinY(r) + [dataSource origin].y);
	}
	else
	{
		// The copies alone, together in the middle of the view
		picture = nil;
		[toolbox tieUpLooseEndsForCurrentTool];
		if ([toolbox isBorrowing])
			[toolbox returnBorrowedTool];
		NSRect bounds = NSZeroRect;
		for (NSDictionary *p in placed)
		{
			SWObject *o = [p isKindOfClass:[NSDictionary class]] ? [byUID objectForKey:[p objectForKey:@"object"]] : nil;
			if (!o)
				continue;
			CGFloat k = SWCleanObjectScale([[p objectForKey:@"scale"] doubleValue]);
			NSRect r = NSMakeRect([[p objectForKey:@"x"] doubleValue], [[p objectForKey:@"y"] doubleValue], [o size].width * k, [o size].height * k);
			bounds = NSIsEmptyRect(bounds) ? r : NSUnionRect(bounds, r);
		}
		NSRect visible = [paintView visibleWorldRect];
		anchor = NSMakePoint(round(NSMidX(visible) - NSMidX(bounds)), round(NSMidY(visible) - NSMidY(bounds)));
	}

	NSMutableArray *added = [NSMutableArray array];
	for (NSDictionary *p in placed)
	{
		if (![p isKindOfClass:[NSDictionary class]])
			continue;
		SWObject *o = [byUID objectForKey:[p objectForKey:@"object"]];
		id x = [p objectForKey:@"x"], y = [p objectForKey:@"y"], k = [p objectForKey:@"scale"], turn = [p objectForKey:@"rotation"];
		if (!o || ![x isKindOfClass:[NSNumber class]] || ![y isKindOfClass:[NSNumber class]]
			|| !isfinite([x doubleValue]) || !isfinite([y doubleValue]) || fabs([x doubleValue]) > 1e6 || fabs([y doubleValue]) > 1e6)
			continue;
		SWObjectInstance *i = [[[SWObjectInstance alloc] initWithObjectUID:[o uid]
																	origin:NSMakePoint(anchor.x + [x doubleValue], anchor.y + [y doubleValue])] autorelease];
		if ([k isKindOfClass:[NSNumber class]])
			[i setScale:[k doubleValue]];
		if ([turn isKindOfClass:[NSNumber class]])
			[i setRotation:[turn doubleValue]];
		[self addInstance:i toCanvas:currentLayer atIndex:[[currentLayer instances] count]];
		[added addObject:i];
	}
	[[self undoManager] setActionName:[added count] > 1 ? NSLocalizedString(@"Paste Objects", nil) : NSLocalizedString(@"Paste Object", nil)];
	[paintView selectInstances:added];
	if (picture)
		[paintView followPixelSelection:YES];
	return [added count] > 0;
}


#pragma mark Names

- (void)renameObject:(SWObject *)object to:(NSString *)name
{
	name = SWCleanName(name);
	if (!object || !name || [name isEqualToString:[object name]])
	{
		[self objectsChanged];
		return;
	}
	NSString *was = [[[object name] copy] autorelease];
	[object setName:name];
	[[self undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me renameObject:object to:was];
	}];
	[[self undoManager] setActionName:NSLocalizedString(@"Rename Object", nil)];
	[self objectsChanged];
	if (object == editingObject)
		[chrome setEditingObject:object];
}


// The picked object, or else the box you're in: its name, ready to type over
- (IBAction)renameSelection:(id)sender
{
	SWObjectInstance *i = [paintView selectedInstance];
	SWObject *o = i ? [[self objectLibrary] objectWithUID:[i objectUID]] : nil;
	if (o && !editingObject)
		[chrome renameObject:o];
	else if ([currentLayer portal] && !editingObject)
		[chrome beginRenamingBox];
	else
		NSBeep();
}


- (void)renamePortal:(SWPortal *)portal to:(NSString *)name
{
	name = SWCleanName(name);
	if (!portal || !name || [name isEqualToString:[portal name]])
	{
		[chrome setPath:[currentLayer pathFromRoot]];
		return;
	}
	NSString *was = [[[portal name] copy] autorelease];
	[portal setName:name];
	[[self undoManager] registerUndoWithTarget:self handler:^(id me) {
		[me renamePortal:portal to:was];
	}];
	[[self undoManager] setActionName:NSLocalizedString(@"Rename Box", nil)];
	[chrome setPath:[currentLayer pathFromRoot]];
	[paintView redisplay];
}


#pragma mark Shared boards

- (void)sharedBoardChangedObjects
{
	[self objectsChanged];
	[self redrawObjects];
}


- (void)sharedBoardRenamedPortal:(SWPortal *)portal onCanvas:(SWLayer *)canvas
{
	for (SWLayer *l = currentLayer; l; l = [l parent])
		if ([l portal] == portal)
		{
			[chrome setPath:[currentLayer pathFromRoot]];
			break;
		}
	if (canvas == currentLayer)
		[paintView redisplay];
}


- (void)sharedBoardWillChangeInstance:(SWObjectInstance *)instance onCanvas:(SWLayer *)canvas
{
	if (canvas == currentLayer)
		[self redrawObjects];
}

@end
