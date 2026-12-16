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


#import "SWAppKitShims.h"
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>

NSString * const NSCalibratedRGBColorSpace = @"NSCalibratedRGBColorSpace";
NSString * const NSDeviceRGBColorSpace = @"NSDeviceRGBColorSpace";

static CGColorSpaceRef SWShimRGB(void)
{
	static CGColorSpaceRef space;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); });
	return space;
}


#pragma mark Geometry

@implementation NSValue (SWAppKitGeometry)
+ (NSValue *)valueWithRect:(NSRect)r	{ return [NSValue valueWithCGRect:r]; }
+ (NSValue *)valueWithPoint:(NSPoint)p	{ return [NSValue valueWithCGPoint:p]; }
+ (NSValue *)valueWithSize:(NSSize)s	{ return [NSValue valueWithCGSize:s]; }
- (NSRect)rectValue		{ return [self CGRectValue]; }
- (NSPoint)pointValue	{ return [self CGPointValue]; }
- (NSSize)sizeValue		{ return [self CGSizeValue]; }
@end


#pragma mark Colours

@implementation NSColorSpace
+ (NSColorSpace *)genericRGBColorSpace
{
	static NSColorSpace *s;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ s = [[NSColorSpace alloc] init]; });
	return s;
}
+ (NSColorSpace *)sRGBColorSpace		{ return [self genericRGBColorSpace]; }
+ (NSColorSpace *)deviceRGBColorSpace	{ return [self genericRGBColorSpace]; }
@end


@implementation UIColor (SWAppKit)

+ (UIColor *)colorWithCalibratedRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a
{
	return [UIColor colorWithRed:r green:g blue:b alpha:a];
}
+ (UIColor *)colorWithDeviceRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a
{
	return [UIColor colorWithRed:r green:g blue:b alpha:a];
}
+ (UIColor *)colorWithSRGBRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a
{
	return [UIColor colorWithRed:r green:g blue:b alpha:a];
}
+ (UIColor *)colorWithCalibratedWhite:(CGFloat)w alpha:(CGFloat)a
{
	return [UIColor colorWithRed:w green:w blue:w alpha:a];
}
+ (UIColor *)colorWithDeviceWhite:(CGFloat)w alpha:(CGFloat)a
{
	return [UIColor colorWithRed:w green:w blue:w alpha:a];
}
+ (UIColor *)controlAccentColor		{ return [UIColor systemBlueColor]; }
+ (UIColor *)gridColor				{ return [UIColor colorWithWhite:0.5 alpha:0.45]; }
+ (UIColor *)windowBackgroundColor	{ return [UIColor systemBackgroundColor]; }

static BOOL SWComponents(UIColor *c, CGFloat *r, CGFloat *g, CGFloat *b, CGFloat *a)
{
	CGFloat rr = 0, gg = 0, bb = 0, aa = 0;
	if (![c getRed:&rr green:&gg blue:&bb alpha:&aa])
	{
		// Anything else (a pattern, a P3 colour): matched to sRGB
		CGColorRef matched = CGColorCreateCopyByMatchingToColorSpace(SWShimRGB(), kCGRenderingIntentDefault, [c CGColor], NULL);
		if (!matched || CGColorGetNumberOfComponents(matched) < 4)
		{
			if (matched) CGColorRelease(matched);
			return NO;
		}
		const CGFloat *k = CGColorGetComponents(matched);
		rr = k[0]; gg = k[1]; bb = k[2]; aa = k[3];
		CGColorRelease(matched);
	}
	// Bitmaps hold 0...1; extended-range colours are clamped to it
	if (r) *r = MAX(0, MIN(1, rr));
	if (g) *g = MAX(0, MIN(1, gg));
	if (b) *b = MAX(0, MIN(1, bb));
	if (a) *a = MAX(0, MIN(1, aa));
	return YES;
}

