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


#import "SWBoardSync.h"
#import "SWDocument.h"
#import "SWLayer.h"
#import "SWImageDataSource.h"
#import "SWTileCache.h"
#import "SWToolbox.h"
#import "SWObject.h"

#define kSWTile				64
#define kSWMaxWorld			1e7
#define kSWMaxLayerName		200
#define kSWMaxOpsPerBatch	4096
#define kSWMaxLayers		256
#define kSWMaxBoxes			1024


#pragma mark - What was last in sync

// A layer's pixels as last sent or received: world-anchored, rows top-down,
// untouched Background canvas stored as 0
@interface SWShadow : NSObject
{
@public
	NSMutableData *pixels;
	NSInteger x, y, w, h;
}
@end

@implementation SWShadow
- (void)dealloc
{
	[pixels release];
	[super dealloc];
}

// Cover exactly this frame, keeping what's known where the old one overlaps
- (BOOL)reframeToX:(NSInteger)nx y:(NSInteger)ny w:(NSInteger)nw h:(NSInteger)nh
{
	if (pixels && nx == x && ny == y && nw == w && nh == h)
		return YES;
	NSMutableData *fresh = [[NSMutableData alloc] initWithLength:(NSUInteger)nw * (NSUInteger)nh * 4];
	if (!fresh)
		return NO;
	if (pixels)
	{
		NSInteger ox0 = MAX(x, nx), ox1 = MIN(x + w, nx + nw);
		NSInteger oy0 = MAX(y, ny), oy1 = MIN(y + h, ny + nh);
		const uint32_t *src = [pixels bytes];
		uint32_t *dst = [fresh mutableBytes];
		for (NSInteger wy = oy0; ox1 > ox0 && wy < oy1; wy++)
			memcpy(dst + (wy - ny) * nw + (ox0 - nx), src + (wy - y) * w + (ox0 - x), (size_t)(ox1 - ox0) * 4);
	}
	[pixels release];
	pixels = fresh;
	x = nx; y = ny; w = nw; h = nh;
	return YES;
}
@end


@interface SWCanvasRecord : NSObject
{
@public
	NSDictionary *structure;
	NSMutableDictionary *shadows;	// layer id -> SWShadow
}
@end

@implementation SWCanvasRecord
- (id)init
{
	self = [super init];
	if (self)
		shadows = [[NSMutableDictionary alloc] init];
	return self;
}
- (void)dealloc
{
	[structure release];
	[shadows release];
	[super dealloc];
}
@end


#pragma mark - Checked reading of ops

static NSString *SWStr(NSDictionary *d, NSString *k)
{
	id v = [d objectForKey:k];
	return [v isKindOfClass:[NSString class]] && [(NSString *)v length] <= 256 ? v : nil;
}

static NSNumber *SWNum(NSDictionary *d, NSString *k)
{
	id v = [d objectForKey:k];
	return [v isKindOfClass:[NSNumber class]] ? v : nil;
}

