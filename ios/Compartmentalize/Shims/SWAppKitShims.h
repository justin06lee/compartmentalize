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


// Just enough of AppKit, on iOS, for the canvas code the Mac app shares with
// this one: geometry, bitmaps (laid out exactly as AppKit lays them out: 8-bit
// RGBA, premultiplied, rows top first, so pixels match the Mac's byte for
// byte), graphics contexts over them, colours, paths, and a few drawing
// helpers. Everything here does what the AppKit original does for the ways
// the shared code uses it, and no more.

#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark Geometry

typedef CGPoint NSPoint;
typedef CGSize NSSize;
typedef CGRect NSRect;
typedef NSPoint *NSPointPointer;
typedef NSRect *NSRectPointer;

#define NSZeroPoint CGPointZero
#define NSZeroSize CGSizeZero
#define NSZeroRect CGRectZero

static inline NSPoint NSMakePoint(CGFloat x, CGFloat y) { return CGPointMake(x, y); }
static inline NSSize NSMakeSize(CGFloat w, CGFloat h) { return CGSizeMake(w, h); }
static inline NSRect NSMakeRect(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return CGRectMake(x, y, w, h); }
static inline CGFloat NSMinX(NSRect r) { return r.origin.x; }
static inline CGFloat NSMinY(NSRect r) { return r.origin.y; }
static inline CGFloat NSMaxX(NSRect r) { return r.origin.x + r.size.width; }
static inline CGFloat NSMaxY(NSRect r) { return r.origin.y + r.size.height; }
static inline CGFloat NSMidX(NSRect r) { return r.origin.x + r.size.width / 2; }
static inline CGFloat NSMidY(NSRect r) { return r.origin.y + r.size.height / 2; }
static inline CGFloat NSWidth(NSRect r) { return r.size.width; }
static inline CGFloat NSHeight(NSRect r) { return r.size.height; }
static inline BOOL NSIsEmptyRect(NSRect r) { return !(r.size.width > 0 && r.size.height > 0); }
static inline BOOL NSPointInRect(NSPoint p, NSRect r)
{
	return p.x >= NSMinX(r) && p.y >= NSMinY(r) && p.x < NSMaxX(r) && p.y < NSMaxY(r);
}
static inline NSRect NSInsetRect(NSRect r, CGFloat dx, CGFloat dy)
{
	return NSMakeRect(r.origin.x + dx, r.origin.y + dy, r.size.width - 2 * dx, r.size.height - 2 * dy);
}
static inline NSRect NSOffsetRect(NSRect r, CGFloat dx, CGFloat dy)
{
	return NSMakeRect(r.origin.x + dx, r.origin.y + dy, r.size.width, r.size.height);
}
static inline NSRect NSUnionRect(NSRect a, NSRect b)
{
	if (NSIsEmptyRect(a)) return NSIsEmptyRect(b) ? NSZeroRect : b;
	if (NSIsEmptyRect(b)) return a;
	CGFloat x = MIN(NSMinX(a), NSMinX(b)), y = MIN(NSMinY(a), NSMinY(b));
	return NSMakeRect(x, y, MAX(NSMaxX(a), NSMaxX(b)) - x, MAX(NSMaxY(a), NSMaxY(b)) - y);
}
static inline NSRect NSIntersectionRect(NSRect a, NSRect b)
{
	CGFloat x = MAX(NSMinX(a), NSMinX(b)), y = MAX(NSMinY(a), NSMinY(b));
	CGFloat mx = MIN(NSMaxX(a), NSMaxX(b)), my = MIN(NSMaxY(a), NSMaxY(b));
	if (mx <= x || my <= y) return NSZeroRect;
	return NSMakeRect(x, y, mx - x, my - y);
}
static inline BOOL NSIntersectsRect(NSRect a, NSRect b)
{
	return !NSIsEmptyRect(a) && !NSIsEmptyRect(b) && NSMinX(a) < NSMaxX(b) && NSMinX(b) < NSMaxX(a)
		&& NSMinY(a) < NSMaxY(b) && NSMinY(b) < NSMaxY(a);
}
static inline BOOL NSContainsRect(NSRect a, NSRect b)
{
	return !NSIsEmptyRect(b) && NSMinX(a) <= NSMinX(b) && NSMinY(a) <= NSMinY(b)
		&& NSMaxX(a) >= NSMaxX(b) && NSMaxY(a) >= NSMaxY(b);
}
static inline NSRect NSIntegralRect(NSRect r)
{
	if (NSIsEmptyRect(r)) return NSZeroRect;
	CGFloat x = floor(NSMinX(r)), y = floor(NSMinY(r));
	return NSMakeRect(x, y, ceil(NSMaxX(r)) - x, ceil(NSMaxY(r)) - y);
}
static inline BOOL NSEqualRects(NSRect a, NSRect b) { return CGRectEqualToRect(a, b); }
static inline BOOL NSEqualPoints(NSPoint a, NSPoint b) { return CGPointEqualToPoint(a, b); }
static inline BOOL NSEqualSizes(NSSize a, NSSize b) { return CGSizeEqualToSize(a, b); }
static inline CGRect NSRectToCGRect(NSRect r) { return r; }
static inline NSRect NSRectFromCGRect(CGRect r) { return r; }
static inline CGPoint NSPointToCGPoint(NSPoint p) { return p; }
static inline NSPoint NSPointFromCGPoint(CGPoint p) { return p; }
static inline CGSize NSSizeToCGSize(NSSize s) { return s; }
static inline NSSize NSSizeFromCGSize(CGSize s) { return s; }
static inline NSString *NSStringFromRect(NSRect r) { return NSStringFromCGRect(r); }
static inline NSString *NSStringFromPoint(NSPoint p) { return NSStringFromCGPoint(p); }
static inline NSString *NSStringFromSize(NSSize s) { return NSStringFromCGSize(s); }
static inline NSRect NSRectFromString(NSString *s) { return CGRectFromString(s); }
static inline NSPoint NSPointFromString(NSString *s) { return CGPointFromString(s); }