- (UIColor *)colorUsingColorSpace:(NSColorSpace *)space
{
	CGFloat r, g, b, a;
	if (!SWComponents(self, &r, &g, &b, &a))
		return nil;
	return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

- (UIColor *)colorUsingColorSpaceName:(NSString *)name
{
	return [self colorUsingColorSpace:nil];
}

- (UIColor *)blendedColorWithFraction:(CGFloat)f ofColor:(UIColor *)other
{
	CGFloat r1, g1, b1, a1, r2, g2, b2, a2;
	if (!SWComponents(self, &r1, &g1, &b1, &a1) || !SWComponents(other, &r2, &g2, &b2, &a2))
		return nil;
	f = MAX(0, MIN(1, f));
	return [UIColor colorWithRed:r1 + (r2 - r1) * f green:g1 + (g2 - g1) * f blue:b1 + (b2 - b1) * f alpha:a1 + (a2 - a1) * f];
}

- (CGFloat)redComponent		{ CGFloat v = 0; SWComponents(self, &v, NULL, NULL, NULL); return v; }
- (CGFloat)greenComponent	{ CGFloat v = 0; SWComponents(self, NULL, &v, NULL, NULL); return v; }
- (CGFloat)blueComponent	{ CGFloat v = 0; SWComponents(self, NULL, NULL, &v, NULL); return v; }
- (CGFloat)alphaComponent	{ CGFloat v = 0; SWComponents(self, NULL, NULL, NULL, &v); return v; }

@end


#pragma mark Bitmaps

@implementation NSBitmapImageRep
{
	BOOL ownsBitmap;
}

@synthesize size;

- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes
							  pixelsWide:(NSInteger)width
							  pixelsHigh:(NSInteger)height
						   bitsPerSample:(NSInteger)bps
						 samplesPerPixel:(NSInteger)spp
								hasAlpha:(BOOL)alpha
								isPlanar:(BOOL)isPlanar
						  colorSpaceName:(NSString *)colorSpaceName
							 bytesPerRow:(NSInteger)rBytes
							bitsPerPixel:(NSInteger)pBits
{
	// Only the layout the canvas uses: 8-bit RGBA, interleaved
	if (width <= 0 || height <= 0 || width > 32768 || height > 32768 || bps != 8 || spp != 4 || !alpha || isPlanar
		|| (pBits != 0 && pBits != 32))
	{
		[self release];
		return nil;
	}
	if ((self = [super init]))
	{
		pixelsWide = width;
		pixelsHigh = height;
		bytesPerRow = rBytes > 0 ? rBytes : width * 4;
		size = NSMakeSize(width, height);
		if (planes && planes[0])
			bitmap = planes[0];
		else
		{
			bitmap = calloc((size_t)bytesPerRow, (size_t)height);
			ownsBitmap = YES;
			if (!bitmap)
			{
				[self release];
				return nil;
			}
		}
	}
	return self;
}

- (instancetype)initWithCGImage:(CGImageRef)image
{
	if (!image)
	{
		[self release];
		return nil;
	}
	self = [self initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)CGImageGetWidth(image) pixelsHigh:(NSInteger)CGImageGetHeight(image)
							bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
							  bytesPerRow:0 bitsPerPixel:32];
	if (self)
	{
		CGContextRef ctx = CGBitmapContextCreate(bitmap, (size_t)pixelsWide, (size_t)pixelsHigh, 8, (size_t)bytesPerRow,
												 SWShimRGB(), (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
		if (!ctx)
		{
			[self release];
			return nil;
		}
		CGContextSetBlendMode(ctx, kCGBlendModeCopy);
		CGContextDrawImage(ctx, CGRectMake(0, 0, pixelsWide, pixelsHigh), image);
		CGContextRelease(ctx);
	}
	return self;
}

- (instancetype)initWithData:(NSData *)data
{
	if (![data length])
	{
		[self release];
		return nil;
	}
	CGImageSourceRef source = CGImageSourceCreateWithData((CFDataRef)data, NULL);
	CGImageRef image = (source && CGImageSourceGetCount(source) > 0) ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
	if (source)
		CFRelease(source);
	if (!image)
	{
		[self release];
		return nil;
	}
	self = [self initWithCGImage:image];
	CGImageRelease(image);
	return self;
}

+ (instancetype)imageRepWithData:(NSData *)data
{
	return [[[self alloc] initWithData:data] autorelease];
}

+ (instancetype)imageRepWithPasteboard:(id)pasteboard
{
	NSData *data = [pasteboard dataForType:NSPasteboardTypePNG];
	if (!data)
		data = [pasteboard dataForType:NSPasteboardTypeTIFF];
	return data ? [self imageRepWithData:data] : nil;
}

- (void)dealloc
{
	if (ownsBitmap)
		free(bitmap);
	[super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
	NSBitmapImageRep *copy = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:pixelsWide pixelsHigh:pixelsHigh
																   bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
																  colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:bytesPerRow
																	bitsPerPixel:32];
	if (copy)
	{
		memcpy([copy bitmapData], bitmap, (size_t)bytesPerRow * (size_t)pixelsHigh);
		[copy setSize:size];
	}
	return copy;
}

- (unsigned char *)bitmapData	{ return bitmap; }
- (NSInteger)pixelsWide			{ return pixelsWide; }
- (NSInteger)pixelsHigh			{ return pixelsHigh; }
- (NSInteger)bytesPerRow		{ return bytesPerRow; }
- (NSInteger)bitsPerPixel		{ return 32; }
- (NSInteger)samplesPerPixel	{ return 4; }
- (NSInteger)bitsPerSample		{ return 8; }
- (BOOL)isPlanar				{ return NO; }
- (BOOL)hasAlpha				{ return YES; }
- (NSBitmapFormat)bitmapFormat	{ return 0; }
- (NSString *)colorSpaceName	{ return NSCalibratedRGBColorSpace; }

- (CGImageRef)CGImage
{
	CFDataRef bytes = CFDataCreate(NULL, bitmap, (CFIndex)(bytesPerRow * pixelsHigh));
	if (!bytes)
		return NULL;
	CGDataProviderRef provider = CGDataProviderCreateWithCFData(bytes);
	CFRelease(bytes);
	if (!provider)
		return NULL;
	CGImageRef image = CGImageCreate((size_t)pixelsWide, (size_t)pixelsHigh, 8, 32, (size_t)bytesPerRow, SWShimRGB(),
									 (CGBitmapInfo)kCGImageAlphaPremultipliedLast, provider, NULL, false,
									 kCGRenderingIntentDefault);
	CGDataProviderRelease(provider);
	return image ? (CGImageRef)CFAutorelease(image) : NULL;
}

- (NSData *)representationUsingType:(NSBitmapImageFileType)type properties:(NSDictionary *)properties
{
	CGImageRef image = [self CGImage];
	if (!image)
		return nil;
	CFStringRef uti = type == NSBitmapImageFileTypeTIFF ? CFSTR("public.tiff")
		: type == NSBitmapImageFileTypeJPEG ? CFSTR("public.jpeg") : CFSTR("public.png");
	NSMutableData *out = [NSMutableData data];
	CGImageDestinationRef dest = CGImageDestinationCreateWithData((CFMutableDataRef)out, uti, 1, NULL);
	if (!dest)
		return nil;
	CGImageDestinationAddImage(dest, image, NULL);
	BOOL ok = CGImageDestinationFinalize(dest);
	CFRelease(dest);
	return ok ? out : nil;
}

- (NSData *)TIFFRepresentation
{
	return [self representationUsingType:NSBitmapImageFileTypeTIFF properties:@{}];
}

- (UIColor *)colorAtX:(NSInteger)x y:(NSInteger)y
{
	if (x < 0 || y < 0 || x >= pixelsWide || y >= pixelsHigh)
		return nil;
	unsigned char *p = bitmap + y * bytesPerRow + x * 4;
	CGFloat a = p[3] / 255.0;
	if (a <= 0)
		return [UIColor colorWithRed:0 green:0 blue:0 alpha:0];
	return [UIColor colorWithRed:MIN(1, p[0] / 255.0 / a) green:MIN(1, p[1] / 255.0 / a) blue:MIN(1, p[2] / 255.0 / a) alpha:a];
}

- (void)setColor:(UIColor *)color atX:(NSInteger)x y:(NSInteger)y
{
	if (x < 0 || y < 0 || x >= pixelsWide || y >= pixelsHigh)
		return;
	CGFloat r, g, b, a;
	if (!SWComponents(color, &r, &g, &b, &a))
		return;
	unsigned char *p = bitmap + y * bytesPerRow + x * 4;
	p[0] = (unsigned char)lround(r * a * 255);
	p[1] = (unsigned char)lround(g * a * 255);
	p[2] = (unsigned char)lround(b * a * 255);
	p[3] = (unsigned char)lround(a * 255);
}

- (BOOL)drawInRect:(NSRect)dst fromRect:(NSRect)src operation:(NSUInteger)op fraction:(CGFloat)alpha
	respectFlipped:(BOOL)respect hints:(NSDictionary *)hints
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	CGImageRef image = [self CGImage];
	if (!ctx || !image)
		return NO;
	CGImageRef part = NULL;
	if (!NSIsEmptyRect(src))
	{
		// AppKit's rectangle counts from the bottom; CG's from the top
		CGRect cg = CGRectMake(NSMinX(src), pixelsHigh - NSMaxY(src), NSWidth(src), NSHeight(src));
		part = CGImageCreateWithImageInRect(image, cg);
	}
	CGContextSaveGState(ctx);
	CGContextSetBlendMode(ctx, SWBlendModeForCompositing((NSCompositingOperation)op));
	CGContextSetAlpha(ctx, alpha);
	CGContextDrawImage(ctx, dst, part ? part : image);
	CGContextRestoreGState(ctx);
	if (part)
		CGImageRelease(part);
	return YES;
}

- (BOOL)drawInRect:(NSRect)rect
{
	return [self drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:NO hints:nil];
}

- (BOOL)drawAtPoint:(NSPoint)point
{
	return [self drawInRect:NSMakeRect(point.x, point.y, size.width, size.height)];
}

@end


#pragma mark Graphics contexts

CGBlendMode SWBlendModeForCompositing(NSCompositingOperation op)
{
	switch (op)
	{
		case NSCompositingOperationClear:			return kCGBlendModeClear;
		case NSCompositingOperationCopy:			return kCGBlendModeCopy;
		case NSCompositingOperationSourceIn:		return kCGBlendModeSourceIn;
		case NSCompositingOperationSourceOut:		return kCGBlendModeSourceOut;
		case NSCompositingOperationSourceAtop:		return kCGBlendModeSourceAtop;
		case NSCompositingOperationDestinationOver:	return kCGBlendModeDestinationOver;
		case NSCompositingOperationDestinationIn:	return kCGBlendModeDestinationIn;
		case NSCompositingOperationDestinationOut:	return kCGBlendModeDestinationOut;
		case NSCompositingOperationDestinationAtop:	return kCGBlendModeDestinationAtop;
		case NSCompositingOperationXOR:				return kCGBlendModeXOR;
		default:									return kCGBlendModeNormal;
	}
}


// The current context stack. Each saveGraphicsState pushes an entry that
// remembers which context's state it saved; setCurrentContext changes the top
// one. UIKit's own stack mirrors it, so UIKit drawing goes to the same place.
@interface SWShimContextEntry : NSObject
{
@public
	NSGraphicsContext *current;
	NSGraphicsContext *saved;
}
@end
@implementation SWShimContextEntry
- (void)dealloc
{
	[current release];
	[saved release];
	[super dealloc];
}
@end

static NSMutableArray *SWShimContextStack(void)
{
	NSMutableDictionary *tls = [[NSThread currentThread] threadDictionary];
	NSMutableArray *stack = [tls objectForKey:@"SWShimContextStack"];
	if (!stack)
	{
		stack = [NSMutableArray array];
		[tls setObject:stack forKey:@"SWShimContextStack"];
	}
	return stack;
}


@implementation NSGraphicsContext

@synthesize CGContext = context;
@synthesize flipped;
@synthesize compositingOperation = _compositingOperation;
@synthesize shouldAntialias = _shouldAntialias;
@synthesize imageInterpolation = _imageInterpolation;

+ (NSGraphicsContext *)graphicsContextWithBitmapImageRep:(NSBitmapImageRep *)rep
{
	if (![rep bitmapData])
		return nil;
	CGContextRef ctx = CGBitmapContextCreate([rep bitmapData], (size_t)[rep pixelsWide], (size_t)[rep pixelsHigh], 8,
											 (size_t)[rep bytesPerRow], SWShimRGB(),
											 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
	if (!ctx)
		return nil;
	NSGraphicsContext *g = [[[NSGraphicsContext alloc] init] autorelease];
	g->context = ctx;
	g->bitmapRep = [rep retain];
	g->_compositingOperation = NSCompositingOperationSourceOver;
	g->_shouldAntialias = YES;
	return g;
}

+ (NSGraphicsContext *)graphicsContextWithCGContext:(CGContextRef)ctx flipped:(BOOL)isFlipped
{
	NSGraphicsContext *g = [[[NSGraphicsContext alloc] init] autorelease];
	g->context = ctx ? CGContextRetain(ctx) : NULL;
	g->flipped = isFlipped;
	g->_compositingOperation = NSCompositingOperationSourceOver;
	g->_shouldAntialias = YES;
	return g;
}

- (void)dealloc
{
	if (context)
		CGContextRelease(context);
	[bitmapRep release];
	[super dealloc];
}

+ (NSGraphicsContext *)currentContext
{
	SWShimContextEntry *top = [SWShimContextStack() lastObject];
	if (top && top->current)
		return top->current;
	// Inside a view's drawRect: UIKit's context
	CGContextRef ctx = UIGraphicsGetCurrentContext();
	return ctx ? [self graphicsContextWithCGContext:ctx flipped:YES] : nil;
}

+ (void)saveGraphicsState
{
	NSGraphicsContext *cur = [self currentContext];
	SWShimContextEntry *entry = [[[SWShimContextEntry alloc] init] autorelease];
	entry->current = [cur retain];
	entry->saved = [cur retain];
	if ([cur CGContext])
	{
		CGContextSaveGState([cur CGContext]);
		UIGraphicsPushContext([cur CGContext]);
	}
	[SWShimContextStack() addObject:entry];
}

+ (void)setCurrentContext:(NSGraphicsContext *)ctx
{
	NSMutableArray *stack = SWShimContextStack();
	SWShimContextEntry *top = [stack lastObject];
	if (!top)
	{
		// Set without a save: it stays until the next restore
		top = [[[SWShimContextEntry alloc] init] autorelease];
		[stack addObject:top];
	}
	else if ([top->current CGContext])
		UIGraphicsPopContext();
	[ctx retain];
	[top->current release];
	top->current = ctx;
	if ([ctx CGContext])
		UIGraphicsPushContext([ctx CGContext]);
}

+ (void)restoreGraphicsState
{
	NSMutableArray *stack = SWShimContextStack();
	SWShimContextEntry *top = [[[stack lastObject] retain] autorelease];
	if (!top)
		return;
	[stack removeLastObject];
	if ([top->current CGContext])
		UIGraphicsPopContext();
	if ([top->saved CGContext])
		CGContextRestoreGState([top->saved CGContext]);
}

- (void)saveGraphicsState		{ if (context) CGContextSaveGState(context); }
- (void)restoreGraphicsState	{ if (context) CGContextRestoreGState(context); }
- (CGContextRef)graphicsPort	{ return context; }
- (void)flushGraphics			{ if (context) CGContextFlush(context); }

- (void)setCompositingOperation:(NSCompositingOperation)op
{
	_compositingOperation = op;
	if (context)
		CGContextSetBlendMode(context, SWBlendModeForCompositing(op));
}

- (void)setShouldAntialias:(BOOL)aa
{
	_shouldAntialias = aa;
	if (context)
		CGContextSetShouldAntialias(context, aa);
}

- (void)setImageInterpolation:(NSImageInterpolation)q
{
	_imageInterpolation = q;
	if (!context)
		return;
	CGInterpolationQuality cg = kCGInterpolationDefault;
	switch (q)
	{
		case NSImageInterpolationNone:		cg = kCGInterpolationNone; break;
		case NSImageInterpolationLow:		cg = kCGInterpolationLow; break;
		case NSImageInterpolationMedium:	cg = kCGInterpolationMedium; break;
		case NSImageInterpolationHigh:		cg = kCGInterpolationHigh; break;
		default:							break;
	}
	CGContextSetInterpolationQuality(context, cg);
}

@end


void NSRectFillUsingOperation(NSRect rect, NSCompositingOperation op)
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (!ctx)
		return;
	CGContextSaveGState(ctx);
	CGContextSetBlendMode(ctx, SWBlendModeForCompositing(op));
	CGContextFillRect(ctx, rect);
	CGContextRestoreGState(ctx);
}

// AppKit's NSRectFill copies, rather than composites
void NSRectFill(NSRect rect)
{
	NSRectFillUsingOperation(rect, NSCompositingOperationCopy);
}

void NSRectClip(NSRect rect)
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (ctx)
		CGContextClipToRect(ctx, rect);
}