static NSArray *SWRGBA(NSColor *color)
{
	NSColor *c = [color colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (!c)
		return [NSArray arrayWithObjects:@1.0, @1.0, @1.0, @1.0, nil];
	return [NSArray arrayWithObjects:[NSNumber numberWithDouble:[c redComponent]], [NSNumber numberWithDouble:[c greenComponent]],
			[NSNumber numberWithDouble:[c blueComponent]], [NSNumber numberWithDouble:[c alphaComponent]], nil];
}


@interface SWBoardSync (Private)
- (SWCanvasRecord *)recordForKey:(NSString *)key;
- (NSDictionary *)structureOf:(SWLayer *)canvas;
- (void)forEachCanvas:(void (^)(SWLayer *canvas, NSString *key))block;
- (NSData *)diffLayer:(SWPaintLayer *)sheet ofCanvas:(SWLayer *)canvas record:(SWCanvasRecord *)record;
- (void)applyOp:(NSDictionary *)op;
@end


@implementation SWBoardSync

- (id)initWithDocument:(SWDocument *)doc
{
	self = [super init];
	if (self)
	{
		document = doc;
		records = [[NSMutableDictionary alloc] init];
		pixelKeys = [[NSMutableSet alloc] init];
		objectRecords = [[NSMutableDictionary alloc] init];
	}
	return self;
}


- (void)dealloc
{
	[records release];
	[pixelKeys release];
	[objectRecords release];
	[super dealloc];
}


+ (NSString *)keyForCanvas:(SWLayer *)canvas
{
	if (![canvas portal])
		return @"";
	return [[canvas portal] uid] ? [[canvas portal] uid] : @"?";
}


- (void)forEachCanvas:(void (^)(SWLayer *, NSString *))block
{
	SWLayer *root = [document rootLayer];
	if (!root)
		return;
	NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
	while ([queue count])
	{
		SWLayer *l = [[[queue objectAtIndex:0] retain] autorelease];
		[queue removeObjectAtIndex:0];
		block(l, [SWBoardSync keyForCanvas:l]);
		for (SWPortal *p in [l portals])
			if ([p child])
				[queue addObject:[p child]];
	}
}


- (SWLayer *)canvasForKey:(NSString *)key create:(BOOL)create
{
	SWLayer *root = [document rootLayer];
	if ([key length] == 0)
		return root;
	NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
	while ([queue count])
	{
		SWLayer *l = [queue objectAtIndex:0];
		[queue removeObjectAtIndex:0];
		SWPortal *p = [l portalWithUID:key];
		if (p)
		{
			if ([p child] || !create)
				return [p child];
			SWLayer *child = [document canvasInsidePortal:p of:l];
			if (child)
			{
				// Born from someone else's change: as it is now, it's in sync
				SWCanvasRecord *r = [self recordForKey:key];
				[r->structure release];
				r->structure = [[self structureOf:child] retain];
			}
			return child;
		}
		for (SWPortal *q in [l portals])
			if ([q child])
				[queue addObject:[q child]];
	}
	return nil;
}


- (SWCanvasRecord *)recordForKey:(NSString *)key
{
	SWCanvasRecord *r = [records objectForKey:key];
	if (!r)
	{
		r = [[[SWCanvasRecord alloc] init] autorelease];
		[records setObject:r forKey:key];
	}
	return r;
}


- (NSDictionary *)structureOf:(SWLayer *)canvas
{
	SWImageDataSource *ds = [canvas dataSource];
	NSMutableArray *order = [NSMutableArray array];
	NSMutableDictionary *props = [NSMutableDictionary dictionary];
	for (SWPaintLayer *l in [ds paintLayers])
	{
		NSString *uid = [l uid] ? [l uid] : @"";
		[order addObject:uid];
		[props setObject:[NSArray arrayWithObjects:([l name] ? [l name] : @""), [NSNumber numberWithBool:[l visible]], nil]
				  forKey:uid];
	}
	NSMutableArray *boxes = [NSMutableArray array];
	for (SWPortal *p in [canvas portals])
		if ([p uid])
			[boxes addObject:[p uid]];
	NSMutableArray *placed = [NSMutableArray array];
	for (SWObjectInstance *i in [canvas instances])
		[placed addObject:[NSArray arrayWithObjects:[i uid], [i objectUID],
						   [NSNumber numberWithDouble:[i origin].x], [NSNumber numberWithDouble:[i origin].y],
						   [NSNumber numberWithDouble:[i scale]], [NSNumber numberWithDouble:[i rotation]], nil]];
	NSMutableDictionary *boxNames = [NSMutableDictionary dictionary];
	for (SWPortal *p in [canvas portals])
		if ([p uid])
			[boxNames setObject:([p name] ? [p name] : @"") forKey:[p uid]];
	return [NSDictionary dictionaryWithObjectsAndKeys:
			order, @"order", props, @"props", boxes, @"boxes", boxNames, @"boxNames", placed, @"inst",
			[NSNumber numberWithUnsignedInt:[ds canvasPixel]], @"paper", nil];
}


#pragma mark Baseline

- (void)snapshotLayer:(SWPaintLayer *)sheet ofCanvas:(SWLayer *)canvas into:(SWCanvasRecord *)record
{
	// Comparing against an empty shadow fills it with what's there, unsent
	SWShadow *s = [[[SWShadow alloc] init] autorelease];
	[record->shadows setObject:s forKey:[sheet uid]];
	(void)[self diffLayer:sheet ofCanvas:canvas record:record];
}


- (NSArray *)objectStateOf:(SWObject *)o
{
	return [NSArray arrayWithObjects:[NSNumber numberWithUnsignedInteger:[o revision]], [o name] ? [o name] : @"",
			[NSValue valueWithPointer:o], nil];
}


- (void)takeBaseline
{
	[records removeAllObjects];
	[pixelKeys removeAllObjects];
	[objectRecords removeAllObjects];
	for (SWObject *o in [[[document rootLayer] objectLibrary] objects])
		[objectRecords setObject:[self objectStateOf:o] forKey:[o uid]];
	[self forEachCanvas:^(SWLayer *canvas, NSString *key) {
		SWCanvasRecord *r = [self recordForKey:key];
		[r->structure release];
		r->structure = [[self structureOf:canvas] retain];
		for (SWPaintLayer *sheet in [[canvas dataSource] paintLayers])
			[self snapshotLayer:sheet ofCanvas:canvas into:r];
	}];
}


#pragma mark Finding what changed here

- (void)appendStructureOpsOf:(SWLayer *)canvas key:(NSString *)key record:(SWCanvasRecord *)record to:(NSMutableArray *)ops
{
	NSDictionary *now = [self structureOf:canvas];
	NSDictionary *was = record->structure;
	if (was && [was isEqualToDictionary:now])
		return;

	SWImageDataSource *ds = [canvas dataSource];
	if (!was || ![[was objectForKey:@"paper"] isEqual:[now objectForKey:@"paper"]])
		[ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"color", @"o", key, @"c", SWRGBA([ds canvasColor]), @"rgba", nil]];

	NSArray *oldOrder = was ? [was objectForKey:@"order"] : [NSArray arrayWithObject:@"bg"];
	NSDictionary *oldProps = was ? [was objectForKey:@"props"] : [NSDictionary dictionary];
	NSArray *newOrder = [now objectForKey:@"order"];
	NSDictionary *newProps = [now objectForKey:@"props"];

	for (NSString *uid in oldOrder)
		if (![newOrder containsObject:uid])
			[ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"layer-", @"o", key, @"c", uid, @"id", nil]];

	for (NSUInteger i = 0; i < [newOrder count]; i++)
	{
		NSString *uid = [newOrder objectAtIndex:i];
		NSArray *p = [newProps objectForKey:uid];
		if (![oldOrder containsObject:uid])
		{
			NSMutableDictionary *op = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"layer+", @"o", key, @"c", uid, @"id",
									   [p objectAtIndex:0], @"name", [p objectAtIndex:1], @"vis", nil];
			if (i > 0)
				[op setObject:[newOrder objectAtIndex:i - 1] forKey:@"after"];
			[ops addObject:op];
		}
		else if (![[oldProps objectForKey:uid] isEqual:p])
		{
			[ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"props", @"o", key, @"c", uid, @"id",
							[p objectAtIndex:0], @"name", [p objectAtIndex:1], @"vis", nil]];
		}
	}

	NSMutableArray *oldCommon = [NSMutableArray array], *newCommon = [NSMutableArray array];
	for (NSString *uid in oldOrder)
		if ([newOrder containsObject:uid])
			[oldCommon addObject:uid];
	for (NSString *uid in newOrder)
		if ([oldOrder containsObject:uid])
			[newCommon addObject:uid];
	if (![oldCommon isEqualToArray:newCommon])
		[ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"order", @"o", key, @"c", newOrder, @"ids", nil]];

	// Placed objects: new ones, moved ones, removed ones
	NSMutableDictionary *oldPlaced = [NSMutableDictionary dictionary];
	for (NSArray *e in (was ? [was objectForKey:@"inst"] : [NSArray array]))
		[oldPlaced setObject:e forKey:[e objectAtIndex:0]];
	NSMutableSet *nowIDs = [NSMutableSet set];
	for (NSArray *e in [now objectForKey:@"inst"])
	{
		NSString *uid = [e objectAtIndex:0];
		[nowIDs addObject:uid];
		NSArray *before = [oldPlaced objectForKey:uid];
		// "s", the size, is left out at 1 so apps from before sizes read the rest the same
		NSNumber *scale = [e objectAtIndex:4];
		NSMutableDictionary *op = nil;
		if (!before)
			op = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"inst+", @"o", key, @"c", uid, @"id",
				  [e objectAtIndex:1], @"obj", [e objectAtIndex:2], @"x", [e objectAtIndex:3], @"y", nil];
		else if (![before isEqualToArray:e])
			op = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"inst@", @"o", key, @"c", uid, @"id",
				  [e objectAtIndex:2], @"x", [e objectAtIndex:3], @"y", nil];
		if (op && ([scale doubleValue] != 1.0 || ([before count] > 4 && [[before objectAtIndex:4] doubleValue] != 1.0)))
			[op setObject:scale forKey:@"s"];
		// "r", how far it's turned, likewise left out at 0
		NSNumber *turn = [e count] > 5 ? [e objectAtIndex:5] : nil;
		if (op && turn && ([turn doubleValue] != 0 || ([before count] > 5 && [[before objectAtIndex:5] doubleValue] != 0)))
			[op setObject:turn forKey:@"r"];
		if (op)
			[ops addObject:op];
	}
	for (NSString *uid in oldPlaced)
		if (![nowIDs containsObject:uid])
			[ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"inst-", @"o", key, @"c", uid, @"id", nil]];

	NSArray *oldBoxes = was ? [was objectForKey:@"boxes"] : [NSArray array];
	NSArray *newBoxes = [now objectForKey:@"boxes"];
	for (NSString *uid in oldBoxes)
		if (![newBoxes containsObject:uid])
			[ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"box-", @"o", key, @"c", uid, @"id", nil]];
	for (NSString *uid in newBoxes)
		if (![oldBoxes containsObject:uid])
		{
			NSDictionary *box = [[canvas portalWithUID:uid] archiveWithoutChild];
			if (box)
				[ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"box+", @"o", key, @"c", box, @"box", nil]];
		}
		else
		{
			// Renamed
			NSString *name = [[now objectForKey:@"boxNames"] objectForKey:uid];
			NSString *wasName = [[was objectForKey:@"boxNames"] objectForKey:uid];
			if (name && wasName && ![name isEqualToString:wasName])
				[ops addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"box@", @"o", key, @"c", uid, @"id", name, @"name", nil]];
		}

	[record->structure release];
	record->structure = [now retain];
}