@interface NSValue (SWAppKitGeometry)
+ (NSValue *)valueWithRect:(NSRect)r;
+ (NSValue *)valueWithPoint:(NSPoint)p;
+ (NSValue *)valueWithSize:(NSSize)s;
- (NSRect)rectValue;
- (NSPoint)pointValue;
- (NSSize)sizeValue;
@end


#pragma mark Colours

@compatibility_alias NSColor UIColor;

// Colour spaces are named, never inspected: every colour here is sRGB
@interface NSColorSpace : NSObject
+ (NSColorSpace *)genericRGBColorSpace;
+ (NSColorSpace *)sRGBColorSpace;
+ (NSColorSpace *)deviceRGBColorSpace;
@end

extern NSString * const NSCalibratedRGBColorSpace;
extern NSString * const NSDeviceRGBColorSpace;

@interface UIColor (SWAppKit)
+ (UIColor *)colorWithCalibratedRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a;
+ (UIColor *)colorWithDeviceRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a;
+ (UIColor *)colorWithSRGBRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a;
+ (UIColor *)colorWithCalibratedWhite:(CGFloat)w alpha:(CGFloat)a;
+ (UIColor *)colorWithDeviceWhite:(CGFloat)w alpha:(CGFloat)a;
+ (UIColor *)controlAccentColor;
+ (UIColor *)gridColor;
+ (UIColor *)windowBackgroundColor;
- (nullable UIColor *)colorUsingColorSpace:(nullable NSColorSpace *)space;		// sRGB components, or nil
- (nullable UIColor *)colorUsingColorSpaceName:(nullable NSString *)name;
- (nullable UIColor *)blendedColorWithFraction:(CGFloat)fraction ofColor:(UIColor *)color;
- (CGFloat)redComponent;
- (CGFloat)greenComponent;
- (CGFloat)blueComponent;
- (CGFloat)alphaComponent;
@end


#pragma mark Bitmaps

