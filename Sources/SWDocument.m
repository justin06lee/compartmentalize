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


#import "SWDocument.h"
#import "SWPaintView.h"
#import "SWToolbox.h"
#import "SWToolboxController.h"
#if !TARGET_OS_IPHONE
#import "SWTextToolWindowController.h"
#endif
#import "SWToolList.h"
#import "SWAppController.h"
#import "SWImageDataSource.h"
#import "SWLayer.h"
#import "SWCanvasChrome.h"
#import "SWAppearance.h"
#import "SWShareSession.h"
#import "SWAccount.h"
#import "SWObject.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NSString * const kSWCanvasDocumentType = @"dev.justin06lee.compartmentalize.canvas";
static NSString * const kSWLegacyCanvasDocumentType = @"com.justin06lee.compartmentalize.canvas";

static NSString * const kSWFileFormatName = @"compartmentalize";
static const NSInteger kSWFileFormatVersion = 1;



@interface SWDocument (Private)
- (void)showLayer:(SWLayer *)layer state:(SWViewState)state;
- (SWViewState)initialViewStateForLayer:(SWLayer *)layer;
- (void)addPortalToCurrentLayer:(SWPortal *)p;
- (void)removePortalFromCurrentLayer:(SWPortal *)p;
- (void)forEachLayer:(void (^)(SWLayer *))block;
@end


@implementation SWDocument

// Synthesize our properties here
@synthesize toolbox;
@synthesize paintView;
@synthesize currentLayer;
@synthesize dataSource;
@synthesize replacesBlankWindow;
@synthesize shareSession;
@synthesize rootLayer;

// TODO: Nasty hack
static BOOL kSWDocumentWillShowSheet = YES;
static NSUInteger SWUndoMemoryBudget(void);

- (void)setUpDocument
{
	// Observers for the toolbox
	nc = [NSNotificationCenter defaultCenter];
	[nc addObserver:self
		   selector:@selector(showTextSheet:)
			   name:@"SWText"
			 object:self];
	[nc addObserver:self
		   selector:@selector(undoLevelChanged:)
			   name:kSWUndoKey
			 object:nil];

	// Create my window's particular tools
	toolbox = [[SWToolbox alloc] initWithDocument:self];
}


#if TARGET_OS_IPHONE
// A board on iOS is a file from the start (SWBoardStore)
- (id)initWithFileURL:(NSURL *)url
{
	if ((self = [super initWithFileURL:url]))
		[self setUpDocument];
	return self;
}
#else
- (id)init
{
	if ((self = [super init]))
		[self setUpDocument];
	return self;
}
#endif


// Housekeeping
- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[self setUndoManager:nil];
	[editingObject release];
	[editReturnCanvas release];
	[shareSession release];
	[textController release];
	[chrome release];
	[toolbox release];
	[dataSource release];
	[currentLayer release];
	[rootLayer release];
	[super dealloc];
}


// Undo invocations retain the document; let them go so it can be freed
- (void)close
{
	if (shareSession)
	{
		[[NSNotificationCenter defaultCenter] removeObserver:self name:SWShareSessionDidChangeNotification object:shareSession];
		[shareSession stop];
		[shareSession release];
		shareSession = nil;
	}
	[toolbox tieUpLooseEndsForCurrentTool];
	[chrome teardown];
	[self forEachLayer:^(SWLayer *l) { [[l undoManager] removeAllActions]; }];
	[toolbox detachFromDocument];
	[super close];
}


- (void)forEachLayer:(void (^)(SWLayer *))block
{
	if (!rootLayer)
		return;
	NSMutableArray *queue = [NSMutableArray arrayWithObject:rootLayer];
	while ([queue count])
	{
		SWLayer *l = [queue objectAtIndex:0];
		[queue removeObjectAtIndex:0];
		block(l);
		for (SWPortal *p in [l portals])
			if ([p child])
				[queue addObject:[p child]];
	}
}


#if !TARGET_OS_IPHONE
// A board opened for a linked phone has no window (SWLinkHost). Opening it
// on the Mac afterwards finds it already open and only asks it to show its
// windows: this is where it gets one
- (void)showWindows
{
	if (![[self windowControllers] count])
		[self makeWindowControllers];
	[super showWindows];
}


- (NSString *)windowNibName
{
    return @"MyDocument";
}


