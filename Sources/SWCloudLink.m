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


#import "SWCloudLink.h"
#import "SWAccount.h"
#import <Security/Security.h>

#define kSWPartBytes		(3 * 1024 * 1024)	// the server takes 4 MB a request
#define kSWBatchBytes		(2 * 1024 * 1024)
#define kSWBatchOps			2000
#define kSWLongPoll			25
#define kSWMaxBackoff		30.0

static NSMutableSet *sFinishing = nil;


@interface SWCloudLink ()
- (void)closeWithReason:(NSString *)reason;
- (void)changed;
- (void)fetchSnapshotAttempt:(NSInteger)attempt;
- (void)fetchPart:(NSInteger)part of:(NSInteger)parts seq:(NSString *)seq into:(NSMutableData *)board attempt:(NSInteger)attempt;
- (void)welcome:(NSData *)board;
- (void)upload:(NSData *)archive atSeq:(uint64_t)seq then:(void (^)(BOOL ok, NSString *problem))then;
- (void)poll;
- (void)pollAfter:(NSTimeInterval)delay;
- (void)takeFrames:(NSData *)data;
- (void)pump;
- (void)finishIfDone;
@end


static NSString *SWRandomID(NSUInteger bytes)
{
	unsigned char b[32];
	bytes = MIN(bytes, sizeof(b));
	if (SecRandomCopyBytes(kSecRandomDefault, bytes, b) != errSecSuccess)
		arc4random_buf(b, bytes);
	NSString *s = [[NSData dataWithBytes:b length:bytes] base64EncodedStringWithOptions:0];
	s = [s stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
	s = [s stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
	return [s stringByReplacingOccurrencesOfString:@"=" withString:@""];
}


@implementation SWCloudLink

@synthesize delegate;
@synthesize isOffline = offline;
@synthesize isUploading = uploading;
@synthesize boardID;
@synthesize lastSeq;
@synthesize snapshotSeq;
@synthesize userInfo;

+ (BOOL)isFinishing
{
	return [sFinishing count] > 0;
}


- (id)initWithBoard:(NSDictionary *)board
{
	self = [super init];
	if (self)
	{
		boardID = [[board objectForKey:@"id"] copy];
		boardName = [[board objectForKey:@"name"] copy];
		author = [[@"m" stringByAppendingString:SWRandomID(12)] copy];
		outbox = [[NSMutableArray alloc] init];
	}
	return self;
}


- (id)initCreatingBoardNamed:(NSString *)name archive:(NSData *)archive
{
	self = [super init];
	if (self)
	{
		boardName = [name copy];
		firstSnapshot = [archive retain];
		author = [[@"m" stringByAppendingString:SWRandomID(12)] copy];
		outbox = [[NSMutableArray alloc] init];
	}
	return self;
}


- (void)dealloc
{
	[boardID release];
	[boardName release];
	[author release];
	[firstSnapshot release];
	[outbox release];
	[userInfo release];
	[super dealloc];
}


- (BOOL)isOpen			{ return opened && !closed; }
- (NSUInteger)unsentCount	{ return [outbox count]; }


- (void)changed
{
	if ([delegate respondsToSelector:@selector(cloudLinkDidChange:)])
		[(id)delegate performSelector:@selector(cloudLinkDidChange:) withObject:self];
}


- (void)setOffline:(BOOL)flag
{
	if (offline == flag)
		return;
	offline = flag;
	[self changed];
}


#pragma mark Starting

- (void)start
{
	if (started)
		return;
	started = YES;
	[[self retain] autorelease];
	if (boardID)
	{
		[self fetchSnapshotAttempt:0];
		return;
	}

	// A new board: make it, then put the document up as its first snapshot
	SWAccount *account = [SWAccount shared];
	[self retain];
	[account sendJSON:@"POST" path:@"/api/boards" body:[NSDictionary dictionaryWithObject:boardName ? boardName : @"Untitled" forKey:@"name"]
		   completion:^(NSInteger status, id json, NSString *problem) {
			   [self autorelease];
			   if (closed)
				   return;
			   NSString *bid = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"id"] : nil;
			   if (status != 201 || ![bid isKindOfClass:[NSString class]])
			   {
				   [self closeWithReason:problem ? problem : NSLocalizedString(@"Couldn't save the board to the cloud", nil)];
				   return;
			   }
			   boardID = [bid copy];
			   [self upload:firstSnapshot atSeq:0 then:^(BOOL ok, NSString *why) {
				   if (closed)
					   return;
				   if (!ok)
				   {
					   // Don't leave an empty board behind
					   [account send:@"DELETE" path:[@"/api/boards/" stringByAppendingString:boardID] body:nil headers:nil timeout:30 completion:nil];
					   [self closeWithReason:why ? why : NSLocalizedString(@"Couldn't save the board to the cloud", nil)];
					   return;
				   }
				   [firstSnapshot release];
				   firstSnapshot = nil;
				   opened = YES;
				   [delegate shareConnectionDidOpen:(SWShareConnection *)self];
				   [self pump];
				   [self poll];
			   }];
		   }];
}


- (void)fetchSnapshotAttempt:(NSInteger)attempt
{
	[self retain];
	[[SWAccount shared] sendJSON:@"GET" path:[@"/api/boards/" stringByAppendingString:boardID] body:nil
					  completion:^(NSInteger status, id json, NSString *problem) {
		[self autorelease];
		if (closed)
			return;
		if (status != 200 || ![json isKindOfClass:[NSDictionary class]])
		{
			[self closeWithReason:problem ? problem : NSLocalizedString(@"Couldn't open the board", nil)];
			return;
		}
		NSString *name = [json objectForKey:@"name"];
		if ([name isKindOfClass:[NSString class]])
		{
			[boardName release];
			boardName = [name copy];
		}
		NSInteger parts = [[json objectForKey:@"snapshotParts"] integerValue];
		uint64_t seq = (uint64_t)[[json objectForKey:@"snapshotSeq"] longLongValue];
		if (parts <= 0)
		{
			// Never had a snapshot: everything is in the changes
			snapshotSeq = seq;
			lastSeq = seq;
			[self welcome:[NSData data]];
			return;
		}
		[self fetchPart:0 of:parts seq:[NSString stringWithFormat:@"%llu", seq] into:[NSMutableData data] attempt:attempt];
	}];
}


- (void)fetchPart:(NSInteger)part of:(NSInteger)parts seq:(NSString *)seq into:(NSMutableData *)board attempt:(NSInteger)attempt
{
	[self retain];
	NSString *path = [NSString stringWithFormat:@"/api/boards/%@/snapshot?part=%ld", boardID, (long)part];
	[[SWAccount shared] send:@"GET" path:path body:nil headers:nil timeout:60
				  completion:^(NSInteger status, NSData *body, NSDictionary *headers, NSString *problem) {
		[self autorelease];
		if (closed)
			return;
		NSString *gotSeq = nil;
		for (NSString *h in headers)
			if ([h caseInsensitiveCompare:@"X-Snapshot-Seq"] == NSOrderedSame)
				gotSeq = [headers objectForKey:h];
		// Someone put up a newer snapshot while we were reading this one
		if ((status == 404 || (status == 200 && ![gotSeq isEqualToString:seq])) && attempt < 3)
		{
			[self fetchSnapshotAttempt:attempt + 1];
			return;
		}
		if (status != 200)
		{
			[self closeWithReason:problem ? problem : NSLocalizedString(@"Couldn't open the board", nil)];
			return;
		}
		[board appendData:body];
		if (part + 1 < parts)
		{
			[self fetchPart:part + 1 of:parts seq:seq into:board attempt:attempt];
			return;
		}
		snapshotSeq = (uint64_t)[seq longLongValue];
		lastSeq = snapshotSeq;
		[self welcome:board];
	}];
}


- (void)welcome:(NSData *)board
{
	opened = YES;
	NSDictionary *m = [NSDictionary dictionaryWithObjectsAndKeys:@"welcome", @"t", board, @"board", author, @"you",
					   boardName ? boardName : @"", @"name", @"", @"host", nil];
	[[self retain] autorelease];
	[delegate shareConnection:(SWShareConnection *)self didReceiveMessage:m];
	if (closed)
		return;
	[self pump];
	[self poll];
}


#pragma mark Snapshots

- (void)upload:(NSData *)archive atSeq:(uint64_t)seq then:(void (^)(BOOL, NSString *))then
{
	then = [[then copy] autorelease];
	NSString *uploadID = SWRandomID(12);
	NSUInteger total = [archive length];
	NSUInteger parts = MAX(1, (total + kSWPartBytes - 1) / kSWPartBytes);
	NSString *base = [NSString stringWithFormat:@"/api/boards/%@/snapshot?upload=%@", boardID, uploadID];
	SWAccount *account = [SWAccount shared];
	uploading = YES;
	[self retain];

	__block void (^sendPart)(NSUInteger) = nil;
	void (^finish)(BOOL, NSString *) = ^(BOOL ok, NSString *problem) {
		uploading = NO;
		[sendPart release];
		sendPart = nil;
		then(ok, problem);
		[self finishIfDone];
		[self autorelease];
	};
	finish = [[finish copy] autorelease];
	sendPart = [^(NSUInteger i) {
		if (i == parts)
		{
			NSString *commit = [NSString stringWithFormat:@"%@&commit=%lu&seq=%llu", base, (unsigned long)parts, seq];
			[account send:@"POST" path:commit body:nil headers:nil timeout:60
			   completion:^(NSInteger status, NSData *body, NSDictionary *headers, NSString *problem) {
				   if (status == 200)
				   {
					   id j = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
					   if (![j isKindOfClass:[NSDictionary class]] || [[j objectForKey:@"used"] boolValue])
						   snapshotSeq = MAX(snapshotSeq, seq);
				   }
				   finish(status == 200, problem);
			   }];
			return;
		}
		NSRange r = NSMakeRange(i * kSWPartBytes, MIN((NSUInteger)kSWPartBytes, total - i * kSWPartBytes));
		NSData *chunk = total ? [archive subdataWithRange:r] : [NSData data];
		NSString *path = [NSString stringWithFormat:@"%@&part=%lu", base, (unsigned long)i];
		[account send:@"POST" path:path body:chunk headers:nil timeout:120
		   completion:^(NSInteger status, NSData *body, NSDictionary *headers, NSString *problem) {
			   if (status != 200)
				   finish(NO, problem);
			   else if (sendPart)
				   sendPart(i + 1);
		   }];
	} copy];
	sendPart(0);
}


- (void)uploadSnapshot:(NSData *)archive
{
	if (uploading || !opened || !boardID || !archive || [outbox count] || sending || lastSeq <= snapshotSeq)
		return;
	[self upload:archive atSeq:lastSeq then:^(BOOL ok, NSString *problem) {}];
}


#pragma mark Receiving

- (void)pollAfter:(NSTimeInterval)delay
{
	NSInteger gen = pollGeneration;
	[self retain];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (gen == pollGeneration && !closed)
			[self poll];
		[self release];
	});
}