// Compares a layer with its shadow, tile by tile; returns the changed pixels
// (and updates the shadow to match), or nil if nothing changed
- (NSData *)diffLayer:(SWPaintLayer *)sheet ofCanvas:(SWLayer *)canvas record:(SWCanvasRecord *)record
{
	SWImageDataSource *ds = [canvas dataSource];
	NSBitmapImageRep *rep = [sheet bitmap];
	if (!rep || [rep isPlanar] || [rep bitsPerPixel] != 32 || ![rep bitmapData])
		return nil;
	SWShadow *s = [record->shadows objectForKey:[sheet uid]];
	if (!s)
	{
		s = [[[SWShadow alloc] init] autorelease];
		[record->shadows setObject:s forKey:[sheet uid]];
	}
	NSPoint o = [ds origin];
	NSInteger W = [rep pixelsWide], H = [rep pixelsHigh], bpr = [rep bytesPerRow];
	NSInteger ox = (NSInteger)o.x, oy = (NSInteger)o.y;
	if (![s reframeToX:ox y:oy w:W h:H])
		return nil;

	BOOL isBackground = [[ds paintLayers] indexOfObjectIdenticalTo:sheet] == 0;
	uint32_t paper = [ds canvasPixel];
	const unsigned char *live = [rep bitmapData];
	uint32_t *shadow = [s->pixels mutableBytes];

	NSMutableData *out = nil;
	unsigned char mask[kSWTile * kSWTile / 8];
	uint32_t values[kSWTile * kSWTile];

	// Tiles sit on a world grid, so everyone cuts the same tiles
	NSInteger tx0 = (NSInteger)floor((double)ox / kSWTile), ty0 = (NSInteger)floor((double)oy / kSWTile);
	NSInteger tx1 = (NSInteger)floor((double)(ox + W - 1) / kSWTile), ty1 = (NSInteger)floor((double)(oy + H - 1) / kSWTile);
	for (NSInteger ty = ty0; ty <= ty1; ty++)
	{
		NSInteger y0 = MAX(oy, ty * kSWTile) - oy, y1 = MIN(oy + H, (ty + 1) * kSWTile) - oy;	// image rows
		for (NSInteger tx = tx0; tx <= tx1; tx++)
		{
			NSInteger x0 = MAX(ox, tx * kSWTile) - ox, x1 = MIN(ox + W, (tx + 1) * kSWTile) - ox;
			NSInteger tw = x1 - x0, th = y1 - y0, count = 0;
			BOOL any = NO;
			for (NSInteger yi = y0; yi < y1; yi++)
			{
				const uint32_t *lrow = (const uint32_t *)(live + (H - 1 - yi) * bpr) + x0;
				uint32_t *srow = shadow + yi * W + x0;
				if (!isBackground && memcmp(lrow, srow, (size_t)tw * 4) == 0)
					continue;
				for (NSInteger k = 0; k < tw; k++)
				{
					uint32_t v = lrow[k];
					if (isBackground && v == paper)
						v = 0;
					if (v == srow[k])
						continue;
					if (!any)
					{
						memset(mask, 0, sizeof(mask));
						any = YES;
					}
					NSInteger bit = (yi - y0) * tw + k;
					mask[bit >> 3] |= (unsigned char)(1 << (bit & 7));
					values[count++] = v;
					srow[k] = v;
				}
			}
			if (!any)
				continue;
			if (!out)
				out = [NSMutableData data];
			int32_t header[2] = { (int32_t)CFSwapInt32HostToLittle((uint32_t)(ox + x0)), (int32_t)CFSwapInt32HostToLittle((uint32_t)(oy + y0)) };
			unsigned char size[2] = { (unsigned char)tw, (unsigned char)th };
			[out appendBytes:header length:8];
			[out appendBytes:size length:2];
			[out appendBytes:mask length:(NSUInteger)((tw * th + 7) / 8)];
			for (NSInteger i = 0; i < count; i++)
				values[i] = CFSwapInt32HostToLittle(values[i]);
			[out appendBytes:values length:(NSUInteger)count * 4];
		}
	}
	return out;
}