typedef NS_ENUM(NSUInteger, NSBitmapImageFileType) {
	NSBitmapImageFileTypeTIFF = 0,
	NSBitmapImageFileTypeBMP = 1,
	NSBitmapImageFileTypeGIF = 2,
	NSBitmapImageFileTypeJPEG = 3,
	NSBitmapImageFileTypePNG = 4,
};
#define NSPNGFileType NSBitmapImageFileTypePNG
#define NSTIFFFileType NSBitmapImageFileTypeTIFF
#define NSJPEGFileType NSBitmapImageFileTypeJPEG

typedef NS_OPTIONS(NSUInteger, NSBitmapFormat) {
	NSBitmapFormatAlphaFirst = 1 << 0,
	NSBitmapFormatAlphaNonpremultiplied = 1 << 1,
};

typedef NSString *NSBitmapImageRepPropertyKey;

// A bitmap in AppKit's layout: 8 bits per sample, RGBA, premultiplied, the
// top row first in memory. Images read from files are converted to it.
@interface NSBitmapImageRep : NSObject <NSCopying>
{
	unsigned char *bitmap;
	NSInteger pixelsWide, pixelsHigh, bytesPerRow;
	NSSize size;
}
- (nullable instancetype)initWithBitmapDataPlanes:(unsigned char *_Nullable *_Nullable)planes
									  pixelsWide:(NSInteger)width
									  pixelsHigh:(NSInteger)height
								   bitsPerSample:(NSInteger)bps
								 samplesPerPixel:(NSInteger)spp
										hasAlpha:(BOOL)alpha
										isPlanar:(BOOL)isPlanar
								  colorSpaceName:(nullable NSString *)colorSpaceName
									 bytesPerRow:(NSInteger)rBytes
									bitsPerPixel:(NSInteger)pBits;
- (nullable instancetype)initWithCGImage:(CGImageRef)image;
- (nullable instancetype)initWithData:(NSData *)data;
+ (nullable instancetype)imageRepWithData:(NSData *)data;
+ (nullable instancetype)imageRepWithPasteboard:(id)pasteboard;	// an NSPasteboard

- (unsigned char *)bitmapData;
- (NSInteger)pixelsWide;
- (NSInteger)pixelsHigh;
- (NSInteger)bytesPerRow;
- (NSInteger)bitsPerPixel;
- (NSInteger)samplesPerPixel;
- (NSInteger)bitsPerSample;
- (BOOL)isPlanar;
- (BOOL)hasAlpha;
- (NSBitmapFormat)bitmapFormat;
- (NSString *)colorSpaceName;
@property (nonatomic) NSSize size;

// A snapshot of the pixels as they are now
- (nullable CGImageRef)CGImage CF_RETURNS_NOT_RETAINED;
- (nullable NSData *)representationUsingType:(NSBitmapImageFileType)type properties:(NSDictionary *)properties;
- (nullable NSData *)TIFFRepresentation;
- (nullable UIColor *)colorAtX:(NSInteger)x y:(NSInteger)y;
- (void)setColor:(UIColor *)color atX:(NSInteger)x y:(NSInteger)y;

// Drawing it into the current context, as NSImageRep does
- (BOOL)drawAtPoint:(NSPoint)point;
- (BOOL)drawInRect:(NSRect)rect;
- (BOOL)drawInRect:(NSRect)dst fromRect:(NSRect)src operation:(NSUInteger)op fraction:(CGFloat)alpha
	respectFlipped:(BOOL)respect hints:(nullable NSDictionary *)hints;
@end


// Every image rep here is a bitmap
@compatibility_alias NSImageRep NSBitmapImageRep;


#pragma mark Graphics contexts

