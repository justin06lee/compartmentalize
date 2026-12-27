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
#import <Network/Network.h>
#import "SWShareConnection.h"

@class SWDocument;
@class SWBoardSync;
@class SWPortMapper;
@class SWFrontDoor;

typedef enum {
	SWShareStarting,	// host: opening the board; guest: reaching it
	SWShareLive,		// drawing together
	SWShareEnded		// stopped, or the link was lost
} SWShareState;

// Posted (object: the session) whenever anything people can see changes:
// its state, who's on the board, the invite link, how reachable it is
extern NSString * const SWShareSessionDidChangeNotification;

// A board shared between Macs, with no service in between: one person's copy
// of the app hosts it and everyone else connects to that copy directly.
//
// The host listens on a TCP port, asks the home router to forward it
// (SWPortMapper) and makes an invite link holding its addresses and a fresh
// secret. A guest connects to whichever address answers first, gets the
// whole board, and from then on both sides send what changed (SWBoardSync
// ops). The host applies everyone's changes in the order they arrive and
// passes them on; that order is the board's. A guest's own changes stay
// "pending" until the host confirms them, and are re-applied over anything
// that arrives first, so every copy ends up the same.
#if TARGET_OS_IPHONE
// Posted by the iOS canvas when a touch ends (the Mac watches mouse-ups instead)
extern NSString * const SWCanvasGestureDidEndNotification;
#endif

@interface SWShareSession : NSObject <SWShareConnectionDelegate>
{
	SWDocument *document;		// weak
	SWBoardSync *sync;
	BOOL isHost;
	SWShareState state;
	NSString *problem;			// why it ended, or what limits it
	NSString *boardName;
	NSString *hostName;

	// Host
	nw_listener_t listener;
#if !TARGET_OS_IPHONE
	SWFrontDoor *door;				// the port others connect to, passed on to the listener
#endif
	uint16_t port;
	NSData *secret;
	SWPortMapper *mapper;
	BOOL mapping;
	NSMutableArray *guests;		// SWShareConnection; userInfo is the person
	NSInteger nextPersonNumber;

	// Guest
	NSMutableArray *attempts;	// connections racing to reach the host
	id link;					// SWShareConnection, or SWCloudLink for a cloud board
	NSString *myID;
	NSInteger nextBatch;
	NSMutableArray *pending;	// our batches the host hasn't confirmed: {n, ops}
	void (^joined)(SWShareSession *session, NSData *board);
	NSArray *people;			// as the host last told us

	// Cloud (a board kept on the server: we're a guest, the server the host)
	BOOL isCloud;
	NSString *cloudInvite;
	BOOL fetchingInvite;

	// Both
	NSMutableArray *inbox;		// messages waiting until the canvas isn't mid-stroke
	NSTimer *tick;
	id eventMonitor;
	BOOL pixelsDirty;
	CFTimeInterval lastPixelCheck;
	CFTimeInterval lastSend;
	BOOL staysOnThisNetwork;
	NSUInteger changesFromOthers;
}

// Hosting the board in a document window
- (id)initHostingDocument:(SWDocument *)doc;

// Joining from an invite; the handler gets the board (a .compartment
// archive) once the host has sent it, and is expected to make a document of
// it and -attachDocument:. On failure the session ends with a problem.
- (id)initJoiningInvite:(NSString *)invite whenJoined:(void (^)(SWShareSession *session, NSData *board))handler;
- (void)attachDocument:(SWDocument *)doc;

// Cloud boards (needs a signed-in account): opening one works like joining
// (board is the dictionary /api/boards lists); saving puts this document up
// as a new board and keeps it in step from then on
- (id)initOpeningCloudBoard:(NSDictionary *)board whenJoined:(void (^)(SWShareSession *session, NSData *board))handler;
- (id)initSavingDocumentToCloud:(SWDocument *)doc;

- (void)start;
- (void)stop;		// stop sharing / leave; the drawing stays

// A host that never asks the router to let people in from outside: for a
// board opened to your own phone (SWLinkHost). Set before -start
@property (assign) BOOL staysOnThisNetwork;
// Host: how many times someone else's changes were put on the board
@property (readonly) NSUInteger changesFromOthers;

@property (readonly) BOOL isHost;
@property (readonly) SWShareState state;
@property (readonly) NSString *problem;
@property (readonly) NSString *boardName;
@property (readonly) NSString *hostName;
@property (readonly) SWDocument *document;
- (NSString *)inviteLink;			// host only
- (NSString *)reachability;		// host only: who can join, in words
- (BOOL)isMappingPort;
- (NSArray *)people;				// dictionaries: name, you, host

@property (readonly) BOOL isCloud;
- (NSString *)cloudBoardID;
- (BOOL)isOffline;					// cloud: can't reach the server right now
- (BOOL)hasUnsentChanges;
- (NSString *)cloudInviteLink;		// cloud: fetched the first time it's asked for

// Invites: compartment://join/<code>, where the code holds the secret and the
// addresses to try. Returns NO for anything that isn't one.
+ (NSString *)inviteForSecret:(NSData *)secret endpoints:(NSArray *)hostPortPairs;
+ (BOOL)parseInvite:(NSString *)text secret:(NSData **)secretOut endpoints:(NSArray **)endpointsOut;
+ (NSString *)myName;

// For tests: override the port to listen on (0 = any)
+ (void)setPreferredPort:(uint16_t)port;
+ (void)setSkipsPortMapping:(BOOL)skip;
// Tests: invites that only name this machine itself (no address on the local network)
+ (void)setInvitesStayHere:(BOOL)flag;

@end
