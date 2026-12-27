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
@class SWFrontDoor;
@class SWShareSession;

// Your own phone, linked to your own Mac: the boards on the Mac show up in
// the phone's list, and opening one there works on the Mac's file.
//
// There's no account and no server. The Mac makes a secret once and shows it
// as a QR code (compartment://mac/<secret>?name=<this Mac>); the phone keeps
// it. From then on the Mac says it's there on the local network (Bonjour,
// _compartment._tcp, under a name made from the secret that says nothing
// about it) and the phone, on the same network, finds it by that name and
// connects with the secret, the way a guest reaches a shared board
// (SWShareConnection: encrypted, and closed to anyone without the secret).
//
// Over that link the phone asks for the list of boards, for a small picture
// of each, and to open one. Opening doesn't copy the file: the Mac opens the
// board (with no window, if it has none) and shares it on this network only,
// and the phone joins it as a guest. What's drawn on the phone lands in the
// Mac's file.
//
// Messages (property lists; "t" says which):
//   phone → Mac   hello {name}     list     thumb {id}     open {id}
//   Mac → phone   hello {name}     boards {boards: [{id, name, where, modified, size}]}
//                 thumb {id, png}  invite {id, link}       problem {id, why}
@interface SWMacLink : NSObject

+ (NSString *)linkForSecret:(NSData *)secret name:(NSString *)name;
// With where the Mac is (&port=…&at=address,address): a phone that can't find
// it by looking, because it's on another network, tries those. Through a VPN
// such as Tailscale that's the Mac from anywhere
+ (NSString *)linkForSecret:(NSData *)secret name:(NSString *)name hosts:(NSArray *)hosts port:(uint16_t)port;
// Finds a link anywhere in the text (a scanned code, something pasted)
+ (BOOL)parseLink:(NSString *)text secret:(NSData **)secret name:(NSString **)name;
+ (BOOL)parseLink:(NSString *)text secret:(NSData **)secret name:(NSString **)name hosts:(NSArray **)hosts port:(uint16_t *)port;
// What the Mac is called on the network
+ (NSString *)serviceNameForSecret:(NSData *)secret;
// The port it listens on: the same every launch, so an address in a code keeps working
+ (uint16_t)portForSecret:(NSData *)secret;

// Tests keep their secrets in memory, never in the keychain
+ (void)setKeepsNothing:(BOOL)flag;
+ (NSData *)storedDataFor:(NSString *)what;
+ (void)storeData:(NSData *)data for:(NSString *)what;

@end


#if !TARGET_OS_IPHONE

// Posted when the link turns on or off, or a phone comes or goes
extern NSString * const SWLinkHostDidChangeNotification;

// The Mac's side. Nothing listens until the first time the code is shown.
@interface SWLinkHost : NSObject <SWShareConnectionDelegate>
{
	NSData *secret;
	nw_listener_t listener;
	uint16_t port;
	SWFrontDoor *door;				// the port the code's addresses lead to
	NSMutableArray *phones;			// SWShareConnection; userInfo is the phone's name once it says hello
	NSMetadataQuery *query;
	NSArray *testBoards;			// NSURLs standing in for what Spotlight finds
	NSArray *boards;				// as last sent: dictionaries
	NSMutableDictionary *pictures;	// path → {modified, png}
	NSMutableArray *pictureQueue;	// {id, phone} waiting their turn
	BOOL picturing;
	NSMutableArray *opened;			// boards open for a phone: mutable dictionaries
	NSTimer *upkeep;
	BOOL listPending;
}

+ (SWLinkHost *)shared;

- (BOOL)isOn;
- (void)turnOn;				// makes the secret the first time
- (void)startIfOn;			// at launch
- (void)forgetPhones;		// a new secret: every phone has to scan again
- (NSString *)link;			// what the QR code holds
- (NSArray *)addresses;		// this Mac's, as the code and its hello give them
- (NSArray *)phoneNames;	// connected right now
- (uint16_t)port;

// Boards open only for a phone are saved and put away (before quitting)
- (void)finish;

// Tests: these files instead of every board on the Mac
- (void)setTestBoards:(NSArray *)urls;
// How long a board stays open after the phone has left it
+ (void)setLingerTime:(NSTimeInterval)seconds;
// Tests listen without telling the network (no Local Network question)
+ (void)setStaysQuiet:(BOOL)flag;

@end

#endif


// Posted when the list of Macs, one's boards, or whether it's reachable changes
extern NSString * const SWLinkedMacsDidChangeNotification;

// The phone's side: one Mac it has been linked to
@interface SWLinkedMac : NSObject <SWShareConnectionDelegate>
{
	NSString *name;
	NSData *secret;
	NSString *serviceName;
	nw_endpoint_t endpoint;		// where it is on the network right now, if it is
	NSArray *hosts;				// addresses the Mac gave, tried alongside looking for it
	uint16_t directPort;
	NSMutableArray *attempts;	// SWShareConnection: every way being tried
	SWShareConnection *connection;	// the one that answered
	BOOL greeted;				// it answered: the secret is its
	NSArray *boards;
	NSMutableDictionary *pictureWaiters;	// id → blocks
	NSMutableDictionary *openWaiters;		// id → block
	NSTimer *retry;
	NSTimer *pulse;
	CFTimeInterval lastHeard;
	NSTimeInterval backoff;
	BOOL paused;
}

@property (readonly) NSString *name;
@property (readonly) NSString *serviceName;
@property (readonly) BOOL isConnected;
@property (readonly) NSArray *boards;	// dictionaries: id, name, where, modified, size

// A board's picture: from the phone's own keep if it has this version of it,
// else asked of the Mac. The handler may run right away. Nil if there's none
- (void)pictureOfBoard:(NSDictionary *)board handler:(void (^)(NSData *png))handler;
// The newest picture kept of it, of whichever version: to show while the one above is on its way
- (NSData *)lastPictureOfBoard:(NSDictionary *)board;
// Asks the Mac to open a board; the handler gets an invite to join it with
// (SWShareSession initJoiningInvite:), or what went wrong
- (void)openBoard:(NSDictionary *)board handler:(void (^)(NSString *invite, NSString *problem))handler;

// Where the Mac said it is, in its code or when it was last reached: tried
// alongside looking for it nearby, so a phone on another network that can
// still reach those (through a VPN) gets to it
- (NSArray *)hosts;
- (uint16_t)port;

// Tests: straight to an address
- (void)connectToHost:(NSString *)host port:(uint16_t)port;

@end


// The Macs this phone is linked to, kept between launches
@interface SWLinkedMacs : NSObject
{
	NSMutableArray *macs;
	nw_browser_t browser;
	BOOL paused;
	BOOL notAllowed;
}

+ (SWLinkedMacs *)shared;

- (NSArray *)macs;
// From a scanned or pasted link; the Mac (new, or the one already linked), or nil if it isn't a link
- (SWLinkedMac *)addLink:(NSString *)text;
- (void)forget:(SWLinkedMac *)mac;
// The person said no when iOS asked whether the app may look round the local network
- (BOOL)isNotAllowed;

// Looking for the Macs costs battery and needs the network: only while the app is in front
- (void)resume;
- (void)pause;

@end