typedef NS_ENUM(NSUInteger, NSCompositingOperation) {
	NSCompositingOperationClear = 0,
	NSCompositingOperationCopy = 1,
	NSCompositingOperationSourceOver = 2,
	NSCompositingOperationSourceIn = 3,
	NSCompositingOperationSourceOut = 4,
	NSCompositingOperationSourceAtop = 5,
	NSCompositingOperationDestinationOver = 6,
	NSCompositingOperationDestinationIn = 7,
	NSCompositingOperationDestinationOut = 8,
	NSCompositingOperationDestinationAtop = 9,
	NSCompositingOperationXOR = 10,
};
#define NSCompositeClear NSCompositingOperationClear
#define NSCompositeCopy NSCompositingOperationCopy
#define NSCompositeSourceOver NSCompositingOperationSourceOver
#define NSCompositeSourceIn NSCompositingOperationSourceIn
#define NSCompositeSourceOut NSCompositingOperationSourceOut
#define NSCompositeSourceAtop NSCompositingOperationSourceAtop
#define NSCompositeDestinationOver NSCompositingOperationDestinationOver
#define NSCompositeDestinationIn NSCompositingOperationDestinationIn
#define NSCompositeDestinationOut NSCompositingOperationDestinationOut
#define NSCompositeDestinationAtop NSCompositingOperationDestinationAtop
#define NSCompositeXOR NSCompositingOperationXOR

typedef NS_ENUM(NSUInteger, NSImageInterpolation) {
	NSImageInterpolationDefault = 0,
	NSImageInterpolationNone = 1,
	NSImageInterpolationLow = 2,
	NSImageInterpolationMedium = 4,
	NSImageInterpolationHigh = 3,
};

CGBlendMode SWBlendModeForCompositing(NSCompositingOperation op);

// Contexts over bitmaps (y up from the bottom row, as AppKit's are), and a
// stack of current contexts that UIKit drawing (paths, colours) draws into
@interface NSGraphicsContext : NSObject
{
	CGContextRef context;
	NSBitmapImageRep *bitmapRep;
	BOOL flipped;
}
+ (nullable NSGraphicsContext *)graphicsContextWithBitmapImageRep:(NSBitmapImageRep *)rep;
+ (NSGraphicsContext *)graphicsContextWithCGContext:(CGContextRef)ctx flipped:(BOOL)flipped;
+ (nullable NSGraphicsContext *)currentContext;
+ (void)setCurrentContext:(nullable NSGraphicsContext *)ctx;
+ (void)saveGraphicsState;
+ (void)restoreGraphicsState;
- (void)saveGraphicsState;
- (void)restoreGraphicsState;
@property (readonly) CGContextRef CGContext;
- (CGContextRef)graphicsPort;
@property (readonly, getter=isFlipped) BOOL flipped;
@property (nonatomic) NSCompositingOperation compositingOperation;
@property (nonatomic) BOOL shouldAntialias;
@property (nonatomic) NSImageInterpolation imageInterpolation;
- (void)flushGraphics;
@end

void NSRectFill(NSRect rect);
void NSRectFillUsingOperation(NSRect rect, NSCompositingOperation op);
void NSRectClip(NSRect rect);
void NSFrameRect(NSRect rect);
void NSFrameRectWithWidth(NSRect rect, CGFloat width);
void NSBeep(void);


#pragma mark Paths

@compatibility_alias NSBezierPath UIBezierPath;

typedef CGLineCap NSLineCapStyle;
typedef CGLineJoin NSLineJoinStyle;
#define NSButtLineCapStyle kCGLineCapButt
#define NSRoundLineCapStyle kCGLineCapRound
#define NSSquareLineCapStyle kCGLineCapSquare
#define NSLineCapStyleButt kCGLineCapButt
#define NSLineCapStyleRound kCGLineCapRound
#define NSLineCapStyleSquare kCGLineCapSquare
#define NSMiterLineJoinStyle kCGLineJoinMiter
#define NSRoundLineJoinStyle kCGLineJoinRound
#define NSBevelLineJoinStyle kCGLineJoinBevel
#define NSLineJoinStyleMiter kCGLineJoinMiter
#define NSLineJoinStyleRound kCGLineJoinRound
#define NSLineJoinStyleBevel kCGLineJoinBevel

