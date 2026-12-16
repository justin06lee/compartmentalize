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


#import <Cocoa/Cocoa.h>

@class SWDocument;
@class SWLayer;

// Keeps one document in step with the same board on other Macs.
//
// It doesn't hook every tool: it remembers what it last sent (each canvas's
// layers, boxes and colour, and a copy of each layer's pixels) and, when
// asked, compares the document with that to find what changed here. Those
// changes become "ops": small dictionaries that say what is now true ("these
// pixels are these values", "this layer exists after that one", "this box is
// gone"). Applying the same op twice does no harm, which is what lets a
// client re-apply its own unconfirmed changes after someone else's.
//
// Canvases are named by the box that leads into them ("" is the top one);
// layers by an id that is the same on every copy ("bg" is the Background).
// Objects (drawings placed anywhere) go as a whole, PNG and name, whenever
// one is made or edited; placed copies are part of each canvas's structure.
// Pixels travel in 64-pixel tiles of world space, only the ones that
// changed, with untouched canvas sent as 0 so each Mac shows its own paper.
@interface SWBoardSync : NSObject
{
	SWDocument *document;		// weak
	NSMutableDictionary *records;	// canvas key -> what was last in sync
	NSMutableSet *pixelKeys;	// canvases to compare pixels of next time
	NSMutableDictionary *objectRecords;	// object id -> [revision, name] as last in sync
	BOOL appliedToCurrent, structureOfCurrent;
	BOOL reapplying;
}

- (id)initWithDocument:(SWDocument *)doc;

// Everything as it is now counts as in sync (on starting to share, on joining)
- (void)takeBaseline;

// What changed here since last time; pixels are compared only if asked
- (NSArray *)collectLocalChangesComparingPixels:(BOOL)pixels;

// Someone else's changes; returns how many were applied. They go into the
// undo snapshots too, so undoing your own stroke later doesn't wipe theirs.
- (NSUInteger)applyOps:(NSArray *)ops;
// Our own changes again, over someone else's that the host put first
- (void)reapplyOwnOps:(NSArray *)ops;

+ (NSString *)keyForCanvas:(SWLayer *)canvas;
- (SWLayer *)canvasForKey:(NSString *)key create:(BOOL)create;

@end