void NSFrameRectWithWidth(NSRect rect, CGFloat width)
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (!ctx || NSIsEmptyRect(rect))
		return;
	// Inside the rectangle, as AppKit draws it
	CGFloat w = MIN(width, MIN(NSWidth(rect), NSHeight(rect)) / 2);
	CGContextFillRect(ctx, NSMakeRect(NSMinX(rect), NSMinY(rect), NSWidth(rect), w));
	CGContextFillRect(ctx, NSMakeRect(NSMinX(rect), NSMaxY(rect) - w, NSWidth(rect), w));
	CGContextFillRect(ctx, NSMakeRect(NSMinX(rect), NSMinY(rect) + w, w, NSHeight(rect) - 2 * w));
	CGContextFillRect(ctx, NSMakeRect(NSMaxX(rect) - w, NSMinY(rect) + w, w, NSHeight(rect) - 2 * w));
}

void NSFrameRect(NSRect rect)
{
	NSFrameRectWithWidth(rect, 1);
}

void NSBeep(void)
{
	if (![NSThread isMainThread])
		return;
	UINotificationFeedbackGenerator *haptic = [[UINotificationFeedbackGenerator alloc] init];
	[haptic notificationOccurred:UINotificationFeedbackTypeWarning];
	[haptic release];
}


