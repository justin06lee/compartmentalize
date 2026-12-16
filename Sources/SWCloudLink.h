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
#import "SWShareConnection.h"

// A board kept on the Compartmentalize server (for people with Sync),
// standing in for the link to a host: SWShareSession treats it like one.
//
// The server keeps each board's changes in one numbered line, the way a host
// orders them. Sending: each batch of ops is POSTed with this copy's author
// id and the batch number, one at a time, so they keep their order. Receiving:
// a long-poll for everything after the last number seen; batches by someone
// else arrive as "ops" messages, our own as "ack"s, so the session keeps
// working exactly as it does as a guest.
//
// Opening a board fetches its snapshot (the whole board as of some number,
// in parts) and hands it over as a "welcome"; a board made from a document
// uploads the document as the first snapshot instead, then "opens".
@interface SWCloudLink : NSObject
{
	id<SWShareConnectionDelegate> delegate;	// weak
	NSString *boardID;
	NSString *boardName;
	NSString *author;
	NSData *firstSnapshot;		// a new board's contents, until uploaded
	uint64_t lastSeq;			// the last change handed over
	uint64_t snapshotSeq;		// the newest snapshot the server has
	BOOL started, opened, closed;
	NSMutableArray *outbox;		// {n, data} still to send, oldest first
	BOOL sending;
	NSInteger pollGeneration;
	BOOL polling;
	NSTimeInterval pollBackoff, sendBackoff;
	BOOL offline;
	BOOL uploading;
	id userInfo;
}

// An existing board: a dictionary from /api/boards (id, name)
- (id)initWithBoard:(NSDictionary *)board;
// A new board, made from a document's archive
- (id)initCreatingBoardNamed:(NSString *)name archive:(NSData *)archive;

- (void)start;
- (void)sendMessage:(NSDictionary *)message;
// No more callbacks; whatever is still to send goes on being sent
- (void)close;

// What the board holds is exactly what we have, as of -lastSeq: send it as
// the snapshot new arrivals start from
- (void)uploadSnapshot:(NSData *)archive;

@property (assign) id<SWShareConnectionDelegate> delegate;
@property (readonly) BOOL isOpen;
@property (readonly) BOOL isOffline;
@property (readonly) BOOL isUploading;
@property (readonly) NSString *boardID;
@property (readonly) uint64_t lastSeq;
@property (readonly) uint64_t snapshotSeq;
@property (readonly) NSUInteger unsentCount;
@property (retain) id userInfo;

// Ops in batches small enough for the server (pixels split by tile)
+ (NSArray *)batchesForOps:(NSArray *)ops;
// Links closed but still sending
+ (BOOL)isFinishing;

@end
