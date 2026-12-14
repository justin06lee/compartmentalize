/**
 * Paintbrush
 * Copyright (C) 2007-2019  Michael Schreiber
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


#import "SWSelectionBuilder.h"
#import <stdint.h>
#import <stdlib.h>
#import <string.h>

typedef struct {
	int32_t left;
	int32_t right;
	int32_t y;
} SWSpan;

static void MaskDataProviderReleaseDataCallback(void *info, const void *data, size_t size)
{
	free((void *)data);
}

static inline BOOL SWPixelMatches(const uint8_t *px, const uint8_t picked[4], unsigned int tol)
{
	if (px[3] == 0 && picked[3] == 0) {
		return YES;
	}
	if (tol == 0) {
		return (px[0] == picked[0] &&
				px[1] == picked[1] &&
				px[2] == picked[2] &&
				px[3] == picked[3]);
	}
	for (int c = 0; c < 4; c++) {
		int diff = (int)px[c] - (int)picked[c];
		if (diff < 0) {
			diff = -diff;
		}
		if ((unsigned int)diff > tol) {
			return NO;
		}
	}
	return YES;
}

static BOOL SWPushSpan(SWSpan **stackPtr, size_t *countPtr, size_t *capPtr,
					   int32_t left, int32_t right, int32_t y)
{
	if (*countPtr >= *capPtr) {
		if (*capPtr > SIZE_MAX / 2 / sizeof(SWSpan)) {
			return NO;
		}
		size_t newCap = (*capPtr) * 2;
		SWSpan *grown = (SWSpan *)realloc(*stackPtr, newCap * sizeof(SWSpan));
		if (!grown) {
			return NO;
		}
		*stackPtr = grown;
		*capPtr = newCap;
	}
	SWSpan *slot = &(*stackPtr)[(*countPtr)++];
	slot->left = left;
	slot->right = right;
	slot->y = y;
	return YES;
}

@implementation SWSelectionBuilder

@synthesize touchedBorder = mTouchedBorder;

- (id)initWithBitmapImageRep:(NSBitmapImageRep *)imageRep point:(NSPoint)point tolerance:(CGFloat)tolerance
{
	self = [super init];
	if (!self) {
		return nil;
	}

	if (!imageRep ||
		[imageRep isPlanar] ||
		[imageRep bitsPerSample] != 8 ||
		[imageRep samplesPerPixel] != 4) {
		[self release];
		return nil;
	}

	const unsigned char *bmpData = [imageRep bitmapData];
	NSInteger pw = [imageRep pixelsWide];
	NSInteger ph = [imageRep pixelsHigh];
	NSInteger bpr = [imageRep bytesPerRow];
	if (!bmpData || pw <= 0 || ph <= 0 || pw > INT32_MAX || ph > INT32_MAX || bpr < pw * 4) {
		[self release];
		return nil;
	}

	NSInteger ix = (NSInteger)floor(point.x);
	NSInteger iy = (NSInteger)floor(point.y);
	if (ix < 0 || ix >= pw || iy < 0 || iy >= ph) {
		[self release];
		return nil;
	}

	size_t w = (size_t)pw;
	size_t h = (size_t)ph;
	if (w > SIZE_MAX - 15) {
		[self release];
		return nil;
	}
	size_t maskRowBytes = (w + 15) & ~(size_t)15;
	if (h > SIZE_MAX / maskRowBytes || h > SIZE_MAX / w) {
		[self release];
		return nil;
	}

	unsigned char *maskData = (unsigned char *)malloc(h * maskRowBytes);
	if (!maskData) {
		[self release];
		return nil;
	}
	memset(maskData, 0xFF, h * maskRowBytes);

	mImageRep = [imageRep retain];
	mBitmapData = bmpData;
	mWidth = w;
	mHeight = h;
	mBytesPerRow = (size_t)bpr;
	mMaskData = maskData;
	mMaskRowBytes = maskRowBytes;

	// Image coordinates have y=0 at bottom; bitmap memory row 0 is at top.
	mStartX = ix;
	mStartY = ph - 1 - iy;

	const uint8_t *seedPx = mBitmapData + ((size_t)mStartY * mBytesPerRow) + ((size_t)mStartX * 4);
	mPickedPixel[0] = seedPx[0];
	mPickedPixel[1] = seedPx[1];
	mPickedPixel[2] = seedPx[2];
	mPickedPixel[3] = seedPx[3];

	CGFloat clampedTol = tolerance;
	if (clampedTol < 0.0) clampedTol = 0.0;
	if (clampedTol > 1.0) clampedTol = 1.0;
	mTolerance = (unsigned int)lround(clampedTol * 255.0);
	mTouchedBorder = NO;

	return self;
}

- (void)dealloc
{
	free(mMaskData);
	mMaskData = NULL;
	[mImageRep release];
	mImageRep = nil;
	[super dealloc];
}

- (BOOL)runScanlineFill
{
	const int32_t w = (int32_t)mWidth;
	const int32_t h = (int32_t)mHeight;
	const size_t bpr = mBytesPerRow;
	const size_t maskBpr = mMaskRowBytes;
	const uint8_t *bmp = mBitmapData;
	uint8_t *mask = mMaskData;
	const uint8_t *picked = mPickedPixel;
	const unsigned int tol = mTolerance;

	size_t stackCap = 4096;
	size_t stackCount = 0;
	SWSpan *stack = (SWSpan *)malloc(stackCap * sizeof(SWSpan));
	if (!stack) {
		return NO;
	}

	// Expand initial seed span
	int32_t sy = (int32_t)mStartY;
	int32_t sx = (int32_t)mStartX;
	const uint8_t *seedBmpRow = bmp + (size_t)sy * bpr;
	uint8_t *seedMaskRow = mask + (size_t)sy * maskBpr;

	int32_t left = sx;
	while (left > 0 && seedMaskRow[left - 1] != 0x00 &&
		   SWPixelMatches(seedBmpRow + (size_t)(left - 1) * 4, picked, tol)) {
		left--;
	}
	int32_t right = sx;
	while (right + 1 < w && seedMaskRow[right + 1] != 0x00 &&
		   SWPixelMatches(seedBmpRow + (size_t)(right + 1) * 4, picked, tol)) {
		right++;
	}
	memset(seedMaskRow + left, 0x00, (size_t)(right - left + 1));
	if (left == 0 || right == w - 1 || sy == 0 || sy == h - 1) {
		mTouchedBorder = YES;
	}

	if (!SWPushSpan(&stack, &stackCount, &stackCap, left, right, sy)) {
		free(stack);
		return NO;
	}

	while (stackCount > 0) {
		SWSpan span = stack[--stackCount];
		const int32_t neighbors[2] = { span.y - 1, span.y + 1 };

		for (int n = 0; n < 2; n++) {
			int32_t ny = neighbors[n];
			if (ny < 0 || ny >= h) {
				continue;
			}
			const uint8_t *bmpRow = bmp + (size_t)ny * bpr;
			uint8_t *maskRow = mask + (size_t)ny * maskBpr;

			int32_t x = span.left;
			while (x <= span.right) {
				if (maskRow[x] == 0x00 || !SWPixelMatches(bmpRow + (size_t)x * 4, picked, tol)) {
					x++;
					continue;
				}
				int32_t l = x;
				while (l > 0 && maskRow[l - 1] != 0x00 &&
					   SWPixelMatches(bmpRow + (size_t)(l - 1) * 4, picked, tol)) {
					l--;
				}
				int32_t r = x;
				while (r + 1 < w && maskRow[r + 1] != 0x00 &&
					   SWPixelMatches(bmpRow + (size_t)(r + 1) * 4, picked, tol)) {
					r++;
				}
				memset(maskRow + l, 0x00, (size_t)(r - l + 1));
				if (l == 0 || r == w - 1 || ny == 0 || ny == h - 1) {
					mTouchedBorder = YES;
				}
				if (!SWPushSpan(&stack, &stackCount, &stackCap, l, r, ny)) {
					free(stack);
					return NO;
				}
				x = r + 1;
			}
		}
	}

	free(stack);
	return YES;
}

- (CGImageRef)createMask
{
	if (!mMaskData) {
		return NULL;
	}
	if (![self runScanlineFill]) {
		return NULL;
	}

	CGDataProviderRef provider = CGDataProviderCreateWithData(NULL,
															  mMaskData,
															  mMaskRowBytes * mHeight,
															  &MaskDataProviderReleaseDataCallback);
	if (!provider) {
		return NULL;
	}
	// Ownership of mMaskData is now transferred to provider's release callback.
	mMaskData = NULL;

	CGImageRef mask = CGImageMaskCreate(mWidth, mHeight, 8, 8, mMaskRowBytes, provider, NULL, false);
	CGDataProviderRelease(provider);
	return mask;
}

@end