#pragma mark Paths

@implementation UIBezierPath (SWAppKit)

+ (UIBezierPath *)bezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)x yRadius:(CGFloat)y
{
	return [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:MIN(x, y)];
}

+ (void)fillRect:(NSRect)rect
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (ctx)
		CGContextFillRect(ctx, rect);
}

+ (void)strokeRect:(NSRect)rect
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (!ctx)
		return;
	CGContextSaveGState(ctx);
	CGContextSetLineWidth(ctx, 1);
	CGContextStrokeRect(ctx, rect);
	CGContextRestoreGState(ctx);
}

+ (void)clipRect:(NSRect)rect
{
	NSRectClip(rect);
}

+ (void)strokeLineFromPoint:(NSPoint)a toPoint:(NSPoint)b
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (!ctx)
		return;
	CGContextSaveGState(ctx);
	CGContextSetLineWidth(ctx, 1);
	CGContextMoveToPoint(ctx, a.x, a.y);
	CGContextAddLineToPoint(ctx, b.x, b.y);
	CGContextStrokePath(ctx);
	CGContextRestoreGState(ctx);
}

- (void)lineToPoint:(NSPoint)p
{
	if ([self isEmpty])
		[self moveToPoint:p];
	else
		[self addLineToPoint:p];
}

- (void)curveToPoint:(NSPoint)p controlPoint1:(NSPoint)c1 controlPoint2:(NSPoint)c2
{
	if ([self isEmpty])
		[self moveToPoint:p];
	else
		[self addCurveToPoint:p controlPoint1:c1 controlPoint2:c2];
}

