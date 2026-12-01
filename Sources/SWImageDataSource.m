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


#import "SWImageDataSource.h"
#import "SWAppearance.h"
#import "SWTileCache.h"

// The bitmap grows in blocks of this many pixels, so a long stroke near the
// edge doesn't reallocate on every mouse-down.
#define kSWGrowthChunk 512.0


@implementation SWPaintLayer

@synthesize bitmap;
@synthesize name;
@synthesize visible;
@synthesize bitmapOrigin;
@synthesize tiles;

- (id)init
{
	self = [super init];
	if (self)
		visible = YES;
	return self;
}

- (void)dealloc
{
	[bitmap release];
	[name release];
	[tiles release];
	[super dealloc];
}

@end


@interface SWImageDataSource (Private)
- (void)reframeTo:(NSRect)frame;
@end


@implementation SWImageDataSource

@synthesize size;
@synthesize origin;
@synthesize bufferImage;
@synthesize canvasColor;
@synthesize nextLayerNumber;

// -----------------------------------------------------------------------------
//  Initializers
// -----------------------------------------------------------------------------

- (NSBitmapImageRep *)newPaperOfSize:(NSSize)s
{
	NSBitmapImageRep *rep = nil;
	[SWImageTools initImageRep:&rep withSize:s];
	SWLockFocus(rep);
	[canvasColor setFill];
	NSRectFill((NSRect) { NSZeroPoint, s });
	SWUnlockFocus(rep);
	return rep;
}


- (id)initWithWorldRect:(NSRect)rect
{
	self = [super init];
	if (self)
	{
		rect = NSIntegralRect(rect);
		origin = rect.origin;
		size = NSMakeSize(MAX(1, rect.size.width), MAX(1, rect.size.height));
		canvasColor = [[SWDefaultCanvasColor() colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]] retain];
		nextLayerNumber = 1;

		SWPaintLayer *background = [[SWPaintLayer alloc] init];
		[background setName:NSLocalizedString(@"Background", @"The bottom layer of a canvas")];
		NSBitmapImageRep *paper = [self newPaperOfSize:size];
		[background setBitmap:paper];
		[background setBitmapOrigin:origin];
		[paper release];
		paintLayers = [[NSMutableArray alloc] initWithObjects:background, nil];
		[background release];

		[SWImageTools initImageRep:&bufferImage withSize:size];
	}
	return self;
}


- (id)initWithBitmap:(NSBitmapImageRep *)bitmap atOrigin:(NSPoint)anOrigin
{
	self = [self initWithWorldRect:NSMakeRect(anOrigin.x, anOrigin.y, [bitmap pixelsWide], [bitmap pixelsHigh])];
	if (self)
		[SWImageTools drawToImage:[self baseImage] fromImage:bitmap withComposition:YES];
	return self;
}


// Opening a plain image: it becomes the top-left corner of an infinite canvas
- (id)initWithImageRep:(NSImageRep *)tempImage
{
	if (![tempImage isKindOfClass:[NSBitmapImageRep class]])
	{
		[self release];
		return nil;
	}

	self = [self initWithWorldRect:NSMakeRect(0, 0, [tempImage pixelsWide], [tempImage pixelsHigh])];
	if (self)
	{
		[SWImageTools drawToImage:[self baseImage] fromImage:(NSBitmapImageRep *)tempImage withComposition:YES];

		// Flip it, since our views are all flipped
		[SWImageTools flipImageVertical:[self baseImage]];
	}
	return self;
}


- (id)initWithURL:(NSURL *)url
{
	return [self initWithImageRep:[NSBitmapImageRep imageRepWithContentsOfURL:url]];
}


- (id)initWithData:(NSData *)data
{
	return [self initWithImageRep:[NSBitmapImageRep imageRepWithData:data]];
}


- (id)initWithPasteboard
{
	return [self initWithImageRep:[NSBitmapImageRep imageRepWithPasteboard:[NSPasteboard generalPasteboard]]];
}


- (void)dealloc
{
	[paintLayers release];
	[bufferImage release];
	[canvasColor release];
	[super dealloc];
}


// -----------------------------------------------------------------------------
//  Layers
// -----------------------------------------------------------------------------