- (void)poll
{
	if (closed || !opened || polling || !boardID)
		return;
	polling = YES;
	NSInteger gen = ++pollGeneration;
	NSString *path = [NSString stringWithFormat:@"/api/boards/%@/ops?after=%llu&wait=%d", boardID, lastSeq, offline ? 0 : kSWLongPoll];
	[self retain];
	[[SWAccount shared] send:@"GET" path:path body:nil headers:nil timeout:kSWLongPoll + 20
				  completion:^(NSInteger status, NSData *body, NSDictionary *headers, NSString *problem) {
		[self autorelease];
		if (gen != pollGeneration || closed)
			return;
		polling = NO;
		if (status == 200)
		{
			pollBackoff = 0;
			[self setOffline:NO];
			[self takeFrames:body];
			if (closed)
				return;
			[self poll];	// at once: either more is waiting, or this waits for it
		}
		else if (status == 410)
			[self closeWithReason:NSLocalizedString(@"This board moved on while you were away. Open it again from the cloud.", nil)];
		else if (status == 401 || status == 402 || status == 403 || status == 404)
			[self closeWithReason:problem];
		else
		{
			// Offline, or the server hiccuped: keep trying, less and less often
			[self setOffline:YES];
			pollBackoff = pollBackoff ? MIN(kSWMaxBackoff, pollBackoff * 2) : 1;
			[self pollAfter:pollBackoff];
		}
	}];
}


