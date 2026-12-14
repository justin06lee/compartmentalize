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


#import "SWImageTools.h"


@implementation SWImageTools

+ (void)clearImage:(NSBitmapImageRep *)image
{
	if (!image)
		return;
	if (![image isPlanar])
	{
		unsigned char *data = [image bitmapData];
		NSInteger bpr = [image bytesPerRow];
		NSInteger h = [image pixelsHigh];
		if (data && bpr > 0 && h > 0)
		{
			memset(data, 0, (size_t)bpr * (size_t)h);
			return;
		}
	}
	NSRect rect = NSMakeRect(0, 0, [image pixelsWide], [image pixelsHigh]);
	[SWImageTools clearImage:image inRect:rect];
}


+ (void)clearImage:(NSBitmapImageRep *)image inRect:(NSRect)rect
{
	if (!image)
		return;
	SWLockFocus(image);
	[[NSColor clearColor] setFill];
	NSRectFillUsingOperation(rect, NSCompositeCopy);
	SWUnlockFocus(image);
}


// Just calls the bigger one with a zeroed-out origin
+ (void)drawToImage:(NSBitmapImageRep *)dest
		  fromImage:(NSBitmapImageRep *)src
	withComposition:(BOOL)shouldCompositeOver
{
	[SWImageTools drawToImage:dest
					fromImage:src
					  atPoint:NSZeroPoint
			  withComposition:shouldCompositeOver];
}


+ (void)drawToImage:(NSBitmapImageRep *)dest
		  fromImage:(NSBitmapImageRep *)src
			atPoint:(NSPoint)point
	withComposition:(BOOL)shouldCompositeOver
{
	if (!dest || !src)
		return;
	NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:dest];
	CGImageRef cgSrc = [src CGImage];
	if (!ctx || !cgSrc)
		return;

	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:ctx];
	if (shouldCompositeOver)
		[ctx setCompositingOperation:NSCompositeSourceOver];
	else
		[ctx setCompositingOperation:NSCompositeCopy];
	CGContextDrawImage([ctx CGContext],
					   CGRectMake(point.x, point.y, [src pixelsWide], [src pixelsHigh]), cgSrc);
	[NSGraphicsContext restoreGraphicsState];
}


+ (void)flipImageVertical:(NSBitmapImageRep *)bitmap
{
	if (!bitmap || [bitmap isPlanar])
		return;
	NSInteger h = [bitmap pixelsHigh];
	NSInteger bpr = [bitmap bytesPerRow];
	unsigned char *data = [bitmap bitmapData];
	if (h <= 1 || bpr <= 0 || !data)
		return;

	unsigned char *tmp = malloc((size_t)bpr);
	if (!tmp)
		return;
	for (NSInteger top = 0, bot = h - 1; top < bot; top++, bot--)
	{
		unsigned char *rowTop = data + top * bpr;
		unsigned char *rowBot = data + bot * bpr;
		memcpy(tmp, rowTop, (size_t)bpr);
		memcpy(rowTop, rowBot, (size_t)bpr);
		memcpy(rowBot, tmp, (size_t)bpr);
	}
	free(tmp);
}


+ (void)initImageRep:(NSBitmapImageRep **)imageRep withSize:(NSSize)size
{
	if (!imageRep)
		return;
	*imageRep = nil;
	if (!isfinite(size.width) || !isfinite(size.height) ||
		size.width < 1.0 || size.height < 1.0 ||
		size.width > 16384.0 || size.height > 16384.0)
		return;

	NSInteger w = (NSInteger)size.width;
	NSInteger h = (NSInteger)size.height;
	if (w <= 0 || h <= 0 || w > 16384 || h > 16384)
		return;

	*imageRep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
														pixelsWide:w
														pixelsHigh:h
													 bitsPerSample:8
												   samplesPerPixel:4
														  hasAlpha:YES
														  isPlanar:NO
													colorSpaceName:NSCalibratedRGBColorSpace
													   bytesPerRow:0
													  bitsPerPixel:32];
	if (*imageRep)
	{
		unsigned char *data = [*imageRep bitmapData];
		NSInteger bpr = [*imageRep bytesPerRow];
		if (data && bpr > 0)
			memset(data, 0, (size_t)bpr * (size_t)h);
	}
}


