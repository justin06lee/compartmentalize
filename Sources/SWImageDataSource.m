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

static BOOL SWIsValidCanvasSize(CGFloat width, CGFloat height)
{
	if (!isfinite(width) || !isfinite(height))
		return NO;
	if (width < 1.0 || height < 1.0 ||
		width > (CGFloat)kSWMaxCanvasDimension || height > (CGFloat)kSWMaxCanvasDimension)
		return NO;
	uint64_t w = (uint64_t)width;
	uint64_t h = (uint64_t)height;
	return w > 0 && h > 0 && (w * h) <= kSWMaxCanvasPixels;
}


@implementation SWPaintLayer

@synthesize name;
@synthesize visible;
@synthesize bitmapOrigin;
@synthesize tiles;
@synthesize uid;

- (id)init
{
	self = [super init];
	if (self)
	{
		visible = YES;
		uid = [[[NSUUID UUID] UUIDString] copy];
	}
	return self;
}

- (NSBitmapImageRep *)bitmap
{
	return bitmap;
}

- (void)setBitmap:(NSBitmapImageRep *)newBitmap
{
	if (bitmap != newBitmap)
	{
		[newBitmap retain];
		[bitmap release];
		bitmap = newBitmap;
	}
	[tiles invalidateAll];
}

- (void)dealloc
{
	[bitmap release];
	[name release];
	[tiles release];
	[uid release];
	[super dealloc];
}

@end


@implementation SWLayerSnapshot

@synthesize data;
@synthesize frame;
@synthesize layer;

static CFMutableSetRef SWLiveSnapshots(void)
{
	static CFMutableSetRef set = NULL;
	if (!set)
		set = CFSetCreateMutable(kCFAllocatorDefault, 0, NULL);	// unretained
	return set;
}


+ (SWLayerSnapshot *)snapshotOfLayer:(SWPaintLayer *)l frame:(NSRect)worldFrame
{
	NSBitmapImageRep *rep = [l bitmap];
	if (!rep || ![rep bitmapData] || [rep bytesPerRow] <= 0 || [rep pixelsHigh] <= 0)
		return nil;
	SWLayerSnapshot *s = [[[SWLayerSnapshot alloc] init] autorelease];
	s->layer = l;
	s->frame = worldFrame;
	s->data = [[NSMutableData alloc] initWithBytes:[rep bitmapData]
											length:(NSUInteger)[rep bytesPerRow] * (NSUInteger)[rep pixelsHigh]];
	CFSetAddValue(SWLiveSnapshots(), s);
	return s;
}


+ (void)enumerateSnapshotsOfLayer:(SWPaintLayer *)l usingBlock:(void (^)(SWLayerSnapshot *))block
{
	CFIndex n = CFSetGetCount(SWLiveSnapshots());
	if (n == 0)
		return;
	const void **values = malloc(sizeof(void *) * (size_t)n);
	if (!values)
		return;
	CFSetGetValues(SWLiveSnapshots(), values);
	for (CFIndex i = 0; i < n; i++)
	{
		SWLayerSnapshot *s = (SWLayerSnapshot *)values[i];
		if (s->layer == l)
			block(s);
	}
	free(values);
}


- (void)dealloc
{
	CFSetRemoveValue(SWLiveSnapshots(), self);
	[data release];
	[super dealloc];
}

@end


@interface SWImageDataSource (Private)
- (BOOL)reframeTo:(NSRect)frame;
@end


@implementation SWImageDataSource

@synthesize size;
@synthesize origin;
@synthesize bufferImage;
@synthesize canvasColor;
@synthesize nextLayerNumber;

- (void)setCanvasColor:(NSColor *)newColor
{
	if (canvasColor != newColor)
	{
		[newColor retain];
		[canvasColor release];
		canvasColor = newColor;
	}
	canvasPixelValid = NO;
}

// -----------------------------------------------------------------------------
//  Initializers
// -----------------------------------------------------------------------------

- (NSBitmapImageRep *)newPaperOfSize:(NSSize)s
{
	NSBitmapImageRep *rep = nil;
	[SWImageTools initImageRep:&rep withSize:s];
	if (!rep)
		return nil;
	SWLockFocus(rep);
	[canvasColor setFill];
	NSRectFill((NSRect) { NSZeroPoint, s });
	SWUnlockFocus(rep);
	return rep;
}