static uint64_t SWReadU64(const unsigned char *b)
{
	uint64_t v = 0;
	for (int i = 0; i < 8; i++)
		v = (v << 8) | b[i];
	return v;
}


- (void)takeFrames:(NSData *)data
{
	const unsigned char *b = [data bytes];
	NSUInteger n = [data length], at = 0;
	[[self retain] autorelease];
	while (at + 17 <= n && !closed)
	{
		uint64_t seq = SWReadU64(b + at);
		uint64_t batch = SWReadU64(b + at + 8);
		NSUInteger alen = b[at + 16];
		if (at + 17 + alen + 4 > n)
			break;
		NSString *who = [[[NSString alloc] initWithBytes:b + at + 17 length:alen encoding:NSUTF8StringEncoding] autorelease];
		const unsigned char *lp = b + at + 17 + alen;
		NSUInteger dlen = ((NSUInteger)lp[0] << 24) | ((NSUInteger)lp[1] << 16) | ((NSUInteger)lp[2] << 8) | lp[3];
		NSUInteger start = at + 17 + alen + 4;
		if (dlen > n - start)
			break;
		at = start + dlen;
		if (seq <= lastSeq)
			continue;
		if (seq != lastSeq + 1)
		{
			// A hole in the line would leave copies different
			[self closeWithReason:NSLocalizedString(@"Lost track of the board. Open it again from the cloud.", nil)];
			return;
		}
		lastSeq = seq;

		NSDictionary *m = nil;
		if ([who isEqualToString:author])
			m = [NSDictionary dictionaryWithObjectsAndKeys:@"ack", @"t", [NSNumber numberWithUnsignedLongLong:batch], @"n", nil];
		else
		{
			NSData *opsData = [NSData dataWithBytesNoCopy:(void *)(b + start) length:dlen freeWhenDone:NO];
			id ops = [NSPropertyListSerialization propertyListWithData:opsData options:NSPropertyListImmutable format:NULL error:NULL];
			if (![ops isKindOfClass:[NSArray class]])
				continue;
			m = [NSDictionary dictionaryWithObjectsAndKeys:@"ops", @"t", ops, @"ops", nil];
		}
		[delegate shareConnection:(SWShareConnection *)self didReceiveMessage:m];
	}
}