- (NSArray *)paintLayers			{ return paintLayers; }
- (NSUInteger)layerCount			{ return [paintLayers count]; }
- (NSInteger)activeLayerIndex		{ return activeIndex; }
- (SWPaintLayer *)activeLayer		{ return [paintLayers objectAtIndex:activeIndex]; }
- (BOOL)isBackgroundActive			{ return activeIndex == 0; }
- (NSBitmapImageRep *)mainImage		{ return [[self activeLayer] bitmap]; }
- (NSBitmapImageRep *)baseImage		{ return [[paintLayers objectAtIndex:0] bitmap]; }


- (void)setActiveLayerIndex:(NSInteger)index
{
	activeIndex = MAX(0, MIN((NSInteger)[paintLayers count] - 1, index));
}


- (NSString *)nextLayerName
{
	return [NSString stringWithFormat:NSLocalizedString(@"Layer %ld", @"Default name of a new layer"), (long)nextLayerNumber++];
}


- (SWPaintLayer *)makeLayerNamed:(NSString *)name
{
	SWPaintLayer *l = [[[SWPaintLayer alloc] init] autorelease];
	[l setName:name];
	NSBitmapImageRep *rep = nil;
	[SWImageTools initImageRep:&rep withSize:size];
	[l setBitmap:rep];
	[l setBitmapOrigin:origin];
	[rep release];
	return l;
}


// A layer coming back (undo, or from a file) may be from when the canvas was
// a different size: bring it to this one
- (void)fitLayer:(SWPaintLayer *)l
{
	NSBitmapImageRep *old = [l bitmap];
	NSPoint oldOrigin = [l bitmapOrigin];
	if (old && [old pixelsWide] == size.width && [old pixelsHigh] == size.height && NSEqualPoints(oldOrigin, origin))
		return;
	NSBitmapImageRep *rep = nil;
	[SWImageTools initImageRep:&rep withSize:size];
	if (old)
		[SWImageTools drawToImage:rep fromImage:old
						  atPoint:NSMakePoint(oldOrigin.x - origin.x, oldOrigin.y - origin.y) withComposition:NO];
	[l setBitmap:rep];
	[l setBitmapOrigin:origin];
	[rep release];
}


- (void)insertLayer:(SWPaintLayer *)l atIndex:(NSUInteger)index
{
	index = MAX(1, MIN([paintLayers count], index));	// never under the Background
	[self fitLayer:l];
	[paintLayers insertObject:l atIndex:index];
	if ((NSInteger)index <= activeIndex)
		activeIndex++;
}


- (void)removeLayerAtIndex:(NSUInteger)index
{
	if (index == 0 || index >= [paintLayers count])
		return;
	[paintLayers removeObjectAtIndex:index];
	// Removing the active layer leaves the one under it active
	if ((NSInteger)index <= activeIndex)
		activeIndex = MAX(0, activeIndex - 1);
}


- (void)moveLayerAtIndex:(NSUInteger)from toIndex:(NSUInteger)to
{
	NSUInteger n = [paintLayers count];
	if (from == 0 || to == 0 || from >= n || to >= n || from == to)
		return;
	SWPaintLayer *active = [self activeLayer];
	SWPaintLayer *l = [[paintLayers objectAtIndex:from] retain];
	[paintLayers removeObjectAtIndex:from];
	[paintLayers insertObject:l atIndex:to];
	[l release];
	activeIndex = [paintLayers indexOfObjectIdenticalTo:active];
}


// -----------------------------------------------------------------------------
//  The infinite part
// -----------------------------------------------------------------------------

- (NSRect)worldFrame
{
	return (NSRect) { origin, size };
}


// Every layer to a new frame, keeping their pixels where they are in the world
- (void)reframeTo:(NSRect)frame
{
	NSPoint oldOrigin = origin;
	origin = frame.origin;
	size = NSMakeSize(MAX(1, frame.size.width), MAX(1, frame.size.height));
	NSPoint offset = NSMakePoint(oldOrigin.x - origin.x, oldOrigin.y - origin.y);

	for (NSUInteger i = 0; i < [paintLayers count]; i++)
	{
		SWPaintLayer *l = [paintLayers objectAtIndex:i];
		NSBitmapImageRep *rep = nil;
		if (i == 0)
			rep = [self newPaperOfSize:size];
		else
			[SWImageTools initImageRep:&rep withSize:size];
		// Image coordinates are bitmap-context coordinates, so the old pixels
		// go in at their offset from the new origin
		[SWImageTools drawToImage:rep fromImage:[l bitmap] atPoint:offset withComposition:NO];
		[l setBitmap:rep];
		[l setBitmapOrigin:origin];
		[rep release];
	}

	[bufferImage release];
	bufferImage = nil;
	[SWImageTools initImageRep:&bufferImage withSize:size];
}


