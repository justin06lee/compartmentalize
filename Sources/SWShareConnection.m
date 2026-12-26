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


#import "SWShareConnection.h"
#import <CommonCrypto/CommonCrypto.h>
#import <Security/SecRandom.h>
#import <zlib.h>

#define kSWHandshakeLength		38		// "CMPT", version, role, 32-byte nonce
#define kSWProtocolVersion		1
#define kSWTagLength			32
#define kSWMaxFrameBeforeAuth	(64u * 1024u)
#define kSWMaxFrame				(256u * 1024u * 1024u)
#define kSWMaxInflated			(1024ull * 1024ull * 1024ull)
#define kSWOpenTimeout			12.0
#define kSWCompressAbove		512

static NSString * const kSWAuthMessage = @"auth";


#pragma mark - Small crypto helpers

static NSData *SWHmac(NSData *key, NSData *message)
{
	unsigned char out[CC_SHA256_DIGEST_LENGTH];
	CCHmac(kCCHmacAlgSHA256, [key bytes], [key length], [message bytes], [message length], out);
	return [NSData dataWithBytes:out length:sizeof(out)];
}

// HKDF-SHA256 (RFC 5869)
static NSData *SWHKDF(NSData *ikm, NSData *salt, NSData *info, NSUInteger length)
{
	NSData *prk = SWHmac(salt, ikm);
	NSMutableData *okm = [NSMutableData dataWithCapacity:length];
	NSData *previous = [NSData data];
	unsigned char counter = 1;
	while ([okm length] < length)
	{
		NSMutableData *block = [NSMutableData dataWithData:previous];
		[block appendData:info];
		[block appendBytes:&counter length:1];
		previous = SWHmac(prk, block);
		[okm appendData:previous];
		counter++;
	}
	[okm setLength:length];
	return okm;
}

static BOOL SWConstantTimeEqual(const unsigned char *a, const unsigned char *b, size_t n)
{
	unsigned char diff = 0;
	for (size_t i = 0; i < n; i++)
		diff |= a[i] ^ b[i];
	return diff == 0;
}

static NSData *SWDeflate(NSData *data)
{
	z_stream s;
	memset(&s, 0, sizeof(s));
	if (deflateInit2(&s, 6, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK)
		return nil;
	uLong bound = deflateBound(&s, (uLong)[data length]);
	NSMutableData *out = [NSMutableData dataWithLength:bound];
	s.next_in = (Bytef *)[data bytes];
	s.avail_in = (uInt)[data length];
	s.next_out = [out mutableBytes];
	s.avail_out = (uInt)bound;
	int ret = deflate(&s, Z_FINISH);
	NSUInteger produced = bound - s.avail_out;
	deflateEnd(&s);
	if (ret != Z_STREAM_END)
		return nil;
	[out setLength:produced];
	return out;
}

// Inflates raw deflate data, never producing more than a cap
static NSData *SWInflateCapped(const unsigned char *bytes, NSUInteger length, unsigned long long cap)
{
	z_stream s;
	memset(&s, 0, sizeof(s));
	if (inflateInit2(&s, -MAX_WBITS) != Z_OK)
		return nil;
	NSMutableData *out = [NSMutableData dataWithCapacity:MIN((NSUInteger)cap, length * 4 + 1024)];
	unsigned char chunk[65536];
	s.next_in = (Bytef *)bytes;
	s.avail_in = (uInt)length;
	BOOL ok = NO;
	while (YES)
	{
		s.next_out = chunk;
		s.avail_out = sizeof(chunk);
		int ret = inflate(&s, Z_NO_FLUSH);
		NSUInteger produced = sizeof(chunk) - s.avail_out;
		if ((unsigned long long)[out length] + produced > cap)
			break;
		[out appendBytes:chunk length:produced];
		if (ret == Z_STREAM_END)
		{
			ok = YES;
			break;
		}
		if (ret != Z_OK || (produced == 0 && s.avail_in == 0))
			break;
	}
	inflateEnd(&s);
	return ok ? out : nil;
}


@interface SWShareConnection (Private)
- (void)stateChanged:(nw_connection_state_t)state error:(nw_error_t)error;
- (void)receiveMore;
- (void)processInbox;
- (void)sendRaw:(NSData *)data;
- (void)failWithReason:(NSString *)reason;
- (void)openTimedOut;
@end


@implementation SWShareConnection

@synthesize delegate;
@synthesize isHost;
@synthesize endpointDescription;
@synthesize bytesSent;
@synthesize bytesReceived;
@synthesize userInfo;

+ (NSData *)newSecret
{
	unsigned char bytes[16];
	if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess)
		arc4random_buf(bytes, sizeof(bytes));
	return [[NSData alloc] initWithBytes:bytes length:sizeof(bytes)];
}