- (NSArray *)collectLocalChangesComparingPixels:(BOOL)pixels
{
	// Objects first: the copies placed below may need them
	NSMutableArray *objectOps = [NSMutableArray array];
	NSMutableSet *liveObjects = [NSMutableSet set];
	for (SWObject *o in [[[document rootLayer] objectLibrary] objects])
	{
		[liveObjects addObject:[o uid]];
		NSArray *state = [self objectStateOf:o];
		if ([[objectRecords objectForKey:[o uid]] isEqualToArray:state])
			continue;
		NSData *png = [[o image] representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
		if (!png)
			continue;
		[objectOps addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"obj", @"o", @"", @"c", [o uid], @"id",
							  [o name] ? [o name] : @"", @"name", png, @"pixels", nil]];
		[objectRecords setObject:state forKey:[o uid]];
	}
	for (NSString *uid in [objectRecords allKeys])
		if (![liveObjects containsObject:uid])
		{
			[objectOps addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"obj-", @"o", @"", @"c", uid, @"id", nil]];
			[objectRecords removeObjectForKey:uid];
		}

	NSMutableArray *structureOps = [NSMutableArray array];
	NSMutableArray *pixelOps = [NSMutableArray array];
	NSMutableSet *alive = [NSMutableSet set];
	NSString *currentKey = [SWBoardSync keyForCanvas:[document currentLayer]];

	[self forEachCanvas:^(SWLayer *canvas, NSString *key) {
		[alive addObject:key];
		SWCanvasRecord *r = [self recordForKey:key];
		BOOL isNew = r->structure == nil;
		[self appendStructureOpsOf:canvas key:key record:r to:structureOps];
		// A canvas we haven't sent yet goes out whole
		if (isNew || (pixels && [pixelKeys containsObject:key]) || (pixels && [key isEqualToString:currentKey]))
		{
			NSMutableSet *ids = [NSMutableSet set];
			for (SWPaintLayer *sheet in [[canvas dataSource] paintLayers])
			{
				[ids addObject:[sheet uid]];
				NSData *d = [self diffLayer:sheet ofCanvas:canvas record:r];
				if (d)
					[pixelOps addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"px", @"o", key, @"c", [sheet uid], @"l", d, @"d", nil]];
			}
			for (NSString *uid in [r->shadows allKeys])
				if (![ids containsObject:uid])
					[r->shadows removeObjectForKey:uid];
		}
	}];

	// Canvases that went away (their box was deleted) are forgotten: if the
	// box comes back (undo), its canvas is sent again in full
	for (NSString *key in [records allKeys])
		if (![alive containsObject:key])
			[records removeObjectForKey:key];

	if (pixels)
	{
		[pixelKeys removeAllObjects];
		if (currentKey)
			[pixelKeys addObject:currentKey];
	}
	[structureOps addObjectsFromArray:pixelOps];
	[objectOps addObjectsFromArray:structureOps];
	return objectOps;
}


