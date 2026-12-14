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


#import "SWTileCache.h"

#define kSWTileSize 256
// Past this many cached tiles, off-screen ones are dropped
#define kSWMaxCachedTiles 768

static NSNumber *SWTileKey(NSInteger tx, NSInteger ty)
{
	return [NSNumber numberWithUnsignedLongLong:((uint64_t)(uint32_t)tx << 32) | (uint32_t)ty];
}

static CGColorSpaceRef SWGenericRGBColorSpace(void)
{
	static CGColorSpaceRef space = NULL;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		space = CGColorSpaceCreateWithName(kCGColorSpaceGenericRGB);
	});
	return space;
}

static void SWReleaseTileBytes(void *info, const void *data, size_t size)
{
	free((void *)data);
}


@implementation SWTileCache

- (id)initSkippingBlankTiles:(BOOL)skip
{
	self = [super init];
	if (self)
	{
		tiles = [[NSMutableDictionary alloc] init];
		skipsBlankTiles = skip;
	}
	return self;
}


- (id)init
{
	return [self initSkippingBlankTiles:NO];
}


- (void)dealloc
{
	[tiles release];
	[super dealloc];
}


- (void)invalidateAll
{
	[tiles removeAllObjects];
	source = nil;
	sourceWidth = 0;
	sourceHeight = 0;
}


- (void)invalidateImageRect:(NSRect)rect
{
	if ([tiles count] == 0)
		return;
	if (!isfinite(rect.origin.x) || !isfinite(rect.origin.y) ||
		!isfinite(rect.size.width) || !isfinite(rect.size.height))
	{
		[self invalidateAll];
		return;
	}
	if (NSIsEmptyRect(rect) || sourceWidth <= 0 || sourceHeight <= 0)
		return;

	double minX = NSMinX(rect), minY = NSMinY(rect);
	double maxX = NSMaxX(rect), maxY = NSMaxY(rect);
	if (!isfinite(maxX) || !isfinite(maxY))
	{
		[self invalidateAll];
		return;
	}
	if (maxX <= 0.0 || maxY <= 0.0 || minX >= (double)sourceWidth || minY >= (double)sourceHeight)
		return;
	if (minX < 0.0) minX = 0.0;
	if (minY < 0.0) minY = 0.0;
	if (maxX > (double)sourceWidth) maxX = (double)sourceWidth;
	if (maxY > (double)sourceHeight) maxY = (double)sourceHeight;

	NSInteger maxTileX = (sourceWidth - 1) / kSWTileSize;
	NSInteger maxTileY = (sourceHeight - 1) / kSWTileSize;
	NSInteger tx0 = MAX(0, MIN(maxTileX, (NSInteger)floor(minX / kSWTileSize)));
	NSInteger tx1 = MAX(0, MIN(maxTileX, (NSInteger)ceil(maxX / kSWTileSize) - 1));
	NSInteger ty0 = MAX(0, MIN(maxTileY, (NSInteger)floor(minY / kSWTileSize)));
	NSInteger ty1 = MAX(0, MIN(maxTileY, (NSInteger)ceil(maxY / kSWTileSize) - 1));
	if (tx1 < tx0 || ty1 < ty0)
		return;

	uint64_t rangeCount = (uint64_t)(tx1 - tx0 + 1) * (uint64_t)(ty1 - ty0 + 1);
	if (rangeCount > [tiles count])
	{
		for (NSNumber *key in [tiles allKeys])
		{
			uint64_t k = [key unsignedLongLongValue];
			NSInteger tx = (NSInteger)(int32_t)(k >> 32);
			NSInteger ty = (NSInteger)(int32_t)(k & 0xFFFFFFFFu);
			if (tx >= tx0 && tx <= tx1 && ty >= ty0 && ty <= ty1)
				[tiles removeObjectForKey:key];
		}
	}
	else
	{
		for (NSInteger ty = ty0; ty <= ty1; ty++)
			for (NSInteger tx = tx0; tx <= tx1; tx++)
				[tiles removeObjectForKey:SWTileKey(tx, ty)];
	}
}