- (id)initWithWorldRect:(NSRect)rect canvasColor:(NSColor *)color
{
	self = [super init];
	if (self)
	{
		if (!isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
			!isfinite(rect.size.width) || !isfinite(rect.size.height))
		{
			[self release];
			return nil;
		}
		rect = NSIntegralRect(rect);
		CGFloat w = (rect.size.width >= 1.0) ? rect.size.width : 1.0;
		CGFloat h = (rect.size.height >= 1.0) ? rect.size.height : 1.0;
		if (!SWIsValidCanvasSize(w, h))
		{
			[self release];
			return nil;
		}

		origin = rect.origin;
		size = NSMakeSize(w, h);
		NSColor *initialColor = color ? color : SWDefaultCanvasColor();
		canvasColor = [[initialColor colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]] retain];
		if (!canvasColor)
			canvasColor = [[NSColor colorWithCalibratedRed:1 green:1 blue:1 alpha:1] retain];
		canvasPixelValid = NO;
		nextLayerNumber = 1;

		NSBitmapImageRep *paper = [self newPaperOfSize:size];
		[SWImageTools initImageRep:&bufferImage withSize:size];
		if (!paper || !bufferImage)
		{
			[paper release];
			[self release];
			return nil;
		}

		SWPaintLayer *background = [[SWPaintLayer alloc] init];
		[background setName:NSLocalizedString(@"Background", @"The bottom layer of a canvas")];
		[background setUid:@"bg"];
		[background setBitmap:paper];
		[background setBitmapOrigin:origin];
		[paper release];
		paintLayers = [[NSMutableArray alloc] initWithObjects:background, nil];
		[background release];
	}
	return self;
}


- (id)initWithWorldRect:(NSRect)rect
{
	return [self initWithWorldRect:rect canvasColor:nil];
}


- (id)initWithBitmap:(NSBitmapImageRep *)bitmap atOrigin:(NSPoint)anOrigin canvasColor:(NSColor *)color
{
	if (!bitmap || [bitmap pixelsWide] < 1 || [bitmap pixelsHigh] < 1)
	{
		[self release];
		return nil;
	}
	self = [self initWithWorldRect:NSMakeRect(anOrigin.x, anOrigin.y, [bitmap pixelsWide], [bitmap pixelsHigh])
					   canvasColor:color];
	if (self)
		[SWImageTools drawToImage:[self baseImage] fromImage:bitmap withComposition:NO];
	return self;
}


- (id)initWithBitmap:(NSBitmapImageRep *)bitmap atOrigin:(NSPoint)anOrigin
{
	return [self initWithBitmap:bitmap atOrigin:anOrigin canvasColor:nil];
}


