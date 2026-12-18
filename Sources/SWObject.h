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


#import "SWPlatform.h"

#define kSWMaxObjects			512
#define kSWMaxInstancesPerCanvas	4096
#define kSWMaxObjectDimension	8192
#define kSWMinObjectScale		0.02
#define kSWMaxObjectScale		64.0

// A drawing kept once and placed anywhere: on any canvas, at any depth, as
// many times as you like. Every placed copy (SWObjectInstance) shows the
// same pixels, so editing the object changes them all.
//
// Its pixels are a clear-backed bitmap in the canvas's own layout (stored
// pre-flipped: drawn with a plain CGContextDrawImage into the y-down world).
@interface SWObject : NSObject
{
	NSString *uid;
	NSString *name;
	NSBitmapImageRep *image;
	NSUInteger revision;		// bumps whenever the pixels change
}

- (id)initWithImage:(NSBitmapImageRep *)rep name:(NSString *)aName;

@property (copy) NSString *uid;
@property (copy) NSString *name;
@property (nonatomic, retain) NSBitmapImageRep *image;	// setting it bumps the revision
@property (readonly) NSUInteger revision;
- (NSSize)size;

// Is there ink at this point (object coordinates: 0,0 at the world rect's
// top-left), or within slop pixels of it?
- (BOOL)hasInkAtPoint:(NSPoint)p slop:(NSInteger)slop;

// For the objects list: the drawing on a clear square, as an NSImage
- (NSImage *)thumbnailOfSize:(CGFloat)side;

- (NSDictionary *)archive;
+ (SWObject *)objectWithArchive:(NSDictionary *)dict;

// Cut the clear margins off a bitmap in the canvas layout; *offset gets
// where the kept part started (in world terms: x right, y down). nil if
// there's no ink at all.
+ (NSBitmapImageRep *)newTrimmedImage:(NSBitmapImageRep *)rep offset:(NSPoint *)offset;

@end


// The objects in a document (kept on its top canvas)
@interface SWObjectLibrary : NSObject
{
	NSMutableArray *objects;
	NSInteger nextNumber;
}

@property (readonly) NSArray *objects;
@property (assign) NSInteger nextNumber;
- (SWObject *)objectWithUID:(NSString *)uid;
- (void)addObject:(SWObject *)object;
- (void)insertObject:(SWObject *)object atIndex:(NSUInteger)index;
- (void)removeObject:(SWObject *)object;
- (NSString *)nextName;

- (NSArray *)archive;
- (void)loadArchive:(NSArray *)list;

@end


// One placed copy of an object on a canvas
@interface SWObjectInstance : NSObject
{
	NSString *uid;
	NSString *objectUID;
	NSPoint origin;			// world, integral: the copy's top-left, before any turning
	CGFloat scale;			// how big it's shown: 1 is the drawing's own size
	CGFloat rotation;		// how far it's turned about its middle, in radians (clockwise on screen)
}

- (id)initWithObjectUID:(NSString *)objectID origin:(NSPoint)o;

@property (copy) NSString *uid;
@property (copy) NSString *objectUID;
@property (assign) NSPoint origin;
@property (nonatomic, assign) CGFloat scale;	// kept within kSWMinObjectScale…kSWMaxObjectScale
@property (nonatomic, assign) CGFloat rotation;	// kept within -π…π

- (NSDictionary *)archive;
+ (SWObjectInstance *)instanceWithArchive:(NSDictionary *)dict;

@end


// Where a placed copy sits in the world before it's turned (its object's size
// times its scale), and the upright rect round it once it is
NSRect SWInstanceBaseRect(SWObjectInstance *instance, SWObject *object);
NSRect SWInstanceRect(SWObjectInstance *instance, SWObject *object);

// p turned by angle about c. The world's y runs down the screen, so a
// positive angle is clockwise there.
NSPoint SWTurnPoint(NSPoint p, NSPoint c, CGFloat angle);

// The upright rect round r once it's turned by angle about its middle
NSRect SWTurnedBounds(NSRect r, CGFloat angle);

// An angle that's safe to keep: finite, within -π…π, and exactly a quarter
// turn when it's as good as one
CGFloat SWCleanRotation(double angle);

// An angle as dragged: pulled onto the nearest quarter turn when it's within
// a couple of degrees of one, or onto steps of 15° when snapping
CGFloat SWSnapRotation(double angle, BOOL toSteps);

// A name as typed, made safe to keep: trimmed, one line, at most 64
// characters; nil if nothing's left
NSString *SWCleanName(NSString *name);

// A scale that's safe to keep: finite, and within the limits
CGFloat SWCleanObjectScale(double scale);

// A fresh id for objects and placed copies
NSString *SWNewObjectID(void);
