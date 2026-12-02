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

@implementation SWSelectionTool

@synthesize oldOrigin;

- (id)initWithController:(SWToolboxController *)controller;
{
	if (self = [super initWithController:controller]) {
		[controller addObserver:self
					 forKeyPath:@"selectionTransparency" 
						options:NSKeyValueObservingOptionNew 
						context:NULL];
		deltax = deltay = 0;
		dottedLineOffset = 0;
		isSelected = NO;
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
	BOOL mapped = isSelected && !NSIsEmptyRect(shapeRect);
	CGFloat sx = mapped ? NSWidth(clippingRect) / NSWidth(shapeRect) : 1;
	CGFloat sy = mapped ? NSHeight(clippingRect) / NSHeight(shapeRect) : 1;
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
	if (lassoPoints && (isSelected || lassoing))
		path = [self lassoOutline];
	else
	{
		path = [NSBezierPath bezierPath];
		// The 0.5s help because the width is 1, and that does weird stuff
		[path appendBezierPathWithRect:
			NSMakeRect(clippingRect.origin.x+0.5, clippingRect.origin.y+0.5, clippingRect.size.width-1, clippingRect.size.height-1)];
	}
	[path setLineWidth:1.0];
	[path setLineDash:dottedLineArray count:2 phase:dottedLineOffset];
	[path setLineCapStyle:NSSquareLineCapStyle];	

	return path;	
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
	NSRect full = r;
	r = NSIntersectionRect(NSIntegralRect(r), NSMakeRect(0, 0, [main pixelsWide], [main pixelsHigh]));
	if (NSIsEmptyRect(r) || [main bitsPerPixel] != 32)
		return;
	NSInteger H = [main pixelsHigh], bpr = [main bytesPerRow];
	unsigned char *data = [main bitmapData];
	NSInteger x0 = (NSInteger)NSMinX(r), y0 = (NSInteger)NSMinY(r);
	NSInteger bw = (NSInteger)NSWidth(r), bh = (NSInteger)NSHeight(r);
	NSInteger mx = x0 - (NSInteger)NSMinX(full), my = y0 - (NSInteger)NSMinY(full), mw = (NSInteger)NSWidth(full);

	[originalImageCopy release];
	originalImageCopy = [[NSBitmapImageRep alloc] initWithData:[main TIFFRepresentation]];

	NSBitmapImageRep *sans = nil, *with = nil;
	[SWImageTools initImageRep:&sans withSize:r.size];
	[SWImageTools initImageRep:&with withSize:r.size];
	NSInteger sbpr = [sans bytesPerRow], wbpr = [with bytesPerRow];
	unsigned char *sdata = [sans bitmapData], *wdata = [with bitmapData];
	BOOL background = [self onBackground];
	uint32_t blank = [self blankPixel];

	for (NSInteger ly = 0; ly < bh; ly++)
	{
		uint32_t *src = (uint32_t *)(data + (H - 1 - (y0 + ly)) * bpr) + x0;
		uint32_t *s = (uint32_t *)(sdata + (bh - 1 - ly) * sbpr);
		uint32_t *w = (uint32_t *)(wdata + (bh - 1 - ly) * wbpr);
		for (NSInteger lx = 0; lx < bw; lx++)
		{
			if (mask && !mask[(my + ly) * mw + (mx + lx)])
				continue;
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
}

- (void)startMarching
{
	if (!animationTimer)
		animationTimer = [NSTimer scheduledTimerWithTimeInterval:0.075 target:self selector:@selector(drawNewBorder:)
														userInfo:nil repeats:YES];
}

// A click on (or near) a drawing selects all of it: every bit of ink joined
// to the spot clicked, bridging gaps of a couple of pixels, and nothing else
- (BOOL)selectComponentAt:(NSPoint)p
{
	NSBitmapImageRep *main = _mainImage;
	if (!main || [main bitsPerPixel] != 32)
		return NO;
	NSInteger W = [main pixelsWide], H = [main pixelsHigh], bpr = [main bytesPerRow];
	unsigned char *data = [main bitmapData];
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
	unsigned char *seen = calloc(W * H, 1);
	NSInteger cap = 4096, len = 0;
	NSInteger *stack = malloc(sizeof(NSInteger) * 2 * cap);
	NSInteger minX = sx, maxX = sx, minY = sy, maxY = sy;
	seen[sy * W + sx] = 1;
	stack[len * 2] = sx; stack[len * 2 + 1] = sy; len++;
	while (len > 0)
	{
		len--;
		NSInteger x = stack[len * 2], y = stack[len * 2 + 1];
		minX = MIN(minX, x); maxX = MAX(maxX, x); minY = MIN(minY, y); maxY = MAX(maxY, y);
		for (NSInteger dy = -gap; dy <= gap; dy++)
			for (NSInteger dx = -gap; dx <= gap; dx++)
			{
				NSInteger nx = x + dx, ny = y + dy;
				if (nx < 0 || ny < 0 || nx >= W || ny >= H || seen[ny * W + nx] || !SW_INK(nx, ny))
					continue;
				seen[ny * W + nx] = 1;
				if (len == cap) { cap *= 2; stack = realloc(stack, sizeof(NSInteger) * 2 * cap); }
				stack[len * 2] = nx; stack[len * 2 + 1] = ny; len++;
			}
	}
	free(stack);
	#undef SW_INK

	NSInteger bw = maxX - minX + 1, bh = maxY - minY + 1;
	unsigned char *mask = malloc(bw * bh);
	for (NSInteger ly = 0; ly < bh; ly++)
		memcpy(mask + ly * bw, seen + (minY + ly) * W + minX, bw);
	free(seen);

	[lassoPoints release];
	lassoPoints = nil;
	shapeRect = NSZeroRect;
	[SWImageTools clearImage:_bufferImage];
	[self liftRect:NSMakeRect(minX, minY, bw, bh) mask:mask];
	free(mask);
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
- (CGPathRef)newLassoPathFrom:(NSPoint)o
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

// The pixels of image inside the outline, as an image the size of the
// outline's bounds, clear outside the outline (retained)
- (NSBitmapImageRep *)newLassoCutOf:(NSBitmapImageRep *)image inRect:(NSRect)r
{
	NSBitmapImageRep *out = nil;
	[SWImageTools initImageRep:&out withSize:r.size];
	SWLockFocus(out);
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	CGContextSetShouldAntialias(ctx, false);
	CGPathRef p = [self newLassoPathFrom:r.origin];
	CGContextAddPath(ctx, p);
	CGContextClip(ctx);
	CGPathRelease(p);
	CGContextSetBlendMode(ctx, kCGBlendModeCopy);
	CGContextDrawImage(ctx, CGRectMake(-NSMinX(r), -NSMinY(r), [image pixelsWide], [image pixelsHigh]), [image CGImage]);
	SWUnlockFocus(out);
	return out;
}

- (void)lassoToPoint:(NSPoint)point event:(SWMouseEvent)event
{
	NSSize s = [_mainImage size];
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
		[SWImageTools clearImage:_bufferImage];
		if (![self selectComponentAt:start])
			[super addRectToRedrawRect:NSInsetRect(bounds, -3, -3)];
		return;
	}

	[SWImageTools clearImage:_bufferImage];
	shapeRect = bounds;
	NSInteger bw = (NSInteger)NSWidth(bounds), bh = (NSInteger)NSHeight(bounds);
	CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
	CGContextRef mctx = CGBitmapContextCreate(NULL, bw, bh, 8, 0, gray, (CGBitmapInfo)kCGImageAlphaNone);
	CGColorSpaceRelease(gray);
	CGContextSetShouldAntialias(mctx, false);
	CGPathRef outline = [self newLassoPathFrom:bounds.origin];
	CGContextAddPath(mctx, outline);
	CGContextSetGrayFillColor(mctx, 1, 1);
	CGContextFillPath(mctx);
	CGPathRelease(outline);
	const unsigned char *bits = CGBitmapContextGetData(mctx);
	size_t mbpr = CGBitmapContextGetBytesPerRow(mctx);
	unsigned char *mask = malloc(bw * bh);
	for (NSInteger ly = 0; ly < bh; ly++)
		for (NSInteger lx = 0; lx < bw; lx++)
			mask[ly * bw + lx] = bits[(bh - 1 - ly) * mbpr + lx] > 127;
	CGContextRelease(mctx);
	[self liftRect:bounds mask:mask];
	free(mask);

	[super addRectToRedrawRect:[self redrawRectForSelection]];
	[self drawNewBorder:nil];
}

#pragma mark Resize handles

// Handles are a constant size on screen, whatever the zoom
- (CGFloat)handleSize
{
	CGFloat scale = [[document paintView] scaleFactor];
	return 8.0 / (scale > 0 ? scale : 1.0);
}

- (NSRect)redrawRectForSelection
{
	CGFloat h = [self handleSize];
	return NSInsetRect(clippingRect, -h - 2, -h - 2);
}

- (NSPoint)corner:(NSInteger)c ofRect:(NSRect)r
{
	// 1 bottom-left, 2 bottom-right, 3 top-left, 4 top-right (image coordinates)
	return NSMakePoint((c == 2 || c == 4) ? NSMaxX(r) : NSMinX(r), (c >= 3) ? NSMaxY(r) : NSMinY(r));
}

- (NSInteger)handleAtPoint:(NSPoint)p
{
	CGFloat reach = [self handleSize] * 0.75 + 1;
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
	[SWImageTools clearImage:out];
	SWLockFocus(out);
	[[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
	[image drawInRect:NSMakeRect(0, 0, size.width, size.height) fromRect:NSZeroRect
			operation:NSCompositingOperationCopy fraction:1.0 respectFlipped:NO hints:nil];
	SWUnlockFocus(out);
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
	if (flags & NSEventModifierFlagShift)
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
	[selectedImage release];
	[selImageSansTransparency release];
	[selImageWithTransparency release];
	selImageSansTransparency = sans;
	selImageWithTransparency = with;
	selectedImage = [(shouldOmitBackground ? with : sans) retain];
	oldOrigin = clippingRect.origin;
	deltax = deltay = 0;
	[resizeSans release]; resizeSans = nil;
	[resizeWith release]; resizeWith = nil;
	resizeCorner = 0;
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
	
	// Running the selection animator
	if (event == MOUSE_DOWN && animationTimer) 
	{
		[animationTimer invalidate];
		animationTimer = nil;
	}
	else if (event == MOUSE_UP && !NSEqualPoints(point, savedPoint)) 
	{
		// We are drawing the frame for the first time
		animationTimer = [NSTimer scheduledTimerWithTimeInterval:0.075 // 75 ms, or 13.33 Hz
														  target:self
														selector:@selector(drawNewBorder:)
														userInfo:nil
														 repeats:YES];		
	} 
	
	// Resizing by a corner handle
	if (isSelected && event == MOUSE_DOWN && !resizeCorner)
	{
		NSInteger c = [self handleAtPoint:point];
		if (c)
			[self beginResizeFromCorner:c];
	}
	if (resizeCorner)
	{
		if (event != MOUSE_DOWN)
			[self resizeToPoint:point];
		if (event == MOUSE_UP)
			[self endResize];
		return nil;
	}
	
	// If the rectangle has already been drawn
	if (isSelected)
	{
		// We checked for the drag because it's possible that the cursor has been dragged outside the 
		// clipping rect in one single event
		if (event == MOUSE_DRAGGED || [[NSBezierPath bezierPathWithRect:clippingRect] containsPoint:point]) 
		{
			if (event == MOUSE_DOWN)
				previousPoint = point;

			deltax += point.x - previousPoint.x;
			deltay += point.y - previousPoint.y;
			
			previousPoint = point;
			
			// Do the moving thing
			[SWImageTools clearImage:bufferImage];
			clippingRect.origin.x = oldOrigin.x + deltax;
			clippingRect.origin.y = oldOrigin.y + deltay;
			
			// Check for the shift key
//			if (flags & NSShiftKeyMask) {				
//				NSUInteger dx = abs(point.x - previousPoint.x);
//				NSUInteger dy = abs(point.y - previousPoint.y);
//				
//				if (dx > dy) {
//					clippingRect.origin.x -= deltax;
//				} else {
//					clippingRect.origin.y -= deltay;
//				}		
//			}
			
			// The clipping rect (and its handles) is the new redraw rect
			[super addRectToRedrawRect:[self redrawRectForSelection]];
			
			// Finally, move the image and stroke it
			[self drawNewBorder:nil];
		} 
		else
			[self tieUpLooseEnds];
	} 
	else if (lassoing)
	{
		// Drawing a freehand outline
		deltax = deltay = 0;
		[self lassoToPoint:point event:event];
	}
	else
	{
		// Still drawing the dotted line
		deltax = deltay = 0;
		[lassoPoints release];
		lassoPoints = nil;

		[SWImageTools clearImage:bufferImage];
		
		// Taking care of the outer bounds of the image
		if (point.x < 0)
			point.x = 0.0;
		if (point.y < 0)
			point.y = 0.0;
		if (point.x > [mainImage size].width)
			point.x = [mainImage size].width;
		if (point.y > [mainImage size].height)
			point.y = [mainImage size].height;
				
		// If this check fails, then they didn't draw a rectangle
		if (!NSEqualPoints(point, savedPoint)) 
		{
			// Set the redraw rectangle
			[super addRedrawRectFromPoint:savedPoint toPoint:point];
			
			// Create the clipping rect based on these two new points
			clippingRect = NSMakeRect(fmin(savedPoint.x, point.x), fmin(savedPoint.y, point.y), 
									  abs(point.x - savedPoint.x), abs(point.y - savedPoint.y));

			if (event == MOUSE_UP) 
			{
				[SWImageTools clearImage:bufferImage];
				[self liftRect:clippingRect mask:NULL];
			}
			oldOrigin = clippingRect.origin;
			
			// Finally, draw the image and the selection
			[self drawNewBorder:nil];
		}
		else if (event == MOUSE_UP)
		{
			// A click, not a drag: select the drawing under it
			[lassoPoints release];
			lassoPoints = nil;
			[self selectComponentAt:point];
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
		[SWImageTools clearImage:_bufferImage];
		SWLockFocus(_bufferImage);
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
	}
	
	// Get the view to perform a redraw to see the new border
	[NSApp sendAction:@selector(refreshImage:)
				   to:nil
				 from:self];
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


- (void)tieUpLooseEnds
{
	if (resizeCorner)
		[self endResize];
	[super tieUpLooseEnds];
	
	if (animationTimer) 
	{
		[animationTimer invalidate];
		animationTimer = nil;
	}
	
	// Before making an undo happen, copy _mainImage to mainImageCopy -- the undo-ing process will revert mainImage
	NSBitmapImageRep *mainImageCopy = nil;
	if (_mainImage)
	{
		[SWImageTools initImageRep:&mainImageCopy withSize:[_mainImage size]];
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

	// Checking to see if references have been made; otherwise causes strange drawing bugs
	if (_mainImage)
	{
		[SWImageTools drawToImage:mainImageCopy
						fromImage:selectedImage 
						  atPoint:NSMakePoint(oldOrigin.x + deltax, oldOrigin.y + deltay)
				  withComposition:YES];

		// Redraw the entire image
		[super addRectToRedrawRect:NSMakeRect(0,0,[mainImageCopy size].width,[mainImageCopy size].height)];
		
		// Finally, move all of mainImageCopy to _mainImage
		[SWImageTools drawToImage:_mainImage fromImage:mainImageCopy withComposition:NO];
	} 
	else
		[super resetRedrawRect];
	
	// Now nuke the buffer image
	if (_bufferImage)
	{
		[SWImageTools clearImage:_bufferImage];
		[_bufferImage release];
		_bufferImage = nil;
	}
	
	// Get rid of references to the selected image
	[self deleteKey];
	[lassoPoints release];
	lassoPoints = nil;
	shapeRect = NSZeroRect;
	
	// Clean up after ourselves
	[mainImageCopy release];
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

// Called from the PaintView when an image is pasted
- (void)setClippingRect:(NSRect)rect forImage:(NSBitmapImageRep *)image withMainImage:(NSBitmapImageRep *)mainImage
{
	[self useMain:mainImage buffer:image];
	deltax = deltay = 0;
	clippingRect = rect;
	oldOrigin = rect.origin;
	isSelected = YES;
	liftedRect = NSZeroRect;	// pasted: nothing was lifted off the canvas
	[lassoPoints release];
	lassoPoints = nil;
	
	// Create the image to paste
	[SWImageTools initImageRep:&selectedImage withSize:[_bufferImage size]];
	SWLockFocus(selectedImage);
	[[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationNone];
	// Create the point to paste at
	NSPoint point = NSMakePoint(clippingRect.origin.x, clippingRect.origin.y + (clippingRect.size.height - selectedImage.size.height));
	[image drawAtPoint:point];
	SWUnlockFocus(selectedImage);
	
	// Make the copies of the image for with/without transparency
	selImageSansTransparency = [selectedImage retain];
	[SWImageTools initImageRep:&selImageWithTransparency withSize:[_bufferImage size]];
	[SWImageTools drawToImage:selImageWithTransparency
					fromImage:selImageSansTransparency 
			  withComposition:NO];
	[SWImageTools stripImage:selImageWithTransparency ofColor:backColor];

	// Which one should we be using?  Let this method decide
	[self updateBackgroundOmission];
	
	// Draw the dotted line around the selected region
	[self drawNewBorder:nil];
	
	// Set the redraw rect!
	[super addRectToRedrawRect:[self redrawRectForSelection]];
	
	// Manually create the timer
	animationTimer = [NSTimer scheduledTimerWithTimeInterval:0.075 // 75 ms, or 13.33 Hz
													  target:self
													selector:@selector(drawNewBorder:)
													userInfo:nil
													 repeats:YES];	
}

- (NSData *)imageData
{
	return [originalImageCopy TIFFRepresentation];
}

- (NSBitmapImageRep *)selectedImage
{
	return selectedImage;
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

// Overridden for right-click
- (BOOL)shouldShowContextualMenu
{
	return YES;
}

- (NSString *)description
{
	return @"Selection";
}

- (void)dealloc
{
	[toolboxController removeObserver:self forKeyPath:@"selectionTransparency"];
	[originalImageCopy release];
	[selectedImage release];
	[selImageWithTransparency release];
	[selImageSansTransparency release];
	[resizeSans release];
	[resizeWith release];
	[lassoPoints release];
	[_mainImage release];
	[_bufferImage release];
	[super dealloc];
}

@end