#pragma mark Sending

- (void)sendMessage:(NSDictionary *)message
{
	if (closed || ![[message objectForKey:@"t"] isEqual:@"ops"])
		return;
	NSArray *ops = [message objectForKey:@"ops"];
	NSNumber *n = [message objectForKey:@"n"];
	if (![ops isKindOfClass:[NSArray class]] || ![n isKindOfClass:[NSNumber class]])
		return;
	NSData *data = [NSPropertyListSerialization dataWithPropertyList:ops format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
	if (!data)
		return;
	[outbox addObject:[NSDictionary dictionaryWithObjectsAndKeys:n, @"n", data, @"data", nil]];
	[self pump];
}


- (void)pump
{
	if (sending || ![outbox count] || !opened || !boardID)
		return;
	sending = YES;
	NSDictionary *item = [outbox objectAtIndex:0];
	NSDictionary *headers = [NSDictionary dictionaryWithObjectsAndKeys:author, @"X-Author",
							 [[item objectForKey:@"n"] stringValue], @"X-Batch", nil];
	[self retain];
	[[SWAccount shared] send:@"POST" path:[NSString stringWithFormat:@"/api/boards/%@/ops", boardID]
						body:[item objectForKey:@"data"] headers:headers timeout:60
				  completion:^(NSInteger status, NSData *body, NSDictionary *h, NSString *problem) {
		[self autorelease];
		sending = NO;
		if (status == 200)
		{
			if ([outbox count] && [outbox objectAtIndex:0] == item)
				[outbox removeObjectAtIndex:0];
			sendBackoff = 0;
			if (!closed)
				[self setOffline:NO];
			[self pump];
			[self finishIfDone];
		}
		else if (status == 0 || status == 429 || status >= 500)
		{
			if (!closed)
				[self setOffline:YES];
			sendBackoff = sendBackoff ? MIN(kSWMaxBackoff, sendBackoff * 2) : 1;
			[self retain];
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sendBackoff * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
				[self pump];
				[self release];
			});
		}
		else
		{
			// Turned away for good (no longer allowed, board gone): nothing more will go
			[outbox removeAllObjects];
			[self finishIfDone];
			[self closeWithReason:problem];
		}
	}];
}