// Opening a plain image: it becomes the top-left corner of an infinite canvas
- (id)initWithImageRep:(NSImageRep *)tempImage
{
	if (![tempImage isKindOfClass:[NSBitmapImageRep class]] ||
		[tempImage pixelsWide] < 1 || [tempImage pixelsHigh] < 1)
	{
		[self release];
		return nil;
	}

	self = [self initWithWorldRect:NSMakeRect(0, 0, [tempImage pixelsWide], [tempImage pixelsHigh])
					   canvasColor:nil];
	if (self)
	{
		[SWImageTools drawToImage:[self baseImage] fromImage:(NSBitmapImageRep *)tempImage withComposition:YES];

		// Flip it, since our views are all flipped
		[SWImageTools flipImageVertical:[self baseImage]];
	}
	return self;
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


- (SWPaintLayer *)layerWithUID:(NSString *)anID
{
	for (SWPaintLayer *l in paintLayers)
		if ([[l uid] isEqualToString:anID])
			return l;
	return nil;
}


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
	if (!rep)
		return;
	if (old)
		[SWImageTools drawToImage:rep fromImage:old
						  atPoint:NSMakePoint(oldOrigin.x - origin.x, oldOrigin.y - origin.y) withComposition:NO];
	[l setBitmap:rep];
	[l setBitmapOrigin:origin];
	[[l tiles] invalidateAll];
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


- (void)arrangeLayers:(NSArray *)wanted
{
	SWPaintLayer *active = [self activeLayer];
	NSMutableArray *order = [NSMutableArray array];
	for (SWPaintLayer *l in wanted)
		if ([paintLayers indexOfObjectIdenticalTo:l] > 0 && [paintLayers indexOfObjectIdenticalTo:l] != NSNotFound &&
			[order indexOfObjectIdenticalTo:l] == NSNotFound)
			[order addObject:l];
	NSUInteger next = 0;
	for (NSUInteger i = 1; i < [paintLayers count] && next < [order count]; i++)
		if ([order indexOfObjectIdenticalTo:[paintLayers objectAtIndex:i]] != NSNotFound)
			[paintLayers replaceObjectAtIndex:i withObject:[order objectAtIndex:next++]];
	activeIndex = (NSInteger)[paintLayers indexOfObjectIdenticalTo:active];
}


// -----------------------------------------------------------------------------
//  The infinite part
// -----------------------------------------------------------------------------

- (NSRect)worldFrame
{
	return (NSRect) { origin, size };
}


// Every layer to a new frame, keeping their pixels where they are in the world
- (BOOL)reframeTo:(NSRect)frame
{
	if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y) ||
		!isfinite(frame.size.width) || !isfinite(frame.size.height))
		return NO;

	NSPoint newOrigin = frame.origin;
	CGFloat newW = (frame.size.width >= 1.0) ? frame.size.width : 1.0;
	CGFloat newH = (frame.size.height >= 1.0) ? frame.size.height : 1.0;
	if (!SWIsValidCanvasSize(newW, newH))
		return NO;
	NSSize newSize = NSMakeSize(newW, newH);

	NSPoint offset = NSMakePoint(origin.x - newOrigin.x, origin.y - newOrigin.y);
	NSUInteger count = [paintLayers count];
	NSMutableArray *newBitmaps = [[NSMutableArray alloc] initWithCapacity:count];
	BOOL ok = YES;

	for (NSUInteger i = 0; i < count; i++)
	{
		NSBitmapImageRep *rep = nil;
		if (i == 0)
			rep = [self newPaperOfSize:newSize];
		else
			[SWImageTools initImageRep:&rep withSize:newSize];
		if (!rep)
		{
			ok = NO;
			break;
		}
		[newBitmaps addObject:rep];
		[rep release];
	}

	NSBitmapImageRep *newBuffer = nil;
	if (ok)
	{
		[SWImageTools initImageRep:&newBuffer withSize:newSize];
		if (!newBuffer)
			ok = NO;
	}

	if (!ok)
	{
		[newBuffer release];
		[newBitmaps release];
		return NO;
	}

	origin = newOrigin;
	size = newSize;
	for (NSUInteger i = 0; i < count; i++)
	{
		SWPaintLayer *l = [paintLayers objectAtIndex:i];
		NSBitmapImageRep *rep = [newBitmaps objectAtIndex:i];
		// Image coordinates are bitmap-context coordinates, so the old pixels
		// go in at their offset from the new origin
		[SWImageTools drawToImage:rep fromImage:[l bitmap] atPoint:offset withComposition:NO];
		[l setBitmap:rep];
		[l setBitmapOrigin:origin];
		[[l tiles] invalidateAll];
	}

	// The overlay too: a stroke may be under way on it
	[SWImageTools drawToImage:newBuffer fromImage:bufferImage atPoint:offset withComposition:NO];
	[bufferImage release];
	bufferImage = newBuffer;
	[newBitmaps release];
	return YES;
}


- (BOOL)ensureCoversWorldRect:(NSRect)worldRect
{
	if (!isfinite(worldRect.origin.x) || !isfinite(worldRect.origin.y) ||
		!isfinite(worldRect.size.width) || !isfinite(worldRect.size.height))
		return NO;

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

	CGFloat w = maxX - minX;
	CGFloat h = maxY - minY;
	if (SWIsValidCanvasSize(w, h))
		return [self reframeTo:NSMakeRect(minX, minY, w, h)];

	// As big as a canvas gets. Much of it may be blank, though (it grows
	// around every click, drawn on or not): keep what's drawn and what's
	// asked for, and let the rest go
	NSRect ink = [self inkWorldBounds];
	NSRect keep = NSIsEmptyRect(ink) ? worldRect : NSUnionRect(ink, worldRect);
	minX = floor(NSMinX(keep) / kSWGrowthChunk) * kSWGrowthChunk;
	minY = floor(NSMinY(keep) / kSWGrowthChunk) * kSWGrowthChunk;
	maxX = ceil(NSMaxX(keep) / kSWGrowthChunk) * kSWGrowthChunk;
	maxY = ceil(NSMaxY(keep) / kSWGrowthChunk) * kSWGrowthChunk;
	NSRect trimmed = NSMakeRect(minX, minY, maxX - minX, maxY - minY);
	if (!SWIsValidCanvasSize(NSWidth(trimmed), NSHeight(trimmed)) || NSEqualRects(trimmed, current))
		return NO;
	return [self reframeTo:trimmed];
}


