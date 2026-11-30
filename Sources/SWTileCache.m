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
	return [NSNumber numberWithLongLong:((long long)tx << 32) | (long long)(uint32_t)ty];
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
}


- (void)invalidateImageRect:(NSRect)rect
{
	if (NSIsEmptyRect(rect) || [tiles count] == 0)
		return;
	if (NSMinX(rect) > 1e12 || NSMinY(rect) > 1e12 || NSWidth(rect) > 1e12 || NSHeight(rect) > 1e12)
	{
		[self invalidateAll];
		return;
	}
	NSInteger tx0 = (NSInteger)floor(NSMinX(rect) / kSWTileSize), tx1 = (NSInteger)floor((NSMaxX(rect) - 1) / kSWTileSize);
	NSInteger ty0 = (NSInteger)floor(NSMinY(rect) / kSWTileSize), ty1 = (NSInteger)floor((NSMaxY(rect) - 1) / kSWTileSize);
	for (NSInteger ty = ty0; ty <= ty1; ty++)
		for (NSInteger tx = tx0; tx <= tx1; tx++)
			[tiles removeObjectForKey:SWTileKey(tx, ty)];
}


// Copy one tile's pixels out of the bitmap. Rows keep the bitmap's
// pre-flipped order, so the tile draws exactly like the whole bitmap would.
- (id)makeTileAtX:(NSInteger)tx y:(NSInteger)ty
{
	NSInteger x0 = tx * kSWTileSize, y0 = ty * kSWTileSize;
	NSInteger tw = MIN(kSWTileSize, sourceWidth - x0), th = MIN(kSWTileSize, sourceHeight - y0);
	if (tw <= 0 || th <= 0)
		return [NSNull null];
	
	NSInteger bpr = [source bytesPerRow];
	const unsigned char *src = [source bitmapData];
	size_t rowBytes = tw * 4;
	unsigned char *bytes = malloc(rowBytes * th);
	BOOL blank = YES;
	for (NSInteger i = 0; i < th; i++)
	{
		const unsigned char *row = src + (sourceHeight - y0 - th + i) * bpr + x0 * 4;
		memcpy(bytes + i * rowBytes, row, rowBytes);
		if (blank && skipsBlankTiles)
			for (NSInteger x = 3; x < (NSInteger)rowBytes; x += 4)
				if (row[x]) { blank = NO; break; }
	}
	if (skipsBlankTiles && blank)
	{
		free(bytes);
		return [NSNull null];
	}
	
	CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, bytes, rowBytes * th, SWReleaseTileBytes);
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceGenericRGB);
	CGBitmapInfo info = (CGBitmapInfo)(([source bitmapFormat] & NSBitmapFormatAlphaNonpremultiplied)
									   ? kCGImageAlphaLast : kCGImageAlphaPremultipliedLast);
	CGImageRef image = CGImageCreate(tw, th, 8, 32, rowBytes, space, info, provider, NULL, false, kCGRenderingIntentDefault);
	CGColorSpaceRelease(space);
	CGDataProviderRelease(provider);
	return [(id)image autorelease];
}


- (void)drawBitmap:(NSBitmapImageRep *)bitmap
		  atOrigin:(NSPoint)origin
		 worldRect:(NSRect)worldRect
		 inContext:(CGContextRef)ctx
{
	if (!bitmap || [bitmap bitsPerPixel] != 32 || [bitmap isPlanar])
		return;
	
	// A different (or regrown) bitmap: start over
	if (bitmap != source || [bitmap pixelsWide] != sourceWidth || [bitmap pixelsHigh] != sourceHeight)
	{
		[self invalidateAll];
		source = bitmap;
		sourceWidth = [bitmap pixelsWide];
		sourceHeight = [bitmap pixelsHigh];
	}
	
	NSRect visible = NSIntersectionRect(NSOffsetRect(worldRect, -origin.x, -origin.y),
										NSMakeRect(0, 0, sourceWidth, sourceHeight));
	if (NSIsEmptyRect(visible))
		return;
	
	NSInteger tx0 = (NSInteger)floor(NSMinX(visible) / kSWTileSize), tx1 = (NSInteger)floor((NSMaxX(visible) - 1) / kSWTileSize);
	NSInteger ty0 = (NSInteger)floor(NSMinY(visible) / kSWTileSize), ty1 = (NSInteger)floor((NSMaxY(visible) - 1) / kSWTileSize);
	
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
	if ([tiles count] > kSWMaxCachedTiles)
	{
		for (NSNumber *key in [tiles allKeys])
		{
			long long k = [key longLongValue];
			NSInteger tx = (NSInteger)(k >> 32), ty = (NSInteger)(int32_t)(k & 0xFFFFFFFF);
			if (tx < tx0 || tx > tx1 || ty < ty0 || ty > ty1)
				[tiles removeObjectForKey:key];
		}
	}
}

@end
