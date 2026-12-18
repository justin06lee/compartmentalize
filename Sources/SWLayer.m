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


#import "SWObject.h"
#import "SWLayer.h"
#import "SWImageDataSource.h"
#import <zlib.h>

// How strongly a box is tinted at rest and when it's under the pointer
#define kSWPortalRestTint		0.13
#define kSWPortalHoverTint		0.26

// Safety limits for loading untrusted .compartment archives
#define kSWMaxPortalDepth		64
#define kSWMaxLayersPerCanvas	256
#define kSWMaxPortalsPerCanvas	1024

@interface SWLayer (ArchivePrivate)
- (NSDictionary *)archiveWithDepth:(NSUInteger)depth;
+ (SWLayer *)layerWithArchive:(NSDictionary *)dict depth:(NSUInteger)depth;
@end

@interface SWPortal (ArchivePrivate)
- (NSDictionary *)archiveWithDepth:(NSUInteger)depth;
+ (SWPortal *)portalWithArchive:(NSDictionary *)dict depth:(NSUInteger)depth;
@end

static NSNumber *SWCheckedNumber(id obj)
{
	return [obj isKindOfClass:[NSNumber class]] ? (NSNumber *)obj : nil;
}

static BOOL SWCheckedDouble(id obj, double *outVal)
{
	NSNumber *n = SWCheckedNumber(obj);
	if (!n)
		return NO;
	double v = [n doubleValue];
	if (!isfinite(v))
		return NO;
	if (outVal)
		*outVal = v;
	return YES;
}

static NSString *SWCheckedString(id obj)
{
	return [obj isKindOfClass:[NSString class]] ? (NSString *)obj : nil;
}

static NSData *SWCheckedData(id obj)
{
	return [obj isKindOfClass:[NSData class]] ? (NSData *)obj : nil;
}

static NSArray *SWCheckedArray(id obj)
{
	return [obj isKindOfClass:[NSArray class]] ? (NSArray *)obj : nil;
}

static BOOL SWCheckedRect(id obj, NSRect *outRect, BOOL requirePositiveSize, BOOL capDimension)
{
	NSArray *a = SWCheckedArray(obj);
	if (!a || [a count] < 4)
		return NO;
	double x = 0, y = 0, w = 0, h = 0;
	if (!SWCheckedDouble([a objectAtIndex:0], &x) ||
		!SWCheckedDouble([a objectAtIndex:1], &y) ||
		!SWCheckedDouble([a objectAtIndex:2], &w) ||
		!SWCheckedDouble([a objectAtIndex:3], &h))
		return NO;
	if (fabs(x) > 1e9 || fabs(y) > 1e9)
		return NO;
	if (w < 0.0 || h < 0.0)
		return NO;
	if (requirePositiveSize && (w <= 0.0 || h <= 0.0))
		return NO;
	if (capDimension && (w > (double)kSWMaxCanvasDimension || h > (double)kSWMaxCanvasDimension))
		return NO;
	if (outRect)
		*outRect = NSMakeRect(x, y, w, h);
	return YES;
}

static NSBitmapImageRep *SWCheckedBitmapRep(id obj)
{
	NSData *data = SWCheckedData(obj);
	if (!data || [data length] == 0)
		return nil;
	NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:data];
	if (![rep isKindOfClass:[NSBitmapImageRep class]])
		return nil;
	NSInteger w = [rep pixelsWide];
	NSInteger h = [rep pixelsHigh];
	if (w < 1 || h < 1 || w > kSWMaxCanvasDimension || h > kSWMaxCanvasDimension)
		return nil;
	uint64_t pixels = (uint64_t)w * (uint64_t)h;
	if (pixels > kSWMaxCanvasPixels)
		return nil;
	return rep;
}