#pragma mark Applying changes from elsewhere

- (NSUInteger)applyOps:(NSArray *)ops
{
	if (![ops isKindOfClass:[NSArray class]])
		return 0;
	appliedToCurrent = NO;
	structureOfCurrent = NO;
	NSUInteger n = 0;
	for (id op in ops)
	{
		if (n >= kSWMaxOpsPerBatch)
			break;
		if (![op isKindOfClass:[NSDictionary class]])
			continue;
		[self applyOp:op];
		n++;
	}
	if (appliedToCurrent || structureOfCurrent)
		[document sharedBoardChangedCurrentCanvasStructure:structureOfCurrent];
	return n;
}


- (void)reapplyOwnOps:(NSArray *)ops
{
	reapplying = YES;
	[self applyOps:ops];
	reapplying = NO;
}


- (void)noteChangeTo:(SWLayer *)canvas structural:(BOOL)structural
{
	if (canvas == [document currentLayer])
	{
		appliedToCurrent = YES;
		if (structural)
			structureOfCurrent = YES;
	}
}


- (void)applyOp:(NSDictionary *)op
{
	NSString *kind = SWStr(op, @"o");
	NSString *key = SWStr(op, @"c");
	if (!kind || !key)
		return;
	SWLayer *canvas = [self canvasForKey:key create:YES];
	if (!canvas)
		return;
	SWImageDataSource *ds = [canvas dataSource];
	SWCanvasRecord *record = [self recordForKey:key];
	BOOL structural = YES;

	if ([kind isEqualToString:@"px"])
	{
		structural = NO;
		SWPaintLayer *sheet = [ds layerWithUID:SWStr(op, @"l")];
		NSData *d = [op objectForKey:@"d"];
		if (!sheet || ![d isKindOfClass:[NSData class]])
			return;
		[self applyPixels:d toLayer:sheet ofCanvas:canvas record:record];
	}
	else if ([kind isEqualToString:@"color"])
	{
		NSArray *rgba = [op objectForKey:@"rgba"];
		if (![rgba isKindOfClass:[NSArray class]] || [rgba count] != 4)
			return;
		CGFloat c[4];
		for (int i = 0; i < 4; i++)
		{
			id v = [rgba objectAtIndex:(NSUInteger)i];
			if (![v isKindOfClass:[NSNumber class]] || !isfinite([v doubleValue]))
				return;
			c[i] = MIN(1.0, MAX(0.0, [v doubleValue]));
		}
		uint32_t oldPaper = [ds canvasPixel];
		[ds setCanvasColor:[NSColor colorWithCalibratedRed:c[0] green:c[1] blue:c[2] alpha:1.0]];
		uint32_t newPaper = [ds canvasPixel];
		if (oldPaper != newPaper)
		{
			// The paper itself changes colour: everywhere it shows through
			NSBitmapImageRep *rep = [ds baseImage];
			unsigned char *data = [rep bitmapData];
			NSInteger W = [rep pixelsWide], H = [rep pixelsHigh], bpr = [rep bytesPerRow];
			for (NSInteger row = 0; data && row < H; row++)
			{
				uint32_t *px = (uint32_t *)(data + row * bpr);
				for (NSInteger x = 0; x < W; x++)
					if (px[x] == oldPaper)
						px[x] = newPaper;
			}
			[[[[ds paintLayers] objectAtIndex:0] tiles] invalidateAll];
		}
	}
	else if ([kind isEqualToString:@"layer+"] || [kind isEqualToString:@"props"])
	{
		NSString *uid = SWStr(op, @"id");
		NSString *name = SWStr(op, @"name");
		NSNumber *vis = SWNum(op, @"vis");
		if ([uid length] == 0 || [uid length] > 64)
			return;
		if ([name length] > kSWMaxLayerName)
			name = [name substringToIndex:kSWMaxLayerName];
		SWPaintLayer *sheet = [ds layerWithUID:uid];
		if (!sheet && [kind isEqualToString:@"layer+"] && [ds layerCount] < kSWMaxLayers)
		{
			sheet = [ds makeLayerNamed:(name ? name : @"")];
			if (!sheet || ![sheet bitmap])
				return;
			[sheet setUid:uid];
			NSString *after = SWStr(op, @"after");
			SWPaintLayer *below = after ? [ds layerWithUID:after] : nil;
			NSUInteger index = below ? [[ds paintLayers] indexOfObjectIdenticalTo:below] + 1 : [ds layerCount];
			[ds insertLayer:sheet atIndex:index];
		}
		if (!sheet)
			return;
		if (name)
			[sheet setName:name];
		if (vis)
			[sheet setVisible:[vis boolValue]];
	}
	else if ([kind isEqualToString:@"layer-"])
	{
		SWPaintLayer *sheet = [ds layerWithUID:SWStr(op, @"id")];
		NSUInteger index = sheet ? [[ds paintLayers] indexOfObjectIdenticalTo:sheet] : NSNotFound;
		if (index == NSNotFound || index == 0)
			return;
		if (canvas == [document currentLayer] && sheet == [ds activeLayer])
			[[document toolbox] tieUpLooseEndsForCurrentTool];
		[ds removeLayerAtIndex:index];
		[record->shadows removeObjectForKey:[sheet uid]];
	}
	else if ([kind isEqualToString:@"order"])
	{
		NSArray *ids = [op objectForKey:@"ids"];
		if (![ids isKindOfClass:[NSArray class]] || [ids count] > kSWMaxLayers)
			return;
		NSMutableArray *wanted = [NSMutableArray array];
		for (id uid in ids)
		{
			SWPaintLayer *sheet = [uid isKindOfClass:[NSString class]] ? [ds layerWithUID:uid] : nil;
			if (sheet)
				[wanted addObject:sheet];
		}
		[ds arrangeLayers:wanted];
	}
	else if ([kind isEqualToString:@"box+"])
	{
		NSDictionary *box = [op objectForKey:@"box"];
		if (![box isKindOfClass:[NSDictionary class]] || [[canvas portals] count] >= kSWMaxBoxes)
			return;
		NSString *uid = SWStr(box, @"id");
		if ([uid length] == 0 || [canvas portalWithUID:uid])
			return;
		NSMutableDictionary *bare = [[box mutableCopy] autorelease];
		[bare removeObjectForKey:@"child"];
		SWPortal *p = [SWPortal portalWithArchive:bare];
		if (p)
			[canvas addPortal:p];
	}
	else if ([kind isEqualToString:@"obj"])
	{
		structural = NO;
		NSString *uid = SWStr(op, @"id");
		NSData *png = [op objectForKey:@"pixels"];
		NSString *name = SWStr(op, @"name");
		if ([uid length] == 0 || ![png isKindOfClass:[NSData class]])
			return;
		SWObject *incoming = [SWObject objectWithArchive:[NSDictionary dictionaryWithObjectsAndKeys:uid, @"id",
														  png, @"pixels", name ? name : @"", @"name", nil]];
		if (!incoming)
			return;
		SWObjectLibrary *lib = [[document rootLayer] objectLibrary];
		SWObject *o = [lib objectWithUID:uid];
		if (o)
		{
			[o setImage:[incoming image]];
			[o setName:[incoming name]];
		}
		else
		{
			o = incoming;
			[lib addObject:o];
		}
		[objectRecords setObject:[self objectStateOf:o] forKey:uid];
		[document sharedBoardChangedObjects];
		appliedToCurrent = YES;
		return;
	}
	else if ([kind isEqualToString:@"obj-"])
	{
		structural = NO;
		SWObjectLibrary *lib = [[document rootLayer] objectLibrary];
		SWObject *o = [lib objectWithUID:SWStr(op, @"id")];
		if (!o)
			return;
		[objectRecords removeObjectForKey:[o uid]];
		[lib removeObject:o];
		[document sharedBoardChangedObjects];
		appliedToCurrent = YES;
		return;
	}
	else if ([kind isEqualToString:@"inst+"] || [kind isEqualToString:@"inst@"])
	{
		NSString *uid = SWStr(op, @"id");
		NSNumber *x = SWNum(op, @"x"), *y = SWNum(op, @"y");
		if ([uid length] == 0 || !x || !y || !isfinite([x doubleValue]) || !isfinite([y doubleValue])
			|| fabs([x doubleValue]) > kSWMaxWorld || fabs([y doubleValue]) > kSWMaxWorld)
			return;
		NSNumber *s = SWNum(op, @"s");
		SWObjectInstance *i = [canvas instanceWithUID:uid];
		if (i)
			[i setOrigin:NSMakePoint([x doubleValue], [y doubleValue])];
		else if ([kind isEqualToString:@"inst+"] && [SWStr(op, @"obj") length])
		{
			i = [[[SWObjectInstance alloc] initWithObjectUID:SWStr(op, @"obj") origin:NSMakePoint([x doubleValue], [y doubleValue])] autorelease];
			[i setUid:uid];
			[canvas insertInstance:i atIndex:[[canvas instances] count]];
		}
		else
			return;
		[i setScale:s ? [s doubleValue] : 1.0];
		NSNumber *turn = SWNum(op, @"r");
		[i setRotation:turn ? [turn doubleValue] : 0];
		[document sharedBoardWillChangeInstance:i onCanvas:canvas];
	}
	else if ([kind isEqualToString:@"inst-"])
	{
		SWObjectInstance *i = [canvas instanceWithUID:SWStr(op, @"id")];
		if (!i)
			return;
		[document sharedBoardWillChangeInstance:i onCanvas:canvas];
		[canvas removeInstance:i];
	}
	else if ([kind isEqualToString:@"box@"])
	{
		SWPortal *p = [canvas portalWithUID:SWStr(op, @"id")];
		NSString *name = SWCleanName(SWStr(op, @"name"));
		if (!p || !name)
			return;
		[p setName:name];
		[document sharedBoardRenamedPortal:p onCanvas:canvas];
	}
	else if ([kind isEqualToString:@"box-"])
	{
		SWPortal *p = [canvas portalWithUID:SWStr(op, @"id")];
		if (!p)
			return;
		[document sharedBoardWillRemovePortal:p fromCanvas:canvas];
		[canvas removePortal:p];
	}
	else
		return;

	if (structural)
	{
		// What arrived is now in sync too
		[record->structure release];
		record->structure = [[self structureOf:canvas] retain];
	}
	[self noteChangeTo:canvas structural:structural];
}


