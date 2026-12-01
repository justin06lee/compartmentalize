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


#import "SWLayer.h"
#import "SWImageDataSource.h"

// How strongly a box is tinted at rest and when it's under the pointer
#define kSWPortalRestTint		0.13
#define kSWPortalHoverTint		0.26

static NSArray *SWArrayFromRect(NSRect r)
{
	return [NSArray arrayWithObjects:
			[NSNumber numberWithDouble:r.origin.x], [NSNumber numberWithDouble:r.origin.y],
			[NSNumber numberWithDouble:r.size.width], [NSNumber numberWithDouble:r.size.height], nil];
}

static NSRect SWRectFromArray(NSArray *a)
{
	if ([a count] < 4)
		return NSZeroRect;
	return NSMakeRect([[a objectAtIndex:0] doubleValue], [[a objectAtIndex:1] doubleValue],
					  [[a objectAtIndex:2] doubleValue], [[a objectAtIndex:3] doubleValue]);
}


#pragma mark - Drawing helpers

void SWDrawImageUpright(CGContextRef ctx, CGImageRef image, CGRect rect)
{
	if (!image)
		return;
	CGContextSaveGState(ctx);
	CGContextTranslateCTM(ctx, rect.origin.x, rect.origin.y + rect.size.height);
	CGContextScaleCTM(ctx, 1.0, -1.0);
	CGContextDrawImage(ctx, CGRectMake(0, 0, rect.size.width, rect.size.height), image);
	CGContextRestoreGState(ctx);
}


void SWClipToUprightMask(CGContextRef ctx, CGImageRef mask, CGRect rect)
{
	if (!mask)
		return;
	CGAffineTransform flip = CGAffineTransformMake(1, 0, 0, -1, rect.origin.x, rect.origin.y + rect.size.height);
	CGContextConcatCTM(ctx, flip);
	CGContextClipToMask(ctx, CGRectMake(0, 0, rect.size.width, rect.size.height), mask);
	CGContextConcatCTM(ctx, CGAffineTransformInvert(flip));
}