- (id)initCommonWithSecret:(NSData *)aSecret
{
	self = [super init];
	if (self)
	{
		secret = [aSecret copy];
		inbox = [[NSMutableData alloc] init];
		unsigned char nonce[32];
		if (SecRandomCopyBytes(kSecRandomDefault, sizeof(nonce), nonce) != errSecSuccess)
			arc4random_buf(nonce, sizeof(nonce));
		localNonce = [[NSData alloc] initWithBytes:nonce length:sizeof(nonce)];
	}
	return self;
}


- (id)initToHost:(NSString *)host port:(uint16_t)port secret:(NSData *)aSecret
{
	self = [self initCommonWithSecret:aSecret];
	if (self)
	{
		char portString[8];
		snprintf(portString, sizeof(portString), "%u", (unsigned)port);
		nw_endpoint_t endpoint = nw_endpoint_create_host([host UTF8String], portString);
		nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
																 NW_PARAMETERS_DEFAULT_CONFIGURATION);
		connection = nw_connection_create(endpoint, params);
		nw_release(endpoint);
		nw_release(params);
		endpointDescription = [[NSString alloc] initWithFormat:([host rangeOfString:@":"].location != NSNotFound ? @"[%@]:%u" : @"%@:%u"),
							   host, (unsigned)port];
		isHost = NO;
	}
	return self;
}


- (id)initToEndpoint:(nw_endpoint_t)endpoint secret:(NSData *)aSecret
{
	self = [self initCommonWithSecret:aSecret];
	if (self)
	{
		nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
																 NW_PARAMETERS_DEFAULT_CONFIGURATION);
		connection = nw_connection_create(endpoint, params);
		nw_release(params);
		const char *name = nw_endpoint_get_type(endpoint) == nw_endpoint_type_bonjour_service
			? nw_endpoint_get_bonjour_service_name(endpoint) : nw_endpoint_get_hostname(endpoint);
		endpointDescription = [[NSString alloc] initWithUTF8String:(name ? name : "nearby")];
		isHost = NO;
	}
	return self;
}


- (id)initWithAcceptedConnection:(nw_connection_t)accepted secret:(NSData *)aSecret
{
	self = [self initCommonWithSecret:aSecret];
	if (self)
	{
		connection = accepted;
		nw_retain(connection);
		isHost = YES;
		nw_endpoint_t remote = nw_connection_copy_endpoint(connection);
		char *address = remote ? nw_endpoint_copy_address_string(remote) : NULL;
		endpointDescription = [[NSString alloc] initWithUTF8String:(address ? address : "someone")];
		free(address);
		if (remote)
			nw_release(remote);
	}
	return self;
}


- (void)dealloc
{
	if (connection)
		nw_release(connection);
	if (sendCryptor)
		CCCryptorRelease(sendCryptor);
	if (receiveCryptor)
		CCCryptorRelease(receiveCryptor);
	[secret release];
	[inbox release];
	[localNonce release];
	[sendMacKey release];
	[receiveMacKey release];
	[endpointDescription release];
	[userInfo release];
	[super dealloc];
}


- (BOOL)isOpen
{
	return opened && !closed;
}