typedef NS_ENUM(NSUInteger, NSWindingRule) {
	NSWindingRuleNonZero = 0,
	NSWindingRuleEvenOdd = 1,
};
#define NSNonZeroWindingRule NSWindingRuleNonZero
#define NSEvenOddWindingRule NSWindingRuleEvenOdd

@class NSAffineTransform;

@interface UIBezierPath (SWAppKit)
+ (UIBezierPath *)bezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)x yRadius:(CGFloat)y;
+ (void)fillRect:(NSRect)rect;
+ (void)strokeRect:(NSRect)rect;
+ (void)clipRect:(NSRect)rect;
+ (void)strokeLineFromPoint:(NSPoint)a toPoint:(NSPoint)b;
- (void)lineToPoint:(NSPoint)p;
- (void)curveToPoint:(NSPoint)p controlPoint1:(NSPoint)c1 controlPoint2:(NSPoint)c2;
- (void)relativeLineToPoint:(NSPoint)p;
- (void)relativeMoveToPoint:(NSPoint)p;
- (void)appendBezierPath:(UIBezierPath *)path;
- (void)appendBezierPathWithRect:(NSRect)rect;
- (void)appendBezierPathWithOvalInRect:(NSRect)rect;
- (void)appendBezierPathWithRoundedRect:(NSRect)rect xRadius:(CGFloat)x yRadius:(CGFloat)y;
- (void)setWindingRule:(NSWindingRule)rule;
- (NSWindingRule)windingRule;
- (void)transformUsingAffineTransform:(NSAffineTransform *)t;
- (NSRect)controlPointBounds;
// AppKit's defaults for new paths (UIKit's are butt caps, miter joins, non-zero)
+ (void)setDefaultLineCapStyle:(NSLineCapStyle)style;
+ (void)setDefaultLineJoinStyle:(NSLineJoinStyle)style;
+ (void)setDefaultWindingRule:(NSWindingRule)rule;
+ (void)setDefaultLineWidth:(CGFloat)width;
@end

@interface NSAffineTransform : NSObject <NSCopying>
{
	CGAffineTransform t;
}
+ (NSAffineTransform *)transform;
- (void)translateXBy:(CGFloat)x yBy:(CGFloat)y;
- (void)scaleBy:(CGFloat)s;
- (void)scaleXBy:(CGFloat)x yBy:(CGFloat)y;
- (void)rotateByDegrees:(CGFloat)d;
- (void)rotateByRadians:(CGFloat)r;
- (void)appendTransform:(NSAffineTransform *)other;
- (void)invert;
- (NSPoint)transformPoint:(NSPoint)p;
- (NSSize)transformSize:(NSSize)s;
- (void)concat;
- (void)set;
@property (nonatomic) CGAffineTransform CGAffineTransform;
@end


#pragma mark Images, cursors, gradients

// A picture: drawn once (a drawing handler, or lockFocus), or loaded by name
@interface NSImage : NSObject
{
	NSSize size;
	CGImageRef cgImage;
	BOOL (^handler)(NSRect);
	BOOL handlerFlipped;
	CGContextRef focusContext;
}
+ (nullable NSImage *)imageNamed:(NSString *)name;
+ (NSImage *)imageWithSize:(NSSize)size flipped:(BOOL)flipped drawingHandler:(BOOL (^)(NSRect dstRect))handler;
- (instancetype)initWithSize:(NSSize)size;
- (nullable instancetype)initWithCGImage:(CGImageRef)image size:(NSSize)size;
@property (nonatomic) NSSize size;
- (void)lockFocus;
- (void)unlockFocus;
- (nullable CGImageRef)CGImageForProposedRect:(nullable NSRect *)rect context:(nullable NSGraphicsContext *)ctx hints:(nullable NSDictionary *)hints;
- (nullable UIImage *)UIImageWithScale:(CGFloat)scale;
- (void)drawInRect:(NSRect)dst fromRect:(NSRect)src operation:(NSCompositingOperation)op fraction:(CGFloat)alpha;
- (void)drawAtPoint:(NSPoint)p fromRect:(NSRect)src operation:(NSCompositingOperation)op fraction:(CGFloat)alpha;
- (void)drawInRect:(NSRect)dst;
@end