// Inflates at most expectedBytes from packed; aborts immediately on any excess
// output so a malicious compressed mask cannot trigger a decompression bomb.
// Tries raw deflate (-MAX_WBITS, used by NSDataCompressionAlgorithmZlib) first,
// then standard zlib wrapper (MAX_WBITS) as a fallback.
static NSData *SWBoundedZlibInflate(NSData *packed, NSUInteger expectedBytes)
{
	if (!packed || [packed length] == 0 || expectedBytes == 0 || expectedBytes > kSWMaxCanvasPixels)
		return nil;
	if ([packed length] > (NSUInteger)UINT_MAX)
		return nil;

	int windowBits[2] = { -MAX_WBITS, MAX_WBITS };
	for (int attempt = 0; attempt < 2; attempt++)
	{
		z_stream strm;
		memset(&strm, 0, sizeof(strm));
		if (inflateInit2(&strm, windowBits[attempt]) != Z_OK)
			continue;

		NSMutableData *out = [NSMutableData dataWithLength:expectedBytes];
		if (!out)
		{
			inflateEnd(&strm);
			return nil;
		}
		unsigned char *dst = [out mutableBytes];
		if (!dst)
		{
			inflateEnd(&strm);
			return nil;
		}

		strm.next_in = (Bytef *)[packed bytes];
		strm.avail_in = (uInt)[packed length];
		NSUInteger produced = 0;
		BOOL ok = NO;

		while (YES)
		{
			if (produced < expectedBytes)
			{
				NSUInteger remain = expectedBytes - produced;
				uInt chunk = (remain > (NSUInteger)UINT_MAX) ? UINT_MAX : (uInt)remain;
				strm.next_out = dst + produced;
				strm.avail_out = chunk;
				uInt prevIn = strm.avail_in;
				int ret = inflate(&strm, Z_NO_FLUSH);
				uInt written = chunk - strm.avail_out;
				produced += written;
				if (ret == Z_STREAM_END)
				{
					ok = (produced == expectedBytes);
					break;
				}
				if (ret != Z_OK)
					break;
				if (written == 0 && strm.avail_in == prevIn)
					break;
			}
			else
			{
				// Already produced expectedBytes; confirm stream ends with zero extra bytes
				unsigned char extra = 0;
				strm.next_out = &extra;
				strm.avail_out = 1;
				uInt prevIn = strm.avail_in;
				int ret = inflate(&strm, Z_NO_FLUSH);
				if (strm.avail_out == 0)
					break; // produced more than expectedBytes
				if (ret == Z_STREAM_END)
				{
					ok = YES;
					break;
				}
				if (ret != Z_OK || strm.avail_in == 0 || strm.avail_in == prevIn)
					break;
			}
		}

		inflateEnd(&strm);
		if (ok)
			return out;
	}
	return nil;
}