- (void)start
{
	if (started || closed || !connection)
		return;
	started = YES;
	nw_connection_set_queue(connection, dispatch_get_main_queue());
	// The handlers keep us alive until the link is cancelled
	nw_connection_set_state_changed_handler(connection, ^(nw_connection_state_t state, nw_error_t error) {
		[self stateChanged:state error:error];
	});
	nw_connection_start(connection);
	[self performSelector:@selector(openTimedOut) withObject:nil afterDelay:kSWOpenTimeout];
}


- (void)openTimedOut
{
	if (!opened && !closed)
		[self failWithReason:NSLocalizedString(@"Couldn't reach the board", nil)];
}


- (void)stateChanged:(nw_connection_state_t)state error:(nw_error_t)error
{
	switch (state)
	{
		case nw_connection_state_ready:
			if (!handshakeSent && !closed)
			{
				handshakeSent = YES;
				NSMutableData *hello = [NSMutableData dataWithBytes:"CMPT" length:4];
				unsigned char version = kSWProtocolVersion, role = isHost ? 'H' : 'C';
				[hello appendBytes:&version length:1];
				[hello appendBytes:&role length:1];
				[hello appendData:localNonce];
				[self sendRaw:hello];
				[self receiveMore];
			}
			break;

		case nw_connection_state_waiting:
			// No route, refused: for a join attempt that's as good as failed
			if (!isHost)
				[self failWithReason:NSLocalizedString(@"Couldn't reach the board", nil)];
			break;

		case nw_connection_state_failed:
			[self failWithReason:NSLocalizedString(@"The connection was lost", nil)];
			break;

		case nw_connection_state_cancelled:
			// Let go of the handlers (and with them, of us)
			nw_connection_set_state_changed_handler(connection, NULL);
			break;

		default:
			break;
	}
}


- (void)receiveMore
{
	if (closed)
		return;
	nw_connection_receive(connection, 1, 1u << 20, ^(dispatch_data_t content, nw_content_context_t context,
													 bool is_complete, nw_error_t error) {
		if (closed)
			return;
		if (content)
		{
			dispatch_data_apply(content, ^bool(dispatch_data_t region, size_t offset, const void *buffer, size_t size) {
				[inbox appendBytes:buffer length:size];
				return true;
			});
			bytesReceived += dispatch_data_get_size(content);
			[self processInbox];
		}
		if (closed)
			return;
		if (error || (is_complete && !content))
		{
			[self failWithReason:NSLocalizedString(@"The other side left", nil)];
			return;
		}
		[self receiveMore];
	});
}


- (void)deriveKeysWithPeerNonce:(NSData *)peerNonce
{
	NSData *clientNonce = isHost ? peerNonce : localNonce;
	NSData *hostNonce = isHost ? localNonce : peerNonce;
	NSMutableData *salt = [NSMutableData dataWithData:clientNonce];
	[salt appendData:hostNonce];
	NSData *info = [@"compartmentalize share v1" dataUsingEncoding:NSUTF8StringEncoding];
	NSData *okm = SWHKDF(secret, salt, info, 160);
	const unsigned char *k = [okm bytes];

	// client→host: enc, mac, iv; host→client: enc, mac, iv
	const unsigned char *c2hEnc = k, *c2hMac = k + 32, *h2cEnc = k + 64, *h2cMac = k + 96;
	const unsigned char *c2hIV = k + 128, *h2cIV = k + 144;

	const unsigned char *sendKey = isHost ? h2cEnc : c2hEnc;
	const unsigned char *sendIV = isHost ? h2cIV : c2hIV;
	const unsigned char *recvKey = isHost ? c2hEnc : h2cEnc;
	const unsigned char *recvIV = isHost ? c2hIV : h2cIV;

	CCCryptorRef s = NULL, r = NULL;
	CCCryptorCreateWithMode(kCCEncrypt, kCCModeCTR, kCCAlgorithmAES, ccNoPadding, sendIV, sendKey, 32,
							NULL, 0, 0, kCCModeOptionCTR_BE, &s);
	CCCryptorCreateWithMode(kCCDecrypt, kCCModeCTR, kCCAlgorithmAES, ccNoPadding, recvIV, recvKey, 32,
							NULL, 0, 0, kCCModeOptionCTR_BE, &r);
	sendCryptor = s;
	receiveCryptor = r;
	sendMacKey = [[NSData alloc] initWithBytes:(isHost ? h2cMac : c2hMac) length:32];
	receiveMacKey = [[NSData alloc] initWithBytes:(isHost ? c2hMac : h2cMac) length:32];
}