- (void)windowControllerDidLoadNib:(NSWindowController *)aController
{
    [super windowControllerDidLoadNib:aController];

	toolboxController = [SWToolboxController sharedToolboxPanelController];

	// Paintbrush kept the canvas in a scroll view; an infinite canvas doesn't
	// scroll, it pans. The canvas gets the whole window, edge to edge under
	// a see-through title bar, and the controls float over it in glass.
	NSWindow *window = [aController window];
	NSView *content = [window contentView];
	[paintView retain];
	[paintView removeFromSuperview];
	[scrollView removeFromSuperview];
	scrollView = nil;
	
	[window setStyleMask:[window styleMask] | NSWindowStyleMaskFullSizeContentView];
	[window setTitlebarAppearsTransparent:YES];
	[window setTitleVisibility:NSWindowTitleHidden];
	[window setContentSize:NSMakeSize(1100, 740)];
	[window setContentMinSize:NSMakeSize(860, 420)];
	[window center];
	[window setCollectionBehavior:NSWindowCollectionBehaviorFullScreenPrimary];
	
	[paintView setFrame:[content bounds]];
	[paintView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	[content addSubview:paintView];
	[paintView release];
	
	chrome = [[SWCanvasChrome alloc] initWithDocument:self window:window];
	
	// A new document: a fresh infinite canvas (or the clipboard's image)
	if (!rootLayer)
	{
		SWImageDataSource *ds = nil;
		if (!kSWDocumentWillShowSheet)
		{
			[SWDocument setWillShowSheet:YES];
			ds = [[SWImageDataSource alloc] initWithPasteboard];
		}
		if (!ds)
			ds = [[SWImageDataSource alloc] initWithWorldRect:[paintView bounds]];
		rootLayer = [[SWLayer alloc] initWithDataSource:ds];
		[ds release];
	}

	// Opened from a file (or a shared board joined) while an empty untitled
	// window is up: take its place, rather than leaving it behind
	if ([self fileURL] || replacesBlankWindow)
	{
		for (NSDocument *other in [[NSDocumentController sharedDocumentController] documents])
		{
			if (other == self || ![other isKindOfClass:[SWDocument class]] || ![(SWDocument *)other isBlank])
				continue;
			NSWindow *old = [[[other windowControllers] firstObject] window];
			if (old && !([old styleMask] & NSWindowStyleMaskFullScreen))
				[window setFrame:[old frame] display:NO];
			[other retain];
			dispatch_async(dispatch_get_main_queue(), ^{
				[other close];
				[other release];
			});
			break;
		}
	}

	[self showLayer:rootLayer state:[self initialViewStateForLayer:rootLayer]];
	[window makeFirstResponder:paintView];
	if (![chrome pinned])
		[chrome showToast:NSLocalizedString(@"Click the notch for tools  ·  space-drag to pan", nil)];
}
#endif


- (SWViewState)initialViewStateForLayer:(SWLayer *)layer
{
	if ([layer hasViewState])
		return [layer viewState];

	// Top-left of the bitmap in the top-left of the window, unless it's an
	// image too big to see, which gets fitted
	NSRect frame = [[layer dataSource] worldFrame];
	NSSize viewSize = [paintView bounds].size;
	SWViewState state;
	state.scale = 1.0;
	if (NSWidth(frame) > viewSize.width || NSHeight(frame) > viewSize.height)
	{
		state = [paintView viewStateFittingWorldRect:NSInsetRect(frame, -24, -24)];
		state.scale = MIN(1.0, state.scale);
	}
	else
	{
		state.center = NSMakePoint(NSMinX(frame) + viewSize.width / 2, NSMinY(frame) + viewSize.height / 2);
	}
	return state;
}


- (void)showLayer:(SWLayer *)layer state:(SWViewState)state
{
	[toolbox tieUpLooseEndsForCurrentTool];

	[layer retain];
	[currentLayer release];
	currentLayer = layer;

	[dataSource release];
	dataSource = [[layer dataSource] retain];

	// Each canvas keeps its own undo history
	[self setUndoManager:[layer undoManager]];

	[paintView setCanvasLayer:layer toolbox:toolbox];
	[paintView setViewState:state];
	[chrome setPath:[layer pathFromRoot]];
	[chrome layersChanged];
	[self viewStateDidChange];
}


- (void)viewStateDidChange
{
	[chrome setZoom:[paintView scaleFactor]];
}


// Keep every canvas's undo manager up to date
- (void)undoLevelChanged:(NSNotification *)n
{
	NSInteger levels = MAX(0, [[n object] integerValue]);
	[self forEachLayer:^(SWLayer *l) { [[l undoManager] setLevelsOfUndo:(NSUInteger)levels]; }];
}


#if !TARGET_OS_IPHONE
- (void)showTextSheet:(NSNotification *)n
{
	NSWindow *hostWindow = [self windowForSheet];
	if (!hostWindow || ![hostWindow isKeyWindow])
	{
		[toolbox tieUpLooseEndsForCurrentTool];
		return;
	}

	if (!textController)
		textController = [[SWTextToolWindowController alloc] initWithDocument:self];

	NSColor *color = [[n userInfo] objectForKey:@"color"];
	if (![color isKindOfClass:[NSColor class]])
		color = [[n object] isKindOfClass:[NSColor class]] ? [n object] : [toolboxController foregroundColor];

	[hostWindow beginSheet:[textController window] completionHandler:^(NSModalResponse response) {
		[[[NSFontManager sharedFontManager] fontPanel:NO] orderOut:self];
		if (response == NSModalResponseOK)
		{
			NSAttributedString *str = [textController enteredString];
			if ([str length] > 0)
			{
				[[NSNotificationCenter defaultCenter] postNotificationName:@"SWTextEntered"
																	object:self
																  userInfo:@{@"newText": str}];
				return;
			}
		}
		[toolbox tieUpLooseEndsForCurrentTool];
	}];

	[[NSFontManager sharedFontManager] orderFrontFontPanel:self];

	if (color)
		[[NSColorPanel sharedColorPanel] setColor:color];
}
#endif


#pragma mark Dream layering

- (void)dreamClickAtImagePoint:(NSPoint)point removing:(BOOL)removing
{
	if (editingObject)
	{
		NSBeep();
		[paintView showToast:NSLocalizedString(@"Dream boxes can't go inside objects", nil)];
		return;
	}
	NSPoint world = [paintView worldPointFromImagePoint:point];
	SWPortal *portal = [currentLayer portalAtWorldPoint:world];

	if (portal)
	{
		if (removing)
		{
			NSString *name = [[[portal name] copy] autorelease];
			[self removePortalFromCurrentLayer:portal];
			[paintView showToast:[NSString stringWithFormat:
								  NSLocalizedString(@"%@ is a plain shape again (⌘Z to undo)", nil), name]];
		}
		else
			[self enterPortal:portal];
		return;
	}

	if (removing)
		return;

	NSString *reason = nil;
	SWPortal *p = [SWPortal portalFromDataSource:dataSource
									atImagePoint:point
									viewportSize:[paintView bounds].size
										  reason:&reason];
	if (!p)
	{
		NSBeep();
		[paintView showToast:reason];
		return;
	}

	[p setName:[currentLayer nextPortalName]];
	[self addPortalToCurrentLayer:p];
#if TARGET_OS_IPHONE
	NSString *dreaming = NSLocalizedString(@"%@ is dreaming. Tap it to dive in.", nil);
#else
	NSString *dreaming = NSLocalizedString(@"%@ is dreaming. Click it again to dive in.", nil);
#endif
	[paintView showToast:[NSString stringWithFormat:dreaming, [p name]]];
}


- (void)addPortalToCurrentLayer:(SWPortal *)p
{
	if (!p || !currentLayer)
		return;
	NSUndoManager *undo = [self undoManager];
	[[undo prepareWithInvocationTarget:self] removePortalFromCurrentLayer:p];
	[undo setActionName:NSLocalizedString(@"Dream Box", @"Undo name for making a dream box")];
	[currentLayer addPortal:p];
	[paintView setNeedsDisplay:YES];
}


- (void)removePortalFromCurrentLayer:(SWPortal *)p
{
	if (!p || !currentLayer)
		return;
	NSUndoManager *undo = [self undoManager];
	[[undo prepareWithInvocationTarget:self] addPortalToCurrentLayer:p];
	[undo setActionName:NSLocalizedString(@"Dream Box", @"Undo name for making a dream box")];
	[currentLayer removePortal:p];
	[paintView setNeedsDisplay:YES];
	[paintView cursorUpdate:nil];
}


- (void)deletePortal:(SWPortal *)portal
{
	if (!portal)
		return;
	NSString *name = [[[portal name] copy] autorelease];
	[self removePortalFromCurrentLayer:portal];
	[[self undoManager] setActionName:NSLocalizedString(@"Delete Box", nil)];
	[paintView showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ deleted (⌘Z to undo)", nil), name]];
}


- (void)deletePortalsInsideImageRect:(NSRect)rect
{
	if (NSIsEmptyRect(rect))
		return;
	NSPoint o = [dataSource origin];
	NSRect world = NSOffsetRect(rect, o.x, o.y);
	for (SWPortal *p in [[[currentLayer portals] copy] autorelease])
		if (NSContainsRect(world, [p bounds]))
			[self removePortalFromCurrentLayer:p];
}


- (void)enterPortal:(SWPortal *)portal
{
	if ([paintView isTransitioning] || !portal)
		return;

	[toolbox tieUpLooseEndsForCurrentTool];

	SWLayer *parent = currentLayer;
	[parent setViewState:[paintView viewState]];
	[parent setHasViewState:YES];

	SWLayer *child = [self canvasInsidePortal:portal of:parent];
	if (!child)
		return;
	SWViewState childState = [paintView viewStateFittingWorldRect:[portal homeRect]];
	SWViewState parentState = [parent viewState];

	[paintView transitionWithParent:parent
						parentState:parentState
							 portal:portal
							  child:child
						 childState:childState
						   entering:YES
						 completion:^{
							 [self showLayer:child state:childState];
						 }];
}


// First visit: the box becomes a whole new infinite canvas
- (SWLayer *)canvasInsidePortal:(SWPortal *)portal of:(SWLayer *)parent
{
	if (![portal child])
	{
		SWImageDataSource *ds = [[SWImageDataSource alloc] initWithWorldRect:NSInsetRect([portal homeRect], -256, -256)];
		if (!ds)
			return nil;
		SWLayer *child = [[SWLayer alloc] initWithDataSource:ds];
		[portal setChild:child];
		[child setParent:parent];
		[child setPortal:portal];
		[child release];
		[ds release];
	}
	return [portal child];
}


- (IBAction)goUpOneLevel:(id)sender
{
	if (editingObject)
	{
		[self finishEditingObject:sender];
		return;
	}
	SWLayer *child = currentLayer;
	SWLayer *parent = [child parent];
	SWPortal *portal = [child portal];
	if (!parent || !portal || [paintView isTransitioning])
	{
		NSBeep();
		return;
	}

	[toolbox tieUpLooseEndsForCurrentTool];

	SWViewState childState = [paintView viewState];
	[child setViewState:childState];
	[child setHasViewState:YES];

	SWViewState parentState = [parent hasViewState] ? [parent viewState]
		: [paintView viewStateFittingWorldRect:NSInsetRect([portal bounds], -NSWidth([portal bounds]), -NSHeight([portal bounds]))];

	[paintView transitionWithParent:parent
						parentState:parentState
							 portal:portal
							  child:child
						 childState:childState
						   entering:NO
						 completion:^{
							 [self showLayer:parent state:parentState];
						 }];
}


- (IBAction)goToTopLevel:(id)sender
{
	[self jumpToLayer:rootLayer];
}


- (void)jumpToLayer:(SWLayer *)target
{
	if (!target || target == currentLayer || [paintView isTransitioning])
		return;

	if (target == [currentLayer parent])
	{
		[self goUpOneLevel:nil];
		return;
	}

	[currentLayer setViewState:[paintView viewState]];
	[currentLayer setHasViewState:YES];
	[self showLayer:target state:[self initialViewStateForLayer:target]];
}


#pragma mark Saving and opening

#if !TARGET_OS_IPHONE
+ (BOOL)autosavesInPlace
{
	return NO;
}


// Images can be opened, but documents are always saved as nested canvases
- (NSArray *)writableTypesForSaveOperation:(NSSaveOperationType)saveOperation
{
	return [NSArray arrayWithObject:kSWCanvasDocumentType];
}


- (IBAction)saveDocument:(id)sender
{
	[toolbox tieUpLooseEndsForCurrentTool];
	[super saveDocument:sender];
}
#endif


- (NSData *)dataOfType:(NSString *)typeName error:(NSError **)outError
{
	[toolbox tieUpLooseEndsForCurrentTool];
	if (paintView)
	{
		[currentLayer setViewState:[paintView viewState]];
		[currentLayer setHasViewState:YES];
	}

	NSData *data = [self archiveOfBoard:outError];
	if (!data && outError && !*outError)
		*outError = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
	return data;
}


- (NSData *)archiveOfBoard:(NSError **)outError
{
	NSDictionary *rootArchive = [rootLayer archive];
	if (!rootArchive)
		return nil;
	NSDictionary *file = [NSDictionary dictionaryWithObjectsAndKeys:
						  kSWFileFormatName, @"format",
						  [NSNumber numberWithInteger:kSWFileFormatVersion], @"version",
						  rootArchive, @"root", nil];
	return [NSPropertyListSerialization dataWithPropertyList:file
													  format:NSPropertyListBinaryFormat_v1_0
													 options:0
													   error:outError];
}


// The board as it is right now, floating selection and all (no tidying up:
// someone joining shouldn't drop what you're in the middle of)
- (NSData *)sharedBoardArchive
{
	if (paintView)
	{
		[currentLayer setViewState:[paintView viewState]];
		[currentLayer setHasViewState:YES];
	}
	return [self archiveOfBoard:NULL];
}


- (BOOL)readFromData:(NSData *)data ofType:(NSString *)typeName error:(NSError **)outError
{
	SWLayer *layer = nil;
	NSError *readError = nil;

	if ([typeName isEqualToString:kSWCanvasDocumentType] ||
		[typeName isEqualToString:kSWLegacyCanvasDocumentType])
	{
		NSDictionary *file = [NSPropertyListSerialization propertyListWithData:data
																	   options:NSPropertyListImmutable
																		format:NULL
																		 error:&readError];
		if ([file isKindOfClass:[NSDictionary class]])
		{
			id format = [file objectForKey:@"format"];
			id versionObj = [file objectForKey:@"version"];
			if ([format isKindOfClass:[NSString class]] &&
				[format isEqualToString:kSWFileFormatName] &&
				[versionObj isKindOfClass:[NSNumber class]])
			{
				NSInteger version = [versionObj integerValue];
				if (version >= 1 && version <= kSWFileFormatVersion)
					layer = [SWLayer layerWithArchive:[file objectForKey:@"root"]];
			}
		}
	}
	else
	{
		// A plain image becomes the corner of a fresh infinite canvas
		SWImageDataSource *ds = [[SWImageDataSource alloc] initWithData:data];
		if (ds)
			layer = [[[SWLayer alloc] initWithDataSource:ds] autorelease];
		[ds release];
	}

	if (!layer)
	{
		if (outError)
			*outError = readError ? readError : [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
		return NO;
	}

	[self forEachLayer:^(SWLayer *l) { [[l undoManager] removeAllActions]; }];
	[rootLayer release];
	rootLayer = [layer retain];

	// Reverting: show the new tree right away
	if ([paintView window])
		[self showLayer:rootLayer state:[self initialViewStateForLayer:rootLayer]];
	return YES;
}


#if !TARGET_OS_IPHONE
// Writes the current canvas's drawing as you see it (its visible layers, not
// the boxes' tint) as a PNG, cropped
// to whatever has been drawn
- (IBAction)exportLayerAsImage:(id)sender
{
	[toolbox tieUpLooseEndsForCurrentTool];

	NSRect content = [dataSource contentBounds];
	if (NSIsEmptyRect(content))
	{
		NSBeep();
		[paintView showToast:NSLocalizedString(@"Nothing drawn on this canvas yet", nil)];
		return;
	}
	content = NSIntersectionRect(NSInsetRect(content, -16, -16),
								 NSMakeRect(0, 0, [dataSource size].width, [dataSource size].height));

	NSSavePanel *panel = [NSSavePanel savePanel];
	[panel setAllowedContentTypes:[NSArray arrayWithObject:UTTypePNG]];
	NSString *base = [[self displayName] stringByDeletingPathExtension];
	if ([currentLayer parent])
		base = [NSString stringWithFormat:@"%@ - %@", base, [currentLayer displayName]];
	[panel setNameFieldStringValue:[base stringByAppendingPathExtension:@"png"]];

	[panel beginSheetModalForWindow:[self windowForSheet] completionHandler:^(NSModalResponse result) {
		if (result != NSModalResponseOK)
			return;

		NSBitmapImageRep *out = nil;
		[SWImageTools initImageRep:&out withSize:content.size];
		NSData *png = nil;
		if (out)
		{
			[SWImageTools drawToImage:out
							fromImage:[dataSource visibleImage]
							  atPoint:NSMakePoint(-NSMinX(content), -NSMinY(content))
					  withComposition:NO];
			[SWImageTools flipImageVertical:out];
			png = [out representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
			[out release];
		}

		NSError *error = nil;
		if (!png || ![png writeToURL:[panel URL] options:NSDataWritingAtomic error:&error])
		{
			if (!error)
				error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
			[self presentError:error];
		}
	}];
}
#endif


#pragma mark Handling undo

// Snapshot a layer's pixels so the next undo puts them back. The snapshot
// remembers its layer: undo restores that one, whichever is active by then.
- (void)registerUndoForLayer:(SWPaintLayer *)sheet
{
	BOOL paper = [[dataSource paintLayers] count] && [[dataSource paintLayers] objectAtIndex:0] == sheet;
	SWLayerSnapshot *snapshot = [SWLayerSnapshot snapshotOfLayer:sheet frame:[dataSource worldFrame]
														   blank:paper ? [dataSource canvasPixel] : 0];
	if (snapshot)
		[[[self undoManager] prepareWithInvocationTarget:self] restoreLayer:sheet snapshot:snapshot];
	if ([SWLayerSnapshot totalBytes] > SWUndoMemoryBudget() && !undoTrimPending)
	{
		undoTrimPending = YES;
		[self performSelector:@selector(trimUndoHistory) withObject:nil afterDelay:0];
	}
}


// Undo goes back as far as you like, and a step only costs what it changed.
// Even so, enough big changes add up: past the budget the oldest steps go,
// a few at a time, until it fits again.
static NSUInteger SWUndoMemoryBudget(void)
{
	NSInteger mb = [[NSUserDefaults standardUserDefaults] integerForKey:@"UndoMemoryMB"];
	if (mb > 0)
		return (NSUInteger)mb * 1024 * 1024;
	unsigned long long ram = [[NSProcessInfo processInfo] physicalMemory];
#if TARGET_OS_IPHONE
	return (NSUInteger)MIN(ram / 24, 512ULL * 1024 * 1024);
#else
	return (NSUInteger)MIN(ram / 16, 2048ULL * 1024 * 1024);
#endif
}

- (void)trimUndoHistory
{
	undoTrimPending = NO;
	NSNumber *pref = [[NSUserDefaults standardUserDefaults] objectForKey:kSWUndoKey];
	NSUInteger usual = (NSUInteger)MAX(0, [pref integerValue]);
	static const NSUInteger steps[] = { 400, 200, 100, 50, 25, 10 };
	for (NSUInteger i = 0; i < sizeof(steps) / sizeof(steps[0]); i++)
	{
		if ([SWLayerSnapshot totalBytes] <= SWUndoMemoryBudget() / 4 * 3)
			break;
		NSUInteger keep = steps[i];
		[self forEachLayer:^(SWLayer *l) { [[l undoManager] setLevelsOfUndo:keep]; }];
	}
	[self forEachLayer:^(SWLayer *l) { [[l undoManager] setLevelsOfUndo:usual]; }];
}


- (void)restoreLayer:(SWPaintLayer *)sheet snapshot:(SWLayerSnapshot *)snapshot
{
	NSUndoManager *undo = [self undoManager];
	[undo disableUndoRegistration];
	[toolbox tieUpLooseEndsForCurrentTool];
	[undo enableUndoRegistration];

	[self registerUndoForLayer:sheet];
	[dataSource restoreLayer:sheet fromSnapshot:snapshot];
	[SWImageTools clearImage:[dataSource bufferImage]];
	[paintView setNeedsDisplay:YES];
}


// Tools call this with nil right before they change the active layer's pixels
- (void)handleUndoWithImageData:(NSData *)mainImageData frame:(NSRect)frame
{
	[self registerUndoForLayer:[dataSource activeLayer]];
	[[self undoManager] setActionName:NSLocalizedString(@"Drawing", @"The standard undo command string for drawings")];
}


#pragma mark Layers

- (void)layersDidChange
{
	[paintView setNeedsDisplay:YES];
	[paintView cursorUpdate:nil];
	[chrome layersChanged];
}


- (BOOL)isDrawingOnBackground
{
	return [dataSource isBackgroundActive];
}


- (void)insertLayer:(SWPaintLayer *)sheet atIndex:(NSUInteger)index
{
	[dataSource insertLayer:sheet atIndex:index];
	NSUInteger inserted = [[dataSource paintLayers] indexOfObjectIdenticalTo:sheet];
	if (inserted != NSNotFound)
	{
		// By the layer, not its place: on a shared board others may have
		// added or moved layers by the time this is undone
		[[[self undoManager] prepareWithInvocationTarget:self] removeLayer:sheet];
		[dataSource setActiveLayerIndex:inserted];
	}
	[self layersDidChange];
}


- (void)removeLayer:(SWPaintLayer *)sheet
{
	NSUInteger index = [[dataSource paintLayers] indexOfObjectIdenticalTo:sheet];
	if (index != NSNotFound)
		[self removeLayerAtIndex:index];
}


- (void)removeLayerAtIndex:(NSUInteger)index
{
	if (index == 0 || index >= [dataSource layerCount])
		return;
	SWPaintLayer *sheet = [[dataSource paintLayers] objectAtIndex:index];
	[[[self undoManager] prepareWithInvocationTarget:self] insertLayer:sheet atIndex:index];
	[dataSource removeLayerAtIndex:index];
	[self layersDidChange];
}


- (void)moveLayer:(SWPaintLayer *)sheet toIndex:(NSUInteger)to
{
	NSUInteger from = [[dataSource paintLayers] indexOfObjectIdenticalTo:sheet];
	NSUInteger count = [dataSource layerCount];
	if (from == NSNotFound || from < 1 || count < 2)
		return;
	to = MAX(1, MIN(count - 1, to));
	if (from == to)
		return;
	[[[self undoManager] prepareWithInvocationTarget:self] moveLayer:sheet toIndex:from];
	[dataSource moveLayerAtIndex:from toIndex:to];
	[self layersDidChange];
}


- (void)moveLayerFrom:(NSUInteger)from to:(NSUInteger)to
{
	if (from < [dataSource layerCount])
		[self moveLayer:[[dataSource paintLayers] objectAtIndex:from] toIndex:to];
}


- (void)setLayer:(SWPaintLayer *)sheet visible:(BOOL)visible
{
	if ([sheet visible] == visible)
		return;
	NSUndoManager *undo = [self undoManager];
	[[undo prepareWithInvocationTarget:self] setLayer:sheet visible:!visible];
	[undo setActionName:visible ? NSLocalizedString(@"Show Layer", nil) : NSLocalizedString(@"Hide Layer", nil)];
	[sheet setVisible:visible];
	[self layersDidChange];
}


- (void)renameLayer:(SWPaintLayer *)sheet to:(NSString *)name
{
	name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([name length] == 0 || [name isEqualToString:[sheet name]])
	{
		[chrome layersChanged];
		return;
	}
	NSUndoManager *undo = [self undoManager];
	[[undo prepareWithInvocationTarget:self] renameLayer:sheet to:[sheet name]];
	[undo setActionName:NSLocalizedString(@"Rename Layer", nil)];
	[sheet setName:name];
	[chrome layersChanged];
}


- (void)selectLayerAtIndex:(NSInteger)index
{
	if (index < 0 || index >= (NSInteger)[dataSource layerCount] || index == [dataSource activeLayerIndex])
		return;
	// A floating selection belongs to the layer it was lifted from
	[toolbox tieUpLooseEndsForCurrentTool];
	[dataSource setActiveLayerIndex:index];
	[self layersDidChange];
}


- (IBAction)selectLayerAbove:(id)sender
{
	[self selectLayerAtIndex:[dataSource activeLayerIndex] + 1];
}


- (IBAction)selectLayerBelow:(id)sender
{
	[self selectLayerAtIndex:[dataSource activeLayerIndex] - 1];
}


- (IBAction)newLayer:(id)sender
{
	[toolbox tieUpLooseEndsForCurrentTool];
	SWPaintLayer *sheet = [dataSource makeLayerNamed:[dataSource nextLayerName]];
	[self insertLayer:sheet atIndex:[dataSource activeLayerIndex] + 1];
	[[self undoManager] setActionName:NSLocalizedString(@"New Layer", nil)];
}


- (IBAction)duplicateLayer:(id)sender
{
	[toolbox tieUpLooseEndsForCurrentTool];
	SWPaintLayer *original = [dataSource activeLayer];
	SWPaintLayer *sheet = [dataSource makeLayerNamed:[NSString stringWithFormat:NSLocalizedString(@"%@ Copy", @"Name of a duplicated layer"), [original name]]];
	[SWImageTools drawToImage:[sheet bitmap] fromImage:[original bitmap] withComposition:NO];
	[sheet setVisible:[original visible]];
	[self insertLayer:sheet atIndex:[dataSource activeLayerIndex] + 1];
	[[self undoManager] setActionName:NSLocalizedString(@"Duplicate Layer", nil)];
}


- (IBAction)deleteLayer:(id)sender
{
	if ([dataSource isBackgroundActive])
	{
		NSBeep();
		[paintView showToast:NSLocalizedString(@"The Background is the canvas itself; it can't be deleted", nil)];
		return;
	}
	[toolbox tieUpLooseEndsForCurrentTool];
	[self removeLayerAtIndex:[dataSource activeLayerIndex]];
	[[self undoManager] setActionName:NSLocalizedString(@"Delete Layer", nil)];
}


- (IBAction)moveLayerUp:(id)sender
{
	NSInteger i = [dataSource activeLayerIndex];
	if (i < 1 || i + 1 >= (NSInteger)[dataSource layerCount])
	{
		NSBeep();
		return;
	}
	[toolbox tieUpLooseEndsForCurrentTool];
	[self moveLayerFrom:i to:i + 1];
	[[self undoManager] setActionName:NSLocalizedString(@"Move Layer", nil)];
}


- (IBAction)moveLayerDown:(id)sender
{
	NSInteger i = [dataSource activeLayerIndex];
	if (i < 2)
	{
		NSBeep();
		return;
	}
	[toolbox tieUpLooseEndsForCurrentTool];
	[self moveLayerFrom:i to:i - 1];
	[[self undoManager] setActionName:NSLocalizedString(@"Move Layer", nil)];
}


// The active layer goes into the one below it
- (IBAction)mergeLayerDown:(id)sender
{
	NSInteger i = [dataSource activeLayerIndex];
	if (i < 1)
	{
		NSBeep();
		return;
	}
	[toolbox tieUpLooseEndsForCurrentTool];
	SWPaintLayer *upper = [dataSource activeLayer];
	SWPaintLayer *lower = [[dataSource paintLayers] objectAtIndex:i - 1];
	[self registerUndoForLayer:lower];
	if ([upper visible])
		[SWImageTools drawToImage:[lower bitmap] fromImage:[upper bitmap] withComposition:YES];
	[self removeLayerAtIndex:i];
	[dataSource setActiveLayerIndex:i - 1];
	[[self undoManager] setActionName:NSLocalizedString(@"Merge Down", nil)];
	[self layersDidChange];
}


- (IBAction)toggleActiveLayerVisible:(id)sender
{
	SWPaintLayer *sheet = [dataSource activeLayer];
	[self setLayer:sheet visible:![sheet visible]];
}


- (IBAction)showLayers:(id)sender
{
	[chrome toggleLayersPanel:sender];
}


#pragma mark Clipboard

// Called whenever Copy or Cut are called (copies the overlay image to the pasteboard)
- (void)writeImageToPasteboard:(NSPasteboard *)pb
{
	if ([[toolbox currentTool] isKindOfClass:[SWSelectionTool class]])
	{
		SWSelectionTool *currentTool = (SWSelectionTool *)[toolbox currentTool];

		NSBitmapImageRep *selectedImage = [currentTool selectedImage];
		if (!selectedImage)
			return;

		// Make sure we flip the image before we put it in the pasteboard
		[SWImageTools flipImageVertical:selectedImage];

		[pb declareTypes:[NSArray arrayWithObject:NSTIFFPboardType] owner:self];
		[pb setData:[selectedImage TIFFRepresentation] forType:NSTIFFPboardType];

		// Now flip it again
		[SWImageTools flipImageVertical:selectedImage];
	}
}


- (IBAction)cut:(id)sender
{
	SWTool *tool = [toolbox currentTool];
	BOOL selecting = [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected];
	NSArray *placed = [paintView selectedInstances];
	[self copy:sender];
	if (selecting)
		[paintView clearOverlay];
	if ([placed count])
	{
		[self removeInstances:placed fromCanvas:currentLayer];
		[[self undoManager] setActionName:selecting || [placed count] > 1 ? NSLocalizedString(@"Cut", nil)
										 : NSLocalizedString(@"Cut Object", nil)];
	}
}


// The drawn selection, and the placed copies picked with it (or on their own)
- (IBAction)copy:(id)sender
{
	SWTool *tool = [toolbox currentTool];
	BOOL selecting = [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected];
	NSArray *placed = [paintView selectedInstances];
	if (!selecting)
	{
		if ([placed count])
			[self copyObjectInstances:placed relativeTo:NULL addingToPasteboard:NO];
		return;
	}
	[self writeImageToPasteboard:[NSPasteboard generalPasteboard]];
	if ([placed count])
	{
		NSRect r = [(SWSelectionTool *)tool clippingRect];
		NSPoint anchor = NSMakePoint(NSMinX(r) + [dataSource origin].x, NSMinY(r) + [dataSource origin].y);
		[self copyObjectInstances:placed relativeTo:&anchor addingToPasteboard:YES];
	}
}


- (IBAction)paste:(id)sender
{
	if ([self pasteObjectFromPasteboard:[NSPasteboard generalPasteboard]])
		return;
	NSData *data = [SWImageTools readImageFromPasteboard:[NSPasteboard generalPasteboard]];
	if (data)
		[self placeImageData:data centeredAt:NULL];
}


// An image (pasted, or dropped at a point) lands on the canvas as a
// selection, ready to be moved or resized; pasted ones go near the top left
- (BOOL)placeImageData:(NSData *)data centeredAt:(const NSPoint *)worldCenter
{
	SWPaintLayer *activeLayer = [[currentLayer dataSource] activeLayer];
	if (!activeLayer)
		return NO;
	if (![activeLayer visible])
	{
		NSBeep();
		[paintView showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ is hidden. Show it to draw on it.", nil),
							  [activeLayer name]]];
		return NO;
	}

	NSBitmapImageRep *temp = data ? [NSBitmapImageRep imageRepWithData:data] : nil;
	NSInteger w = [temp pixelsWide], h = [temp pixelsHigh];
	if (!temp || w <= 0 || h <= 0)
	{
		NSBeep();
		return NO;
	}
	if (w > 16384 || h > 16384 || (uint64_t)w * (uint64_t)h > 64ULL * 1024 * 1024)
	{
		NSBeep();
		[paintView showToast:NSLocalizedString(@"Image is too large", nil)];
		return NO;
	}

	// The image in the canvas's own pixel format and (flipped) layout
	NSBitmapImageRep *image = nil;
	[SWImageTools initImageRep:&image withSize:NSMakeSize(w, h)];
	if (!image)
	{
		NSBeep();
		return NO;
	}
	[temp setSize:NSMakeSize(w, h)];	// pixels, whatever its resolution
	[SWImageTools drawToImage:image fromImage:temp withComposition:NO];
	[SWImageTools flipImageVertical:image];

	NSRect visible = [paintView visibleWorldRect];
	NSRect world = worldCenter
		? NSMakeRect(round(worldCenter->x - w / 2.0), round(worldCenter->y - h / 2.0), w, h)
		: NSMakeRect(ceil(NSMinX(visible)) + 16, ceil(NSMinY(visible)) + 16, w, h);
	[paintView prepareCanvasAroundWorldPoint:NSMakePoint(NSMidX(world), NSMidY(world))];
	[toolbox tieUpLooseEndsForCurrentTool];
	[SWImageTools clearImage:[dataSource bufferImage]];
	[dataSource ensureCoversWorldRect:world];

	[toolboxController switchToScissors:nil];
	if (![[toolbox currentTool] isKindOfClass:[SWSelectionTool class]])
	{
		[image release];
		return NO;
	}

	// Prepare for a paste by allowing an undo
	[self handleUndoWithImageData:nil frame:NSZeroRect];
	[paintView cursorUpdate:nil];

	NSPoint o = [dataSource origin];
	NSRect rect = NSMakeRect(NSMinX(world) - o.x, NSMinY(world) - o.y, w, h);
	[(SWSelectionTool *)[toolbox currentTool] placeImage:image inRect:rect
										   withMainImage:[dataSource mainImage]
											 bufferImage:[dataSource bufferImage]];
	[image release];
	[paintView setNeedsDisplay:YES];
	return YES;
}


// Select all: everything on screen
- (IBAction)selectAll:(id)sender
{
	[toolbox tieUpLooseEndsForCurrentTool];
	NSRect visible = [paintView visibleWorldRect];
	[paintView prepareCanvasAroundWorldPoint:NSMakePoint(NSMidX(visible), NSMidY(visible))];
	[toolboxController switchToScissors:nil];
	if (![[toolbox currentTool] isKindOfClass:[SWSelectionTool class]])
		return;

	NSRect r = NSIntersectionRect(NSIntegralRect([paintView visibleImageRect]),
								  NSMakeRect(0, 0, [dataSource size].width, [dataSource size].height));
	if (NSIsEmptyRect(r))
		return;
	[[toolbox currentTool] setSavedPoint:r.origin];
	[[toolbox currentTool] performDrawAtPoint:NSMakePoint(NSMaxX(r) - 1, NSMaxY(r) - 1)
								withMainImage:[dataSource mainImage]
								  bufferImage:[dataSource bufferImage]
								   mouseEvent:MOUSE_UP];

	[paintView cursorUpdate:nil];
	[paintView setNeedsDisplay:YES];
	[self gatherObjectsIntoSelection];
}


#pragma mark Zooming

- (NSPoint)zoomCenterForSender:(id)sender
{
	if ([sender isKindOfClass:[SWTool class]])
		return [paintView worldPointFromImagePoint:[(SWTool *)sender savedPoint]];
	NSRect visible = [paintView visibleWorldRect];
	return NSMakePoint(NSMidX(visible), NSMidY(visible));
}


- (IBAction)zoomIn:(id)sender
{
	[paintView zoomBy:2.0 aroundWorldPoint:[self zoomCenterForSender:sender]];
}


- (IBAction)zoomOut:(id)sender
{
	[paintView zoomBy:0.5 aroundWorldPoint:[self zoomCenterForSender:sender]];
}


- (IBAction)actualSize:(id)sender
{
	[paintView setScaleFactor:1.0];
}


- (IBAction)showGrid:(id)sender
{
	[paintView setShowsGrid:![paintView showsGrid]];
#if !TARGET_OS_IPHONE
	if ([sender isKindOfClass:[NSMenuItem class]])
		[(NSMenuItem *)sender setState:[paintView showsGrid] ? NSControlStateValueOn : NSControlStateValueOff];
#endif
}


#if !TARGET_OS_IPHONE
// Decides which menu items to enable, and which to disable (and when)
- (BOOL)validateUserInterfaceItem:(id < NSValidatedUserInterfaceItem >)anItem
{
	SEL action = [anItem action];
	if ((action == @selector(copy:)) || (action == @selector(cut:)))
	{
		return ([[[toolbox currentTool] class] isEqualTo:[SWSelectionTool class]] &&
				[(SWSelectionTool *)[toolbox currentTool] isSelected]) || [[paintView selectedInstances] count] > 0;
	}
	else if (action == @selector(paste:))
		return [SWImageTools pasteboardHasImage:[NSPasteboard generalPasteboard]]
			|| [[NSPasteboard generalPasteboard] dataForType:@"dev.justin06lee.compartmentalize.object"] != nil
			|| [[NSPasteboard generalPasteboard] dataForType:@"dev.justin06lee.compartmentalize.objects"] != nil;
	else if (action == @selector(renameSelection:))
		return !editingObject && ([paintView selectedInstance] != nil || [currentLayer portal] != nil);
	else if (action == @selector(resetObjectSize:))
	{
		for (SWObjectInstance *i in [paintView selectedInstances])
			if ([i scale] != 1.0)
				return YES;
		return NO;
	}
	else if (action == @selector(straightenObject:))
	{
		for (SWObjectInstance *i in [paintView selectedInstances])
			if ([i rotation] != 0)
				return YES;
		return NO;
	}
	else if (action == @selector(makeObject:))
		return [self canMakeObject];
	else if (action == @selector(showUsesOfSelectedObject:))
		return [paintView selectedInstance] != nil && !editingObject;
	else if (action == @selector(finishEditingObject:))
		return editingObject != nil;
	else if (action == @selector(zoomIn:))
		return [paintView scaleFactor] < kSWMaxScale;
	else if (action == @selector(zoomOut:))
		return [paintView scaleFactor] > kSWMinScale;
	else if (action == @selector(showGrid:))
	{
		if ([(id)anItem isKindOfClass:[NSMenuItem class]])
			[(NSMenuItem *)anItem setState:[paintView showsGrid] ? NSControlStateValueOn : NSControlStateValueOff];
		return [paintView scaleFactor] > 2.0;
	}
	else if (action == @selector(goUpOneLevel:))
		return ([currentLayer parent] != nil || editingObject) && ![paintView isTransitioning];
	else if (action == @selector(goToTopLevel:))
		return [currentLayer parent] != nil && ![paintView isTransitioning];
	else if (action == @selector(printDocument:) || action == @selector(runPageLayout:))
		return NO;
	else if (action == @selector(deleteLayer:) || action == @selector(mergeLayerDown:) || action == @selector(selectLayerBelow:))
		return ![dataSource isBackgroundActive];
	else if (action == @selector(moveLayerUp:) || action == @selector(selectLayerAbove:))
		return [dataSource activeLayerIndex] > (action == @selector(moveLayerUp:) ? 0 : -1)
			&& [dataSource activeLayerIndex] + 1 < (NSInteger)[dataSource layerCount];
	else if (action == @selector(moveLayerDown:))
		return [dataSource activeLayerIndex] >= 2;
	else if (action == @selector(toggleActiveLayerVisible:))
	{
		if ([(id)anItem respondsToSelector:@selector(setTitle:)])
			[(NSMenuItem *)anItem setTitle:[[dataSource activeLayer] visible] ? NSLocalizedString(@"Hide Layer", nil)
										  : NSLocalizedString(@"Show Layer", nil)];
		return YES;
	}
	else if (action == @selector(togglePinnedTools:))
	{
		if ([(id)anItem respondsToSelector:@selector(setState:)])
			[(NSMenuItem *)anItem setState:[chrome pinned] ? NSControlStateValueOn : NSControlStateValueOff];
		return YES;
	}
	return [super validateUserInterfaceItem:anItem];
}
#endif


- (BOOL)isBlank
{
	if (shareSession || replacesBlankWindow || [self fileURL] || !rootLayer || [[rootLayer portals] count] > 0)
		return NO;
	if ([[rootLayer instances] count] || [[[rootLayer objectLibrary] objects] count] || editingObject)
		return NO;
	if ([[rootLayer dataSource] layerCount] > 1)
		return NO;
	return [[rootLayer dataSource] isEmpty];
}


// TODO: Nasty nasty hack - fix it!
+ (void)setWillShowSheet:(BOOL)showSheet
{
	kSWDocumentWillShowSheet = showSheet;
}


#pragma mark The glass chrome

- (void)showToast:(NSString *)text
{
	[chrome showToast:text];
}


- (void)hoverHintChanged:(NSString *)hint
{
	[chrome setHint:hint];
}


- (void)pointerMovedInWindow:(NSPoint)windowPoint
{
	[chrome pointerMovedTo:windowPoint];
}


- (NSCursor *)chromeCursorAtWindowPoint:(NSPoint)windowPoint
{
	return [chrome cursorAtWindowPoint:windowPoint];
}


- (IBAction)togglePinnedTools:(id)sender
{
	[chrome setPinned:![chrome pinned]];
}


#if !TARGET_OS_IPHONE
// The breadcrumbs name the top canvas after the document
- (void)setFileURL:(NSURL *)url
{
	[super setFileURL:url];
	if (currentLayer)
		[chrome setPath:[currentLayer pathFromRoot]];
}
#endif


#pragma mark Drawing together

// Still open in a window (or on screen, on iOS)
- (BOOL)isOnScreen
{
#if TARGET_OS_IPHONE
	return [paintView window] != nil;
#else
	return [[self windowControllers] count] > 0;
#endif
}


- (IBAction)showSharing:(id)sender
{
	[chrome showSharePanel];
}


- (IBAction)showJoinField:(id)sender
{
	[chrome showJoinField];
}


- (IBAction)startSharing:(id)sender
{
	if (shareSession && [shareSession state] != SWShareEnded)
	{
		[chrome showSharePanel];
		return;
	}
	[shareSession release];
	shareSession = [[SWShareSession alloc] initHostingDocument:self];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(shareSessionChanged:)
												 name:SWShareSessionDidChangeNotification object:shareSession];
	[shareSession start];
	[chrome showSharePanel];
}


- (SWShareSession *)shareOnThisNetwork
{
	if (shareSession && [shareSession state] != SWShareEnded)
		return [shareSession isHost] ? shareSession : nil;
	[shareSession release];
	shareSession = [[SWShareSession alloc] initHostingDocument:self];
	[shareSession setStaysOnThisNetwork:YES];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(shareSessionChanged:)
												 name:SWShareSessionDidChangeNotification object:shareSession];
	[shareSession start];
	[chrome shareChanged];
	return shareSession;
}


- (IBAction)stopSharing:(id)sender
{
	[shareSession stop];
}


- (IBAction)saveToCloud:(id)sender
{
	if (shareSession && [shareSession state] != SWShareEnded)
	{
		[chrome showSharePanel];
		return;
	}
	SWAccount *account = [SWAccount shared];
	[self retain];
	[account signInThen:^(BOOL ok) {
		if (!ok || ![self isOnScreen])
		{
			[self release];
			return;
		}
		[account sendJSON:@"GET" path:@"/api/me" body:nil completion:^(NSInteger status, id json, NSString *problem) {
			[self autorelease];
			if (![self isOnScreen] || (shareSession && [shareSession state] != SWShareEnded))
				return;
			if (status != 200 || ![json isKindOfClass:[NSDictionary class]])
			{
				[chrome showToast:problem ? problem : NSLocalizedString(@"Can't reach the server", nil)];
				return;
			}
			if (![[json objectForKey:@"subscribed"] boolValue])
			{
				// Subscribing happens on the website
				[account openWebPage:@"/account"];
				[chrome showToast:NSLocalizedString(@"Saving to the cloud needs Sync", nil)];
				return;
			}
			[shareSession release];
			shareSession = [[SWShareSession alloc] initSavingDocumentToCloud:self];
			[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(shareSessionChanged:)
														 name:SWShareSessionDidChangeNotification object:shareSession];
			[shareSession start];
			[chrome shareChanged];
			[chrome showSharePanel];
		}];
	}];
}


// A cloud board lives on the server: closing it doesn't ask about saving
- (BOOL)isDocumentEdited
{
	if ([shareSession isCloud] && [shareSession state] == SWShareLive)
		return NO;
	return [super isDocumentEdited];
}


- (void)adoptShareSession:(SWShareSession *)session
{
	if (session == shareSession)
		return;
	[shareSession release];
	shareSession = [session retain];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(shareSessionChanged:)
												 name:SWShareSessionDidChangeNotification object:shareSession];
	[shareSession attachDocument:self];
	[chrome shareChanged];
}


