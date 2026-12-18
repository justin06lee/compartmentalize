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
#import "SWImageTools.h"
#import <Security/Security.h>

NSString *SWNewObjectID(void)
{
	unsigned char b[9];
	if (SecRandomCopyBytes(kSecRandomDefault, sizeof(b), b) != errSecSuccess)
		arc4random_buf(b, sizeof(b));
	NSString *s = [[NSData dataWithBytes:b length:sizeof(b)] base64EncodedStringWithOptions:0];
	s = [s stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
	return [s stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
}


static NSString *SWCleanID(id s)
{
	if (![s isKindOfClass:[NSString class]] || [(NSString *)s length] == 0 || [(NSString *)s length] > 64)
		return nil;
	return s;
}


// A bitmap in the canvas's own pixel format, copied from anything
static NSBitmapImageRep *SWNewCanvasBitmap(NSBitmapImageRep *from)
{
	NSInteger w = [from pixelsWide], h = [from pixelsHigh];
	if (w < 1 || h < 1 || w > kSWMaxObjectDimension || h > kSWMaxObjectDimension)
		return nil;
	NSBitmapImageRep *rep = nil;
	[SWImageTools initImageRep:&rep withSize:NSMakeSize(w, h)];
	if (!rep)
		return nil;
	[from setSize:NSMakeSize(w, h)];
	[SWImageTools drawToImage:rep fromImage:from withComposition:NO];
	return rep;
}


@implementation SWObject

@synthesize uid;
@synthesize name;
@synthesize image;
@synthesize revision;

- (id)initWithImage:(NSBitmapImageRep *)rep name:(NSString *)aName
{
	self = [super init];
	if (self)
	{
		uid = [SWNewObjectID() copy];
		name = [aName copy];
		image = [rep retain];
	}
	return self;
}


- (void)dealloc
{
	[uid release];
	[name release];
	[image release];
	[super dealloc];
}


- (void)setImage:(NSBitmapImageRep *)rep
{
	if (rep == image)
		return;
	[image release];
	image = [rep retain];
	revision++;
}


- (NSSize)size
{
	return NSMakeSize([image pixelsWide], [image pixelsHigh]);
}


- (BOOL)hasInkAtPoint:(NSPoint)p slop:(NSInteger)slop
{
	NSInteger W = [image pixelsWide], H = [image pixelsHigh], bpr = [image bytesPerRow];
	const unsigned char *data = [image bitmapData];
	if (!data || [image bitsPerPixel] != 32)
		return NO;
	NSInteger cx = (NSInteger)floor(p.x), cy = (NSInteger)floor(p.y);
	for (NSInteger y = MAX(0, cy - slop); y <= MIN(H - 1, cy + slop); y++)
	{
		const uint32_t *row = (const uint32_t *)(data + (H - 1 - y) * bpr);
		for (NSInteger x = MAX(0, cx - slop); x <= MIN(W - 1, cx + slop); x++)
			if ((row[x] >> 24) != 0)
				return YES;
	}
	return NO;
}


- (NSImage *)thumbnailOfSize:(CGFloat)side
{
	NSImage *thumb = [[[NSImage alloc] initWithSize:NSMakeSize(side, side)] autorelease];
	NSSize s = [self size];
	if (s.width < 1 || s.height < 1)
		return thumb;
	CGFloat k = MIN(side / s.width, side / s.height);
	k = MIN(k, 4.0);
	CGFloat w = s.width * k, h = s.height * k;
	CGRect r = CGRectMake(round((side - w) / 2), round((side - h) / 2), w, h);
	CGImageRef cg = [image CGImage];
	[thumb lockFocus];
	CGContextRef ctx = [[NSGraphicsContext currentContext] CGContext];
	CGContextSetInterpolationQuality(ctx, k >= 1 ? kCGInterpolationNone : kCGInterpolationHigh);
	// The bitmap is stored for a y-down world; this context is y-up
	CGContextTranslateCTM(ctx, 0, CGRectGetMinY(r) + CGRectGetMaxY(r));
	CGContextScaleCTM(ctx, 1, -1);
	CGContextDrawImage(ctx, r, cg);
	[thumb unlockFocus];
	return thumb;
}


- (NSDictionary *)archive
{
	NSMutableDictionary *d = [NSMutableDictionary dictionary];
	[d setObject:uid forKey:@"id"];
	[d setObject:(name ? name : @"") forKey:@"name"];
	NSData *png = [image representationUsingType:NSPNGFileType properties:[NSDictionary dictionary]];
	if (png)
		[d setObject:png forKey:@"pixels"];
	return d;
}


+ (SWObject *)objectWithArchive:(NSDictionary *)dict
{
	if (![dict isKindOfClass:[NSDictionary class]])
		return nil;
	NSString *anID = SWCleanID([dict objectForKey:@"id"]);
	NSData *png = [dict objectForKey:@"pixels"];
	if (!anID || ![png isKindOfClass:[NSData class]] || [png length] == 0)
		return nil;
	NSBitmapImageRep *raw = [NSBitmapImageRep imageRepWithData:png];
	if (![raw isKindOfClass:[NSBitmapImageRep class]])
		return nil;
	NSBitmapImageRep *rep = SWNewCanvasBitmap(raw);
	if (!rep)
		return nil;
	NSString *n = [dict objectForKey:@"name"];
	if (![n isKindOfClass:[NSString class]])
		n = @"";
	if ([n length] > 200)
		n = [n substringToIndex:200];
	SWObject *o = [[[SWObject alloc] initWithImage:rep name:n] autorelease];
	[rep release];
	[o setUid:anID];
	return o;
}


+ (NSBitmapImageRep *)newTrimmedImage:(NSBitmapImageRep *)rep offset:(NSPoint *)offset
{
	NSInteger W = [rep pixelsWide], H = [rep pixelsHigh], bpr = [rep bytesPerRow];
	const unsigned char *data = [rep bitmapData];
	if (!data || [rep bitsPerPixel] != 32 || W < 1 || H < 1)
		return nil;
	NSInteger minX = W, maxX = -1, minY = H, maxY = -1;
	for (NSInteger y = 0; y < H; y++)	// y down from the top
	{
		const uint32_t *row = (const uint32_t *)(data + (H - 1 - y) * bpr);
		for (NSInteger x = 0; x < W; x++)
			if ((row[x] >> 24) != 0)
			{
				if (x < minX) minX = x;
				if (x > maxX) maxX = x;
				if (y < minY) minY = y;
				if (y > maxY) maxY = y;
			}
	}
	if (maxX < 0)
		return nil;
	NSInteger w = maxX - minX + 1, h = maxY - minY + 1;
	if (w > kSWMaxObjectDimension || h > kSWMaxObjectDimension)
		return nil;
	NSBitmapImageRep *out = nil;
	[SWImageTools initImageRep:&out withSize:NSMakeSize(w, h)];
	if (!out || ![out bitmapData])
	{
		[out release];
		return nil;
	}
	unsigned char *odata = [out bitmapData];
	NSInteger obpr = [out bytesPerRow];
	for (NSInteger y = 0; y < h; y++)
		memcpy(odata + (h - 1 - y) * obpr, data + (H - 1 - (minY + y)) * bpr + minX * 4, (size_t)w * 4);
	if (offset)
		*offset = NSMakePoint(minX, minY);
	return out;
}

@end


@implementation SWObjectLibrary

@synthesize objects;
@synthesize nextNumber;

- (id)init
{
	self = [super init];
	if (self)
	{
		objects = [[NSMutableArray alloc] init];
		nextNumber = 1;
	}
	return self;
}


- (void)dealloc
{
	[objects release];
	[super dealloc];
}


- (SWObject *)objectWithUID:(NSString *)anID
{
	if (!anID)
		return nil;
	for (SWObject *o in objects)
		if ([[o uid] isEqualToString:anID])
			return o;
	return nil;
}


- (void)addObject:(SWObject *)object
{
	[self insertObject:object atIndex:[objects count]];
}


- (void)insertObject:(SWObject *)object atIndex:(NSUInteger)index
{
	if (!object || [objects containsObject:object] || [self objectWithUID:[object uid]] || [objects count] >= kSWMaxObjects)
		return;
	[objects insertObject:object atIndex:MIN(index, [objects count])];
}


- (void)removeObject:(SWObject *)object
{
	[objects removeObject:object];
}


- (NSString *)nextName
{
	return [NSString stringWithFormat:NSLocalizedString(@"Object %ld", @"Default name of an object"), (long)nextNumber++];
}


- (NSArray *)archive
{
	NSMutableArray *list = [NSMutableArray array];
	for (SWObject *o in objects)
		[list addObject:[o archive]];
	return list;
}


- (void)loadArchive:(NSArray *)list
{
	if (![list isKindOfClass:[NSArray class]])
		return;
	for (id item in list)
	{
		SWObject *o = [SWObject objectWithArchive:item];
		if (o)
			[self addObject:o];
	}
	nextNumber = MAX(nextNumber, (NSInteger)[objects count] + 1);
}

@end


NSRect SWInstanceBaseRect(SWObjectInstance *instance, SWObject *object)
{
	NSSize s = [object size];
	CGFloat k = [instance scale];
	return (NSRect) { [instance origin], NSMakeSize(s.width * k, s.height * k) };
}


NSRect SWInstanceRect(SWObjectInstance *instance, SWObject *object)
{
	return SWTurnedBounds(SWInstanceBaseRect(instance, object), [instance rotation]);
}


// Sines and cosines that are exactly 0 and ±1 at the quarter turns, so a
// quarter turn moves pixels onto pixels
static void SWSinCos(CGFloat angle, CGFloat *sn, CGFloat *cs)
{
	CGFloat s = sin(angle), c = cos(angle);
	if (fabs(s) < 1e-9) { s = 0; c = c < 0 ? -1 : 1; }
	if (fabs(c) < 1e-9) { c = 0; s = s < 0 ? -1 : 1; }
	*sn = s;
	*cs = c;
}


NSPoint SWTurnPoint(NSPoint p, NSPoint c, CGFloat angle)
{
	if (angle == 0)
		return p;
	CGFloat s, k;
	SWSinCos(angle, &s, &k);
	CGFloat x = p.x - c.x, y = p.y - c.y;
	return NSMakePoint(c.x + x * k - y * s, c.y + x * s + y * k);
}


NSRect SWTurnedBounds(NSRect r, CGFloat angle)
{
	if (angle == 0 || NSIsEmptyRect(r))
		return r;
	CGFloat s, k;
	SWSinCos(angle, &s, &k);
	CGFloat w = NSWidth(r) * fabs(k) + NSHeight(r) * fabs(s), h = NSWidth(r) * fabs(s) + NSHeight(r) * fabs(k);
	return NSMakeRect(NSMidX(r) - w / 2, NSMidY(r) - h / 2, w, h);
}


CGFloat SWCleanRotation(double angle)
{
	if (!isfinite(angle))
		return 0;
	angle = remainder(angle, 2 * M_PI);		// -π…π
	double quarter = round(angle / M_PI_2) * M_PI_2;
	if (fabs(angle - quarter) < 1e-6)
		angle = quarter;
	if (angle <= -M_PI)
		angle = M_PI;
	return (CGFloat)(angle == 0 ? 0 : angle);	// no -0
}


CGFloat SWSnapRotation(double angle, BOOL toSteps)
{
	if (!isfinite(angle))
		return 0;
	if (toSteps)
		return (CGFloat)(round(angle / (M_PI / 12)) * (M_PI / 12));
	double quarter = round(angle / M_PI_2) * M_PI_2;
	return (CGFloat)(fabs(angle - quarter) < 2.5 * M_PI / 180 ? quarter : angle);
}


NSString *SWCleanName(NSString *name)
{
	if (![name isKindOfClass:[NSString class]])
		return nil;
	NSArray *parts = [name componentsSeparatedByCharactersInSet:[NSCharacterSet controlCharacterSet]];
	name = [[parts componentsJoinedByString:@" "] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([name length] > 64)
		name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:63].location];
	return [name length] ? name : nil;
}


CGFloat SWCleanObjectScale(double scale)
{
	if (!isfinite(scale) || scale <= 0)
		return 1.0;
	return (CGFloat)MIN(kSWMaxObjectScale, MAX(kSWMinObjectScale, scale));
}


@implementation SWObjectInstance

@synthesize uid;
@synthesize objectUID;
@synthesize origin;
@synthesize scale;
@synthesize rotation;

- (void)setScale:(CGFloat)s
{
	scale = SWCleanObjectScale(s);
}

- (void)setRotation:(CGFloat)r
{
	rotation = SWCleanRotation(r);
}

- (id)initWithObjectUID:(NSString *)objectID origin:(NSPoint)o
{
	self = [super init];
	if (self)
	{
		uid = [SWNewObjectID() copy];
		objectUID = [objectID copy];
		origin = NSMakePoint(round(o.x), round(o.y));
		scale = 1.0;
	}
	return self;
}


- (void)dealloc
{
	[uid release];
	[objectUID release];
	[super dealloc];
}


- (NSDictionary *)archive
{
	NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObjectsAndKeys:uid, @"id", objectUID, @"object",
							  [NSNumber numberWithDouble:origin.x], @"x", [NSNumber numberWithDouble:origin.y], @"y", nil];
	if (scale != 1.0)
		[d setObject:[NSNumber numberWithDouble:scale] forKey:@"scale"];	// left out at 1, as files before it had
	if (rotation != 0)
		[d setObject:[NSNumber numberWithDouble:rotation] forKey:@"rotation"];	// and at 0, likewise
	return d;
}


+ (SWObjectInstance *)instanceWithArchive:(NSDictionary *)dict
{
	if (![dict isKindOfClass:[NSDictionary class]])
		return nil;
	NSString *anID = SWCleanID([dict objectForKey:@"id"]), *obj = SWCleanID([dict objectForKey:@"object"]);
	id x = [dict objectForKey:@"x"], y = [dict objectForKey:@"y"];
	if (!anID || !obj || ![x isKindOfClass:[NSNumber class]] || ![y isKindOfClass:[NSNumber class]])
		return nil;
	double dx = [x doubleValue], dy = [y doubleValue];
	if (!isfinite(dx) || !isfinite(dy) || fabs(dx) > 1e7 || fabs(dy) > 1e7)
		return nil;
	SWObjectInstance *i = [[[SWObjectInstance alloc] initWithObjectUID:obj origin:NSMakePoint(dx, dy)] autorelease];
	[i setUid:anID];
	id s = [dict objectForKey:@"scale"];
	if ([s isKindOfClass:[NSNumber class]])
		[i setScale:[s doubleValue]];
	id r = [dict objectForKey:@"rotation"];
	if ([r isKindOfClass:[NSNumber class]])
		[i setRotation:[r doubleValue]];
	return i;
}

@end