- (void)processInbox
{
	// The peer's handshake first
	if (!receiveCryptor)
	{
		if ([inbox length] < kSWHandshakeLength)
			return;
		const unsigned char *b = [inbox bytes];
		unsigned char expectedRole = isHost ? 'C' : 'H';
		if (memcmp(b, "CMPT", 4) != 0 || b[5] != expectedRole)
		{
			[self failWithReason:NSLocalizedString(@"That isn't a Compartmentalize board", nil)];
			return;
		}
		if (b[4] != kSWProtocolVersion)
		{
			[self failWithReason:NSLocalizedString(@"That board is on a different version of Compartmentalize", nil)];
			return;
		}
		NSData *peerNonce = [NSData dataWithBytes:b + 6 length:32];
		[inbox replaceBytesInRange:NSMakeRange(0, kSWHandshakeLength) withBytes:NULL length:0];
		[self deriveKeysWithPeerNonce:peerNonce];
		if (!sendCryptor || !receiveCryptor)
		{
			[self failWithReason:NSLocalizedString(@"Couldn't set up encryption", nil)];
			return;
		}
		// Prove we hold the secret
		[self sendMessage:[NSDictionary dictionaryWithObject:kSWAuthMessage forKey:@"t"]];
	}

	while (!closed && [inbox length] >= 4)
	{
		const unsigned char *b = [inbox bytes];
		uint32_t length = ((uint32_t)b[0] << 24) | ((uint32_t)b[1] << 16) | ((uint32_t)b[2] << 8) | b[3];
		uint32_t cap = peerAuthenticated ? kSWMaxFrame : kSWMaxFrameBeforeAuth;
		if (length < 1 || length > cap)
		{
			[self failWithReason:peerAuthenticated ? NSLocalizedString(@"The board sent something broken", nil)
								: NSLocalizedString(@"The invite code doesn't match this board", nil)];
			return;
		}
		NSUInteger total = 4 + (NSUInteger)length + kSWTagLength;
		if ([inbox length] < total)
			return;

		// Check before decrypting anything
		NSMutableData *macInput = [NSMutableData dataWithCapacity:12 + length];
		unsigned char seqBytes[8];
		for (int i = 0; i < 8; i++)
			seqBytes[i] = (unsigned char)(receiveSeq >> (56 - 8 * i));
		[macInput appendBytes:seqBytes length:8];
		[macInput appendBytes:b length:4 + length];
		NSData *tag = SWHmac(receiveMacKey, macInput);
		if (!SWConstantTimeEqual([tag bytes], b + 4 + length, kSWTagLength))
		{
			[self failWithReason:NSLocalizedString(@"The invite code doesn't match this board", nil)];
			return;
		}
		receiveSeq++;

		NSMutableData *plain = [NSMutableData dataWithLength:length];
		size_t moved = 0;
		CCCryptorUpdate(receiveCryptor, b + 4, length, [plain mutableBytes], length, &moved);
		[inbox replaceBytesInRange:NSMakeRange(0, total) withBytes:NULL length:0];

		const unsigned char *p = [plain bytes];
		NSData *body = nil;
		if (p[0] & 1)
			body = SWInflateCapped(p + 1, length - 1, kSWMaxInflated);
		else
			body = [NSData dataWithBytes:p + 1 length:length - 1];
		id message = body ? [NSPropertyListSerialization propertyListWithData:body options:NSPropertyListImmutable
																	  format:NULL error:NULL] : nil;
		if (![message isKindOfClass:[NSDictionary class]] || ![[message objectForKey:@"t"] isKindOfClass:[NSString class]])
		{
			[self failWithReason:NSLocalizedString(@"The board sent something broken", nil)];
			return;
		}

		if (!peerAuthenticated)
		{
			// The first frame must be their proof; after it, the link is open
			if (![[message objectForKey:@"t"] isEqualToString:kSWAuthMessage])
			{
				[self failWithReason:NSLocalizedString(@"The board sent something broken", nil)];
				return;
			}
			peerAuthenticated = YES;
			opened = YES;
			[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openTimedOut) object:nil];
			[[self retain] autorelease];
			[delegate shareConnectionDidOpen:self];
			continue;
		}

		[[self retain] autorelease];
		[delegate shareConnection:self didReceiveMessage:message];
	}
}