+ (BOOL)color:(NSColor *)c1 isEqualToColor:(NSColor *)c2
{
	if (c1 == c2)
		return YES;
	if (!c1 || !c2)
		return NO;
	NSColor *rgb1 = [c1 colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	NSColor *rgb2 = [c2 colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (!rgb1 || !rgb2)
		return NO;

	CGFloat r1 = 0, g1 = 0, b1 = 0, a1 = 0;
	CGFloat r2 = 0, g2 = 0, b2 = 0, a2 = 0;
	[rgb1 getRed:&r1 green:&g1 blue:&b1 alpha:&a1];
	[rgb2 getRed:&r2 green:&g2 blue:&b2 alpha:&a2];

	return ((NSInteger)round(255.0 * r1) == (NSInteger)round(255.0 * r2)) &&
		   ((NSInteger)round(255.0 * g1) == (NSInteger)round(255.0 * g2)) &&
		   ((NSInteger)round(255.0 * b1) == (NSInteger)round(255.0 * b2)) &&
		   ((NSInteger)round(255.0 * a1) == (NSInteger)round(255.0 * a2));
}


// Strips an image of all the pixels of a certain color
+ (void)stripImage:(NSBitmapImageRep *)imageRep ofColor:(NSColor *)color
{
	if (!imageRep || !color || [imageRep isPlanar] ||
		[imageRep bitsPerSample] != 8 || [imageRep samplesPerPixel] != 4)
		return;
	unsigned char *bitmapData = [imageRep bitmapData];
	if (!bitmapData)
		return;

	NSColor *convertedColor = [color colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (!convertedColor)
		return;

	CGFloat colorRed = 0, colorGreen = 0, colorBlue = 0, colorAlpha = 0;
	[convertedColor getRed:&colorRed green:&colorGreen blue:&colorBlue alpha:&colorAlpha];

	BOOL premultiplied = !([imageRep bitmapFormat] & NSBitmapFormatAlphaNonpremultiplied);
	CGFloat scale = premultiplied ? (colorAlpha * 255.0) : 255.0;
	NSInteger r = MAX(0, MIN(255, (NSInteger)round(colorRed * scale)));
	NSInteger g = MAX(0, MIN(255, (NSInteger)round(colorGreen * scale)));
	NSInteger b = MAX(0, MIN(255, (NSInteger)round(colorBlue * scale)));
	NSInteger a = MAX(0, MIN(255, (NSInteger)round(colorAlpha * 255.0)));

	NSInteger w = [imageRep pixelsWide];
	NSInteger h = [imageRep pixelsHigh];
	NSInteger bpr = [imageRep bytesPerRow];
	if (w <= 0 || h <= 0 || bpr <= 0)
		return;

	for (NSInteger row = 0; row < h; row++, bitmapData += bpr)
	{
		unsigned char *p = bitmapData;
		for (NSInteger col = 0; col < w; col++, p += 4)
		{
			if ((p[3] == 0 && a == 0) ||
				(p[0] == r && p[1] == g && p[2] == b && p[3] == a))
			{
				p[0] = 0;
				p[1] = 0;
				p[2] = 0;
				p[3] = 0;
			}
		}
	}
}


+ (BOOL)pasteboardHasImage:(NSPasteboard *)pb
{
	if (!pb)
		return NO;
	NSArray *types = [NSArray arrayWithObjects:NSPasteboardTypePNG, NSPasteboardTypeTIFF, NSPICTPboardType, nil];
	return [pb availableTypeFromArray:types] != nil;
}


// Used by Paste to retrieve an image from the pasteboard
+ (NSData *)readImageFromPasteboard:(NSPasteboard *)pb
{
	if (!pb)
		return nil;
	NSArray *types = [NSArray arrayWithObjects:NSPasteboardTypePNG, NSPasteboardTypeTIFF, NSPICTPboardType, nil];
	for (NSString *type in types)
	{
		if ([pb availableTypeFromArray:[NSArray arrayWithObject:type]])
		{
			NSData *data = [pb dataForType:type];
			if (data)
				return data;
		}
	}
	return nil;
}


void SWLockFocus(NSBitmapImageRep *rep)
{
	if (!rep)
		return;
	[NSGraphicsContext saveGraphicsState];
	NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
	if (ctx)
		[NSGraphicsContext setCurrentContext:ctx];
}


void SWUnlockFocus(NSBitmapImageRep *rep)
{
	if (!rep)
		return;
	[NSGraphicsContext restoreGraphicsState];
}


@end
