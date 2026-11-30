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

@class SWImageDataSource;
@class SWPortal;

// A view onto a canvas: the world point at the view's centre, and the zoom.
typedef struct {
	NSPoint center;
	CGFloat scale;
} SWViewState;


// One infinite canvas. Documents are a tree of these: every "dream box"
// (SWPortal) drawn on a canvas leads into a child canvas of its own.
@interface SWLayer : NSObject
{
	SWImageDataSource *dataSource;
	NSMutableArray *portals;
	SWLayer *parent;		// weak
	SWPortal *portal;		// weak: the portal in the parent that leads here
	NSUndoManager *undoManager;
	SWViewState viewState;
	BOOL hasViewState;
	NSInteger nextPortalNumber;
}

- (id)initWithDataSource:(SWImageDataSource *)ds;

@property (retain) SWImageDataSource *dataSource;
@property (readonly) NSMutableArray *portals;
@property (assign) SWLayer *parent;
@property (assign) SWPortal *portal;
@property (readonly) NSUndoManager *undoManager;
@property (assign) SWViewState viewState;
@property (assign) BOOL hasViewState;

// Names for the breadcrumb bar
- (NSString *)displayName;
- (NSArray *)pathFromRoot;	// root ... self

// Portals
- (SWPortal *)portalAtWorldPoint:(NSPoint)point;
- (void)addPortal:(SWPortal *)p;
- (void)removePortal:(SWPortal *)p;
- (NSString *)nextPortalName;

// Rendering: draw this canvas (bitmap, then its portals' previews) into a
// context whose CTM maps world coordinates with y pointing down.
- (void)drawInContext:(CGContextRef)ctx
		   worldRect:(NSRect)worldRect
	   includeBuffer:(BOOL)includeBuffer
		highlighting:(SWPortal *)highlighted;

// Persistence
- (NSDictionary *)archive;
+ (SWLayer *)layerWithArchive:(NSDictionary *)dict;

@end


// A closed region on a canvas that leads into a child canvas.
@interface SWPortal : NSObject
{
	NSRect bounds;			// world rect on the parent canvas (integral)
	NSData *mask;			// bounds.w * bounds.h bytes, 255 inside; row r is y = minY + r
	NSRect homeRect;		// world rect on the child that the box "shows"
	SWLayer *child;
	NSString *name;
	CGImageRef maskImage;
	CGImageRef thumbnail;
}

// Build a portal from the closed region around an image point. Returns nil and
// sets *reason when the region isn't closed (or is too small).
+ (SWPortal *)portalFromDataSource:(SWImageDataSource *)ds
						atImagePoint:(NSPoint)point
						  viewportSize:(NSSize)viewport
							  reason:(NSString **)reason;

@property (readonly) NSRect bounds;
@property (readonly) NSRect homeRect;
@property (retain) SWLayer *child;
@property (copy) NSString *name;

- (BOOL)containsWorldPoint:(NSPoint)point;
- (CGImageRef)maskImage;

// Mapping between the child's world and the parent's world
- (NSPoint)parentPointFromChildPoint:(NSPoint)p;
- (NSRect)parentRectFromChildRect:(NSRect)r;
- (CGAffineTransform)childToParentTransform;

// Cached render of the child, shown inside the box on the parent canvas
- (CGImageRef)thumbnail;
- (void)invalidateThumbnail;

- (NSDictionary *)archive;
+ (SWPortal *)portalWithArchive:(NSDictionary *)dict;

@end


// Drawing helpers shared by the canvas, the previews and the transitions.
// Our contexts are flipped (y down), so upright CGImages need a local flip.
void SWDrawImageUpright(CGContextRef ctx, CGImageRef image, CGRect rect);
void SWClipToUprightMask(CGContextRef ctx, CGImageRef mask, CGRect rect);
CGContextRef SWCreateFlippedBitmapContext(size_t pixelsWide, size_t pixelsHigh);

// Is the region of exactly this colour around an image point closed off, or
// does it run on to the edge of the bitmap (and so forever)?
BOOL SWImageRegionIsEnclosed(NSBitmapImageRep *image, NSPoint imagePoint);
