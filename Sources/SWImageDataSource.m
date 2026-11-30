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

// The bitmap grows in blocks of this many pixels, so a long stroke near the
// edge doesn't reallocate on every mouse-down.
#define kSWGrowthChunk 512.0

@interface SWImageDataSource (Private)
- (void)allocateImagesWithSize:(NSSize)newSize;
@end


@implementation SWImageDataSource

// -----------------------------------------------------------------------------
//  Initializers
// -----------------------------------------------------------------------------

- (id)initWithWorldRect:(NSRect)rect
{
	self = [super init];
	if (self)
	{
		rect = NSIntegralRect(rect);
		origin = rect.origin;
		canvasColor = [[SWDefaultCanvasColor() colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]] retain];
		[self allocateImagesWithSize:rect.size];
	}
	return self;
}


- (id)initWithBitmap:(NSBitmapImageRep *)bitmap atOrigin:(NSPoint)anOrigin
{
	self = [self initWithWorldRect:NSMakeRect(anOrigin.x, anOrigin.y, [bitmap pixelsWide], [bitmap pixelsHigh])];
	if (self)
		[SWImageTools drawToImage:mainImage fromImage:bitmap withComposition:YES];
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
		[SWImageTools drawToImage:mainImage fromImage:(NSBitmapImageRep *)tempImage withComposition:YES];

		// Flip it, since our views are all flipped
		[SWImageTools flipImageVertical:mainImage];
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
	[mainImage release];
	[bufferImage release];
	[canvasColor release];
	[super dealloc];
}


// Fresh main + buffer images; the main one is filled with canvas colour
- (void)allocateImagesWithSize:(NSSize)newSize
{
	[mainImage release];
	[bufferImage release];

	newSize.width = MAX(1, newSize.width);
	newSize.height = MAX(1, newSize.height);

	[SWImageTools initImageRep:&mainImage withSize:newSize];
	[SWImageTools initImageRep:&bufferImage withSize:newSize];

	SWLockFocus(mainImage);
	[canvasColor setFill];
	NSRectFill((NSRect) { NSZeroPoint, newSize });
	SWUnlockFocus(mainImage);

	size = newSize;
}


// -----------------------------------------------------------------------------
//  The infinite part
// -----------------------------------------------------------------------------

- (NSRect)worldFrame
{
	return (NSRect) { origin, size };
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

	NSBitmapImageRep *oldMain = [mainImage retain];
	NSPoint oldOrigin = origin;

	origin = NSMakePoint(minX, minY);
	[self allocateImagesWithSize:NSMakeSize(maxX - minX, maxY - minY)];

	// Image coordinates are bitmap-context coordinates, so the old pixels go
	// in at their offset from the new origin
	NSPoint offset = NSMakePoint(oldOrigin.x - origin.x, oldOrigin.y - origin.y);
	[SWImageTools drawToImage:mainImage fromImage:oldMain atPoint:offset withComposition:NO];
	[oldMain release];

	return YES;
}


// -----------------------------------------------------------------------------
//  Accessors
// -----------------------------------------------------------------------------

@synthesize size;
@synthesize origin;
@synthesize mainImage;
@synthesize bufferImage;
@synthesize canvasColor;


// -----------------------------------------------------------------------------
//  Data
// -----------------------------------------------------------------------------

// A raw copy of the pixels: much faster than TIFF for the per-stroke undo
- (NSData *)copyMainImageData
{
	if (!mainImage)
		return nil;

	NSUInteger length = [mainImage bytesPerRow] * [mainImage pixelsHigh];
	return [[NSData alloc] initWithBytes:[mainImage bitmapData] length:length];
}


- (void)restoreMainImageFromData:(NSData *)rawData worldFrame:(NSRect)frame
{
	if (!rawData)
		return;

	if (!NSEqualRects(frame, [self worldFrame]))
	{
		origin = frame.origin;
		[self allocateImagesWithSize:frame.size];
	}

	NSUInteger length = [mainImage bytesPerRow] * [mainImage pixelsHigh];
	if ([rawData length] == length)
		memcpy([mainImage bitmapData], [rawData bytes], length);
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


- (BOOL)isCanvasColorAtImagePoint:(NSPoint)point
{
	NSInteger x = (NSInteger)floor(point.x), y = (NSInteger)floor(point.y);
	NSInteger w = [mainImage pixelsWide], h = [mainImage pixelsHigh];
	if (x < 0 || y < 0 || x >= w || y >= h)
		return YES;
	uint32_t px = *(uint32_t *)([mainImage bitmapData] + (h - 1 - y) * [mainImage bytesPerRow] + x * 4);
	return px == [self canvasPixel];
}


- (NSRect)contentBounds
{
	NSInteger w = [mainImage pixelsWide];
	NSInteger h = [mainImage pixelsHigh];
	NSInteger bpr = [mainImage bytesPerRow];
	unsigned char *data = [mainImage bitmapData];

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