// Copy one tile's pixels out of the bitmap. Rows keep the bitmap's
// pre-flipped order, so the tile draws exactly like the whole bitmap would.
- (id)makeTileAtX:(NSInteger)tx y:(NSInteger)ty
{
	if (!source || tx < 0 || ty < 0)
		return nil;
	NSInteger x0 = tx * kSWTileSize, y0 = ty * kSWTileSize;
	NSInteger tw = MIN(kSWTileSize, sourceWidth - x0), th = MIN(kSWTileSize, sourceHeight - y0);
	if (tw <= 0 || th <= 0)
		return [NSNull null];

	NSInteger bpr = [source bytesPerRow];
	const unsigned char *src = [source bitmapData];
	if (!src || bpr <= 0)
		return nil;
	size_t rowBytes = (size_t)tw * 4;
	unsigned char *bytes = malloc(rowBytes * (size_t)th);
	if (!bytes)
		return nil;
	BOOL blank = YES;
	for (NSInteger i = 0; i < th; i++)
	{
		const unsigned char *row = src + (sourceHeight - y0 - th + i) * bpr + x0 * 4;
		memcpy(bytes + (size_t)i * rowBytes, row, rowBytes);
		if (blank && skipsBlankTiles)
			for (size_t x = 3; x < rowBytes; x += 4)
				if (row[x]) { blank = NO; break; }
	}
	if (skipsBlankTiles && blank)
	{
		free(bytes);
		return [NSNull null];
	}

	CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, bytes, rowBytes * (size_t)th, SWReleaseTileBytes);
	if (!provider)
	{
		free(bytes);
		return nil;
	}
	CGColorSpaceRef space = SWGenericRGBColorSpace();
	if (!space)
	{
		CGDataProviderRelease(provider);
		return nil;
	}
	CGBitmapInfo info = (CGBitmapInfo)(([source bitmapFormat] & NSBitmapFormatAlphaNonpremultiplied)
									   ? kCGImageAlphaLast : kCGImageAlphaPremultipliedLast);
	CGImageRef image = CGImageCreate((size_t)tw, (size_t)th, 8, 32, rowBytes, space, info, provider, NULL, false, kCGRenderingIntentDefault);
	CGDataProviderRelease(provider);
	if (!image)
		return nil;
	return [(id)image autorelease];
}


- (void)drawBitmap:(NSBitmapImageRep *)bitmap
		  atOrigin:(NSPoint)origin
		 worldRect:(NSRect)worldRect
		 inContext:(CGContextRef)ctx
{
	if (!bitmap || !ctx || [bitmap bitsPerPixel] != 32 || [bitmap isPlanar])
		return;
	if (!isfinite(origin.x) || !isfinite(origin.y) ||
		!isfinite(worldRect.origin.x) || !isfinite(worldRect.origin.y) ||
		!isfinite(worldRect.size.width) || !isfinite(worldRect.size.height))
		return;

	// A different (or regrown) bitmap: start over
	if (bitmap != source || [bitmap pixelsWide] != sourceWidth || [bitmap pixelsHigh] != sourceHeight)
	{
		[self invalidateAll];
		source = bitmap;
		sourceWidth = [bitmap pixelsWide];
		sourceHeight = [bitmap pixelsHigh];
	}
	if (sourceWidth <= 0 || sourceHeight <= 0)
		return;

	NSRect visible = NSIntersectionRect(NSOffsetRect(worldRect, -origin.x, -origin.y),
										NSMakeRect(0, 0, sourceWidth, sourceHeight));
	if (NSIsEmptyRect(visible))
		return;

	NSInteger maxTileX = (sourceWidth - 1) / kSWTileSize;
	NSInteger maxTileY = (sourceHeight - 1) / kSWTileSize;
	NSInteger tx0 = MAX(0, MIN(maxTileX, (NSInteger)floor(NSMinX(visible) / kSWTileSize)));
	NSInteger tx1 = MAX(0, MIN(maxTileX, (NSInteger)ceil(NSMaxX(visible) / kSWTileSize) - 1));
	NSInteger ty0 = MAX(0, MIN(maxTileY, (NSInteger)floor(NSMinY(visible) / kSWTileSize)));
	NSInteger ty1 = MAX(0, MIN(maxTileY, (NSInteger)ceil(NSMaxY(visible) / kSWTileSize) - 1));
	if (tx1 < tx0 || ty1 < ty0)
		return;

	// Tiles meet exactly on whole pixels; no antialiased seams between them
	CGContextSaveGState(ctx);
	CGContextSetShouldAntialias(ctx, false);
	for (NSInteger ty = ty0; ty <= ty1; ty++)
	{
		for (NSInteger tx = tx0; tx <= tx1; tx++)
		{
			NSNumber *key = SWTileKey(tx, ty);
			id tile = [tiles objectForKey:key];
			if (!tile)
			{
				tile = [self makeTileAtX:tx y:ty];
				if (!tile)
					continue;
				[tiles setObject:tile forKey:key];
			}
			if (tile == [NSNull null])
				continue;
			CGImageRef image = (CGImageRef)tile;
			CGRect r = CGRectMake(origin.x + tx * kSWTileSize, origin.y + ty * kSWTileSize,
								  CGImageGetWidth(image), CGImageGetHeight(image));
			CGContextDrawImage(ctx, r, image);
		}
	}
	CGContextRestoreGState(ctx);

	// Keep memory bounded when wandering around a big canvas
	NSUInteger visibleCount = (NSUInteger)(tx1 - tx0 + 1) * (NSUInteger)(ty1 - ty0 + 1);
	NSUInteger limit = MAX((NSUInteger)kSWMaxCachedTiles, visibleCount + 64);
	if ([tiles count] > limit)
	{
		for (NSNumber *key in [tiles allKeys])
		{
			uint64_t k = [key unsignedLongLongValue];
			NSInteger tx = (NSInteger)(int32_t)(k >> 32);
			NSInteger ty = (NSInteger)(int32_t)(k & 0xFFFFFFFFu);
			if (tx < tx0 || tx > tx1 || ty < ty0 || ty > ty1)
				[tiles removeObjectForKey:key];
		}
	}
}

@end