CGContextRef SWCreateFlippedBitmapContext(size_t pixelsWide, size_t pixelsHigh)
{
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGContextRef ctx = CGBitmapContextCreate(NULL, MAX(pixelsWide, 1), MAX(pixelsHigh, 1), 8, 0, space,
											 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
	CGColorSpaceRelease(space);
	if (ctx)
	{
		CGContextTranslateCTM(ctx, 0, pixelsHigh);
		CGContextScaleCTM(ctx, 1.0, -1.0);
	}
	return ctx;
}


#pragma mark - SWLayer

@implementation SWLayer

@synthesize dataSource;
@synthesize portals;
@synthesize parent;
@synthesize portal;
@synthesize undoManager;
@synthesize viewState;
@synthesize hasViewState;

- (id)initWithDataSource:(SWImageDataSource *)ds
{
	self = [super init];
	if (self)
	{
		dataSource = [ds retain];
		portals = [[NSMutableArray alloc] init];
		undoManager = [[NSUndoManager alloc] init];
		NSNumber *undo = [[NSUserDefaults standardUserDefaults] objectForKey:@"UndoLevels"];
		[undoManager setLevelsOfUndo:[undo integerValue]];
		nextPortalNumber = 1;
	}
	return self;
}


- (void)dealloc
{
	for (SWPortal *p in portals)
		[[p child] setParent:nil];
	[dataSource release];
	[portals release];
	[undoManager removeAllActions];
	[undoManager release];
	[super dealloc];
}


- (NSString *)displayName
{
	if (portal)
		return [portal name];
	return NSLocalizedString(@"Canvas", @"Name of the top-level canvas");
}


- (NSArray *)pathFromRoot
{
	NSMutableArray *path = [NSMutableArray array];
	for (SWLayer *l = self; l; l = [l parent])
		[path insertObject:l atIndex:0];
	return path;
}


- (SWPortal *)portalAtWorldPoint:(NSPoint)point
{
	// Smallest box wins, so boxes drawn inside bigger boxes stay reachable
	SWPortal *best = nil;
	CGFloat bestArea = CGFLOAT_MAX;
	for (SWPortal *p in portals)
	{
		if ([p containsWorldPoint:point])
		{
			CGFloat area = NSWidth([p bounds]) * NSHeight([p bounds]);
			if (area < bestArea)
			{
				best = p;
				bestArea = area;
			}
		}
	}
	return best;
}


- (void)addPortal:(SWPortal *)p
{
	[portals addObject:p];
	[[p child] setParent:self];
	[[p child] setPortal:p];
}


- (void)removePortal:(SWPortal *)p
{
	[[p retain] autorelease];
	[portals removeObject:p];
}


// "Box 2" on the top canvas, "Box 2.1" inside it, "Box 2.1.3" deeper still
- (NSString *)nextPortalName
{
	NSInteger n = nextPortalNumber++;
	if (portal && [portal name])
		return [NSString stringWithFormat:@"%@.%ld", [portal name], (long)n];
	return [NSString stringWithFormat:NSLocalizedString(@"Box %ld", @"Default name of a dream box"), (long)n];
}


- (void)drawInContext:(CGContextRef)ctx
		   worldRect:(NSRect)worldRect
	   includeBuffer:(BOOL)includeBuffer
		highlighting:(SWPortal *)highlighted
{
	CGContextSaveGState(ctx);

	// Untouched canvas
	CGContextSetFillColorWithColor(ctx, [[dataSource canvasColor] CGColor]);
	CGContextFillRect(ctx, NSRectToCGRect(worldRect));

	// The layers, bottom up (stored pre-flipped, so a plain draw is upright
	// in our y-down space), with the tool's overlay just over the active one
	CGRect frame = NSRectToCGRect([dataSource worldFrame]);
	NSBitmapImageRep *bufferImage = [dataSource bufferImage];
	NSArray *sheets = [dataSource paintLayers];
	for (NSUInteger i = 0; i < [sheets count]; i++)
	{
		SWPaintLayer *sheet = [sheets objectAtIndex:i];
		if ([sheet visible] && [sheet bitmap])
			CGContextDrawImage(ctx, frame, [[sheet bitmap] CGImage]);
		if (includeBuffer && bufferImage && (NSInteger)i == [dataSource activeLayerIndex])
		{
			NSRect r = (NSRect) { [dataSource origin], NSMakeSize([bufferImage pixelsWide], [bufferImage pixelsHigh]) };
			CGContextDrawImage(ctx, NSRectToCGRect(r), [bufferImage CGImage]);
		}
	}

	[self drawPortalsInContext:ctx worldRect:worldRect highlighting:highlighted];
	
	CGContextRestoreGState(ctx);
}


// The dream boxes: a lavender wash over each box's interior. What's inside
// a box stays inside it until you dive in.
- (void)drawPortalsInContext:(CGContextRef)ctx worldRect:(NSRect)worldRect highlighting:(SWPortal *)highlighted
{
	for (SWPortal *p in portals)
	{
		NSRect b = [p bounds];
		if (!NSIntersectsRect(b, worldRect))
			continue;
		
		CGContextSaveGState(ctx);
		SWClipToUprightMask(ctx, [p maskImage], NSRectToCGRect(b));
		CGFloat alpha = (p == highlighted) ? kSWPortalHoverTint : kSWPortalRestTint;
		CGContextSetRGBFillColor(ctx, 0.56, 0.47, 1.0, alpha);
		CGContextFillRect(ctx, NSRectToCGRect(b));
		CGContextRestoreGState(ctx);
	}
}


#pragma mark Persistence

- (NSDictionary *)archive
{
	NSMutableDictionary *dict = [NSMutableDictionary dictionary];

	// The Background is "pixels", as it always was; layers above it go in
	// "layers", bottom first
	NSArray *sheets = [dataSource paintLayers];
	NSData *png = [[dataSource baseImage] representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
	if (png)
		[dict setObject:png forKey:@"pixels"];
	SWPaintLayer *background = [sheets objectAtIndex:0];
	if ([background name])
		[dict setObject:[background name] forKey:@"backgroundName"];
	[dict setObject:[NSNumber numberWithBool:[background visible]] forKey:@"backgroundVisible"];
	if ([sheets count] > 1)
	{
		NSMutableArray *above = [NSMutableArray array];
		for (NSUInteger i = 1; i < [sheets count]; i++)
		{
			SWPaintLayer *sheet = [sheets objectAtIndex:i];
			NSMutableDictionary *ld = [NSMutableDictionary dictionary];
			NSData *lpng = [[sheet bitmap] representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
			if (lpng)
				[ld setObject:lpng forKey:@"pixels"];
			[ld setObject:([sheet name] ? [sheet name] : @"") forKey:@"name"];
			[ld setObject:[NSNumber numberWithBool:[sheet visible]] forKey:@"visible"];
			[above addObject:ld];
		}
		[dict setObject:above forKey:@"layers"];
	}
	[dict setObject:[NSNumber numberWithInteger:[dataSource activeLayerIndex]] forKey:@"activeLayer"];
	[dict setObject:[NSNumber numberWithInteger:[dataSource nextLayerNumber]] forKey:@"nextLayerNumber"];
	[dict setObject:SWArrayFromRect([dataSource worldFrame]) forKey:@"frame"];
	NSColor *c = [[dataSource canvasColor] colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (c)
		[dict setObject:[NSArray arrayWithObjects:[NSNumber numberWithDouble:[c redComponent]],
						 [NSNumber numberWithDouble:[c greenComponent]], [NSNumber numberWithDouble:[c blueComponent]],
						 [NSNumber numberWithDouble:[c alphaComponent]], nil]
				 forKey:@"canvasColor"];
	[dict setObject:[NSNumber numberWithInteger:nextPortalNumber] forKey:@"nextPortalNumber"];
	if (hasViewState)
		[dict setObject:[NSArray arrayWithObjects:
						 [NSNumber numberWithDouble:viewState.center.x],
						 [NSNumber numberWithDouble:viewState.center.y],
						 [NSNumber numberWithDouble:viewState.scale], nil]
				 forKey:@"view"];

	NSMutableArray *portalArchives = [NSMutableArray array];
	for (SWPortal *p in portals)
		[portalArchives addObject:[p archive]];
	[dict setObject:portalArchives forKey:@"portals"];
	return dict;
}


+ (SWLayer *)layerWithArchive:(NSDictionary *)dict
{
	if (![dict isKindOfClass:[NSDictionary class]])
		return nil;

	NSRect frame = SWRectFromArray([dict objectForKey:@"frame"]);
	NSData *png = [dict objectForKey:@"pixels"];
	NSBitmapImageRep *rep = png ? [NSBitmapImageRep imageRepWithData:png] : nil;

	// Files from before canvases had colours were always white
	NSArray *rgba = [dict objectForKey:@"canvasColor"];
	NSColor *canvasColor = ([rgba count] == 4)
		? [NSColor colorWithCalibratedRed:[[rgba objectAtIndex:0] doubleValue] green:[[rgba objectAtIndex:1] doubleValue]
									 blue:[[rgba objectAtIndex:2] doubleValue] alpha:[[rgba objectAtIndex:3] doubleValue]]
		: [NSColor colorWithCalibratedRed:1 green:1 blue:1 alpha:1];
	
	SWImageDataSource *ds = nil;
	if (rep)
		ds = [[SWImageDataSource alloc] initWithBitmap:rep atOrigin:frame.origin];
	else
		ds = [[SWImageDataSource alloc] initWithWorldRect:NSIsEmptyRect(frame) ? NSMakeRect(0, 0, 512, 512) : frame];

	[ds setCanvasColor:canvasColor];

	SWPaintLayer *background = [[ds paintLayers] objectAtIndex:0];
	if ([[dict objectForKey:@"backgroundName"] isKindOfClass:[NSString class]])
		[background setName:[dict objectForKey:@"backgroundName"]];
	if ([dict objectForKey:@"backgroundVisible"])
		[background setVisible:[[dict objectForKey:@"backgroundVisible"] boolValue]];
	NSArray *above = [dict objectForKey:@"layers"];
	if ([above isKindOfClass:[NSArray class]])
	{
		for (NSDictionary *ld in above)
		{
			if (![ld isKindOfClass:[NSDictionary class]])
				continue;
			NSString *name = [ld objectForKey:@"name"];
			SWPaintLayer *sheet = [ds makeLayerNamed:[name isKindOfClass:[NSString class]] ? name : @""];
			NSData *lpng = [ld objectForKey:@"pixels"];
			NSBitmapImageRep *lrep = lpng ? [NSBitmapImageRep imageRepWithData:lpng] : nil;
			if (lrep)
				[SWImageTools drawToImage:[sheet bitmap] fromImage:lrep withComposition:NO];
			if ([ld objectForKey:@"visible"])
				[sheet setVisible:[[ld objectForKey:@"visible"] boolValue]];
			[ds insertLayer:sheet atIndex:[ds layerCount]];
		}
	}
	if ([dict objectForKey:@"activeLayer"])
		[ds setActiveLayerIndex:[[dict objectForKey:@"activeLayer"] integerValue]];
	if ([dict objectForKey:@"nextLayerNumber"])
		[ds setNextLayerNumber:MAX(1, [[dict objectForKey:@"nextLayerNumber"] integerValue])];
	else
		[ds setNextLayerNumber:[ds layerCount]];

	SWLayer *layer = [[[SWLayer alloc] initWithDataSource:ds] autorelease];
	[ds release];

	NSNumber *next = [dict objectForKey:@"nextPortalNumber"];
	if (next)
		layer->nextPortalNumber = MAX(1, [next integerValue]);

	NSArray *view = [dict objectForKey:@"view"];
	if ([view count] == 3)
	{
		SWViewState state;
		state.center = NSMakePoint([[view objectAtIndex:0] doubleValue], [[view objectAtIndex:1] doubleValue]);
		state.scale = [[view objectAtIndex:2] doubleValue];
		if (state.scale > 0)
		{
			[layer setViewState:state];
			[layer setHasViewState:YES];
		}
	}

	for (NSDictionary *pd in [dict objectForKey:@"portals"])
	{
		SWPortal *p = [SWPortal portalWithArchive:pd];
		if (p)
			[layer addPortal:p];
	}
	return layer;
}

@end


#pragma mark - SWPortal

@implementation SWPortal

@synthesize bounds;
@synthesize homeRect;
@synthesize child;
@synthesize name;

- (void)dealloc
{
	[child setParent:nil];
	[child setPortal:nil];
	[child release];
	[mask release];
	[name release];
	if (maskImage) CGImageRelease(maskImage);
	[super dealloc];
}


// Is this pixel "the same" as the one the user clicked?
static inline BOOL SWPixelMatches(uint32_t a, uint32_t b, int tolerance)
{
	for (int shift = 0; shift < 32; shift += 8)
	{
		int ca = (a >> shift) & 0xFF;
		int cb = (b >> shift) & 0xFF;
		if (abs(ca - cb) > tolerance)
			return NO;
	}
	return YES;
}

#define PIXEL(x, y) (*(uint32_t *)(data + (h - 1 - (y)) * bpr + (x) * 4))
#define PUSH(px, py) do { \
	if (stackLen == stackCap) { stackCap *= 2; stack = realloc(stack, sizeof(NSInteger) * 2 * stackCap); } \
	stack[2 * stackLen] = (px); stack[2 * stackLen + 1] = (py); stackLen++; } while (0)

// Scanline flood fill of everything that looks like the pixel at (sx, sy).
// Returns a pixelsWide * pixelsHigh map with 1s in the region (free() it), or
// NULL if the region runs into the edge of the bitmap, i.e. on an infinite
// canvas, it goes on forever. bbox gets minX, minY, maxX, maxY.
static unsigned char *SWFloodEnclosedRegion(NSBitmapImageRep *image, NSInteger sx, NSInteger sy,
											int tolerance, NSInteger bbox[4])
{
	NSInteger w = [image pixelsWide];
	NSInteger h = [image pixelsHigh];
	NSInteger bpr = [image bytesPerRow];
	unsigned char *data = [image bitmapData];
	if (sx < 0 || sy < 0 || sx >= w || sy >= h || [image bitsPerPixel] != 32)
		return NULL;
	
	uint32_t seed = PIXEL(sx, sy);
	unsigned char *region = calloc(w * h, 1);
	NSInteger stackCap = 4096, stackLen = 0;
	NSInteger *stack = malloc(sizeof(NSInteger) * 2 * stackCap);
	BOOL touchesEdge = NO;
	NSInteger minX = sx, maxX = sx, minY = sy, maxY = sy;
	
	PUSH(sx, sy);
	while (stackLen > 0 && !touchesEdge)
	{
		stackLen--;
		NSInteger x = stack[2 * stackLen], y = stack[2 * stackLen + 1];
		if (region[y * w + x] || !SWPixelMatches(PIXEL(x, y), seed, tolerance))
			continue;
		
		NSInteger left = x, right = x;
		while (left > 0 && !region[y * w + left - 1] && SWPixelMatches(PIXEL(left - 1, y), seed, tolerance))
			left--;
		while (right < w - 1 && !region[y * w + right + 1] && SWPixelMatches(PIXEL(right + 1, y), seed, tolerance))
			right++;
		
		if (left == 0 || right == w - 1 || y == 0 || y == h - 1)
			touchesEdge = YES;
		
		minX = MIN(minX, left); maxX = MAX(maxX, right);
		minY = MIN(minY, y); maxY = MAX(maxY, y);
		
		for (NSInteger i = left; i <= right; i++)
		{
			region[y * w + i] = 1;
			if (y > 0 && !region[(y - 1) * w + i]) PUSH(i, y - 1);
			if (y < h - 1 && !region[(y + 1) * w + i]) PUSH(i, y + 1);
		}
	}
	free(stack);
	
	if (touchesEdge)
	{
		free(region);
		return NULL;
	}
	bbox[0] = minX; bbox[1] = minY; bbox[2] = maxX; bbox[3] = maxY;
	return region;
}


BOOL SWImageRegionIsEnclosed(NSBitmapImageRep *image, NSPoint imagePoint)
{
	NSInteger bbox[4];
	unsigned char *region = SWFloodEnclosedRegion(image, (NSInteger)floor(imagePoint.x), (NSInteger)floor(imagePoint.y), 0, bbox);
	free(region);
	return region != NULL;
}


+ (SWPortal *)portalFromDataSource:(SWImageDataSource *)ds
						atImagePoint:(NSPoint)point
						  viewportSize:(NSSize)viewport
							  reason:(NSString **)reason
{
	// Whatever outline you can see makes the box, whichever layer it's on
	NSBitmapImageRep *image = [ds visibleImage];
	NSInteger w = [image pixelsWide];
	NSInteger bbox[4];
	unsigned char *region = SWFloodEnclosedRegion(image, (NSInteger)floor(point.x), (NSInteger)floor(point.y), 48, bbox);
	if (!region)
	{
		if (reason) *reason = NSLocalizedString(@"That shape isn't closed. Close the outline, then click inside it.", nil);
		return nil;
	}
	NSInteger minX = bbox[0], minY = bbox[1], maxX = bbox[2], maxY = bbox[3];
	NSInteger stackCap = 4096, stackLen = 0;
	NSInteger *stack = malloc(sizeof(NSInteger) * 2 * stackCap);
	
	NSInteger bw = maxX - minX + 1, bh = maxY - minY + 1;
	if (bw < 8 || bh < 8)
	{
		free(region);
		free(stack);
		if (reason) *reason = NSLocalizedString(@"That shape is too small to be a dream box.", nil);
		return nil;
	}

	// Fill in the holes: anything inside the shape that isn't reachable from
	// outside it (writing, doodles) belongs to the box too.
	NSInteger ex0 = minX - 1, ey0 = minY - 1;
	NSInteger ew = bw + 2, eh = bh + 2;
	unsigned char *outside = calloc(ew * eh, 1);
	stackLen = 0;
	for (NSInteger i = 0; i < ew; i++) { PUSH(i, 0); PUSH(i, eh - 1); }
	for (NSInteger j = 0; j < eh; j++) { PUSH(0, j); PUSH(ew - 1, j); }
	while (stackLen > 0)
	{
		stackLen--;
		NSInteger lx = stack[2 * stackLen], ly = stack[2 * stackLen + 1];
		if (lx < 0 || ly < 0 || lx >= ew || ly >= eh)
			continue;
		if (outside[ly * ew + lx] || region[(ly + ey0) * w + (lx + ex0)])
			continue;
		outside[ly * ew + lx] = 1;
		PUSH(lx + 1, ly); PUSH(lx - 1, ly); PUSH(lx, ly + 1); PUSH(lx, ly - 1);
	}

	NSMutableData *maskData = [NSMutableData dataWithLength:bw * bh];
	unsigned char *m = [maskData mutableBytes];
	for (NSInteger r = 0; r < bh; r++)
		for (NSInteger c = 0; c < bw; c++)
			m[r * bw + c] = outside[(r + 1) * ew + (c + 1)] ? 0 : 255;

	free(outside);
	free(region);
	free(stack);

	SWPortal *p = [[[SWPortal alloc] init] autorelease];
	NSPoint o = [ds origin];
	p->bounds = NSMakeRect(o.x + minX, o.y + minY, bw, bh);
	p->mask = [maskData retain];

	// The child canvas is centred on its own origin; the box shows the part
	// of it that will fill the window when you dive in.
	CGFloat k = MIN(viewport.width / bw, viewport.height / bh);
	if (!isfinite(k) || k <= 0)
		k = 1.0;
	p->homeRect = NSMakeRect(-round(bw * k / 2), -round(bh * k / 2), round(bw * k), round(bh * k));
	return p;
}


- (BOOL)containsWorldPoint:(NSPoint)point
{
	if (!NSPointInRect(point, bounds))
		return NO;
	NSInteger c = (NSInteger)floor(point.x - NSMinX(bounds));
	NSInteger r = (NSInteger)floor(point.y - NSMinY(bounds));
	NSInteger bw = (NSInteger)NSWidth(bounds), bh = (NSInteger)NSHeight(bounds);
	if (c < 0 || r < 0 || c >= bw || r >= bh)
		return NO;
	return ((const unsigned char *)[mask bytes])[r * bw + c] != 0;
}


- (CGImageRef)maskImage
{
	if (!maskImage && mask)
	{
		size_t bw = (size_t)NSWidth(bounds), bh = (size_t)NSHeight(bounds);
		CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
		CGDataProviderRef provider = CGDataProviderCreateWithCFData((CFDataRef)mask);
		maskImage = CGImageCreate(bw, bh, 8, 8, bw, gray, (CGBitmapInfo)kCGImageAlphaNone, provider, NULL, false,
								  kCGRenderingIntentDefault);
		CGDataProviderRelease(provider);
		CGColorSpaceRelease(gray);
	}
	return maskImage;
}


- (CGAffineTransform)childToParentTransform
{
	CGFloat s = NSWidth(bounds) / NSWidth(homeRect);
	CGAffineTransform t = CGAffineTransformMakeTranslation(NSMinX(bounds), NSMinY(bounds));
	t = CGAffineTransformScale(t, s, s);
	t = CGAffineTransformTranslate(t, -NSMinX(homeRect), -NSMinY(homeRect));
	return t;
}


- (NSPoint)parentPointFromChildPoint:(NSPoint)p
{
	return NSPointFromCGPoint(CGPointApplyAffineTransform(NSPointToCGPoint(p), [self childToParentTransform]));
}


- (NSRect)parentRectFromChildRect:(NSRect)r
{
	return NSRectFromCGRect(CGRectApplyAffineTransform(NSRectToCGRect(r), [self childToParentTransform]));
}


- (NSDictionary *)archive
{
	NSMutableDictionary *dict = [NSMutableDictionary dictionary];
	[dict setObject:SWArrayFromRect(bounds) forKey:@"bounds"];
	[dict setObject:SWArrayFromRect(homeRect) forKey:@"home"];
	NSData *packed = [mask compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
	[dict setObject:(packed ? packed : mask) forKey:@"mask"];
	if (name)
		[dict setObject:name forKey:@"name"];
	if (child)
		[dict setObject:[child archive] forKey:@"child"];
	return dict;
}


+ (SWPortal *)portalWithArchive:(NSDictionary *)dict
{
	if (![dict isKindOfClass:[NSDictionary class]])
		return nil;

	NSRect b = NSIntegralRect(SWRectFromArray([dict objectForKey:@"bounds"]));
	NSRect home = SWRectFromArray([dict objectForKey:@"home"]);
	NSData *packed = [dict objectForKey:@"mask"];
	NSUInteger expected = (NSUInteger)(NSWidth(b) * NSHeight(b));
	if (NSIsEmptyRect(b) || NSIsEmptyRect(home) || !packed)
		return nil;

	NSData *raw = packed;
	if ([packed length] != expected)
		raw = [packed decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
	if ([raw length] != expected)
		return nil;

	SWPortal *p = [[[SWPortal alloc] init] autorelease];
	p->bounds = b;
	p->homeRect = home;
	p->mask = [raw retain];
	[p setName:[dict objectForKey:@"name"]];

	NSDictionary *childDict = [dict objectForKey:@"child"];
	if (childDict)
		[p setChild:[SWLayer layerWithArchive:childDict]];
	return p;
}

@end