- (void)shareSessionChanged:(NSNotification *)note
{
	if ([note object] != shareSession)
		return;
	if ([shareSession state] == SWShareEnded)
	{
		// The drawing stays; the session goes (Share starts a new one)
		NSString *why = [[[shareSession problem] copy] autorelease];
		BOOL wasCloud = [shareSession isCloud];
		[[NSNotificationCenter defaultCenter] removeObserver:self name:SWShareSessionDidChangeNotification object:shareSession];
		[shareSession autorelease];
		shareSession = nil;
		if (why)
			[chrome showToast:why];
		else
			[chrome showToast:wasCloud ? NSLocalizedString(@"Stopped syncing", nil) : NSLocalizedString(@"Stopped sharing", nil)];
	}
	[chrome shareChanged];
}


- (BOOL)isBusyForSharing
{
	return [paintView isTracking] || [paintView isTransitioning];
}


- (BOOL)canvasIsOnBoard:(SWLayer *)canvas
{
	for (SWLayer *l = canvas; l; l = [l parent])
	{
		if (l == rootLayer)
			return YES;
		if (![l portal] || ![l parent] || ![[[l parent] portals] containsObject:[l portal]])
			return NO;
	}
	return NO;
}


- (void)sharedBoardChangedCurrentCanvasStructure:(BOOL)structural
{
	if (![self canvasIsOnBoard:currentLayer])
	{
		[self showLayer:rootLayer state:[self initialViewStateForLayer:rootLayer]];
		return;
	}
	if (structural)
	{
		[paintView setNeedsDisplay:YES];
		[paintView cursorUpdate:nil];
		[chrome layersChanged];
	}
	else
		[paintView redisplay];
}