- (BOOL)ensureCoversWorldRect:(NSRect)worldRect
{
	NSRect current = [self worldFrame];
	worldRect = NSIntegralRect(worldRect);
	if (NSContainsRect(current, worldRect))
		return NO;

	// Grow to the union, snapped outwards to whole chunks
	NSRect target = NSUnionRect(current, worldRect);
	CGFloat minX = floor(NSMinX(target) / kSWGrowthChunk) * kSWGrowthChunk;
	CGFloat minY = floor(NSMinY(target) / kSWGrowthChunk) * kSWGrowthChunk;
	CGFloat maxX = ceil(NSMaxX(target) / kSWGrowthChunk) * kSWGrowthChunk;
	CGFloat maxY = ceil(NSMaxY(target) / kSWGrowthChunk) * kSWGrowthChunk;

	// Never shrink below what we already have
	minX = MIN(minX, NSMinX(current));
	minY = MIN(minY, NSMinY(current));
	maxX = MAX(maxX, NSMaxX(current));
	maxY = MAX(maxY, NSMaxY(current));

	[self reframeTo:NSMakeRect(minX, minY, maxX - minX, maxY - minY)];
	return YES;
}


// -----------------------------------------------------------------------------
//  Data
// -----------------------------------------------------------------------------

// A raw copy of the pixels: much faster than TIFF for the per-stroke undo
- (NSData *)copyImageDataOfLayer:(SWPaintLayer *)l
{
	NSBitmapImageRep *rep = [l bitmap];
	if (!rep)
		return nil;
	NSUInteger length = [rep bytesPerRow] * [rep pixelsHigh];
	return [[NSData alloc] initWithBytes:[rep bitmapData] length:length];
}


- (NSData *)copyMainImageData
{
	return [self copyImageDataOfLayer:[self activeLayer]];
}


- (void)restoreLayer:(SWPaintLayer *)l fromData:(NSData *)rawData worldFrame:(NSRect)frame
{
	if (!rawData || !l)
		return;

	if (!NSEqualRects(frame, [self worldFrame]))
		[self reframeTo:frame];

	// A layer that isn't on the canvas right now (it will be by the time
	// anything shows it) still gets the snapshot, at the snapshot's size
	if ([paintLayers indexOfObjectIdenticalTo:l] == NSNotFound &&
		([[l bitmap] pixelsWide] != frame.size.width || [[l bitmap] pixelsHigh] != frame.size.height))
	{
		NSBitmapImageRep *rep = nil;
		[SWImageTools initImageRep:&rep withSize:frame.size];
		[l setBitmap:rep];
		[rep release];
	}
	[l setBitmapOrigin:frame.origin];

	NSBitmapImageRep *rep = [l bitmap];
	NSUInteger length = [rep bytesPerRow] * [rep pixelsHigh];
	if ([rawData length] == length)
		memcpy([rep bitmapData], [rawData bytes], length);
	else
		NSLog(@"Undo snapshot has an unexpected size (%lu vs %lu)",
			  (unsigned long)[rawData length], (unsigned long)length);
}


- (void)restoreBufferImageFromData:(NSData *)tiffData
{
	if (!tiffData)
		return;

	NSBitmapImageRep *imageRep = [[NSBitmapImageRep alloc] initWithData:tiffData];

	// Unlike the main image, the buffer image can have its size change.  Do that here.
	NSRect bufferImageRect = NSMakeRect(0, 0, [bufferImage pixelsWide], [bufferImage pixelsHigh]);
	NSRect pastedImageRect = NSMakeRect(0, 0, [imageRep pixelsWide], [imageRep pixelsHigh]);
	NSRect finalRect = NSUnionRect(bufferImageRect, pastedImageRect);

	if (!NSEqualRects(bufferImageRect, finalRect))
	{
		// Pasting something bigger than the previous image, so create a new one with the new size
		[bufferImage release];
		bufferImage = nil;

		[SWImageTools initImageRep:&bufferImage withSize:finalRect.size];
	}

	[SWImageTools drawToImage:bufferImage fromImage:imageRep withComposition:NO];
	[imageRep release];
}