static NSArray *SWArrayFromRect(NSRect r)
{
	return [NSArray arrayWithObjects:
			[NSNumber numberWithDouble:r.origin.x], [NSNumber numberWithDouble:r.origin.y],
			[NSNumber numberWithDouble:r.size.width], [NSNumber numberWithDouble:r.size.height], nil];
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
	size_t w = MAX(pixelsWide, (size_t)1);
	size_t h = MAX(pixelsHigh, (size_t)1);
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, space,
											 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
	CGColorSpaceRelease(space);
	if (ctx)
	{
		CGContextTranslateCTM(ctx, 0, (CGFloat)h);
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
@synthesize instances;

- (id)initWithDataSource:(SWImageDataSource *)ds
{
	self = [super init];
	if (self)
	{
		dataSource = [ds retain];
		portals = [[NSMutableArray alloc] init];
		instances = [[NSMutableArray alloc] init];
		undoManager = [[NSUndoManager alloc] init];
		NSNumber *undo = SWCheckedNumber([[NSUserDefaults standardUserDefaults] objectForKey:@"UndoLevels"]);
		NSInteger levels = undo ? MAX(0, [undo integerValue]) : 0;
		[undoManager setLevelsOfUndo:(NSUInteger)levels];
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
	[instances release];
	[objectLibrary release];
	[undoManager removeAllActions];
	[undoManager release];
	[super dealloc];
}


- (NSString *)displayName
{
	if (portal)
		return [portal name] ? [portal name] : NSLocalizedString(@"Box", nil);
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


#pragma mark Objects

- (SWLayer *)topCanvas
{
	SWLayer *l = self;
	while ([l parent])
		l = [l parent];
	return l;
}


- (SWObjectLibrary *)objectLibrary
{
	SWLayer *top = [self topCanvas];
	if (!top->objectLibrary)
		top->objectLibrary = [[SWObjectLibrary alloc] init];
	return top->objectLibrary;
}


- (NSRect)worldRectOfInstance:(SWObjectInstance *)instance
{
	SWObject *o = [[self objectLibrary] objectWithUID:[instance objectUID]];
	if (!o)
		return NSZeroRect;
	return SWInstanceRect(instance, o);
}


- (NSRect)baseRectOfInstance:(SWObjectInstance *)instance
{
	SWObject *o = [[self objectLibrary] objectWithUID:[instance objectUID]];
	if (!o)
		return NSZeroRect;
	return SWInstanceBaseRect(instance, o);
}


- (SWObjectInstance *)instanceAtWorldPoint:(NSPoint)point slop:(NSInteger)slop
{
	SWObjectLibrary *lib = [self objectLibrary];
	for (SWObjectInstance *i in [instances reverseObjectEnumerator])
	{
		SWObject *o = [lib objectWithUID:[i objectUID]];
		if (!o)
			continue;
		// Where the point is on the copy before it was turned
		NSRect base = SWInstanceBaseRect(i, o);
		NSPoint p = SWTurnPoint(point, NSMakePoint(NSMidX(base), NSMidY(base)), -[i rotation]);
		if (!NSPointInRect(p, NSInsetRect(base, -slop, -slop)))
			continue;
		// In the drawing's own pixels, however big it's shown
		CGFloat k = [i scale];
		NSInteger s = (NSInteger)ceil(slop / k);
		if ([o hasInkAtPoint:NSMakePoint((p.x - [i origin].x) / k, (p.y - [i origin].y) / k) slop:s])
			return i;
	}
	return nil;
}


- (SWObjectInstance *)instanceWithUID:(NSString *)anID
{
	for (SWObjectInstance *i in instances)
		if ([[i uid] isEqualToString:anID])
			return i;
	return nil;
}


- (void)insertInstance:(SWObjectInstance *)instance atIndex:(NSUInteger)index
{
	if (!instance || [instances containsObject:instance] || [instances count] >= kSWMaxInstancesPerCanvas)
		return;
	[instances insertObject:instance atIndex:MIN(index, [instances count])];
}


- (void)removeInstance:(SWObjectInstance *)instance
{
	[[instance retain] autorelease];
	[instances removeObject:instance];
}


// Placed objects sit over the layers, in the order they were placed
- (void)drawObjectsInContext:(CGContextRef)ctx worldRect:(NSRect)worldRect
{
	if (![instances count])
		return;
	SWObjectLibrary *lib = [self objectLibrary];
	for (SWObjectInstance *i in instances)
	{
		SWObject *o = [lib objectWithUID:[i objectUID]];
		if (!o)
			continue;
		if (!NSIntersectsRect(SWInstanceRect(i, o), worldRect))
			continue;
		NSRect r = SWInstanceBaseRect(i, o);
		CGFloat turn = [i rotation];
		BOOL askew = turn != 0 && fabs(remainder(turn, M_PI_2)) > 1e-6;
		if ([i scale] == 1.0 && turn == 0)
		{
			CGContextDrawImage(ctx, NSRectToCGRect(r), [[o image] CGImage]);
			continue;
		}
		CGContextSaveGState(ctx);
		if (turn != 0)
		{
			NSPoint a = SWTurnPoint(NSMakePoint(1, 0), NSZeroPoint, turn);	// exact at the quarter turns
			CGContextTranslateCTM(ctx, NSMidX(r), NSMidY(r));
			CGContextConcatCTM(ctx, CGAffineTransformMake(a.x, a.y, -a.y, a.x, 0, 0));
			CGContextTranslateCTM(ctx, -NSMidX(r), -NSMidY(r));
		}
		// Shrunk or tilted ones are smoothed; upright at or above their own
		// size, pixels stay crisp
		if ([i scale] < 1.0 || askew)
			CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
		CGContextDrawImage(ctx, NSRectToCGRect(r), [[o image] CGImage]);
		CGContextRestoreGState(ctx);
	}
}


- (SWPortal *)portalWithUID:(NSString *)anID
{
	for (SWPortal *p in portals)
		if ([[p uid] isEqualToString:anID])
			return p;
	return nil;
}


- (void)addPortal:(SWPortal *)p
{
	if (!p)
		return;
	[portals addObject:p];
	[[p child] setParent:self];
	[[p child] setPortal:p];
}


- (void)removePortal:(SWPortal *)p
{
	if (!p)
		return;
	[[p retain] autorelease];
	[[p child] setParent:nil];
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

	[self drawObjectsInContext:ctx worldRect:worldRect];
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
	return [self archiveWithDepth:0];
}


- (NSDictionary *)archiveWithDepth:(NSUInteger)depth
{
	if (depth > kSWMaxPortalDepth)
		return nil;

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
			if ([sheet uid])
				[ld setObject:[sheet uid] forKey:@"id"];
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
	{
		NSDictionary *pa = [p archiveWithDepth:depth + 1];
		if (pa)
			[portalArchives addObject:pa];
	}
	[dict setObject:portalArchives forKey:@"portals"];

	if ([instances count])
	{
		NSMutableArray *placed = [NSMutableArray array];
		for (SWObjectInstance *i in instances)
			[placed addObject:[i archive]];
		[dict setObject:placed forKey:@"instances"];
	}
	// The document's objects live with the top canvas
	if (depth == 0 && !parent && [[objectLibrary objects] count])
	{
		[dict setObject:[objectLibrary archive] forKey:@"objects"];
		[dict setObject:[NSNumber numberWithInteger:[objectLibrary nextNumber]] forKey:@"nextObjectNumber"];
	}
	return dict;
}


+ (SWLayer *)layerWithArchive:(NSDictionary *)dict
{
	return [self layerWithArchive:dict depth:0];
}


+ (SWLayer *)layerWithArchive:(NSDictionary *)dict depth:(NSUInteger)depth
{
	if (depth > kSWMaxPortalDepth || ![dict isKindOfClass:[NSDictionary class]])
		return nil;

	NSRect frame = NSZeroRect;
	if (SWCheckedRect([dict objectForKey:@"frame"], &frame, NO, YES))
	{
		frame = NSIntegralRect(frame);
		if (NSWidth(frame) > kSWMaxCanvasDimension || NSHeight(frame) > kSWMaxCanvasDimension ||
			(uint64_t)NSWidth(frame) * (uint64_t)NSHeight(frame) > kSWMaxCanvasPixels)
			frame = NSZeroRect;
	}
	else
	{
		frame = NSZeroRect;
	}

	id pngObj = [dict objectForKey:@"pixels"];
	NSBitmapImageRep *rep = nil;
	if (pngObj)
	{
		rep = SWCheckedBitmapRep(pngObj);
		if (!rep)
			return nil;
	}

	// Files from before canvases had colours were always white
	NSColor *canvasColor = [NSColor colorWithCalibratedRed:1 green:1 blue:1 alpha:1];
	NSArray *rgba = SWCheckedArray([dict objectForKey:@"canvasColor"]);
	if (rgba && [rgba count] == 4)
	{
		double cr = 1, cg = 1, cb = 1, ca = 1;
		if (SWCheckedDouble([rgba objectAtIndex:0], &cr) &&
			SWCheckedDouble([rgba objectAtIndex:1], &cg) &&
			SWCheckedDouble([rgba objectAtIndex:2], &cb) &&
			SWCheckedDouble([rgba objectAtIndex:3], &ca))
		{
			cr = MIN(1.0, MAX(0.0, cr));
			cg = MIN(1.0, MAX(0.0, cg));
			cb = MIN(1.0, MAX(0.0, cb));
			ca = MIN(1.0, MAX(0.0, ca));
			canvasColor = [NSColor colorWithCalibratedRed:cr green:cg blue:cb alpha:ca];
		}
	}

	SWImageDataSource *ds = nil;
	if (rep)
		ds = [[SWImageDataSource alloc] initWithBitmap:rep atOrigin:frame.origin canvasColor:canvasColor];
	else
		ds = [[SWImageDataSource alloc] initWithWorldRect:(NSIsEmptyRect(frame) ? NSMakeRect(0, 0, 512, 512) : frame)
											  canvasColor:canvasColor];
	if (!ds)
		return nil;

	SWPaintLayer *background = [[ds paintLayers] objectAtIndex:0];
	NSString *bgName = SWCheckedString([dict objectForKey:@"backgroundName"]);
	if (bgName)
		[background setName:bgName];
	NSNumber *bgVis = SWCheckedNumber([dict objectForKey:@"backgroundVisible"]);
	if (bgVis)
		[background setVisible:[bgVis boolValue]];

	NSArray *above = SWCheckedArray([dict objectForKey:@"layers"]);
	if (above)
	{
		for (id item in above)
		{
			if ([ds layerCount] >= kSWMaxLayersPerCanvas)
				break;
			if (![item isKindOfClass:[NSDictionary class]])
				continue;
			NSDictionary *ld = (NSDictionary *)item;
			NSString *name = SWCheckedString([ld objectForKey:@"name"]);
			SWPaintLayer *sheet = [ds makeLayerNamed:(name ? name : @"")];
			if (!sheet || ![sheet bitmap])
				continue;
			id lpngObj = [ld objectForKey:@"pixels"];
			if (lpngObj)
			{
				NSBitmapImageRep *lrep = SWCheckedBitmapRep(lpngObj);
				if (lrep)
					[SWImageTools drawToImage:[sheet bitmap] fromImage:lrep withComposition:NO];
			}
			NSNumber *vis = SWCheckedNumber([ld objectForKey:@"visible"]);
			if (vis)
				[sheet setVisible:[vis boolValue]];
			NSString *layerID = SWCheckedString([ld objectForKey:@"id"]);
			if ([layerID length] > 0 && [layerID length] <= 64 && ![ds layerWithUID:layerID])
				[sheet setUid:layerID];
			[ds insertLayer:sheet atIndex:[ds layerCount]];
		}
	}

	NSNumber *activeLayerNum = SWCheckedNumber([dict objectForKey:@"activeLayer"]);
	if (activeLayerNum)
		[ds setActiveLayerIndex:[activeLayerNum integerValue]];
	NSNumber *nextLayerNum = SWCheckedNumber([dict objectForKey:@"nextLayerNumber"]);
	if (nextLayerNum)
		[ds setNextLayerNumber:MAX(1, [nextLayerNum integerValue])];
	else
		[ds setNextLayerNumber:(NSInteger)[ds layerCount]];

	SWLayer *layer = [[[SWLayer alloc] initWithDataSource:ds] autorelease];
	[ds release];
	if (!layer)
		return nil;

	NSNumber *next = SWCheckedNumber([dict objectForKey:@"nextPortalNumber"]);
	if (next)
		layer->nextPortalNumber = MAX(1, [next integerValue]);

	NSArray *view = SWCheckedArray([dict objectForKey:@"view"]);
	if (view && [view count] == 3)
	{
		double vx = 0, vy = 0, vs = 0;
		if (SWCheckedDouble([view objectAtIndex:0], &vx) &&
			SWCheckedDouble([view objectAtIndex:1], &vy) &&
			SWCheckedDouble([view objectAtIndex:2], &vs) &&
			vs > 0.0)
		{
			SWViewState state;
			state.center = NSMakePoint(vx, vy);
			state.scale = MIN(64.0, MAX(0.05, vs));
			[layer setViewState:state];
			[layer setHasViewState:YES];
		}
	}

	NSArray *portalList = SWCheckedArray([dict objectForKey:@"portals"]);
	if (portalList)
	{
		for (id item in portalList)
		{
			if ([[layer portals] count] >= kSWMaxPortalsPerCanvas)
				break;
			if (![item isKindOfClass:[NSDictionary class]])
				continue;
			SWPortal *p = [SWPortal portalWithArchive:(NSDictionary *)item depth:depth + 1];
			if (p)
				[layer addPortal:p];
		}
	}

	NSArray *placed = SWCheckedArray([dict objectForKey:@"instances"]);
	for (id item in placed)
	{
		SWObjectInstance *i = [SWObjectInstance instanceWithArchive:item];
		if (i && ![layer instanceWithUID:[i uid]])
			[layer insertInstance:i atIndex:[[layer instances] count]];
	}
	if (depth == 0)
	{
		NSArray *objectList = SWCheckedArray([dict objectForKey:@"objects"]);
		if (objectList)
		{
			layer->objectLibrary = [[SWObjectLibrary alloc] init];
			[layer->objectLibrary loadArchive:objectList];
			NSNumber *nextObject = SWCheckedNumber([dict objectForKey:@"nextObjectNumber"]);
			if (nextObject)
				[layer->objectLibrary setNextNumber:MAX([layer->objectLibrary nextNumber], [nextObject integerValue])];
		}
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
@synthesize uid;

- (id)init
{
	self = [super init];
	if (self)
		uid = [[[NSUUID UUID] UUIDString] copy];
	return self;
}

- (void)dealloc
{
	[child setParent:nil];
	[child setPortal:nil];
	[child release];
	[mask release];
	[name release];
	[uid release];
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

typedef struct {
	NSInteger *items;
	size_t len;
	size_t cap;
} SWPointStack;

static BOOL SWPointStackInit(SWPointStack *s, size_t initialCap)
{
	s->items = malloc(sizeof(NSInteger) * 2 * initialCap);
	if (!s->items)
	{
		s->len = 0;
		s->cap = 0;
		return NO;
	}
	s->len = 0;
	s->cap = initialCap;
	return YES;
}

static BOOL SWPointStackPush(SWPointStack *s, NSInteger px, NSInteger py)
{
	if (s->len == s->cap)
	{
		size_t newCap = 0;
		size_t newBytes = 0;
		if (__builtin_mul_overflow(s->cap, (size_t)2, &newCap) ||
			__builtin_mul_overflow(newCap, sizeof(NSInteger) * 2, &newBytes))
			return NO;
		NSInteger *grown = realloc(s->items, newBytes);
		if (!grown)
			return NO;
		s->items = grown;
		s->cap = newCap;
	}
	s->items[2 * s->len] = px;
	s->items[2 * s->len + 1] = py;
	s->len++;
	return YES;
}

static void SWPointStackFree(SWPointStack *s)
{
	free(s->items);
	s->items = NULL;
	s->len = 0;
	s->cap = 0;
}

#define PIXEL(x, y) (*(uint32_t *)(data + (h - 1 - (y)) * bpr + (x) * 4))

// Scanline flood fill of everything that looks like the pixel at (sx, sy).
// Returns a pixelsWide * pixelsHigh map with 1s in the region (free() it), or
// NULL if the region runs into the edge of the bitmap, i.e. on an infinite
// canvas, it goes on forever. bbox gets minX, minY, maxX, maxY.
static unsigned char *SWFloodEnclosedRegion(NSBitmapImageRep *image, NSInteger sx, NSInteger sy,
											int tolerance, NSInteger bbox[4])
{
	if (!image || [image isPlanar] || [image bitsPerPixel] != 32)
		return NULL;
	NSInteger w = [image pixelsWide];
	NSInteger h = [image pixelsHigh];
	NSInteger bpr = [image bytesPerRow];
	unsigned char *data = [image bitmapData];
	if (w <= 0 || h <= 0 || bpr <= 0 || !data || sx < 0 || sy < 0 || sx >= w || sy >= h)
		return NULL;

	size_t regionBytes = 0;
	if (__builtin_mul_overflow((size_t)w, (size_t)h, &regionBytes))
		return NULL;

	uint32_t seed = PIXEL(sx, sy);
	unsigned char *region = calloc(regionBytes, 1);
	if (!region)
		return NULL;

	SWPointStack stack;
	if (!SWPointStackInit(&stack, 4096))
	{
		free(region);
		return NULL;
	}

	BOOL touchesEdge = NO;
	BOOL oom = NO;
	NSInteger minX = sx, maxX = sx, minY = sy, maxY = sy;

	if (!SWPointStackPush(&stack, sx, sy))
		oom = YES;

	while (stack.len > 0 && !touchesEdge && !oom)
	{
		stack.len--;
		NSInteger x = stack.items[2 * stack.len];
		NSInteger y = stack.items[2 * stack.len + 1];
		if (region[(size_t)y * (size_t)w + (size_t)x] || !SWPixelMatches(PIXEL(x, y), seed, tolerance))
			continue;

		NSInteger left = x, right = x;
		while (left > 0 && !region[(size_t)y * (size_t)w + (size_t)(left - 1)] && SWPixelMatches(PIXEL(left - 1, y), seed, tolerance))
			left--;
		while (right < w - 1 && !region[(size_t)y * (size_t)w + (size_t)(right + 1)] && SWPixelMatches(PIXEL(right + 1, y), seed, tolerance))
			right++;

		if (left == 0 || right == w - 1 || y == 0 || y == h - 1)
		{
			touchesEdge = YES;
			break;
		}

		minX = MIN(minX, left); maxX = MAX(maxX, right);
		minY = MIN(minY, y); maxY = MAX(maxY, y);

		for (NSInteger i = left; i <= right; i++)
			region[(size_t)y * (size_t)w + (size_t)i] = 1;

		for (int dir = -1; dir <= 1; dir += 2)
		{
			NSInteger ny = y + dir;
			if (ny < 0 || ny >= h)
				continue;
			BOOL inSpan = NO;
			for (NSInteger i = left; i <= right; i++)
			{
				BOOL match = !region[(size_t)ny * (size_t)w + (size_t)i] && SWPixelMatches(PIXEL(i, ny), seed, tolerance);
				if (match && !inSpan)
				{
					if (!SWPointStackPush(&stack, i, ny))
					{
						oom = YES;
						break;
					}
					inSpan = YES;
				}
				else if (!match)
				{
					inSpan = NO;
				}
			}
			if (oom)
				break;
		}
	}
	SWPointStackFree(&stack);

	if (touchesEdge || oom)
	{
		free(region);
		return NULL;
	}
	bbox[0] = minX; bbox[1] = minY; bbox[2] = maxX; bbox[3] = maxY;
	return region;
}


BOOL SWImageRegionIsEnclosed(NSBitmapImageRep *image, NSPoint imagePoint)
{
	if (!image || !isfinite(imagePoint.x) || !isfinite(imagePoint.y))
		return NO;
	NSInteger bbox[4];
	unsigned char *region = SWFloodEnclosedRegion(image, (NSInteger)floor(imagePoint.x), (NSInteger)floor(imagePoint.y), 0, bbox);
	BOOL enclosed = (region != NULL);
	free(region);
	return enclosed;
}


+ (SWPortal *)portalFromDataSource:(SWImageDataSource *)ds
						atImagePoint:(NSPoint)point
						  viewportSize:(NSSize)viewport
							  reason:(NSString **)reason
{
	if (!ds || !isfinite(point.x) || !isfinite(point.y))
		return nil;

	// Whatever outline you can see makes the box, whichever layer it's on
	NSBitmapImageRep *image = [ds visibleImage];
	if (!image)
		return nil;
	NSInteger w = [image pixelsWide];
	NSInteger bbox[4];
	unsigned char *region = SWFloodEnclosedRegion(image, (NSInteger)floor(point.x), (NSInteger)floor(point.y), 48, bbox);
	if (!region)
	{
#if TARGET_OS_IPHONE
		if (reason) *reason = NSLocalizedString(@"That shape isn't closed. Close the outline, then tap inside it.", nil);
#else
		if (reason) *reason = NSLocalizedString(@"That shape isn't closed. Close the outline, then click inside it.", nil);
#endif
		return nil;
	}
	NSInteger minX = bbox[0], minY = bbox[1], maxX = bbox[2], maxY = bbox[3];
	NSInteger bw = maxX - minX + 1, bh = maxY - minY + 1;
	if (bw < 8 || bh < 8)
	{
		free(region);
		if (reason) *reason = NSLocalizedString(@"That shape is too small to be a dream box.", nil);
		return nil;
	}

	// Fill in the holes: anything inside the shape that isn't reachable from
	// outside it (writing, doodles) belongs to the box too.
	NSInteger ex0 = minX - 1, ey0 = minY - 1;
	size_t ew = (size_t)bw + 2, eh = (size_t)bh + 2;
	size_t outsideBytes = 0, maskBytes = 0;
	if (__builtin_mul_overflow(ew, eh, &outsideBytes) ||
		__builtin_mul_overflow((size_t)bw, (size_t)bh, &maskBytes))
	{
		free(region);
		return nil;
	}

	unsigned char *outside = calloc(outsideBytes, 1);
	SWPointStack stack;
	if (!outside || !SWPointStackInit(&stack, 4096))
	{
		free(outside);
		free(region);
		return nil;
	}

	BOOL oom = NO;
	for (NSInteger i = 0; i < (NSInteger)ew && !oom; i++)
	{
		NSInteger ys[2] = { 0, (NSInteger)eh - 1 };
		for (int k = 0; k < 2; k++)
		{
			NSInteger ly = ys[k];
			size_t idx = (size_t)ly * ew + (size_t)i;
			if (!outside[idx] && !region[(size_t)(ly + ey0) * (size_t)w + (size_t)(i + ex0)])
			{
				outside[idx] = 1;
				if (!SWPointStackPush(&stack, i, ly)) { oom = YES; break; }
			}
		}
	}
	for (NSInteger j = 1; j < (NSInteger)eh - 1 && !oom; j++)
	{
		NSInteger xs[2] = { 0, (NSInteger)ew - 1 };
		for (int k = 0; k < 2; k++)
		{
			NSInteger lx = xs[k];
			size_t idx = (size_t)j * ew + (size_t)lx;
			if (!outside[idx] && !region[(size_t)(j + ey0) * (size_t)w + (size_t)(lx + ex0)])
			{
				outside[idx] = 1;
				if (!SWPointStackPush(&stack, lx, j)) { oom = YES; break; }
			}
		}
	}

	static const NSInteger dx4[4] = { 1, -1, 0, 0 };
	static const NSInteger dy4[4] = { 0, 0, 1, -1 };
	while (stack.len > 0 && !oom)
	{
		stack.len--;
		NSInteger lx = stack.items[2 * stack.len];
		NSInteger ly = stack.items[2 * stack.len + 1];
		for (int d = 0; d < 4; d++)
		{
			NSInteger nx = lx + dx4[d];
			NSInteger ny = ly + dy4[d];
			if (nx < 0 || ny < 0 || nx >= (NSInteger)ew || ny >= (NSInteger)eh)
				continue;
			size_t nidx = (size_t)ny * ew + (size_t)nx;
			if (outside[nidx] || region[(size_t)(ny + ey0) * (size_t)w + (size_t)(nx + ex0)])
				continue;
			outside[nidx] = 1;
			if (!SWPointStackPush(&stack, nx, ny))
			{
				oom = YES;
				break;
			}
		}
	}

	SWPointStackFree(&stack);
	free(region);
	if (oom)
	{
		free(outside);
		return nil;
	}

	NSMutableData *maskData = [NSMutableData dataWithLength:maskBytes];
	unsigned char *m = maskData ? [maskData mutableBytes] : NULL;
	if (!m)
	{
		free(outside);
		return nil;
	}
	for (NSInteger r = 0; r < bh; r++)
		for (NSInteger c = 0; c < bw; c++)
			m[(size_t)r * (size_t)bw + (size_t)c] = outside[(size_t)(r + 1) * ew + (size_t)(c + 1)] ? 0 : 255;

	free(outside);

	SWPortal *p = [[[SWPortal alloc] init] autorelease];
	NSPoint o = [ds origin];
	p->bounds = NSMakeRect(o.x + minX, o.y + minY, bw, bh);
	p->mask = [maskData retain];

	// The child canvas is centred on its own origin; the box shows the part
	// of it that will fill the window when you dive in.
	CGFloat k = MIN(viewport.width / bw, viewport.height / bh);
	if (!isfinite(k) || k <= 0)
		k = 1.0;
	CGFloat hw = MAX(1.0, round(bw * k));
	CGFloat hh = MAX(1.0, round(bh * k));
	p->homeRect = NSMakeRect(-round(hw / 2.0), -round(hh / 2.0), hw, hh);
	return p;
}


- (BOOL)containsWorldPoint:(NSPoint)point
{
	if (!mask || !isfinite(point.x) || !isfinite(point.y) || !NSPointInRect(point, bounds))
		return NO;
	NSInteger c = (NSInteger)floor(point.x - NSMinX(bounds));
	NSInteger r = (NSInteger)floor(point.y - NSMinY(bounds));
	NSInteger bw = (NSInteger)NSWidth(bounds), bh = (NSInteger)NSHeight(bounds);
	if (c < 0 || r < 0 || c >= bw || r >= bh)
		return NO;
	NSUInteger idx = (NSUInteger)r * (NSUInteger)bw + (NSUInteger)c;
	if (idx >= [mask length])
		return NO;
	return ((const unsigned char *)[mask bytes])[idx] != 0;
}


- (CGImageRef)maskImage
{
	if (!maskImage && mask)
	{
		size_t bw = (size_t)NSWidth(bounds), bh = (size_t)NSHeight(bounds);
		size_t expected = 0;
		if (bw > 0 && bh > 0 && !__builtin_mul_overflow(bw, bh, &expected) && expected <= [mask length])
		{
			CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
			CGDataProviderRef provider = CGDataProviderCreateWithCFData((CFDataRef)mask);
			if (gray && provider)
				maskImage = CGImageCreate(bw, bh, 8, 8, bw, gray, (CGBitmapInfo)kCGImageAlphaNone, provider, NULL, false,
										  kCGRenderingIntentDefault);
			if (provider) CGDataProviderRelease(provider);
			if (gray) CGColorSpaceRelease(gray);
		}
	}
	return maskImage;
}


- (CGAffineTransform)childToParentTransform
{
	CGFloat hw = NSWidth(homeRect);
	CGFloat s = (hw > 0.0) ? (NSWidth(bounds) / hw) : 1.0;
	CGAffineTransform t = CGAffineTransformMakeTranslation(NSMinX(bounds), NSMinY(bounds));
	t = CGAffineTransformScale(t, s, s);
	t = CGAffineTransformTranslate(t, -NSMinX(homeRect), -NSMinY(homeRect));
	return t;
}


- (NSRect)parentRectFromChildRect:(NSRect)r
{
	return NSRectFromCGRect(CGRectApplyAffineTransform(NSRectToCGRect(r), [self childToParentTransform]));
}


- (NSDictionary *)archive
{
	return [self archiveWithDepth:0];
}


- (NSDictionary *)archiveWithDepth:(NSUInteger)depth
{
	// NSUIntegerMax: the box alone, without the canvas inside it
	if (depth > kSWMaxPortalDepth && depth != NSUIntegerMax)
		return nil;

	NSMutableDictionary *dict = [NSMutableDictionary dictionary];
	[dict setObject:SWArrayFromRect(bounds) forKey:@"bounds"];
	[dict setObject:SWArrayFromRect(homeRect) forKey:@"home"];
	if (mask)
	{
		NSData *packed = [mask compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
		if (packed && [packed length] < [mask length])
		{
			[dict setObject:packed forKey:@"mask"];
			[dict setObject:[NSNumber numberWithBool:YES] forKey:@"maskCompressed"];
		}
		else
		{
			[dict setObject:mask forKey:@"mask"];
			[dict setObject:[NSNumber numberWithBool:NO] forKey:@"maskCompressed"];
		}
	}
	if (name)
		[dict setObject:name forKey:@"name"];
	if (uid)
		[dict setObject:uid forKey:@"id"];
	if (child && depth != NSUIntegerMax)
	{
		NSDictionary *childArchive = [child archiveWithDepth:depth];
		if (childArchive)
			[dict setObject:childArchive forKey:@"child"];
	}
	return dict;
}


- (NSDictionary *)archiveWithoutChild
{
	return [self archiveWithDepth:NSUIntegerMax];
}


+ (SWPortal *)portalWithArchive:(NSDictionary *)dict
{
	return [self portalWithArchive:dict depth:0];
}


+ (SWPortal *)portalWithArchive:(NSDictionary *)dict depth:(NSUInteger)depth
{
	if (depth > kSWMaxPortalDepth || ![dict isKindOfClass:[NSDictionary class]])
		return nil;

	NSRect b = NSZeroRect;
	if (!SWCheckedRect([dict objectForKey:@"bounds"], &b, YES, YES))
		return nil;
	b = NSIntegralRect(b);
	if (NSWidth(b) < 1.0 || NSHeight(b) < 1.0 ||
		NSWidth(b) > (CGFloat)kSWMaxCanvasDimension || NSHeight(b) > (CGFloat)kSWMaxCanvasDimension)
		return nil;

	NSUInteger bw = (NSUInteger)NSWidth(b);
	NSUInteger bh = (NSUInteger)NSHeight(b);
	NSUInteger expected = 0;
	if (__builtin_mul_overflow(bw, bh, &expected) || expected == 0 || expected > kSWMaxCanvasPixels)
		return nil;

	NSRect home = NSZeroRect;
	if (!SWCheckedRect([dict objectForKey:@"home"], &home, YES, NO))
		return nil;
	if (NSWidth(home) > 1e7 || NSHeight(home) > 1e7)
		return nil;

	NSData *packed = SWCheckedData([dict objectForKey:@"mask"]);
	if (!packed)
		return nil;

	NSData *raw = nil;
	NSNumber *compressedFlag = SWCheckedNumber([dict objectForKey:@"maskCompressed"]);
	if (compressedFlag)
	{
		if ([compressedFlag boolValue])
			raw = SWBoundedZlibInflate(packed, expected);
		else
			raw = packed;
	}
	else
	{
		// Legacy files without maskCompressed key
		if ([packed length] == expected)
			raw = packed;
		else
			raw = SWBoundedZlibInflate(packed, expected);
	}
	if (!raw || [raw length] != expected)
		return nil;

	SWPortal *p = [[[SWPortal alloc] init] autorelease];
	p->bounds = b;
	p->homeRect = home;
	p->mask = [raw retain];
	NSString *portalName = SWCheckedString([dict objectForKey:@"name"]);
	[p setName:(portalName ? portalName : NSLocalizedString(@"Box", nil))];
	NSString *portalID = SWCheckedString([dict objectForKey:@"id"]);
	if ([portalID length] > 0 && [portalID length] <= 64)
		[p setUid:portalID];

	id childObj = [dict objectForKey:@"child"];
	if ([childObj isKindOfClass:[NSDictionary class]])
	{
		SWLayer *childLayer = [SWLayer layerWithArchive:(NSDictionary *)childObj depth:depth];
		if (childLayer)
			[p setChild:childLayer];
	}
	return p;
}

@end