- (void)applyPixels:(NSData *)d toLayer:(SWPaintLayer *)sheet ofCanvas:(SWLayer *)canvas record:(SWCanvasRecord *)record
{
	SWImageDataSource *ds = [canvas dataSource];
	BOOL isBackground = [[ds paintLayers] indexOfObjectIdenticalTo:sheet] == 0;
	NSMutableArray *snapshots = [NSMutableArray array];
	if (!reapplying)
		[SWLayerSnapshot enumerateSnapshotsOfLayer:sheet usingBlock:^(SWLayerSnapshot *snapshot) {
			[snapshots addObject:snapshot];
		}];

	const unsigned char *p = [d bytes], *end = p + [d length];
	while (p + 10 <= end)
	{
		int32_t wx = (int32_t)CFSwapInt32LittleToHost(*(const uint32_t *)(const void *)p);
		int32_t wy = (int32_t)CFSwapInt32LittleToHost(*(const uint32_t *)(const void *)(p + 4));
		NSInteger tw = p[8], th = p[9];
		p += 10;
		NSInteger maskBytes = (tw * th + 7) / 8;
		if (tw < 1 || th < 1 || tw > kSWTile || th > kSWTile || fabs((double)wx) > kSWMaxWorld ||
			fabs((double)wy) > kSWMaxWorld || p + maskBytes > end)
			return;
		const unsigned char *mask = p;
		p += maskBytes;
		NSInteger count = 0;
		for (NSInteger i = 0; i < tw * th; i++)
			if (mask[i >> 3] & (1 << (i & 7)))
				count++;
		if (p + count * 4 > end)
			return;
		const unsigned char *values = p;
		p += count * 4;

		// Room for it, first (the canvas grows the way it does for a stroke)
		NSRect tile = NSMakeRect(wx, wy, tw, th);
		if (!NSContainsRect([ds worldFrame], tile))
		{
			[document sharedBoardWillGrowCanvas:canvas];
			if (![ds ensureCoversWorldRect:tile] && !NSContainsRect([ds worldFrame], tile))
				continue;
		}
		NSBitmapImageRep *rep = [sheet bitmap];
		NSPoint o = [ds origin];
		NSInteger W = [rep pixelsWide], H = [rep pixelsHigh], bpr = [rep bytesPerRow];
		NSInteger ox = (NSInteger)o.x, oy = (NSInteger)o.y;
		SWShadow *s = [record->shadows objectForKey:[sheet uid]];
		if (!s)
		{
			s = [[[SWShadow alloc] init] autorelease];
			[record->shadows setObject:s forKey:[sheet uid]];
		}
		if (![s reframeToX:ox y:oy w:W h:H] || ![rep bitmapData])
			continue;
		unsigned char *live = [rep bitmapData];
		uint32_t *shadow = [s->pixels mutableBytes];
		uint32_t paper = [ds canvasPixel];

		NSInteger vi = 0;
		for (NSInteger i = 0; i < tw * th; i++)
		{
			if (!(mask[i >> 3] & (1 << (i & 7))))
				continue;
			uint32_t v = CFSwapInt32LittleToHost(*(const uint32_t *)(const void *)(values + 4 * vi++));
			uint32_t raw = (isBackground && v == 0) ? paper : v;
			NSInteger xi = wx - ox + i % tw, yi = wy - oy + i / tw;
			*(uint32_t *)(live + (H - 1 - yi) * bpr + xi * 4) = raw;
			shadow[yi * W + xi] = v;
			// Undo snapshots of this layer get it too, so undoing your own
			// stroke later doesn't take theirs away
			for (SWLayerSnapshot *snap in snapshots)
				[snap writePixel:raw atWorldX:wx + i % tw y:wy + i / tw];
		}
		[[sheet tiles] invalidateImageRect:NSMakeRect(wx - ox - 1, wy - oy - 1, tw + 2, th + 2)];
	}
	[SWLayerSnapshot settleWrites];
}

@end