- (void)relativeLineToPoint:(NSPoint)p
{
	NSPoint c = [self currentPoint];
	[self lineToPoint:NSMakePoint(c.x + p.x, c.y + p.y)];
}

- (void)relativeMoveToPoint:(NSPoint)p
{
	NSPoint c = [self currentPoint];
	[self moveToPoint:NSMakePoint(c.x + p.x, c.y + p.y)];
}

- (void)appendBezierPath:(UIBezierPath *)path
{
	if (path)
		[self appendPath:path];
}

- (void)appendBezierPathWithRect:(NSRect)rect
{
	[self appendPath:[UIBezierPath bezierPathWithRect:rect]];
}

- (void)appendBezierPathWithOvalInRect:(NSRect)rect
{
	[self appendPath:[UIBezierPath bezierPathWithOvalInRect:rect]];
}

- (void)appendBezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)x yRadius:(CGFloat)y
{
	[self appendPath:[UIBezierPath bezierPathWithRoundedRect:rect xRadius:x yRadius:y]];
}

- (void)setWindingRule:(NSWindingRule)rule
{
	[self setUsesEvenOddFillRule:rule == NSWindingRuleEvenOdd];
}

- (NSWindingRule)windingRule
{
	return [self usesEvenOddFillRule] ? NSWindingRuleEvenOdd : NSWindingRuleNonZero;
}

- (void)transformUsingAffineTransform:(NSAffineTransform *)t
{
	if (t)
		[self applyTransform:[t CGAffineTransform]];
}

- (NSRect)controlPointBounds
{
	return CGPathGetBoundingBox([self CGPath]);
}

static CGLineCap sDefaultCap = kCGLineCapButt;
static CGLineJoin sDefaultJoin = kCGLineJoinMiter;
static BOOL sDefaultEvenOdd = NO;
static CGFloat sDefaultWidth = 1.0;

+ (void)setDefaultLineCapStyle:(NSLineCapStyle)style	{ sDefaultCap = style; }
+ (void)setDefaultLineJoinStyle:(NSLineJoinStyle)style	{ sDefaultJoin = style; }
+ (void)setDefaultWindingRule:(NSWindingRule)rule		{ sDefaultEvenOdd = rule == NSWindingRuleEvenOdd; }
+ (void)setDefaultLineWidth:(CGFloat)width				{ sDefaultWidth = width; }