// Where anything is drawn, on any layer or on the overlay (a stroke or a
// selection under way), in world coordinates; empty when nothing is
static void SWAddInk(NSBitmapImageRep *rep, BOOL paper, uint32_t blank,
					 NSInteger *minX, NSInteger *minY, NSInteger *maxX, NSInteger *maxY)
{
	if (!rep || [rep isPlanar] || [rep bitsPerPixel] != 32 || ![rep bitmapData])
		return;
	NSInteger w = [rep pixelsWide], h = [rep pixelsHigh], bpr = [rep bytesPerRow];
	const unsigned char *data = [rep bitmapData];
	for (NSInteger row = 0; row < h; row++)
	{
		const uint32_t *px = (const uint32_t *)(data + row * bpr);
		NSInteger first = 0, last = w - 1;
		if (paper)
		{
			while (first < w && px[first] == blank) first++;
			if (first == w) continue;
			while (px[last] == blank) last--;
		}
		else
		{
			while (first < w && (px[first] >> 24) == 0) first++;
			if (first == w) continue;
			while ((px[last] >> 24) == 0) last--;
		}
		NSInteger y = h - 1 - row;
		if (first < *minX) *minX = first;
		if (last > *maxX) *maxX = last;
		if (y < *minY) *minY = y;
		if (y > *maxY) *maxY = y;
	}
}

- (NSRect)inkWorldBounds
{
	NSInteger minX = NSIntegerMax, minY = NSIntegerMax, maxX = -1, maxY = -1;
	NSUInteger count = [paintLayers count];
	for (NSUInteger i = 0; i < count; i++)
		SWAddInk([[paintLayers objectAtIndex:i] bitmap], i == 0, [self canvasPixel], &minX, &minY, &maxX, &maxY);
	SWAddInk(bufferImage, NO, 0, &minX, &minY, &maxX, &maxY);
	if (maxX < 0)
		return NSZeroRect;
	return NSMakeRect(origin.x + minX, origin.y + minY, maxX - minX + 1, maxY - minY + 1);
}


// -----------------------------------------------------------------------------
//  Data
// -----------------------------------------------------------------------------

- (void)restoreLayer:(SWPaintLayer *)l fromData:(NSData *)rawData worldFrame:(NSRect)frame
{
	if (!rawData || !l || !isfinite(frame.origin.x) || !isfinite(frame.origin.y))
		return;
	NSInteger fw = (NSInteger)frame.size.width, fh = (NSInteger)frame.size.height;
	if (fw <= 0 || fh <= 0 || [rawData length] % (NSUInteger)fh != 0)
		return;
	NSUInteger snapRowBytes = [rawData length] / (NSUInteger)fh;
	if (snapRowBytes < (NSUInteger)fw * 4)
		return;

	// A layer that isn't on the canvas right now (it will be by the time
	// anything shows it) gets the snapshot as it was, at the snapshot's frame
	if ([paintLayers indexOfObjectIdenticalTo:l] == NSNotFound)
	{
		NSBitmapImageRep *rep = [l bitmap];
		if (!rep || [rep pixelsWide] != fw || [rep pixelsHigh] != fh)
		{
			rep = nil;
			[SWImageTools initImageRep:&rep withSize:frame.size];
			if (!rep)
				return;
			[l setBitmap:rep];
			[rep release];
			rep = [l bitmap];
		}
		[l setBitmapOrigin:frame.origin];
		if ((NSUInteger)[rep bytesPerRow] * (NSUInteger)fh == [rawData length])
			memcpy([rep bitmapData], [rawData bytes], [rawData length]);
		[[l tiles] invalidateAll];
		return;
	}

	// Never shrink the canvas back (others may have drawn out there since):
	// grow it to take the snapshot if need be, and put the snapshot's pixels
	// back where they were in the world
	if (!NSContainsRect([self worldFrame], frame) && ![self ensureCoversWorldRect:frame])
		return;

	NSBitmapImageRep *rep = [l bitmap];
	unsigned char *dst = [rep bitmapData];
	NSInteger w = [rep pixelsWide], h = [rep pixelsHigh], bpr = [rep bytesPerRow];
	NSInteger dx = (NSInteger)(frame.origin.x - origin.x), dy = (NSInteger)(frame.origin.y - origin.y);
	if (!dst || dx < 0 || dy < 0 || dx + fw > w || dy + fh > h)
		return;
	const unsigned char *src = [rawData bytes];
	for (NSInteger y = 0; y < fh; y++)
	{
		const unsigned char *from = src + (NSUInteger)(fh - 1 - y) * snapRowBytes;
		unsigned char *to = dst + (h - 1 - (dy + y)) * bpr + dx * 4;
		memcpy(to, from, (size_t)fw * 4);
	}
	[[l tiles] invalidateAll];
}


// -----------------------------------------------------------------------------
//  What you see
// -----------------------------------------------------------------------------