// Someone deleted a box: if we're inside it, step out to where it was
- (void)sharedBoardWillRemovePortal:(SWPortal *)portal fromCanvas:(SWLayer *)canvas
{
	for (SWLayer *l = currentLayer; l; l = [l parent])
	{
		if ([l portal] == portal)
		{
			[currentLayer setViewState:[paintView viewState]];
			[currentLayer setHasViewState:YES];
			[self showLayer:canvas state:[self initialViewStateForLayer:canvas]];
			[chrome showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ was deleted by someone else", nil), [portal name]]];
			return;
		}
	}
}


// Someone drew past the edge of what this canvas has room for: floating
// selections are in image coordinates, which are about to move
- (void)sharedBoardWillGrowCanvas:(SWLayer *)canvas
{
	if (canvas == currentLayer)
		[toolbox tieUpLooseEndsForCurrentTool];
}


#pragma mark The canvas's own colour

// The paint bucket poured into open space: the whole infinite canvas
// becomes that colour, everywhere it reaches
- (void)setCanvasColor:(NSColor *)color
{
	NSColor *rgb = [color colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (!rgb)
		return;

	NSColor *old = [dataSource canvasColor];
	NSUndoManager *undo = [self undoManager];
	[[undo prepareWithInvocationTarget:self] setCanvasColor:old];
	[undo setActionName:NSLocalizedString(@"Fill", @"Undo name for filling the whole canvas")];

	[dataSource setCanvasColor:[rgb colorWithAlphaComponent:1.0]];
	[paintView setNeedsDisplay:YES];
}


- (NSBitmapImageRep *)bitmapToFillAtImagePoint:(NSPoint)point color:(NSColor *)color seen:(NSBitmapImageRep *)seen
{
	if (SWImageRegionIsEnclosed(seen, point) || ![dataSource isCanvasColorAtImagePoint:point inImage:seen])
	{
		[self registerUndoForLayer:[dataSource activeLayer]];
		[[self undoManager] setActionName:NSLocalizedString(@"Fill", @"Undo name for filling a region")];
		return [dataSource mainImage];
	}

	// Open canvas: the paper changes colour, which is the Background's job
	[self setCanvasColor:color];
	[self registerUndoForLayer:[[dataSource paintLayers] objectAtIndex:0]];
	return [dataSource baseImage];
}

@end