// Every new path starts with the defaults, as an NSBezierPath does
- (instancetype)sw_init
{
	self = [self sw_init];
	if (self)
	{
		[self setLineCapStyle:sDefaultCap];
		[self setLineJoinStyle:sDefaultJoin];
		[self setUsesEvenOddFillRule:sDefaultEvenOdd];
		[self setLineWidth:sDefaultWidth];
	}
	return self;
}

+ (void)load
{
	Method a = class_getInstanceMethod(self, @selector(init));
	Method b = class_getInstanceMethod(self, @selector(sw_init));
	if (a && b)
		method_exchangeImplementations(a, b);
}

@end


@implementation NSAffineTransform

+ (NSAffineTransform *)transform
{
	NSAffineTransform *x = [[[NSAffineTransform alloc] init] autorelease];
	x->t = CGAffineTransformIdentity;
	return x;
}

- (instancetype)init
{
	if ((self = [super init]))
		t = CGAffineTransformIdentity;
	return self;
}

- (id)copyWithZone:(NSZone *)zone
{
	NSAffineTransform *x = [[NSAffineTransform alloc] init];
	x->t = t;
	return x;
}

- (CGAffineTransform)CGAffineTransform			{ return t; }
- (void)setCGAffineTransform:(CGAffineTransform)x	{ t = x; }
- (void)translateXBy:(CGFloat)x yBy:(CGFloat)y	{ t = CGAffineTransformTranslate(t, x, y); }
- (void)scaleBy:(CGFloat)s						{ t = CGAffineTransformScale(t, s, s); }
- (void)scaleXBy:(CGFloat)x yBy:(CGFloat)y		{ t = CGAffineTransformScale(t, x, y); }
- (void)rotateByDegrees:(CGFloat)d				{ t = CGAffineTransformRotate(t, d * M_PI / 180.0); }
- (void)rotateByRadians:(CGFloat)r				{ t = CGAffineTransformRotate(t, r); }
- (void)appendTransform:(NSAffineTransform *)o	{ if (o) t = CGAffineTransformConcat(t, o->t); }
- (void)invert									{ t = CGAffineTransformInvert(t); }
- (NSPoint)transformPoint:(NSPoint)p			{ return CGPointApplyAffineTransform(p, t); }
- (NSSize)transformSize:(NSSize)s				{ return CGSizeApplyAffineTransform(s, t); }

- (void)concat
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (ctx)
		CGContextConcatCTM(ctx, t);
}

// Only ever used on a fresh context, where it's the same as concat
- (void)set
{
	[self concat];
}

@end


#pragma mark Images, cursors, gradients

@implementation NSImage

+ (NSImage *)imageNamed:(NSString *)name
{
	UIImage *ui = [UIImage imageNamed:name];
	if (![ui CGImage])
		return nil;
	return [[[NSImage alloc] initWithCGImage:[ui CGImage] size:[ui size]] autorelease];
}

+ (NSImage *)imageWithSize:(NSSize)aSize flipped:(BOOL)isFlipped drawingHandler:(BOOL (^)(NSRect))block
{
	NSImage *image = [[[NSImage alloc] initWithSize:aSize] autorelease];
	image->handler = [block copy];
	image->handlerFlipped = isFlipped;
	return image;
}

- (instancetype)initWithSize:(NSSize)aSize
{
	if ((self = [super init]))
		size = aSize;
	return self;
}

- (instancetype)initWithCGImage:(CGImageRef)image size:(NSSize)aSize
{
	if ((self = [super init]))
	{
		size = aSize;
		cgImage = image ? CGImageRetain(image) : NULL;
	}
	return self;
}

- (void)dealloc
{
	if (cgImage)
		CGImageRelease(cgImage);
	if (focusContext)
		CGContextRelease(focusContext);
	[handler release];
	[super dealloc];
}

@synthesize size;

static const CGFloat kSWImageScale = 2.0;

- (CGContextRef)newContextCopyingCurrent CF_RETURNS_RETAINED
{
	size_t w = (size_t)ceil(MAX(1, size.width) * kSWImageScale), h = (size_t)ceil(MAX(1, size.height) * kSWImageScale);
	CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, SWShimRGB(), (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
	if (!ctx)
		return NULL;
	if (cgImage)
		CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cgImage);
	CGContextScaleCTM(ctx, kSWImageScale, kSWImageScale);
	return ctx;
}

// Drawing into it: y up, as an AppKit image is
- (void)lockFocus
{
	if (focusContext)
		return;
	focusContext = [self newContextCopyingCurrent];
	if (!focusContext)
		return;
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:focusContext flipped:NO]];
}

- (void)unlockFocus
{
	if (!focusContext)
		return;
	[NSGraphicsContext restoreGraphicsState];
	CGImageRef made = CGBitmapContextCreateImage(focusContext);
	CGContextRelease(focusContext);
	focusContext = NULL;
	if (made)
	{
		if (cgImage)
			CGImageRelease(cgImage);
		cgImage = made;
	}
}

- (CGImageRef)renderedImage
{
	if (cgImage || !handler)
		return cgImage;
	CGContextRef ctx = [self newContextCopyingCurrent];
	if (!ctx)
		return NULL;
	if (handlerFlipped)
	{
		CGContextTranslateCTM(ctx, 0, size.height);
		CGContextScaleCTM(ctx, 1, -1);
	}
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:handlerFlipped]];
	handler(NSMakeRect(0, 0, size.width, size.height));
	[NSGraphicsContext restoreGraphicsState];
	cgImage = CGBitmapContextCreateImage(ctx);
	CGContextRelease(ctx);
	return cgImage;
}