- (NSBitmapImageRep *)visibleImage
{
	if ([paintLayers count] == 1 && [[paintLayers objectAtIndex:0] visible])
		return [self baseImage];

	NSBitmapImageRep *out = [self newPaperOfSize:size];
	if (!out)
		return [self baseImage];
	for (SWPaintLayer *l in paintLayers)
		if ([l visible])
			[SWImageTools drawToImage:out fromImage:[l bitmap] withComposition:YES];
	return [out autorelease];
}


- (NSColor *)visibleColorAtImagePoint:(NSPoint)point
{
	if (!isfinite(point.x) || !isfinite(point.y))
		return canvasColor;
	NSInteger x = (NSInteger)floor(point.x), y = (NSInteger)floor(point.y);
	if (x < 0 || y < 0 || x >= (NSInteger)size.width || y >= (NSInteger)size.height)
		return canvasColor;

	uint32_t bgPx = [self canvasPixel];
	double dr = (bgPx & 0xFF) / 255.0;
	double dg = ((bgPx >> 8) & 0xFF) / 255.0;
	double db = ((bgPx >> 16) & 0xFF) / 255.0;
	double da = ((bgPx >> 24) & 0xFF) / 255.0;

	for (SWPaintLayer *l in paintLayers)
	{
		if (![l visible])
			continue;
		NSBitmapImageRep *rep = [l bitmap];
		if (!rep || [rep isPlanar] || [rep bitsPerPixel] != 32)
			continue;
		NSInteger w = [rep pixelsWide], h = [rep pixelsHigh];
		if (x >= w || y >= h)
			continue;
		const unsigned char *data = [rep bitmapData];
		if (!data)
			continue;
		const unsigned char *p = data + (h - 1 - y) * [rep bytesPerRow] + x * 4;
		double sa = p[3] / 255.0;
		if (sa == 0.0)
			continue;
		double sr = p[0] / 255.0;
		double sg = p[1] / 255.0;
		double sb = p[2] / 255.0;
		if ([rep bitmapFormat] & NSBitmapFormatAlphaNonpremultiplied)
		{
			sr *= sa;
			sg *= sa;
			sb *= sa;
		}
		double invA = 1.0 - sa;
		dr = sr + dr * invA;
		dg = sg + dg * invA;
		db = sb + db * invA;
		da = sa + da * invA;
	}

	if (da <= 0.0)
		return [NSColor colorWithCalibratedRed:0 green:0 blue:0 alpha:0];
	CGFloat outR = (CGFloat)MIN(1.0, MAX(0.0, dr / da));
	CGFloat outG = (CGFloat)MIN(1.0, MAX(0.0, dg / da));
	CGFloat outB = (CGFloat)MIN(1.0, MAX(0.0, db / da));
	CGFloat outA = (CGFloat)MIN(1.0, MAX(0.0, da));
	return [NSColor colorWithCalibratedRed:outR green:outG blue:outB alpha:outA];
}


// The canvas colour exactly as the bitmap stores it
- (uint32_t)canvasPixel
{
	if (!canvasPixelValid)
	{
		NSBitmapImageRep *probe = nil;
		[SWImageTools initImageRep:&probe withSize:NSMakeSize(1, 1)];
		if (probe)
		{
			SWLockFocus(probe);
			[canvasColor setFill];
			NSRectFillUsingOperation(NSMakeRect(0, 0, 1, 1), NSCompositingOperationCopy);
			SWUnlockFocus(probe);
			cachedCanvasPixel = *(uint32_t *)[probe bitmapData];
			[probe release];
			canvasPixelValid = YES;
		}
		else
		{
			cachedCanvasPixel = 0xFFFFFFFFu;
		}
	}
	return cachedCanvasPixel;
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
		if (!rep || [rep isPlanar] || [rep bitsPerPixel] != 32)
			continue;
		NSInteger w = [rep pixelsWide], h = [rep pixelsHigh], bpr = [rep bytesPerRow];
		unsigned char *data = [rep bitmapData];
		if (!data || w <= 0 || h <= 0 || bpr <= 0)
			continue;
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
	if (!image || !isfinite(point.x) || !isfinite(point.y) ||
		[image isPlanar] || [image bitsPerPixel] != 32 || ![image bitmapData])
		return YES;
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
	if (!image || [image isPlanar] || [image bitsPerPixel] != 32)
		return NSZeroRect;
	NSInteger w = [image pixelsWide];
	NSInteger h = [image pixelsHigh];
	NSInteger bpr = [image bytesPerRow];
	unsigned char *data = [image bitmapData];
	if (!data || w <= 0 || h <= 0 || bpr <= 0)
		return NSZeroRect;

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
