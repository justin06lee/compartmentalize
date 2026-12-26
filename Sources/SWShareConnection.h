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

@class SWShareConnection;

@protocol SWShareConnectionDelegate <NSObject>
// Both ends proved they hold the invite's secret; messages can flow
- (void)shareConnectionDidOpen:(SWShareConnection *)connection;
- (void)shareConnection:(SWShareConnection *)connection didReceiveMessage:(NSDictionary *)message;
// Closed for good (by either side, or the network); reason is for people
- (void)shareConnection:(SWShareConnection *)connection didCloseWithReason:(NSString *)reason;
@end


// One TCP link between two copies of the app sharing a board.
//
// There's no server in between and no certificate: both ends share the
// invite's secret. Each side sends a fresh random nonce, both derive session
// keys from the secret and the two nonces (HKDF-SHA256), and every frame is
// encrypted (AES-256-CTR) and authenticated (HMAC-SHA256 over a running
// sequence number, so frames can't be dropped, replayed or reordered). Someone
// without the secret can't read the stream, and the first frame they send
// fails its check and closes the link.
//
// Messages are property-list dictionaries. Everything happens on the main
// queue.
@interface SWShareConnection : NSObject
{
	id<SWShareConnectionDelegate> delegate;	// weak
	nw_connection_t connection;
	NSData *secret;
	BOOL isHost;			// we accepted this link (we're the board's host)
	BOOL started, handshakeSent, opened, closed;
	NSMutableData *inbox;	// received, not yet parsed
	NSData *localNonce;
	void *sendCryptor, *receiveCryptor;
	NSData *sendMacKey, *receiveMacKey;
	uint64_t sendSeq, receiveSeq;
	BOOL peerAuthenticated;	// a frame from them passed its check
	NSString *endpointDescription;
	NSUInteger bytesSent, bytesReceived;
	id userInfo;
}

// Outgoing: to a host at an address ("192.168.1.4", "2001:db8::1", a name)
- (id)initToHost:(NSString *)host port:(uint16_t)port secret:(NSData *)secret;
// Outgoing: to something found on the network (a Bonjour service)
- (id)initToEndpoint:(nw_endpoint_t)endpoint secret:(NSData *)secret;
// Incoming: a connection a listener accepted
- (id)initWithAcceptedConnection:(nw_connection_t)accepted secret:(NSData *)secret;

- (void)start;
- (void)sendMessage:(NSDictionary *)message;
- (void)close;	// no delegate callback for a close you asked for

@property (assign) id<SWShareConnectionDelegate> delegate;
@property (readonly) BOOL isOpen;
@property (readonly) BOOL isHost;
@property (readonly) NSString *endpointDescription;
@property (readonly) NSUInteger bytesSent;
@property (readonly) NSUInteger bytesReceived;
@property (retain) id userInfo;		// whatever its owner wants to hang on it

// 16 random bytes, the secret an invite carries
+ (NSData *)newSecret;

@end