- (CGImageRef)CGImageForProposedRect:(NSRect *)rect context:(NSGraphicsContext *)ctx hints:(NSDictionary *)hints
{
	return [self renderedImage];
}

- (UIImage *)UIImageWithScale:(CGFloat)scale
{
	CGImageRef image = [self renderedImage];
	if (!image)
		return nil;
	CGFloat s = CGImageGetWidth(image) / MAX(1, size.width);
	return [UIImage imageWithCGImage:image scale:s orientation:UIImageOrientationUp];
}

- (void)drawInRect:(NSRect)dst fromRect:(NSRect)src operation:(NSCompositingOperation)op fraction:(CGFloat)alpha
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	CGImageRef image = [self renderedImage];
	if (!ctx || !image)
		return;
	CGImageRef part = NULL;
	if (!NSIsEmptyRect(src))
	{
		CGFloat k = CGImageGetWidth(image) / MAX(1, size.width);
		part = CGImageCreateWithImageInRect(image, CGRectMake(NSMinX(src) * k, (size.height - NSMaxY(src)) * k,
															  NSWidth(src) * k, NSHeight(src) * k));
	}
	CGContextSaveGState(ctx);
	CGContextSetBlendMode(ctx, SWBlendModeForCompositing(op));
	CGContextSetAlpha(ctx, alpha);
	CGContextDrawImage(ctx, dst, part ? part : image);
	CGContextRestoreGState(ctx);
	if (part)
		CGImageRelease(part);
}

- (void)drawAtPoint:(NSPoint)p fromRect:(NSRect)src operation:(NSCompositingOperation)op fraction:(CGFloat)alpha
{
	NSSize s = NSIsEmptyRect(src) ? size : src.size;
	[self drawInRect:NSMakeRect(p.x, p.y, s.width, s.height) fromRect:src operation:op fraction:alpha];
}

- (void)drawInRect:(NSRect)dst
{
	[self drawInRect:dst fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
}

@end


@implementation NSCursor
+ (NSCursor *)sharedNothing
{
	static NSCursor *c;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ c = [[NSCursor alloc] init]; });
	return c;
}
+ (NSCursor *)arrowCursor			{ return [self sharedNothing]; }
+ (NSCursor *)crosshairCursor		{ return [self sharedNothing]; }
+ (NSCursor *)IBeamCursor			{ return [self sharedNothing]; }
+ (NSCursor *)pointingHandCursor	{ return [self sharedNothing]; }
+ (NSCursor *)openHandCursor		{ return [self sharedNothing]; }
+ (NSCursor *)closedHandCursor		{ return [self sharedNothing]; }
- (instancetype)initWithImage:(NSImage *)image hotSpot:(NSPoint)hotSpot { return [super init]; }
- (void)set {}
@end


@implementation NSGradient

- (instancetype)initWithStartingColor:(UIColor *)start endingColor:(UIColor *)end
{
	if ((self = [super init]))
	{
		CGFloat a[4] = {0}, b[4] = {0};
		SWComponents(start, &a[0], &a[1], &a[2], &a[3]);
		SWComponents(end, &b[0], &b[1], &b[2], &b[3]);
		CGFloat components[8] = { a[0], a[1], a[2], a[3], b[0], b[1], b[2], b[3] };
		CGFloat locations[2] = { 0, 1 };
		gradient = CGGradientCreateWithColorComponents(SWShimRGB(), components, locations, 2);
		if (!gradient)
		{
			[self release];
			return nil;
		}
	}
	return self;
}

- (void)dealloc
{
	CGGradientRelease(gradient);
	[super dealloc];
}

- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (!ctx || NSIsEmptyRect(rect))
		return;
	// From one side of the rectangle to the other, along the angle
	CGFloat rad = angle * M_PI / 180.0, dx = cos(rad), dy = sin(rad);
	CGFloat half = (fabs(dx) * NSWidth(rect) + fabs(dy) * NSHeight(rect)) / 2;
	CGPoint c = CGPointMake(NSMidX(rect), NSMidY(rect));
	CGContextSaveGState(ctx);
	CGContextClipToRect(ctx, rect);
	CGContextDrawLinearGradient(ctx, gradient, CGPointMake(c.x - dx * half, c.y - dy * half),
								CGPointMake(c.x + dx * half, c.y + dy * half),
								kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
	CGContextRestoreGState(ctx);
}

- (void)drawInBezierPath:(UIBezierPath *)path angle:(CGFloat)angle
{
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	if (!ctx || !path)
		return;
	CGContextSaveGState(ctx);
	CGContextAddPath(ctx, [path CGPath]);
	if ([path usesEvenOddFillRule])
		CGContextEOClip(ctx);
	else
		CGContextClip(ctx);
	[self drawInRect:[path bounds] angle:angle];
	CGContextRestoreGState(ctx);
}

@end


#pragma mark Text

@implementation NSAttributedString (SWAppKit)
- (NSRect)boundingRectWithSize:(NSSize)aSize options:(NSStringDrawingOptions)options
{
	return [self boundingRectWithSize:aSize options:options context:nil];
}
@end


#pragma mark Views, windows, the pasteboard