- (void)sendMessage:(NSDictionary *)message
{
	if (closed || !sendCryptor || !message)
		return;
	NSData *body = [NSPropertyListSerialization dataWithPropertyList:message format:NSPropertyListBinaryFormat_v1_0
															 options:0 error:NULL];
	if (!body)
	{
		NSLog(@"Share: couldn't encode a %@ message", [message objectForKey:@"t"]);
		return;
	}
	unsigned char flags = 0;
	if ([body length] > kSWCompressAbove)
	{
		NSData *packed = SWDeflate(body);
		if (packed && [packed length] < [body length])
		{
			body = packed;
			flags = 1;
		}
	}
	if ([body length] + 1 > kSWMaxFrame)
	{
		NSLog(@"Share: a %@ message is too big to send (%lu bytes)", [message objectForKey:@"t"], (unsigned long)[body length]);
		return;
	}

	uint32_t length = (uint32_t)[body length] + 1;
	NSMutableData *frame = [NSMutableData dataWithLength:4 + length + kSWTagLength];
	unsigned char *f = [frame mutableBytes];
	f[0] = (unsigned char)(length >> 24);
	f[1] = (unsigned char)(length >> 16);
	f[2] = (unsigned char)(length >> 8);
	f[3] = (unsigned char)length;

	NSMutableData *plain = [NSMutableData dataWithCapacity:length];
	[plain appendBytes:&flags length:1];
	[plain appendData:body];
	size_t moved = 0;
	CCCryptorUpdate(sendCryptor, [plain bytes], length, f + 4, length, &moved);

	NSMutableData *macInput = [NSMutableData dataWithCapacity:12 + length];
	unsigned char seqBytes[8];
	for (int i = 0; i < 8; i++)
		seqBytes[i] = (unsigned char)(sendSeq >> (56 - 8 * i));
	[macInput appendBytes:seqBytes length:8];
	[macInput appendBytes:f length:4 + length];
	NSData *tag = SWHmac(sendMacKey, macInput);
	memcpy(f + 4 + length, [tag bytes], kSWTagLength);
	sendSeq++;

	[self sendRaw:frame];
}


- (void)sendRaw:(NSData *)data
{
	if (closed || !connection)
		return;
	[data retain];
	dispatch_data_t content = dispatch_data_create([data bytes], [data length], dispatch_get_main_queue(), ^{
		[data release];
	});
	bytesSent += [data length];
	nw_connection_send(connection, content, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, false, ^(nw_error_t error) {
		if (error && !closed)
			[self failWithReason:NSLocalizedString(@"The connection was lost", nil)];
	});
	dispatch_release(content);
}


- (void)failWithReason:(NSString *)reason
{
	if (closed)
		return;
	[[self retain] autorelease];
	[self close];
	[delegate shareConnection:self didCloseWithReason:reason];
}


- (void)close
{
	if (closed)
		return;
	closed = YES;
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openTimedOut) object:nil];
	if (connection)
	{
		if (started)
			nw_connection_cancel(connection);
		else
			nw_connection_force_cancel(connection);
	}
}

@end