#pragma mark Ending

- (void)close
{
	if (closed)
		return;
	closed = YES;
	delegate = nil;
	pollGeneration++;
	polling = NO;
	if ([outbox count] || uploading)
	{
		if (!sFinishing)
			sFinishing = [[NSMutableSet alloc] init];
		[sFinishing addObject:self];
	}
}


- (void)finishIfDone
{
	if (closed && ![outbox count] && !uploading && !sending)
		[sFinishing removeObject:self];
}


- (void)closeWithReason:(NSString *)reason
{
	if (closed)
		return;
	[[self retain] autorelease];
	id<SWShareConnectionDelegate> d = delegate;
	[self close];
	[d shareConnection:(SWShareConnection *)self didCloseWithReason:reason ? reason : NSLocalizedString(@"Lost the connection to the cloud", nil)];
}


#pragma mark Batches

// Splits one pixel op's tiles into pieces of at most `limit` bytes
static NSArray *SWSplitPixelOp(NSDictionary *op, NSUInteger limit)
{
	NSData *d = [op objectForKey:@"d"];
	const unsigned char *b = [d bytes];
	NSUInteger n = [d length], at = 0, pieceStart = 0;
	NSMutableArray *pieces = [NSMutableArray array];
	while (at < n)
	{
		if (at + 10 > n)
			return [NSArray arrayWithObject:op];
		NSUInteger tw = b[at + 8], th = b[at + 9];
		NSUInteger maskLen = (tw * th + 7) / 8;
		if (at + 10 + maskLen > n)
			return [NSArray arrayWithObject:op];
		NSUInteger count = 0;
		for (NSUInteger i = 0; i < maskLen; i++)
			count += (NSUInteger)__builtin_popcount(b[at + 10 + i]);
		NSUInteger recLen = 10 + maskLen + count * 4;
		if (at + recLen > n)
			return [NSArray arrayWithObject:op];
		if (at > pieceStart && at + recLen - pieceStart > limit)
		{
			NSMutableDictionary *p = [[op mutableCopy] autorelease];
			[p setObject:[d subdataWithRange:NSMakeRange(pieceStart, at - pieceStart)] forKey:@"d"];
			[pieces addObject:p];
			pieceStart = at;
		}
		at += recLen;
	}
	if (at > pieceStart)
	{
		NSMutableDictionary *p = [[op mutableCopy] autorelease];
		[p setObject:[d subdataWithRange:NSMakeRange(pieceStart, at - pieceStart)] forKey:@"d"];
		[pieces addObject:p];
	}
	return [pieces count] ? pieces : [NSArray arrayWithObject:op];
}


+ (NSArray *)batchesForOps:(NSArray *)ops
{
	NSMutableArray *batches = [NSMutableArray array];
	NSMutableArray *current = [NSMutableArray array];
	NSUInteger bytes = 0;
	for (NSDictionary *op in ops)
	{
		NSArray *pieces = [NSArray arrayWithObject:op];
		NSData *d = [op isKindOfClass:[NSDictionary class]] ? [op objectForKey:@"d"] : nil;
		if ([d isKindOfClass:[NSData class]] && [d length] > kSWBatchBytes)
			pieces = SWSplitPixelOp(op, kSWBatchBytes);
		for (NSDictionary *piece in pieces)
		{
			NSData *pd = [piece isKindOfClass:[NSDictionary class]] ? [piece objectForKey:@"d"] : nil;
			NSData *png = [piece isKindOfClass:[NSDictionary class]] ? [piece objectForKey:@"pixels"] : nil;
			NSUInteger size = 256 + ([pd isKindOfClass:[NSData class]] ? [pd length] : 0)
				+ ([png isKindOfClass:[NSData class]] ? [png length] : 0);
			if ([current count] && (bytes + size > kSWBatchBytes || [current count] >= kSWBatchOps))
			{
				[batches addObject:current];
				current = [NSMutableArray array];
				bytes = 0;
			}
			[current addObject:piece];
			bytes += size;
		}
	}
	if ([current count])
		[batches addObject:current];
	return batches;
}

@end