@implementation UIWindow (SWAppKit)
- (CGFloat)backingScaleFactor
{
	CGFloat s = [[self traitCollection] displayScale];
	return s > 0 ? s : 2.0;
}
// The screen you're on: a board covers the boards list, so it's the
// full-screen controller on top (not a sheet or popover over it)
- (UIView *)contentView
{
	UIViewController *vc = [self rootViewController];
	for (UIViewController *next = [vc presentedViewController]; next; next = [next presentedViewController])
	{
		UIModalPresentationStyle style = [next modalPresentationStyle];
		if ([next isBeingDismissed] || (style != UIModalPresentationFullScreen && style != UIModalPresentationOverFullScreen))
			break;
		vc = next;
	}
	UIView *root = [vc view];
	return root ? root : self;
}
@end

@implementation NSWorkspace
+ (NSWorkspace *)sharedWorkspace
{
	static NSWorkspace *w;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ w = [[NSWorkspace alloc] init]; });
	return w;
}
- (BOOL)openURL:(NSURL *)url
{
	if (!url)
		return NO;
	[[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
	return YES;
}
@end

NSPasteboardType const NSPasteboardTypeTIFF = @"public.tiff";
NSPasteboardType const NSPasteboardTypePNG = @"public.png";

@implementation NSPasteboard
{
	NSMutableDictionary *item;		// what's being put on it, all as one item
}

+ (NSPasteboard *)generalPasteboard
{
	static NSPasteboard *pb;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ pb = [[NSPasteboard alloc] init]; });
	return pb;
}

- (void)dealloc
{
	[item release];
	[super dealloc];
}

- (NSInteger)clearContents
{
	[item release];
	item = [[NSMutableDictionary alloc] init];
	[[UIPasteboard generalPasteboard] setItems:@[]];
	return [[UIPasteboard generalPasteboard] changeCount];
}

- (NSInteger)declareTypes:(NSArray *)types owner:(id)owner
{
	return [self clearContents];
}

- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)type
{
	if (!data || !type)
		return NO;
	if (!item)
		item = [[NSMutableDictionary alloc] init];
	[item setObject:data forKey:type];
	// Pictures go out as PNG too, which is what other apps on iOS read
	if ([type isEqualToString:NSPasteboardTypeTIFF] && ![item objectForKey:NSPasteboardTypePNG])
	{
		UIImage *image = [UIImage imageWithData:data];
		NSData *png = image ? UIImagePNGRepresentation(image) : nil;
		if (png)
			[item setObject:png forKey:NSPasteboardTypePNG];
	}
	[[UIPasteboard generalPasteboard] setItems:@[item]];
	return YES;
}

- (NSData *)dataForType:(NSPasteboardType)type
{
	UIPasteboard *pb = [UIPasteboard generalPasteboard];
	NSData *data = [pb dataForPasteboardType:type];
	if (!data && ([type isEqualToString:NSPasteboardTypePNG] || [type isEqualToString:NSPasteboardTypeTIFF]) && [pb hasImages])
	{
		UIImage *image = [pb image];
		data = image ? UIImagePNGRepresentation(image) : nil;
	}
	return data;
}

- (NSPasteboardType)availableTypeFromArray:(NSArray *)types
{
	UIPasteboard *pb = [UIPasteboard generalPasteboard];
	for (NSString *t in types)
	{
		if ([pb containsPasteboardTypes:@[t]])
			return t;
		if (([t isEqualToString:NSPasteboardTypePNG] || [t isEqualToString:NSPasteboardTypeTIFF]) && [pb hasImages])
			return t;
	}
	return nil;
}

- (NSArray *)types
{
	return [[UIPasteboard generalPasteboard] pasteboardTypes];
}

@end


#pragma mark Documents

@implementation SWDocumentBase

- (instancetype)init
{
	NSString *name = [NSString stringWithFormat:@"Untitled-%@.compartment", [[NSUUID UUID] UUIDString]];
	return [self initWithFileURL:[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]]];
}

- (NSString *)displayName
{
	// A board that isn't saved yet has no localized name, but its file's name is already chosen
	NSString *name = [self localizedName];
	if (![name length] && ![[[[self fileURL] path] stringByDeletingLastPathComponent] isEqualToString:
							[NSTemporaryDirectory() stringByStandardizingPath]])
		name = [[[self fileURL] lastPathComponent] stringByDeletingPathExtension];
	return [name length] ? name : NSLocalizedString(@"Untitled", nil);
}

- (void)close
{
	[self closeWithCompletionHandler:nil];
}

- (BOOL)isDocumentEdited
{
	return [self hasUnsavedChanges];
}

- (void)presentError:(NSError *)error
{
	NSLog(@"Compartmentalize: %@", error);
}

- (NSData *)dataOfType:(NSString *)typeName error:(NSError **)outError
{
	return nil;
}

- (BOOL)readFromData:(NSData *)data ofType:(NSString *)typeName error:(NSError **)outError
{
	return NO;
}

- (id)contentsForType:(NSString *)typeName error:(NSError **)outError
{
	NSData *data = [self dataOfType:typeName error:outError];
	if (!data && outError && !*outError)
		*outError = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
	return data;
}

- (BOOL)loadFromContents:(id)contents ofType:(NSString *)typeName error:(NSError **)outError
{
	if (![contents isKindOfClass:[NSData class]])
	{
		if (outError)
			*outError = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
		return NO;
	}
	return [self readFromData:contents ofType:typeName error:outError];
}

@end