// -----------------------------------------------------------------------------
//  What you see
// -----------------------------------------------------------------------------

- (NSBitmapImageRep *)visibleImage
{
	if ([paintLayers count] == 1 && [[paintLayers objectAtIndex:0] visible])
		return [self baseImage];

	NSBitmapImageRep *out = [self newPaperOfSize:size];
	for (SWPaintLayer *l in paintLayers)
		if ([l visible])
			[SWImageTools drawToImage:out fromImage:[l bitmap] withComposition:YES];
	return [out autorelease];
}


- (NSColor *)visibleColorAtImagePoint:(NSPoint)point
{
	NSInteger x = (NSInteger)floor(point.x), y = (NSInteger)floor(point.y);
	if (x < 0 || y < 0 || x >= size.width || y >= size.height)
		return canvasColor;

	NSBitmapImageRep *probe = [self newPaperOfSize:NSMakeSize(1, 1)];
	for (SWPaintLayer *l in paintLayers)
		if ([l visible])
			[SWImageTools drawToImage:probe fromImage:[l bitmap] atPoint:NSMakePoint(-x, -y) withComposition:YES];
	NSColor *c = [probe colorAtX:0 y:0];
	[probe release];
	return c;
}


// The canvas colour exactly as the bitmap stores it
- (uint32_t)canvasPixel
{
	NSBitmapImageRep *probe = nil;
	[SWImageTools initImageRep:&probe withSize:NSMakeSize(1, 1)];
	SWLockFocus(probe);
	[canvasColor setFill];
	NSRectFillUsingOperation(NSMakeRect(0, 0, 1, 1), NSCompositingOperationCopy);
	SWUnlockFocus(probe);
	uint32_t pixel = *(uint32_t *)[probe bitmapData];
	[probe release];
	return pixel;
}


- (BOOL)isEmpty
{
	NSColor *c = [canvasColor colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	BOOL plain = c && ((([c redComponent] + [c greenComponent] + [c blueComponent]) < 0.01) ||
					   (([c redComponent] + [c greenComponent] + [c blueComponent]) > 2.99));
	if (!plain)
		return NO;
	uint32_t blank = [self canvasPixel];
	for (NSUInteger i = 0; i < [paintLayers count]; i++)
	{
		NSBitmapImageRep *rep = [[paintLayers objectAtIndex:i] bitmap];
		NSInteger w = [rep pixelsWide], h = [rep pixelsHigh], bpr = [rep bytesPerRow];
		unsigned char *data = [rep bitmapData];
		for (NSInteger row = 0; row < h; row++)
		{
			const uint32_t *px = (const uint32_t *)(data + row * bpr);
			for (NSInteger x = 0; x < w; x++)
				if (i == 0 ? px[x] != blank : (px[x] >> 24) != 0)
					return NO;
		}
	}
	return YES;
}


- (BOOL)isCanvasColorAtImagePoint:(NSPoint)point inImage:(NSBitmapImageRep *)image
{
	NSInteger x = (NSInteger)floor(point.x), y = (NSInteger)floor(point.y);
	NSInteger w = [image pixelsWide], h = [image pixelsHigh];
	if (x < 0 || y < 0 || x >= w || y >= h)
		return YES;
	uint32_t px = *(uint32_t *)([image bitmapData] + (h - 1 - y) * [image bytesPerRow] + x * 4);
	return px == [self canvasPixel];
}


- (NSRect)contentBounds
{
	NSBitmapImageRep *image = [self visibleImage];
	NSInteger w = [image pixelsWide];
	NSInteger h = [image pixelsHigh];
	NSInteger bpr = [image bytesPerRow];
	unsigned char *data = [image bitmapData];

	uint32_t blank = [self canvasPixel];
	
	NSInteger minX = w, minY = h, maxX = -1, maxY = -1;
	for (NSInteger row = 0; row < h; row++)
	{
		uint32_t *px = (uint32_t *)(data + row * bpr);
		for (NSInteger x = 0; x < w; x++)
		{
			if (px[x] != blank)
			{
				NSInteger y = h - 1 - row;
				if (x < minX) minX = x;
				if (x > maxX) maxX = x;
				if (y < minY) minY = y;
				if (y > maxY) maxY = y;
			}
		}
	}

	if (maxX < 0)
		return NSZeroRect;
	return NSMakeRect(minX, minY, maxX - minX + 1, maxY - minY + 1);
}

@end
