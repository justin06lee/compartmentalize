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


#import "SWSelectionTool.h"
#import "SWToolboxController.h"
#import "SWDocument.h"
#import "SWPaintView.h"
#import "SWImageDataSource.h"
#import "SWObject.h"
#import <stdint.h>
#import <stdlib.h>
#import <string.h>

NSString * const SWSelectionWillSettleNotification = @"SWSelectionWillSettle";

@implementation SWSelectionTool

@synthesize oldOrigin;

- (id)initWithController:(SWToolboxController *)controller
{
	if ((self = [super initWithController:controller])) {
		[controller addObserver:self
					 forKeyPath:@"selectionTransparency" 
						options:NSKeyValueObservingOptionNew 
						context:NULL];
		deltax = deltay = 0;
		dottedLineOffset = 0;
		isSelected = NO;
		movingSelection = NO;
		lastDrawnRect = NSZeroRect;
		dottedLineArray[0] = 5.0;
		dottedLineArray[1] = 3.0;
	}
	return self;
}

// The tools will observe several values set by the toolbox
- (void)observeValueForKeyPath:(NSString *)keyPath 
					  ofObject:(id)object 
						change:(NSDictionary *)change 
					   context:(void *)context
{
	[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
	
	id thing = [change objectForKey:NSKeyValueChangeNewKey];
	if (!thing || thing == [NSNull null]) {
		return;
	}
	
	if ([keyPath isEqualToString:@"selectionTransparency"]) 
	{
		shouldOmitBackground = [thing boolValue];
		[self updateBackgroundOmission];
	}
}

- (NSUInteger)lassoCount
{
	return [lassoPoints length] / sizeof(NSPoint);
}

// The freehand outline: as drawn while it's being drawn; afterwards wherever
// (and however big) the selection is now
- (NSBezierPath *)lassoOutline
{
	NSBezierPath *p = [NSBezierPath bezierPath];
	const NSPoint *pts = [lassoPoints bytes];
	NSUInteger n = [self lassoCount];
	BOOL mapped = isSelected && !NSIsEmptyRect(shapeRect) && NSWidth(shapeRect) > 0 && NSHeight(shapeRect) > 0;
	CGFloat sx = mapped ? NSWidth(clippingRect) / NSWidth(shapeRect) : 1.0;
	CGFloat sy = mapped ? NSHeight(clippingRect) / NSHeight(shapeRect) : 1.0;
	for (NSUInteger i = 0; i < n; i++)
	{
		NSPoint q = pts[i];
		if (mapped)
			q = NSMakePoint(NSMinX(clippingRect) + (q.x - NSMinX(shapeRect)) * sx,
							NSMinY(clippingRect) + (q.y - NSMinY(shapeRect)) * sy);
		q.x += 0.5;
		q.y += 0.5;
		if (i == 0)
			[p moveToPoint:q];
		else
			[p lineToPoint:q];
	}
	if (isSelected)
		[p closePath];
	return p;
}

- (NSBezierPath *)pathFromPoint:(NSPoint)begin toPoint:(NSPoint)end
{
	NSBezierPath *p = nil;
	if (lassoPoints && (isSelected || lassoing)) {
		p = [self lassoOutline];
	} else {
		p = [NSBezierPath bezierPath];
		// The 0.5s help because the width is 1, and that does weird stuff
		[p appendBezierPathWithRect:
			NSMakeRect(clippingRect.origin.x + 0.5,
					   clippingRect.origin.y + 0.5,
					   MAX(0.0, clippingRect.size.width - 1.0),
					   MAX(0.0, clippingRect.size.height - 1.0))];
	}
	[p setLineWidth:1.0];
	[p setLineDash:dottedLineArray count:2 phase:dottedLineOffset];
	[p setLineCapStyle:NSLineCapStyleSquare];

	return p;
}


#pragma mark Lifting pixels off the canvas

// The selection keeps hold of the bitmaps it works on: the canvas can swap
// them out (growing, undo) while a selection is still around, and a
// pointer to a freed bitmap crashes the next time the selection is settled
- (void)useMain:(NSBitmapImageRep *)m buffer:(NSBitmapImageRep *)b
{
	if (m != _mainImage)
	{
		[m retain];
		[_mainImage release];
		_mainImage = m;
	}
	if (b != _bufferImage)
	{
		[b retain];
		[_bufferImage release];
		_bufferImage = b;
		lastDrawnRect = NSZeroRect;
	}
}

// Blank canvas: the canvas colour on the Background, clear on a layer
static inline BOOL SWIsBlank(uint32_t px, BOOL background, uint32_t blank)
{
	return background ? px == blank : (px >> 24) == 0;
}

- (BOOL)onBackground
{
	return [document dataSource] == nil || [document isDrawingOnBackground];
}

- (uint32_t)blankPixel
{
	return [self onBackground] && [document dataSource] ? [[document dataSource] canvasPixel] : 0;
}

// Lift what's inside r (where mask says so; mask is bw*bh bytes, row ly for
// image y = minY + ly; NULL takes all of r) off the main image, leaving blank
// canvas behind. The selection gets two versions: just the ink (the canvas
// stays where it is), and everything, canvas and all.
- (void)liftRect:(NSRect)r mask:(const unsigned char *)mask
{
	NSBitmapImageRep *main = _mainImage;
	if (!main || [main bitsPerPixel] != 32 || [main isPlanar] || ![main bitmapData]) {
		return;
	}
	NSInteger W = [main pixelsWide];
	NSInteger H = [main pixelsHigh];
	NSInteger bpr = [main bytesPerRow];
	if (W <= 0 || H <= 0 || bpr < W * 4) {
		return;
	}

	NSRect full = NSIntegralRect(r);
	r = NSIntersectionRect(full, NSMakeRect(0, 0, W, H));
	if (NSIsEmptyRect(r)) {
		return;
	}
	NSInteger x0 = (NSInteger)NSMinX(r), y0 = (NSInteger)NSMinY(r);
	NSInteger bw = (NSInteger)NSWidth(r), bh = (NSInteger)NSHeight(r);
	NSInteger mx = x0 - (NSInteger)NSMinX(full);
	NSInteger my = y0 - (NSInteger)NSMinY(full);
	NSInteger mw = (NSInteger)NSWidth(full);
	NSInteger mh = (NSInteger)NSHeight(full);
	if (bw <= 0 || bh <= 0) {
		return;
	}

	unsigned char *data = [main bitmapData];

	// Direct bitmap copy instead of TIFF encode/decode round-trip
	NSBitmapImageRep *origCopy = nil;
	[SWImageTools initImageRep:&origCopy withSize:NSMakeSize(W, H)];
	if (!origCopy || ![origCopy bitmapData]) {
		[origCopy release];
		return;
	}
	unsigned char *origData = [origCopy bitmapData];
	NSInteger origBpr = [origCopy bytesPerRow];
	size_t copyRowBytes = (size_t)MIN(bpr, origBpr);
	for (NSInteger y = 0; y < H; y++) {
		memcpy(origData + (size_t)y * (size_t)origBpr,
			   data + (size_t)y * (size_t)bpr,
			   copyRowBytes);
	}

	NSBitmapImageRep *sans = nil, *with = nil;
	[SWImageTools initImageRep:&sans withSize:r.size];
	[SWImageTools initImageRep:&with withSize:r.size];
	if (!sans || ![sans bitmapData] || !with || ![with bitmapData]) {
		[origCopy release];
		[sans release];
		[with release];
		return;
	}

	[originalImageCopy release];
	originalImageCopy = origCopy;

	NSInteger sbpr = [sans bytesPerRow], wbpr = [with bytesPerRow];
	unsigned char *sdata = [sans bitmapData], *wdata = [with bitmapData];
	BOOL background = [self onBackground];
	uint32_t blank = [self blankPixel];

	for (NSInteger ly = 0; ly < bh; ly++)
	{
		uint32_t *src = (uint32_t *)(data + (H - 1 - (y0 + ly)) * bpr) + x0;
		uint32_t *s = (uint32_t *)(sdata + (bh - 1 - ly) * sbpr);
		uint32_t *w = (uint32_t *)(wdata + (bh - 1 - ly) * wbpr);
		NSInteger myi = my + ly;
		for (NSInteger lx = 0; lx < bw; lx++)
		{
			if (mask) {
				NSInteger mxi = mx + lx;
				if (mxi < 0 || mxi >= mw || myi < 0 || myi >= mh || !mask[(size_t)myi * (size_t)mw + (size_t)mxi]) {
					continue;
				}
			}
			uint32_t px = src[lx];
			s[lx] = px;
			if (!SWIsBlank(px, background, blank))
				w[lx] = px;
			src[lx] = blank;
		}
	}

	[selectedImage release];
	[selImageSansTransparency release];
	[selImageWithTransparency release];
	selImageSansTransparency = sans;
	selImageWithTransparency = with;
	selectedImage = [(shouldOmitBackground ? with : sans) retain];
	clippingRect = r;
	oldOrigin = r.origin;
	deltax = deltay = 0;
	liftedRect = r;
	isSelected = YES;
	[self forgetTurning];
}

- (void)startMarching
{
	if (isSelected && !animationTimer) {
		animationTimer = [NSTimer scheduledTimerWithTimeInterval:0.075
														  target:self
														selector:@selector(drawNewBorder:)
														userInfo:nil
														 repeats:YES];
	}
}

// A click on (or near) a drawing selects all of it: every bit of ink joined
// to the spot clicked, bridging gaps of a couple of pixels, and nothing else
- (BOOL)selectComponentAt:(NSPoint)p
{
	NSBitmapImageRep *main = _mainImage;
	if (!main || [main bitsPerPixel] != 32 || [main isPlanar])
		return NO;
	NSInteger W = [main pixelsWide], H = [main pixelsHigh], bpr = [main bytesPerRow];
	unsigned char *data = [main bitmapData];
	if (!data || W <= 0 || H <= 0 || bpr < W * 4 || (size_t)W > SIZE_MAX / (size_t)H)
		return NO;

	BOOL background = [self onBackground];
	uint32_t blank = [self blankPixel];
	#define SW_INK(x, y) (!SWIsBlank(*((uint32_t *)(data + (H - 1 - (y)) * bpr) + (x)), background, blank))

	// The nearest ink within a finger's width on screen
	CGFloat scale = [[document paintView] scaleFactor];
	NSInteger reach = (NSInteger)MAX(2, MIN(48, ceil(8.0 / (scale > 0 ? scale : 1))));
	NSInteger cx = (NSInteger)floor(p.x), cy = (NSInteger)floor(p.y), sx = -1, sy = -1, best = NSIntegerMax;
	for (NSInteger dy = -reach; dy <= reach; dy++)
		for (NSInteger dx = -reach; dx <= reach; dx++)
		{
			NSInteger x = cx + dx, y = cy + dy, d = dx * dx + dy * dy;
			if (x < 0 || y < 0 || x >= W || y >= H || d >= best || d > reach * reach)
				continue;
			if (SW_INK(x, y)) { best = d; sx = x; sy = y; }
		}
	if (sx < 0)
		return NO;

	const NSInteger gap = 2;
	unsigned char *seen = (unsigned char *)calloc((size_t)W * (size_t)H, 1);
	if (!seen)
		return NO;

	size_t cap = 4096, len = 0;
	NSInteger *stack = (NSInteger *)malloc(sizeof(NSInteger) * 2 * cap);
	if (!stack) {
		free(seen);
		return NO;
	}

	NSInteger minX = sx, maxX = sx, minY = sy, maxY = sy;
	seen[(size_t)sy * (size_t)W + (size_t)sx] = 1;
	stack[len * 2] = sx; stack[len * 2 + 1] = sy; len++;
	while (len > 0)
	{
		len--;
		NSInteger x = stack[len * 2], y = stack[len * 2 + 1];
		minX = MIN(minX, x); maxX = MAX(maxX, x); minY = MIN(minY, y); maxY = MAX(maxY, y);
		for (NSInteger dy = -gap; dy <= gap; dy++)
			for (NSInteger dx = -gap; dx <= gap; dx++)
			{
				if (dx == 0 && dy == 0)
					continue;
				NSInteger nx = x + dx, ny = y + dy;
				if (nx < 0 || ny < 0 || nx >= W || ny >= H || seen[(size_t)ny * (size_t)W + (size_t)nx] || !SW_INK(nx, ny))
					continue;
				seen[(size_t)ny * (size_t)W + (size_t)nx] = 1;
				if (len == cap) {
					if (cap > SIZE_MAX / 4 / sizeof(NSInteger)) {
						free(stack);
						free(seen);
						return NO;
					}
					size_t newCap = cap * 2;
					NSInteger *grown = (NSInteger *)realloc(stack, sizeof(NSInteger) * 2 * newCap);
					if (!grown) {
						free(stack);
						free(seen);
						return NO;
					}
					stack = grown;
					cap = newCap;
				}
				stack[len * 2] = nx; stack[len * 2 + 1] = ny; len++;
			}
	}
	free(stack);
	#undef SW_INK

	NSInteger bw = maxX - minX + 1, bh = maxY - minY + 1;
	if (bw <= 0 || bh <= 0 || (size_t)bw > SIZE_MAX / (size_t)bh) {
		free(seen);
		return NO;
	}
	unsigned char *mask = (unsigned char *)malloc((size_t)bw * (size_t)bh);
	if (!mask) {
		free(seen);
		return NO;
	}
	for (NSInteger ly = 0; ly < bh; ly++)
		memcpy(mask + (size_t)ly * (size_t)bw, seen + (size_t)(minY + ly) * (size_t)W + (size_t)minX, (size_t)bw);
	free(seen);

	[lassoPoints release];
	lassoPoints = nil;
	shapeRect = NSZeroRect;
	if (!NSIsEmptyRect(lastDrawnRect)) {
		[SWImageTools clearImage:_bufferImage inRect:lastDrawnRect];
		lastDrawnRect = NSZeroRect;
	} else {
		[SWImageTools clearImage:_bufferImage];
	}
	[self liftRect:NSMakeRect(minX, minY, bw, bh) mask:mask];
	free(mask);
	if (!isSelected) {
		return NO;
	}
	[super addRectToRedrawRect:[self redrawRectForSelection]];
	[self drawNewBorder:nil];
	[self startMarching];
	return YES;
}


#pragma mark Freehand selections

- (void)lassoNextSelection
{
	lassoNext = YES;
}

// The outline as a CG path, in the coordinates of a bitmap whose origin is at
// image point o
- (CGPathRef)newLassoPathFrom:(NSPoint)o CF_RETURNS_RETAINED
{
	CGMutablePathRef p = CGPathCreateMutable();
	const NSPoint *pts = [lassoPoints bytes];
	NSUInteger n = [self lassoCount];
	for (NSUInteger i = 0; i < n; i++)
	{
		if (i == 0)
			CGPathMoveToPoint(p, NULL, pts[i].x - o.x, pts[i].y - o.y);
		else
			CGPathAddLineToPoint(p, NULL, pts[i].x - o.x, pts[i].y - o.y);
	}
	CGPathCloseSubpath(p);
	return p;
}

- (NSRect)lassoBounds
{
	const NSPoint *pts = [lassoPoints bytes];
	NSUInteger n = [self lassoCount];
	if (n == 0)
		return NSZeroRect;
	CGFloat x0 = pts[0].x, x1 = pts[0].x, y0 = pts[0].y, y1 = pts[0].y;
	for (NSUInteger i = 1; i < n; i++)
	{
		x0 = MIN(x0, pts[i].x); x1 = MAX(x1, pts[i].x);
		y0 = MIN(y0, pts[i].y); y1 = MAX(y1, pts[i].y);
	}
	return NSMakeRect(floor(x0), floor(y0), ceil(x1) - floor(x0), ceil(y1) - floor(y0));
}

- (void)lassoToPoint:(NSPoint)point event:(SWMouseEvent)event
{
	NSSize s = NSMakeSize([_mainImage pixelsWide], [_mainImage pixelsHigh]);
	point.x = MAX(0, MIN(s.width, point.x));
	point.y = MAX(0, MIN(s.height, point.y));
	if (!lassoPoints)
	{
		lassoPoints = [[NSMutableData alloc] init];
		NSPoint start = NSMakePoint(MAX(0, MIN(s.width, savedPoint.x)), MAX(0, MIN(s.height, savedPoint.y)));
		[lassoPoints appendBytes:&start length:sizeof(NSPoint)];
	}
	NSPoint last = ((const NSPoint *)[lassoPoints bytes])[[self lassoCount] - 1];
	if (!NSEqualPoints(last, point))
		[lassoPoints appendBytes:&point length:sizeof(NSPoint)];

	NSRect bounds = [self lassoBounds];
	clippingRect = bounds;
	[super addRectToRedrawRect:NSInsetRect(bounds, -3, -3)];

	if (event != MOUSE_UP)
	{
		[self drawNewBorder:nil];
		return;
	}

	// Let go: everything inside the outline lifts off, like a rectangle would
	lassoing = NO;
	if ([self lassoCount] < 3 || NSWidth(bounds) < 2 || NSHeight(bounds) < 2)
	{
		// Hardly moved at all: select the drawing under the press instead
		NSPoint start = ((const NSPoint *)[lassoPoints bytes])[0];
		[lassoPoints release];
		lassoPoints = nil;
		if (!NSIsEmptyRect(lastDrawnRect)) {
			[SWImageTools clearImage:_bufferImage inRect:lastDrawnRect];
			lastDrawnRect = NSZeroRect;
		} else {
			[SWImageTools clearImage:_bufferImage];
		}
		if (![self selectComponentAt:start])
			[super addRectToRedrawRect:NSInsetRect(bounds, -3, -3)];
		return;
	}

	if (!NSIsEmptyRect(lastDrawnRect)) {
		[SWImageTools clearImage:_bufferImage inRect:lastDrawnRect];
		lastDrawnRect = NSZeroRect;
	} else {
		[SWImageTools clearImage:_bufferImage];
	}
	shapeRect = bounds;
	NSInteger bw = (NSInteger)NSWidth(bounds), bh = (NSInteger)NSHeight(bounds);
	if (bw <= 0 || bh <= 0 || (size_t)bw > SIZE_MAX / (size_t)bh) {
		[lassoPoints release];
		lassoPoints = nil;
		shapeRect = NSZeroRect;
		return;
	}

	CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
	if (!gray) {
		[lassoPoints release];
		lassoPoints = nil;
		shapeRect = NSZeroRect;
		return;
	}
	CGContextRef mctx = CGBitmapContextCreate(NULL, (size_t)bw, (size_t)bh, 8, 0, gray, (CGBitmapInfo)kCGImageAlphaNone);
	CGColorSpaceRelease(gray);
	if (!mctx) {
		[lassoPoints release];
		lassoPoints = nil;
		shapeRect = NSZeroRect;
		return;
	}
	CGContextSetShouldAntialias(mctx, false);
	CGPathRef outline = [self newLassoPathFrom:bounds.origin];
	CGContextAddPath(mctx, outline);
	CGContextSetGrayFillColor(mctx, 1, 1);
	CGContextFillPath(mctx);
	CGPathRelease(outline);
	const unsigned char *bits = (const unsigned char *)CGBitmapContextGetData(mctx);
	size_t mbpr = CGBitmapContextGetBytesPerRow(mctx);
	unsigned char *mask = bits ? (unsigned char *)malloc((size_t)bw * (size_t)bh) : NULL;
	if (!mask) {
		CGContextRelease(mctx);
		[lassoPoints release];
		lassoPoints = nil;
		shapeRect = NSZeroRect;
		return;
	}
	for (NSInteger ly = 0; ly < bh; ly++)
		for (NSInteger lx = 0; lx < bw; lx++)
			mask[(size_t)ly * (size_t)bw + (size_t)lx] = bits[(size_t)(bh - 1 - ly) * mbpr + (size_t)lx] > 127;
	CGContextRelease(mctx);
	[self liftRect:bounds mask:mask];
	free(mask);

	if (isSelected) {
		[super addRectToRedrawRect:[self redrawRectForSelection]];
		[self drawNewBorder:nil];
		[self startMarching];
	}
}

#pragma mark Resize handles

// Handles are a constant size on screen, whatever the zoom
- (CGFloat)handleSize
{
	CGFloat scale = [[document paintView] scaleFactor];
	return 8.0 / (scale > 0 ? scale : 1.0);
}

// The turning handle stands this far above the selection
- (CGFloat)turnStalk
{
	return [self handleSize] * 2.75;
}

- (NSRect)redrawRectForSelection
{
	CGFloat h = [self handleSize];
	if (turning)
	{
		// Mid-turn: wherever the corners and the handle can swing to
		NSSize s = [self turnBaseSize];
		CGFloat reach = MAX(hypot(s.width, s.height) / 2, turnReach) + h + 2;
		return NSIntegralRect(NSMakeRect(turnCentre.x - reach, turnCentre.y - reach, 2 * reach, 2 * reach));
	}
	// Room for the corner handles, and the turning handle above (the
	// canvas's y runs down the screen, so above is the low side)
	NSRect r = NSInsetRect(clippingRect, -h - 2, -h - 2);
	if (isSelected)
	{
		CGFloat up = [self turnStalk] + h;
		r.origin.y -= up;
		r.size.height += up;
	}
	return r;
}

- (NSPoint)turnHandle
{
	return NSMakePoint(NSMidX(clippingRect), NSMinY(clippingRect) - [self turnStalk]);
}

- (NSPoint)corner:(NSInteger)c ofRect:(NSRect)r
{
	// 1 bottom-left, 2 bottom-right, 3 top-left, 4 top-right (image coordinates)
	return NSMakePoint((c == 2 || c == 4) ? NSMaxX(r) : NSMinX(r), (c >= 3) ? NSMaxY(r) : NSMinY(r));
}

// 1 to 4: a corner; 5: the turning handle; 0: none
- (NSInteger)handleAtPoint:(NSPoint)p
{
	CGFloat reach = [self handleSize] * 0.75 + 1;
#if TARGET_OS_IPHONE
	reach = MAX(reach, [self handleSize] * 1.75);	// a fingertip, not a pointer
#endif
	NSPoint knob = [self turnHandle];
	if (hypot(p.x - knob.x, p.y - knob.y) <= reach + 1)
		return 5;
	for (NSInteger c = 1; c <= 4; c++)
	{
		NSPoint q = [self corner:c ofRect:clippingRect];
		if (fabs(p.x - q.x) <= reach && fabs(p.y - q.y) <= reach)
			return c;
	}
	return 0;
}

// The selection as it looks right now, as an image exactly its size
- (NSBitmapImageRep *)newSnapshotOf:(NSBitmapImageRep *)image
{
	NSBitmapImageRep *out = nil;
	[SWImageTools initImageRep:&out withSize:clippingRect.size];
	if (!out) {
		return nil;
	}
	[SWImageTools clearImage:out];
	if (image)
	{
		SWLockFocus(out);
		[image drawAtPoint:NSMakePoint(oldOrigin.x + deltax - NSMinX(clippingRect), oldOrigin.y + deltay - NSMinY(clippingRect))];
		SWUnlockFocus(out);
	}
	return out;
}

- (NSBitmapImageRep *)newImage:(NSBitmapImageRep *)image scaledTo:(NSSize)size
{
	NSBitmapImageRep *out = nil;
	[SWImageTools initImageRep:&out withSize:size];
	if (!out) {
		return nil;
	}
	[SWImageTools clearImage:out];
	if (image) {
		SWLockFocus(out);
		[[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
		[image drawInRect:NSMakeRect(0, 0, size.width, size.height) fromRect:NSZeroRect
				operation:NSCompositingOperationCopy fraction:1.0 respectFlipped:NO hints:nil];
		SWUnlockFocus(out);
	}
	return out;
}

- (void)beginResizeFromCorner:(NSInteger)c
{
	resizeCorner = c;
	resizeStart = clippingRect;
	[resizeSans release];
	[resizeWith release];
	resizeSans = [self newSnapshotOf:selImageSansTransparency ? selImageSansTransparency : selectedImage];
	resizeWith = [self newSnapshotOf:selImageWithTransparency ? selImageWithTransparency : selectedImage];
}

// Drag a corner: the opposite corner stays put. Shift keeps the proportions.
- (void)resizeToPoint:(NSPoint)p
{
	NSPoint anchor = [self corner:5 - resizeCorner ofRect:resizeStart];
	CGFloat w = MAX(1, round(fabs(p.x - anchor.x)));
	CGFloat h = MAX(1, round(fabs(p.y - anchor.y)));
	if ((flags & NSEventModifierFlagShift) && NSWidth(resizeStart) > 0 && NSHeight(resizeStart) > 0)
	{
		CGFloat s = MAX(w / NSWidth(resizeStart), h / NSHeight(resizeStart));
		w = MAX(1, round(NSWidth(resizeStart) * s));
		h = MAX(1, round(NSHeight(resizeStart) * s));
	}
	NSRect previous = [self redrawRectForSelection];
	clippingRect = NSMakeRect(p.x < anchor.x ? anchor.x - w : anchor.x, p.y < anchor.y ? anchor.y - h : anchor.y, w, h);
	[super addRectToRedrawRect:NSUnionRect(previous, [self redrawRectForSelection])];
	[self drawNewBorder:nil];
}

- (void)endResize
{
	NSBitmapImageRep *sans = [self newImage:resizeSans scaledTo:clippingRect.size];
	NSBitmapImageRep *with = [self newImage:resizeWith scaledTo:clippingRect.size];
	if (sans && with) {
		[selectedImage release];
		[selImageSansTransparency release];
		[selImageWithTransparency release];
		selImageSansTransparency = sans;
		selImageWithTransparency = with;
		selectedImage = [(shouldOmitBackground ? with : sans) retain];
		oldOrigin = clippingRect.origin;
		deltax = deltay = 0;
		[self forgetTurning];	// a new shape to turn from
	} else {
		[sans release];
		[with release];
	}
	[resizeSans release]; resizeSans = nil;
	[resizeWith release]; resizeWith = nil;
	resizeCorner = 0;
	[self drawNewBorder:nil];
}


#pragma mark Turning

- (void)forgetTurning
{
	[turnSans release]; turnSans = nil;
	[turnWith release]; turnWith = nil;
	[turnOutline release]; turnOutline = nil;
	turnBaked = turnNow = turnFrom = 0;
	turnSlip = NSZeroPoint;
	turning = NO;
}

- (BOOL)isTurning
{
	return turning;
}

- (CGFloat)turnAngle
{
	return turnNow - turnFrom;
}

- (NSPoint)turnCentre
{
	return turnCentre;
}

- (NSSize)turnBaseSize
{
	return turnSans ? NSMakeSize([turnSans pixelsWide], [turnSans pixelsHigh]) : clippingRect.size;
}

// The upright rect, on whole pixels, round a w by h selection turned by
// angle about c
- (NSRect)rectForSize:(NSSize)size turnedBy:(CGFloat)angle about:(NSPoint)c
{
	NSRect b = SWTurnedBounds(NSMakeRect(0, 0, size.width, size.height), angle);
	CGFloat w = MAX(1, ceil(NSWidth(b) - 1e-6)), h = MAX(1, ceil(NSHeight(b) - 1e-6));
	return NSMakeRect(round(c.x - w / 2), round(c.y - h / 2), w, h);
}

// image, turned by angle about its middle, in the middle of a bitmap of size
- (NSBitmapImageRep *)newImage:(NSBitmapImageRep *)image turnedBy:(CGFloat)angle size:(NSSize)size
{
	NSBitmapImageRep *out = nil;
	[SWImageTools initImageRep:&out withSize:size];
	if (!out) {
		return nil;
	}
	[SWImageTools clearImage:out];
	CGImageRef cg = [image CGImage];
	if (cg)
	{
		SWLockFocus(out);
		CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
		NSPoint a = SWTurnPoint(NSMakePoint(1, 0), NSZeroPoint, angle);	// exact at the quarter turns
		CGFloat w = [image pixelsWide], h = [image pixelsHigh];
		CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
		CGContextTranslateCTM(ctx, size.width / 2, size.height / 2);
		CGContextConcatCTM(ctx, CGAffineTransformMake(a.x, a.y, -a.y, a.x, 0, 0));
		CGContextDrawImage(ctx, CGRectMake(-w / 2, -h / 2, w, h), cg);
		SWUnlockFocus(out);
	}
	return out;
}

- (void)beginTurnAtPoint:(NSPoint)p
{
	NSPoint c = NSMakePoint(NSMidX(clippingRect), NSMidY(clippingRect));
	if (!turnSans || !turnWith || !turnOutline)
	{
		// The first turn of this shape: keep it as it is now to turn from
		[self forgetTurning];
		turnSans = [self newSnapshotOf:selImageSansTransparency ? selImageSansTransparency : selectedImage];
		turnWith = [self newSnapshotOf:selImageWithTransparency ? selImageWithTransparency : selectedImage];
		if (!turnSans || !turnWith) {
			[self forgetTurning];
			return;
		}
		NSMutableData *outline = [NSMutableData data];
		if (lassoPoints && [self lassoCount] >= 3 && NSWidth(shapeRect) > 0 && NSHeight(shapeRect) > 0)
		{
			CGFloat sx = NSWidth(clippingRect) / NSWidth(shapeRect), sy = NSHeight(clippingRect) / NSHeight(shapeRect);
			const NSPoint *pts = [lassoPoints bytes];
			for (NSUInteger i = 0; i < [self lassoCount]; i++)
			{
				NSPoint q = NSMakePoint(NSMinX(clippingRect) + (pts[i].x - NSMinX(shapeRect)) * sx - c.x,
										NSMinY(clippingRect) + (pts[i].y - NSMinY(shapeRect)) * sy - c.y);
				[outline appendBytes:&q length:sizeof(NSPoint)];
			}
		}
		else
		{
			CGFloat w = NSWidth(clippingRect) / 2, h = NSHeight(clippingRect) / 2;
			NSPoint corners[4] = { { -w, -h }, { w, -h }, { w, h }, { -w, h } };
			[outline appendBytes:corners length:sizeof(corners)];
		}
		turnOutline = [outline retain];
	}
	// The same middle as last time, so turning back lands where it began
	c.x += turnSlip.x;
	c.y += turnSlip.y;
	turning = YES;
	turnCentre = c;
	turnFrom = turnNow = turnBaked;
	NSPoint knob = [self turnHandle];
	turnReach = hypot(knob.x - c.x, knob.y - c.y);
	turnGrab = atan2(p.y - c.y, p.x - c.x);
}

// Drag the handle round the middle: it catches on the quarter turns, and
// Shift goes in steps of 15°
- (void)turnToPoint:(NSPoint)p
{
	if (hypot(p.x - turnCentre.x, p.y - turnCentre.y) < 1e-6)
		return;
	CGFloat turned = remainder(atan2(p.y - turnCentre.y, p.x - turnCentre.x) - turnGrab, 2 * M_PI);
	NSRect previous = [self redrawRectForSelection];
	turnNow = SWSnapRotation(turnFrom + turned, (flags & NSEventModifierFlagShift) != 0);
	clippingRect = [self rectForSize:[self turnBaseSize] turnedBy:turnNow about:turnCentre];
	[super addRectToRedrawRect:NSUnionRect(previous, [self redrawRectForSelection])];
	[self drawNewBorder:nil];
}

- (void)endTurn
{
	if (!turning)
		return;
	turning = NO;
	if (turnNow != turnBaked)
	{
		NSBitmapImageRep *sans = [self newImage:turnSans turnedBy:turnNow size:clippingRect.size];
		NSBitmapImageRep *with = [self newImage:turnWith turnedBy:turnNow size:clippingRect.size];
		if (sans && with)
		{
			[selectedImage release];
			[selImageSansTransparency release];
			[selImageWithTransparency release];
			selImageSansTransparency = sans;
			selImageWithTransparency = with;
			selectedImage = [(shouldOmitBackground ? with : sans) retain];
			turnBaked = turnNow;
		}
		else
		{
			[sans release];
			[with release];
			turnNow = turnBaked;
			clippingRect = [self rectForSize:[self turnBaseSize] turnedBy:turnBaked about:turnCentre];
		}
	}
	oldOrigin = clippingRect.origin;
	deltax = deltay = 0;

	// The outline turns with it, and follows it from here like a freehand one
	NSPoint middle = NSMakePoint(NSMidX(clippingRect), NSMidY(clippingRect));
	turnSlip = NSMakePoint(turnCentre.x - middle.x, turnCentre.y - middle.y);
	NSMutableData *outline = [NSMutableData data];
	const NSPoint *pts = [turnOutline bytes];
	for (NSUInteger i = 0; i < [turnOutline length] / sizeof(NSPoint); i++)
	{
		NSPoint q = SWTurnPoint(pts[i], NSZeroPoint, turnBaked);
		q.x += middle.x;
		q.y += middle.y;
		[outline appendBytes:&q length:sizeof(NSPoint)];
	}
	[lassoPoints release];
	lassoPoints = [outline retain];
	shapeRect = clippingRect;
	[super addRectToRedrawRect:[self redrawRectForSelection]];
	[self drawNewBorder:nil];
}

- (void)drawHandles
{
	CGFloat h = [self handleSize];
	CGFloat line = MAX(1, round(1.0 / MAX(0.01, [[document paintView] scaleFactor])));
	for (NSInteger c = 1; c <= 4; c++)
	{
		NSPoint q = [self corner:c ofRect:clippingRect];
		NSRect r = NSMakeRect(round(q.x - h / 2), round(q.y - h / 2), round(h), round(h));
		[[NSColor whiteColor] setFill];
		NSRectFill(r);
		[[NSColor darkGrayColor] setFill];
		NSFrameRectWithWidth(r, line);
	}
	[self drawTurnHandleAt:[self turnHandle] from:NSMakePoint(NSMidX(clippingRect), NSMinY(clippingRect))];
}

// The turning handle: a round one, on a stalk from the selection's edge
- (void)drawTurnHandleAt:(NSPoint)knob from:(NSPoint)foot
{
	CGFloat h = [self handleSize];
	CGFloat line = MAX(1, round(1.0 / MAX(0.01, [[document paintView] scaleFactor])));
	[[NSColor darkGrayColor] set];
	NSBezierPath *stalk = [NSBezierPath bezierPath];
	[stalk moveToPoint:NSMakePoint(foot.x + 0.5, foot.y + 0.5)];
	[stalk lineToPoint:NSMakePoint(knob.x + 0.5, knob.y + 0.5)];
	[stalk setLineWidth:line];
	[stalk stroke];
	NSBezierPath *dot = [NSBezierPath bezierPath];
	[dot appendBezierPathWithOvalInRect:NSMakeRect(knob.x - h * 0.6, knob.y - h * 0.6, h * 1.2, h * 1.2)];
	[dot setLineWidth:line];
	[[NSGraphicsContext currentContext] setShouldAntialias:YES];
	[[NSColor whiteColor] setFill];
	[dot fill];
	[dot stroke];
	[[NSGraphicsContext currentContext] setShouldAntialias:NO];
}


#pragma mark Growing the canvas underneath

- (BOOL)growCanvasToCover:(NSRect)r
{
	SWImageDataSource *ds = [document dataSource];
	if (!ds || !_mainImage)
		return NO;
	if (isSelected || movingSelection || resizeCorner || turning)
		r = NSUnionRect(r, [self redrawRectForSelection]);
	NSPoint before = [ds origin];
	NSRect world = NSOffsetRect(NSInsetRect(r, -64, -64), before.x, before.y);
	if (NSContainsRect([ds worldFrame], NSIntegralRect(world)))
	{
		[self noteCanvasFull:NO];
		return NO;
	}
	// A full canvas lets go of its blank parts to grow: where the selection
	// was lifted from looks blank now, and the undo copy needs it kept
	NSRect keep = (originalImageCopy && !NSIsEmptyRect(liftedRect))
		? NSUnionRect(world, NSOffsetRect(liftedRect, before.x, before.y)) : world;
	if (![ds ensureCoversWorldRect:keep])
	{
		[self noteCanvasFull:YES];
		return NO;
	}
	[self noteCanvasFull:NO];

	// Image coordinates count from the canvas's corner, which just moved
	NSPoint after = [ds origin];
	CGFloat dx = before.x - after.x, dy = before.y - after.y;
	clippingRect = NSOffsetRect(clippingRect, dx, dy);
	liftedRect = NSOffsetRect(liftedRect, dx, dy);
	shapeRect = NSOffsetRect(shapeRect, dx, dy);
	resizeStart = NSOffsetRect(resizeStart, dx, dy);
	turnCentre.x += dx; turnCentre.y += dy;
	oldOrigin.x += dx; oldOrigin.y += dy;
	previousPoint.x += dx; previousPoint.y += dy;
	savedPoint.x += dx; savedPoint.y += dy;
	NSPoint *pts = [lassoPoints mutableBytes];
	for (NSUInteger i = 0; i < [self lassoCount]; i++)
	{
		pts[i].x += dx;
		pts[i].y += dy;
	}

	// The canvas as it was before the lift, at the new size, for the undo
	NSBitmapImageRep *main = [ds mainImage];
	if (originalImageCopy)
	{
		NSBitmapImageRep *copy = nil;
		[SWImageTools initImageRep:&copy withSize:NSMakeSize([main pixelsWide], [main pixelsHigh])];
		if (copy)
		{
			// The new canvas round the old one is blank paper there too
			[SWImageTools drawToImage:copy fromImage:main withComposition:NO];
			[SWImageTools drawToImage:copy fromImage:originalImageCopy atPoint:NSMakePoint(dx, dy) withComposition:NO];
			[originalImageCopy release];
			originalImageCopy = copy;
		}
	}
	[self useMain:main buffer:[ds bufferImage]];
	if (isSelected)
		[self drawNewBorder:nil];
	return YES;
}


#pragma mark Drawing

- (NSBezierPath *)performDrawAtPoint:(NSPoint)point 
					   withMainImage:(NSBitmapImageRep *)mainImage 
						 bufferImage:(NSBitmapImageRep *)bufferImage 
						  mouseEvent:(SWMouseEvent)event
{	
	[self useMain:mainImage buffer:bufferImage];
	
	// Freehand or rectangle: decided when the button goes down
	if (event == MOUSE_DOWN)
	{
		lassoing = lassoNext || [[NSUserDefaults standardUserDefaults] boolForKey:kSWSelectionLassoKey];
		lassoNext = NO;
	}
	
	// Pause the selection animator while dragging
	if (event == MOUSE_DOWN && animationTimer) 
	{
		[animationTimer invalidate];
		animationTimer = nil;
	}
	
	// Turning by the handle above it, or resizing by a corner handle
	if (isSelected && event == MOUSE_DOWN && !resizeCorner && !turning)
	{
		NSInteger c = [self handleAtPoint:point];
		if (c == 5)
			[self beginTurnAtPoint:point];
		else if (c)
			[self beginResizeFromCorner:c];
	}
	if (turning)
	{
		if (event != MOUSE_DOWN)
			[self turnToPoint:point];
		if (event == MOUSE_UP) {
			[self endTurn];
			[self startMarching];
		}
		return nil;
	}
	if (resizeCorner)
	{
		if (event != MOUSE_DOWN)
			[self resizeToPoint:point];
		if (event == MOUSE_UP) {
			[self endResize];
			[self startMarching];
		}
		return nil;
	}
	
	// If a selection is already active
	if (isSelected)
	{
		if (event == MOUSE_DOWN)
		{
			if (NSPointInRect(point, clippingRect))
			{
				movingSelection = YES;
				previousPoint = point;
			}
			else
			{
				[self tieUpLooseEnds];
				return nil;
			}
		}
		if (movingSelection)
		{
			deltax += point.x - previousPoint.x;
			deltay += point.y - previousPoint.y;
			previousPoint = point;
			
			clippingRect.origin.x = oldOrigin.x + deltax;
			clippingRect.origin.y = oldOrigin.y + deltay;
			
			// The clipping rect (and its handles) is the new redraw rect
			[super addRectToRedrawRect:[self redrawRectForSelection]];
			
			// Finally, move the image and stroke it
			[self drawNewBorder:nil];

			if (event == MOUSE_UP) {
				movingSelection = NO;
				[self startMarching];
			}
		}
		return nil;
	} 
	else if (lassoing)
	{
		// Drawing a freehand outline
		deltax = deltay = 0;
		[self lassoToPoint:point event:event];
	}
	else
	{
		// Still drawing the dotted rectangle
		deltax = deltay = 0;
		[lassoPoints release];
		lassoPoints = nil;
		
		// Taking care of the outer bounds of the image
		CGFloat imgW = (CGFloat)[mainImage pixelsWide];
		CGFloat imgH = (CGFloat)[mainImage pixelsHigh];
		if (point.x < 0)
			point.x = 0.0;
		if (point.y < 0)
			point.y = 0.0;
		if (point.x > imgW)
			point.x = imgW;
		if (point.y > imgH)
			point.y = imgH;
				
		// If this check fails, then they didn't draw a rectangle
		if (!NSEqualPoints(point, savedPoint)) 
		{
			// Set the redraw rectangle
			[super addRedrawRectFromPoint:savedPoint toPoint:point];
			
			// Create the clipping rect based on these two new points
			clippingRect = NSMakeRect(fmin(savedPoint.x, point.x), fmin(savedPoint.y, point.y), 
									  fabs(point.x - savedPoint.x), fabs(point.y - savedPoint.y));

			if (event == MOUSE_UP) 
			{
				if (!NSIsEmptyRect(lastDrawnRect)) {
					[SWImageTools clearImage:bufferImage inRect:lastDrawnRect];
					lastDrawnRect = NSZeroRect;
				} else {
					[SWImageTools clearImage:bufferImage];
				}
				[self liftRect:clippingRect mask:NULL];
			}
			oldOrigin = clippingRect.origin;
			
			// Finally, draw the image and the selection
			[self drawNewBorder:nil];
			if (event == MOUSE_UP && isSelected) {
				[self startMarching];
			}
		}
		else
		{
			if (!NSIsEmptyRect(lastDrawnRect)) {
				[SWImageTools clearImage:bufferImage inRect:lastDrawnRect];
				lastDrawnRect = NSZeroRect;
			}
			if (event == MOUSE_UP)
			{
				// A click, not a drag: select the drawing under it
				[lassoPoints release];
				lassoPoints = nil;
				[self selectComponentAt:point];
			}
		}
	}
	return nil;
}

// Tick the timer!
- (void)drawNewBorder:(NSTimer *)timer
{
	dottedLineOffset = (dottedLineOffset + 1) % 8;
	
	// Draw the backed image to the overlay
	if (_bufferImage) 
	{
		NSRect currentDrawRect = NSIntegralRect(NSInsetRect([self redrawRectForSelection], -4, -4));
		if (!NSIsEmptyRect(lastDrawnRect)) {
			[SWImageTools clearImage:_bufferImage inRect:lastDrawnRect];
		} else {
			[SWImageTools clearImage:_bufferImage];
		}
		SWLockFocus(_bufferImage);
		if (turning)
		{
			// Mid-turn: the pixels as they were, turned about the middle, with
			// the outline and the handle going round with them
			CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
			NSBitmapImageRep *image = shouldOmitBackground ? turnWith : turnSans;
			NSPoint a = SWTurnPoint(NSMakePoint(1, 0), NSZeroPoint, turnNow);
			CGContextSaveGState(ctx);
			CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
			CGContextTranslateCTM(ctx, turnCentre.x, turnCentre.y);
			CGContextConcatCTM(ctx, CGAffineTransformMake(a.x, a.y, -a.y, a.x, 0, 0));
			CGContextDrawImage(ctx, CGRectMake(-[image pixelsWide] / 2.0, -[image pixelsHigh] / 2.0, [image pixelsWide], [image pixelsHigh]), [image CGImage]);
			CGContextRestoreGState(ctx);

			NSBezierPath *p = [NSBezierPath bezierPath];
			const NSPoint *pts = [turnOutline bytes];
			for (NSUInteger i = 0; i < [turnOutline length] / sizeof(NSPoint); i++)
			{
				NSPoint q = SWTurnPoint(pts[i], NSZeroPoint, turnNow);
				q = NSMakePoint(turnCentre.x + q.x + 0.5, turnCentre.y + q.y + 0.5);
				if (i == 0)
					[p moveToPoint:q];
				else
					[p lineToPoint:q];
			}
			[p closePath];
			[p setLineWidth:1.0];
			[p setLineDash:dottedLineArray count:2 phase:dottedLineOffset];
			[[NSGraphicsContext currentContext] setShouldAntialias:NO];
			[[NSColor darkGrayColor] setStroke];
			[p stroke];
			// The handle swings from straight up by as far as this drag has gone
			NSPoint up = SWTurnPoint(NSMakePoint(0, -1), NSZeroPoint, turnNow - turnFrom);
			[self drawTurnHandleAt:NSMakePoint(turnCentre.x + up.x * turnReach, turnCentre.y + up.y * turnReach)
							  from:NSMakePoint(turnCentre.x + up.x * (turnReach - [self turnStalk]), turnCentre.y + up.y * (turnReach - [self turnStalk]))];
			SWUnlockFocus(_bufferImage);
			lastDrawnRect = currentDrawRect;
			[[document paintView] refreshImage:self];
			return;
		}
		if (resizeCorner)
		{
			// Mid-resize: the pixels stretched to the new rectangle
			[[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
			[(shouldOmitBackground ? resizeWith : resizeSans) drawInRect:clippingRect fromRect:NSZeroRect
								operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:NO hints:nil];
		}
		else if (selectedImage)
			[selectedImage drawAtPoint:NSMakePoint(oldOrigin.x + deltax, oldOrigin.y + deltay)];
		
		// Next, stroke it
		[[NSGraphicsContext currentContext] setShouldAntialias:NO];
		[[NSColor darkGrayColor] setStroke];
		[[self pathFromPoint:clippingRect.origin 
					 toPoint:NSMakePoint(clippingRect.origin.x + clippingRect.size.width, 
										 clippingRect.origin.y + clippingRect.size.height)] stroke];
		if (isSelected)
			[self drawHandles];
		SWUnlockFocus(_bufferImage);
		lastDrawnRect = currentDrawRect;
	}
	
	// Get the view to perform a redraw to see the new border
	[[document paintView] refreshImage:self];
}

- (void)deleteKey
{
	[selectedImage release];
	[selImageWithTransparency release];
	[selImageSansTransparency release];
	selectedImage = nil;
	selImageWithTransparency = nil;
	selImageSansTransparency = nil;
}


- (void)updateBackgroundOmission
{
	if (!isSelected) {
		return;
	}
	// Switch the image that selectedImage points to, if it exists
	if (shouldOmitBackground)
	{
		[selImageWithTransparency retain];
		[selectedImage release];
		selectedImage = selImageWithTransparency;
	}
	else
	{
		[selImageSansTransparency retain];
		[selectedImage release];
		selectedImage = selImageSansTransparency;
	}
	
	// Update the UI with the new image
	[self drawNewBorder:nil];
}


- (void)cancelSelection
{
	if (isSelected && originalImageCopy && _mainImage)
	{
		[SWImageTools drawToImage:_mainImage fromImage:originalImageCopy withComposition:NO];
		[super addRectToRedrawRect:NSMakeRect(0, 0, [_mainImage pixelsWide], [_mainImage pixelsHigh])];
	}
	isSelected = NO;
	[originalImageCopy release];
	originalImageCopy = nil;
	[self deleteKey];
	[self tieUpLooseEnds];
}

- (void)tieUpLooseEnds
{
	if (isSelected)
		[[NSNotificationCenter defaultCenter] postNotificationName:SWSelectionWillSettleNotification object:self];
	movingSelection = NO;
	lassoing = NO;
	if (resizeCorner)
		[self endResize];
	if (turning)
		[self endTurn];
	[super tieUpLooseEnds];
	
	if (animationTimer) 
	{
		[animationTimer invalidate];
		animationTimer = nil;
	}
	
	if (_mainImage && (isSelected || selectedImage))
	{
		// Before making an undo happen, copy _mainImage to mainImageCopy -- the undo-ing process will revert mainImage
		NSBitmapImageRep *mainImageCopy = nil;
		[SWImageTools initImageRep:&mainImageCopy withSize:NSMakeSize([_mainImage pixelsWide], [_mainImage pixelsHigh])];
		if (mainImageCopy) {
			[SWImageTools drawToImage:mainImageCopy fromImage:_mainImage withComposition:NO];
		}

		// Make an undo happen if there's an active selection
		if (isSelected)
		{
			isSelected = NO;
			if (originalImageCopy)
			{
				// Re-set the _mainImage to originalImageCopy for the undo to work properly
				[SWImageTools drawToImage:_mainImage fromImage:originalImageCopy withComposition:NO];
				[document handleUndoWithImageData:nil frame:NSZeroRect];
				
				// Clean up!
				[originalImageCopy release];
				originalImageCopy = nil;
			}
		}

		if (mainImageCopy)
		{
			if (selectedImage)
			{
				[SWImageTools drawToImage:mainImageCopy
								fromImage:selectedImage 
								  atPoint:NSMakePoint(oldOrigin.x + deltax, oldOrigin.y + deltay)
						  withComposition:YES];
			}

			// Redraw the entire image
			[super addRectToRedrawRect:NSMakeRect(0, 0, [mainImageCopy pixelsWide], [mainImageCopy pixelsHigh])];
			
			// Finally, move all of mainImageCopy to _mainImage
			[SWImageTools drawToImage:_mainImage fromImage:mainImageCopy withComposition:NO];
			[mainImageCopy release];
		}
	} 
	else
	{
		isSelected = NO;
		[originalImageCopy release];
		originalImageCopy = nil;
		[super resetRedrawRect];
	}
	
	// Now clear the buffer image
	if (_bufferImage)
	{
		if (!NSIsEmptyRect(lastDrawnRect)) {
			[SWImageTools clearImage:_bufferImage inRect:lastDrawnRect];
		} else {
			[SWImageTools clearImage:_bufferImage];
		}
		[_bufferImage release];
		_bufferImage = nil;
	}
	lastDrawnRect = NSZeroRect;
	
	// Get rid of references to the selected image
	[self deleteKey];
	[lassoPoints release];
	lassoPoints = nil;
	shapeRect = NSZeroRect;
	[self forgetTurning];
	
	[_mainImage release];
	_mainImage = nil;
}

- (void)placeImage:(NSBitmapImageRep *)image inRect:(NSRect)rect
	 withMainImage:(NSBitmapImageRep *)main bufferImage:(NSBitmapImageRep *)buffer
{
	[self useMain:main buffer:buffer];
	[lassoPoints release];
	lassoPoints = nil;
	shapeRect = NSZeroRect;
	[selectedImage release];
	[selImageSansTransparency release];
	[selImageWithTransparency release];
	selImageSansTransparency = [image retain];
	selImageWithTransparency = [image retain];
	selectedImage = [image retain];
	clippingRect = rect;
	oldOrigin = rect.origin;
	deltax = deltay = 0;
	liftedRect = NSZeroRect;	// nothing was lifted off the canvas
	isSelected = YES;
	movingSelection = NO;
	[self forgetTurning];
	[super addRectToRedrawRect:[self redrawRectForSelection]];
	[self drawNewBorder:nil];
	[self startMarching];
}

- (BOOL)isOnSelection:(NSPoint)imagePoint
{
	return isSelected && (NSPointInRect(imagePoint, clippingRect) || [self handleAtPoint:imagePoint] != 0);
}

- (NSRect)liftedRect
{
	return liftedRect;
}

- (NSRect)clippingRect
{
	return clippingRect;
}

- (NSBitmapImageRep *)selectedImage
{
	return selectedImage;
}

- (NSBitmapImageRep *)inkImage
{
	return selImageWithTransparency ? selImageWithTransparency : selectedImage;
}

- (BOOL)isSelected
{
	return isSelected;
}

- (NSCursor *)cursor
{
	if (!customCursor) {
		customCursor = [[NSCursor crosshairCursor] retain];
	}
	return customCursor;
}

// We got better color accuracy in 2.1, so we flipped this back on
- (BOOL)shouldShowTransparencyOptions
{
	return YES;
}

- (NSString *)description
{
	return @"Selection";
}

- (void)dealloc
{
	[animationTimer invalidate];
	animationTimer = nil;
	[toolboxController removeObserver:self forKeyPath:@"selectionTransparency"];
	[originalImageCopy release];
	[selectedImage release];
	[selImageWithTransparency release];
	[selImageSansTransparency release];
	[resizeSans release];
	[resizeWith release];
	[turnSans release];
	[turnWith release];
	[turnOutline release];
	[lassoPoints release];
	[_mainImage release];
	[_bufferImage release];
	[super dealloc];
}

@end