// No pointer to style on a touch screen: cursors exist, and do nothing
@interface NSCursor : NSObject
+ (NSCursor *)arrowCursor;
+ (NSCursor *)crosshairCursor;
+ (NSCursor *)IBeamCursor;
+ (NSCursor *)pointingHandCursor;
+ (NSCursor *)openHandCursor;
+ (NSCursor *)closedHandCursor;
- (instancetype)initWithImage:(nullable NSImage *)image hotSpot:(NSPoint)hotSpot;
- (void)set;
@end

@interface NSGradient : NSObject
{
	CGGradientRef gradient;
}
- (nullable instancetype)initWithStartingColor:(UIColor *)start endingColor:(UIColor *)end;
- (void)drawInRect:(NSRect)rect angle:(CGFloat)angle;
- (void)drawInBezierPath:(UIBezierPath *)path angle:(CGFloat)angle;
@end

@compatibility_alias NSFont UIFont;

#pragma mark Events and text

typedef NS_OPTIONS(NSUInteger, NSEventModifierFlags) {
	NSEventModifierFlagCapsLock = 1 << 16,
	NSEventModifierFlagShift = 1 << 17,
	NSEventModifierFlagControl = 1 << 18,
	NSEventModifierFlagOption = 1 << 19,
	NSEventModifierFlagCommand = 1 << 20,
};
#define NSShiftKeyMask NSEventModifierFlagShift
#define NSControlKeyMask NSEventModifierFlagControl
#define NSAlternateKeyMask NSEventModifierFlagOption
#define NSCommandKeyMask NSEventModifierFlagCommand

@interface NSAttributedString (SWAppKit)
- (NSRect)boundingRectWithSize:(NSSize)size options:(NSStringDrawingOptions)options;
@end

#pragma mark Views, windows, the pasteboard

@compatibility_alias NSView UIView;

@interface UIWindow (SWAppKit)
- (CGFloat)backingScaleFactor;
- (UIView *)contentView;		// where overlays go: the root view
@end

// The clipboard, under AppKit's names
typedef NSString *NSPasteboardType;
extern NSPasteboardType const NSPasteboardTypeTIFF;
extern NSPasteboardType const NSPasteboardTypePNG;
#define NSTIFFPboardType NSPasteboardTypeTIFF
#define NSPICTPboardType @"com.apple.pict"

@interface NSPasteboard : NSObject
+ (NSPasteboard *)generalPasteboard;
- (NSInteger)clearContents;
- (NSInteger)declareTypes:(NSArray *)types owner:(nullable id)owner;
- (BOOL)setData:(nullable NSData *)data forType:(NSPasteboardType)type;
- (nullable NSData *)dataForType:(NSPasteboardType)type;
- (nullable NSPasteboardType)availableTypeFromArray:(NSArray *)types;
- (NSArray *)types;
@end

// Opening links: in the browser
@interface NSWorkspace : NSObject
+ (NSWorkspace *)sharedWorkspace;
- (BOOL)openURL:(NSURL *)url;
@end

// Mac classes the shared headers name but iOS never sees
@class NSScrollView, NSEvent, NSMenuItem, NSWindowController, NSTextField, NSButton;

#pragma mark Documents

// NSDocument's part of SWDocument, on UIDocument
@interface SWDocumentBase : UIDocument
- (instancetype)init;				// an untitled board, in a temporary file until it's saved
- (NSString *)displayName;
- (void)close;
- (BOOL)isDocumentEdited;
- (void)presentError:(NSError *)error;
// What AppKit's NSDocument calls and SWDocument implements
- (nullable NSData *)dataOfType:(NSString *)typeName error:(NSError **)outError;
- (BOOL)readFromData:(NSData *)data ofType:(NSString *)typeName error:(NSError **)outError;
@end
@compatibility_alias NSDocument SWDocumentBase;

NS_ASSUME_NONNULL_END
