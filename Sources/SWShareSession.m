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


#import "SWShareSession.h"
#import "SWBoardSync.h"
#import "SWPortMapper.h"
#import "SWDocument.h"
#import "SWCloudLink.h"
#import "SWAccount.h"
#import <arpa/inet.h>
#if !TARGET_OS_IPHONE
#import "SWFrontDoor.h"
#endif

NSString * const SWShareSessionDidChangeNotification = @"SWShareSessionDidChange";

#define kSWDefaultPort		47817
#define kSWTickInterval		0.1
#define kSWSafetyCheck		1.5		// compare pixels this often even with no sign of a change
#define kSWMaxGuests		32
#define kSWMaxNameLength	40
#define kSWSnapshotEvery	200		// cloud: put the whole board up again after this many changes

static uint16_t sPreferredPort = kSWDefaultPort;
static BOOL sSkipsPortMapping = NO;
static BOOL sInvitesStayHere = NO;


@interface SWShareSession (Private)
- (void)changed;
- (void)endWithProblem:(NSString *)reason;
- (void)tick:(NSTimer *)timer;
- (void)flushLocal;
- (void)drainInbox;
- (void)handleMessage:(NSDictionary *)message from:(SWShareConnection *)connection;
- (void)broadcast:(NSDictionary *)message except:(SWShareConnection *)skip;
- (NSArray *)peopleForGuest:(SWShareConnection *)guest;
- (void)sendPeople;
- (void)startListeningOnPort:(uint16_t)aPort;
- (void)beginTicking;
@end


@implementation SWShareSession

@synthesize isHost;
@synthesize state;
@synthesize problem;
@synthesize boardName;
@synthesize hostName;
@synthesize document;
@synthesize isCloud;
@synthesize staysOnThisNetwork;
@synthesize changesFromOthers;

+ (void)setPreferredPort:(uint16_t)aPort		{ sPreferredPort = aPort; }
+ (void)setSkipsPortMapping:(BOOL)skip		{ sSkipsPortMapping = skip; }
+ (void)setInvitesStayHere:(BOOL)flag		{ sInvitesStayHere = flag; }

+ (NSString *)myName
{
#if TARGET_OS_IPHONE
	// No user name on iOS: the device's
	NSString *device = [[UIDevice currentDevice] name];
	return [device length] ? device : NSLocalizedString(@"Someone", nil);
#endif
	NSString *full = NSFullUserName();
	NSString *first = [[full componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] firstObject];
	if ([first length] == 0)
#if !TARGET_OS_IPHONE
		first = [[NSHost currentHost] localizedName];
#endif
	if ([first length] == 0)
		first = NSLocalizedString(@"Someone", nil);
	return first;
}


static NSString *SWCleanName(id name)
{
	if (![name isKindOfClass:[NSString class]])
		return NSLocalizedString(@"Someone", nil);
	NSString *s = [(NSString *)name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	s = [[s componentsSeparatedByCharactersInSet:[NSCharacterSet controlCharacterSet]] componentsJoinedByString:@""];
	if ([s length] > kSWMaxNameLength)
		s = [s substringToIndex:kSWMaxNameLength];
	return [s length] ? s : NSLocalizedString(@"Someone", nil);
}


#pragma mark Invites

static NSString *SWBase64URL(NSData *d)
{
	NSString *s = [d base64EncodedStringWithOptions:0];
	s = [s stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
	s = [s stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
	return [s stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

static NSData *SWFromBase64URL(NSString *s)
{
	s = [s stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
	s = [s stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
	while ([s length] % 4)
		s = [s stringByAppendingString:@"="];
	return [[[NSData alloc] initWithBase64EncodedString:s options:0] autorelease];
}


+ (NSString *)inviteForSecret:(NSData *)aSecret endpoints:(NSArray *)pairs
{
	NSMutableData *d = [NSMutableData data];
	unsigned char version = 1;
	[d appendBytes:&version length:1];
	[d appendData:aSecret];
	NSMutableData *entries = [NSMutableData data];
	unsigned char count = 0;
	for (NSArray *pair in pairs)
	{
		if (count >= 8)
			break;
		NSString *host = [pair objectAtIndex:0];
		uint16_t p = (uint16_t)[[pair objectAtIndex:1] unsignedIntValue];
		unsigned char portBytes[2] = { (unsigned char)(p >> 8), (unsigned char)p };
		struct in_addr a4;
		struct in6_addr a6;
		if (inet_pton(AF_INET, [host UTF8String], &a4) == 1)
		{
			unsigned char fam = 4;
			[entries appendBytes:&fam length:1];
			[entries appendBytes:&a4 length:4];
		}
		else if (inet_pton(AF_INET6, [host UTF8String], &a6) == 1)
		{
			unsigned char fam = 6;
			[entries appendBytes:&fam length:1];
			[entries appendBytes:&a6 length:16];
		}
		else
			continue;
		[entries appendBytes:portBytes length:2];
		count++;
	}
	[d appendBytes:&count length:1];
	[d appendData:entries];
	return [@"compartment://join/" stringByAppendingString:SWBase64URL(d)];
}


+ (BOOL)parseInvite:(NSString *)text secret:(NSData **)secretOut endpoints:(NSArray **)endpointsOut
{
	NSString *t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSRange r = [t rangeOfString:@"join/"];
	if (r.location != NSNotFound)
		t = [t substringFromIndex:NSMaxRange(r)];
	// The code alone, whatever came around it (a message, a trailing period)
	NSCharacterSet *codeChars = [NSCharacterSet characterSetWithCharactersInString:
								 @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"];
	NSUInteger end = 0;
	while (end < [t length] && [codeChars characterIsMember:[t characterAtIndex:end]])
		end++;
	t = [t substringToIndex:end];
	if ([t length] < 24 || [t length] > 400)
		return NO;
	NSData *d = SWFromBase64URL(t);
	const unsigned char *b = [d bytes];
	NSUInteger n = [d length];
	if (n < 18 || b[0] != 1)
		return NO;
	NSData *s = [NSData dataWithBytes:b + 1 length:16];
	NSUInteger count = b[17], at = 18;
	NSMutableArray *endpoints = [NSMutableArray array];
	for (NSUInteger i = 0; i < count; i++)
	{
		if (at >= n)
			return NO;
		unsigned char fam = b[at++];
		NSUInteger alen = fam == 4 ? 4 : fam == 6 ? 16 : 0;
		if (!alen || at + alen + 2 > n)
			return NO;
		char buf[INET6_ADDRSTRLEN];
		inet_ntop(fam == 4 ? AF_INET : AF_INET6, b + at, buf, sizeof(buf));
		at += alen;
		uint16_t p = (uint16_t)((b[at] << 8) | b[at + 1]);
		at += 2;
		if (p == 0)
			continue;
		[endpoints addObject:[NSArray arrayWithObjects:[NSString stringWithUTF8String:buf], [NSNumber numberWithUnsignedShort:p], nil]];
	}
	if (![endpoints count])
		return NO;
	if (secretOut)
		*secretOut = s;
	if (endpointsOut)
		*endpointsOut = endpoints;
	return YES;
}


#pragma mark Life

- (id)initHostingDocument:(SWDocument *)doc
{
	self = [super init];
	if (self)
	{
		isHost = YES;
		document = doc;
		state = SWShareStarting;
		secret = [SWShareConnection newSecret];
		guests = [[NSMutableArray alloc] init];
		inbox = [[NSMutableArray alloc] init];
		hostName = [[SWShareSession myName] copy];
		boardName = [[doc displayName] copy];
		nextPersonNumber = 1;
		sync = [[SWBoardSync alloc] initWithDocument:doc];
	}
	return self;
}


- (id)initJoiningInvite:(NSString *)invite whenJoined:(void (^)(SWShareSession *, NSData *))handler
{
	self = [super init];
	if (self)
	{
		NSData *s = nil;
		NSArray *endpoints = nil;
		if (![SWShareSession parseInvite:invite secret:&s endpoints:&endpoints])
		{
			[self release];
			return nil;
		}
		isHost = NO;
		state = SWShareStarting;
		secret = [s copy];
		inbox = [[NSMutableArray alloc] init];
		pending = [[NSMutableArray alloc] init];
		attempts = [[NSMutableArray alloc] init];
		joined = [handler copy];
		for (NSArray *pair in endpoints)
		{
			SWShareConnection *c = [[SWShareConnection alloc] initToHost:[pair objectAtIndex:0]
																	port:[[pair objectAtIndex:1] unsignedShortValue]
																  secret:secret];
			[c setDelegate:self];
			[attempts addObject:c];
			[c release];
		}
	}
	return self;
}


- (id)initOpeningCloudBoard:(NSDictionary *)board whenJoined:(void (^)(SWShareSession *, NSData *))handler
{
	self = [super init];
	if (self)
	{
		if (![[board objectForKey:@"id"] isKindOfClass:[NSString class]])
		{
			[self release];
			return nil;
		}
		isHost = NO;
		isCloud = YES;
		state = SWShareStarting;
		inbox = [[NSMutableArray alloc] init];
		pending = [[NSMutableArray alloc] init];
		attempts = [[NSMutableArray alloc] init];
		joined = [handler copy];
		boardName = [SWCleanName([board objectForKey:@"name"]) copy];
		link = [[SWCloudLink alloc] initWithBoard:board];
		[link setDelegate:self];
	}
	return self;
}


- (id)initSavingDocumentToCloud:(SWDocument *)doc
{
	self = [super init];
	if (self)
	{
		isHost = NO;
		isCloud = YES;
		document = doc;
		state = SWShareStarting;
		inbox = [[NSMutableArray alloc] init];
		pending = [[NSMutableArray alloc] init];
		attempts = [[NSMutableArray alloc] init];
		boardName = [[doc displayName] copy];
		sync = [[SWBoardSync alloc] initWithDocument:doc];
	}
	return self;
}


- (void)dealloc
{
	[tick invalidate];
#if !TARGET_OS_IPHONE
	if (eventMonitor)
		[NSEvent removeMonitor:eventMonitor];
#endif
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	for (SWShareConnection *c in guests)
		[c setDelegate:nil];
	for (SWShareConnection *c in attempts)
		[c setDelegate:nil];
	[link setDelegate:nil];
#if !TARGET_OS_IPHONE
	[door close];
	[door release];
#endif
	if (listener)
		nw_release(listener);
	[sync release];
	[problem release];
	[boardName release];
	[hostName release];
	[secret release];
	[mapper release];
	[guests release];
	[attempts release];
	[link release];
	[myID release];
	[pending release];
	[joined release];
	[people release];
	[inbox release];
	[cloudInvite release];
	[super dealloc];
}


- (void)changed
{
	[[NSNotificationCenter defaultCenter] postNotificationName:SWShareSessionDidChangeNotification object:self];
}


- (void)start
{
	if (isCloud)
	{
		if (document && !link)
		{
			// What's here now is the board's first snapshot; changes from now
			// on go out as ops once it's up
			NSData *archive = [document sharedBoardArchive];
			[sync takeBaseline];
			link = [[SWCloudLink alloc] initCreatingBoardNamed:boardName archive:archive];
			[link setDelegate:self];
		}
		[link start];
	}
	else if (isHost)
	{
		[sync takeBaseline];
		[self startListeningOnPort:sPreferredPort];
		[self beginTicking];
	}
	else
	{
		for (SWShareConnection *c in [[attempts copy] autorelease])
			[c start];
	}
	[self changed];
}


- (void)beginTicking
{
	if (tick)
		return;
	tick = [NSTimer timerWithTimeInterval:kSWTickInterval target:self selector:@selector(tick:) userInfo:nil repeats:YES];
	[[NSRunLoop currentRunLoop] addTimer:tick forMode:NSRunLoopCommonModes];

	// Anything that may have changed pixels: the end of a gesture, a key, an
	// undo step (menus and buttons included)
	NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
#if TARGET_OS_IPHONE
	// On iOS the canvas says when a touch ends
	[nc addObserver:self selector:@selector(undoActivity:) name:SWCanvasGestureDidEndNotification object:nil];
#else
	__block SWShareSession *me = self;	// the monitor is removed before we go
	eventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:
					NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp | NSEventMaskOtherMouseUp | NSEventMaskKeyDown
														 handler:^NSEvent *(NSEvent *event) {
		me->pixelsDirty = YES;
		return event;
	}];
#endif
	for (NSString *name in [NSArray arrayWithObjects:NSUndoManagerDidCloseUndoGroupNotification,
							NSUndoManagerDidUndoChangeNotification, NSUndoManagerDidRedoChangeNotification, nil])
		[nc addObserver:self selector:@selector(undoActivity:) name:name object:nil];
}


- (void)undoActivity:(NSNotification *)n
{
	pixelsDirty = YES;
}


- (void)stop
{
	if (state == SWShareEnded)
		return;
	[[self retain] autorelease];
	if (isCloud)
	{
		// The last changes go out (the link keeps sending after we've gone);
		// if there's nothing left to send, the board as it is becomes the
		// snapshot the next person starts from
		[self drainInbox];
		[self flushLocal];
		if (state == SWShareLive && ![pending count] && ![inbox count] && document && ![document isBusyForSharing])
			[link uploadSnapshot:[document sharedBoardArchive]];
	}
	else if (isHost)
	{
		[self flushLocal];
		[self broadcast:[NSDictionary dictionaryWithObject:@"end" forKey:@"t"] except:nil];
	}
	else
		[link sendMessage:[NSDictionary dictionaryWithObject:@"bye" forKey:@"t"]];
	[self endWithProblem:nil];
}


- (void)endWithProblem:(NSString *)reason
{
	if (state == SWShareEnded)
		return;
	[[self retain] autorelease];
	state = SWShareEnded;
	[problem release];
	problem = [reason copy];
	[tick invalidate];
	tick = nil;
#if !TARGET_OS_IPHONE
	if (eventMonitor)
	{
		[NSEvent removeMonitor:eventMonitor];
		eventMonitor = nil;
	}
#endif
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	for (SWShareConnection *c in guests)
	{
		[c setDelegate:nil];
		[c close];
	}
	[guests removeAllObjects];
	for (SWShareConnection *c in attempts)
	{
		[c setDelegate:nil];
		[c close];
	}
	[attempts removeAllObjects];
	[link setDelegate:nil];
	[link close];
	if (listener)
	{
		nw_listener_cancel(listener);
	}
#if !TARGET_OS_IPHONE
	[door close];
#endif
	[mapper stop];
	[inbox removeAllObjects];
	[self changed];
}


#pragma mark Hosting

- (void)startListeningOnPort:(uint16_t)aPort
{
#if !TARGET_OS_IPHONE
	// What others connect to is a plain socket on that port (SWFrontDoor says
	// why); the listener itself takes whatever port, and only the door reaches it
	uint16_t doorPort = aPort;
	aPort = 0;
#endif
	char portString[8];
	snprintf(portString, sizeof(portString), "%u", (unsigned)aPort);
	nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
															 NW_PARAMETERS_DEFAULT_CONFIGURATION);
	nw_parameters_set_reuse_local_address(params, true);
	nw_listener_t l = nw_listener_create_with_port(portString, params);
	nw_release(params);
	if (!l)
	{
		if (aPort != 0)
			[self startListeningOnPort:0];
		else
			[self endWithProblem:NSLocalizedString(@"Couldn't open the board to others on this Mac", nil)];
		return;
	}
	if (listener)
		nw_release(listener);
	listener = l;
	nw_listener_set_queue(l, dispatch_get_main_queue());
	nw_listener_set_new_connection_handler(l, ^(nw_connection_t incoming) {
		if (state == SWShareEnded || l != listener || [guests count] >= kSWMaxGuests)
		{
			nw_connection_cancel(incoming);
			return;
		}
		SWShareConnection *c = [[SWShareConnection alloc] initWithAcceptedConnection:incoming secret:secret];
		[c setDelegate:self];
		[guests addObject:c];
		[c start];
		[c release];
	});
	nw_listener_set_state_changed_handler(l, ^(nw_listener_state_t s, nw_error_t error) {
		if (l != listener)
		{
			if (s == nw_listener_state_cancelled)
				nw_listener_set_state_changed_handler(l, NULL);
			return;
		}
		if (s == nw_listener_state_ready)
		{
			port = nw_listener_get_port(l);
#if !TARGET_OS_IPHONE
			[door close];
			[door release];
			door = [[SWFrontDoor alloc] initOnPort:doorPort relayingToPort:port];
			if (door)
				port = [door port];
#endif
			state = SWShareLive;
			[self changed];
			if (!sSkipsPortMapping && !staysOnThisNetwork && !mapper)
			{
				mapping = YES;
				mapper = [[SWPortMapper alloc] initWithPort:port];
				[mapper startWithCompletion:^(SWPortMapper *m) {
					mapping = NO;
					[self changed];
				}];
			}
		}
		else if (s == nw_listener_state_failed)
		{
			// Our usual port is taken (another board?): any port will do
			if (aPort != 0 && state != SWShareEnded)
			{
				nw_listener_cancel(l);
				[self startListeningOnPort:0];
			}
			else
				[self endWithProblem:NSLocalizedString(@"The board stopped accepting people", nil)];
		}
		else if (s == nw_listener_state_cancelled)
			nw_listener_set_state_changed_handler(l, NULL);
	});
	nw_listener_start(l);
}


- (BOOL)isMappingPort
{
	return mapping;
}


- (NSString *)inviteLink
{
	if (!isHost || state != SWShareLive || !port)
		return nil;
	NSMutableArray *pairs = [NSMutableArray array];
	NSNumber *p = [NSNumber numberWithUnsignedShort:port];
	NSArray *local = sInvitesStayHere ? [NSArray array] : [SWPortMapper localAddresses];
	// Same network first (fast, and works when the router won't loop back)
	for (NSString *a in local)
		if ([a rangeOfString:@":"].location == NSNotFound && [pairs count] < 3)
			[pairs addObject:[NSArray arrayWithObjects:a, p, nil]];
	if ([mapper method] && [mapper publicAddress] && ![SWPortMapper isPrivateIPv4:[mapper publicAddress]])
		[pairs addObject:[NSArray arrayWithObjects:[mapper publicAddress],
						  [NSNumber numberWithUnsignedShort:[mapper externalPort]], nil]];
	NSUInteger v6 = 0;
	for (NSString *a in local)
		if ([a rangeOfString:@":"].location != NSNotFound && v6++ < 1)
			[pairs addObject:[NSArray arrayWithObjects:a, p, nil]];
	if (![pairs count])
		[pairs addObject:[NSArray arrayWithObjects:@"127.0.0.1", p, nil]];
	return [SWShareSession inviteForSecret:secret endpoints:pairs];
}


- (NSString *)reachability
{
	if (!isHost)
		return nil;
	if (mapping)
		return NSLocalizedString(@"Asking your router to let friends in…", nil);
	if ([mapper method] && [mapper publicAddress] && ![SWPortMapper isPrivateIPv4:[mapper publicAddress]])
		return NSLocalizedString(@"Anyone with the link can join, from anywhere", nil);
	if ([mapper problem])
		return [mapper problem];
	return NSLocalizedString(@"Anyone with the link on this network can join", nil);
}


- (NSArray *)peopleForGuest:(SWShareConnection *)guest
{
	NSMutableArray *list = [NSMutableArray array];
	[list addObject:[NSDictionary dictionaryWithObjectsAndKeys:@"host", @"id", hostName, @"name",
					 [NSNumber numberWithBool:YES], @"host", [NSNumber numberWithBool:(guest == nil)], @"you", nil]];
	for (SWShareConnection *c in guests)
	{
		NSDictionary *person = [c userInfo];
		if (!person)
			continue;
		[list addObject:[NSDictionary dictionaryWithObjectsAndKeys:[person objectForKey:@"id"], @"id",
						 [person objectForKey:@"name"], @"name", [NSNumber numberWithBool:(c == guest)], @"you", nil]];
	}
	return list;
}


- (NSArray *)people
{
	if (isHost)
		return [self peopleForGuest:nil];
	return people ? people : [NSArray array];
}


#pragma mark Cloud

- (NSString *)cloudBoardID
{
	return isCloud ? [link boardID] : nil;
}


- (BOOL)isOffline
{
	return isCloud && [link isOffline];
}


- (BOOL)hasUnsentChanges
{
	return [pending count] > 0;
}


- (void)cloudLinkDidChange:(SWCloudLink *)l
{
	if (l == link)
		[self changed];
}


- (NSString *)cloudInviteLink
{
	if (!isCloud || state != SWShareLive || ![link boardID])
		return nil;
	if (!cloudInvite && !fetchingInvite)
	{
		fetchingInvite = YES;
		[self retain];
		[[SWAccount shared] sendJSON:@"POST" path:[NSString stringWithFormat:@"/api/boards/%@/invite", [link boardID]] body:nil
						  completion:^(NSInteger status, id json, NSString *why) {
			fetchingInvite = NO;
			NSString *l = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"link"] : nil;
			if (status == 200 && [l isKindOfClass:[NSString class]])
			{
				[cloudInvite release];
				cloudInvite = [l copy];
				[self changed];
			}
			[self release];
		}];
	}
	return cloudInvite;
}


// Every so often, when nothing is on its way in or out, the board as it is
// goes up whole, so whoever opens it next doesn't replay every change
- (void)maybeUploadSnapshot
{
	SWCloudLink *l = link;
	if ([l isUploading] || [l lastSeq] < [l snapshotSeq] + kSWSnapshotEvery || [pending count] || [inbox count])
		return;
	[l uploadSnapshot:[document sharedBoardArchive]];
}


- (void)sendPeople
{
	for (SWShareConnection *c in guests)
		if ([c userInfo])
			[c sendMessage:[NSDictionary dictionaryWithObjectsAndKeys:@"people", @"t", [self peopleForGuest:c], @"list", nil]];
	[self changed];
}


- (void)broadcast:(NSDictionary *)message except:(SWShareConnection *)skip
{
	for (SWShareConnection *c in guests)
		if (c != skip && [c userInfo])
			[c sendMessage:message];
}


#pragma mark Joining

- (void)attachDocument:(SWDocument *)doc
{
	document = doc;
	[sync release];
	sync = [[SWBoardSync alloc] initWithDocument:doc];
	[sync takeBaseline];
	[self beginTicking];
	[self changed];
}


#pragma mark Keeping in step

- (void)tick:(NSTimer *)timer
{
	if (state != SWShareLive || !document)
		return;
	[self drainInbox];
	if (![document isBusyForSharing])
	{
		[self flushLocal];
		if (isCloud)
			[self maybeUploadSnapshot];
	}
}


// Sends whatever changed here (a guest also keeps it until the host confirms)
- (void)flushLocal
{
	if (state != SWShareLive || !document || !sync)
		return;
	CFTimeInterval now = CFAbsoluteTimeGetCurrent();
	BOOL pixels = pixelsDirty || now - lastPixelCheck > kSWSafetyCheck;
	if (pixels)
	{
		pixelsDirty = NO;
		lastPixelCheck = now;
	}
	NSArray *ops = [sync collectLocalChangesComparingPixels:pixels];
	if (![ops count])
		return;
	lastSend = now;
	if (isHost)
		[self broadcast:[NSDictionary dictionaryWithObjectsAndKeys:@"ops", @"t", ops, @"ops", @"host", @"from", nil] except:nil];
	else
	{
		// The server takes a few MB at a time; a host takes anything
		NSArray *batches = isCloud ? [SWCloudLink batchesForOps:ops] : [NSArray arrayWithObject:ops];
		for (NSArray *batch in batches)
		{
			NSNumber *n = [NSNumber numberWithInteger:++nextBatch];
			[pending addObject:[NSDictionary dictionaryWithObjectsAndKeys:n, @"n", batch, @"ops", nil]];
			[link sendMessage:[NSDictionary dictionaryWithObjectsAndKeys:@"ops", @"t", n, @"n", batch, @"ops", nil]];
		}
	}
}


// Messages that change the board wait while someone is mid-stroke here, and
// are always handled in the order they came
- (void)drainInbox
{
	while ([inbox count] && state == SWShareLive && document && ![document isBusyForSharing])
	{
		NSArray *item = [[[inbox objectAtIndex:0] retain] autorelease];
		[inbox removeObjectAtIndex:0];
		SWShareConnection *from = [item objectAtIndex:1];
		if (from != (id)[NSNull null] && ![from isOpen])
			continue;
		[self handleMessage:[item objectAtIndex:0] from:(from == (id)[NSNull null] ? nil : from)];
	}
}


- (void)handleMessage:(NSDictionary *)message from:(SWShareConnection *)c
{
	NSString *t = [message objectForKey:@"t"];
	if (isHost)
	{
		if ([t isEqualToString:@"ops"])
		{
			NSArray *ops = [message objectForKey:@"ops"];
			NSNumber *n = [message objectForKey:@"n"];
			if (![ops isKindOfClass:[NSArray class]] || ![n isKindOfClass:[NSNumber class]])
				return;
			// Ours first: they happened before theirs got here
			[self flushLocal];
			[sync applyOps:ops];
			// The board changed without anyone here touching it: it has
			// something to save all the same
			changesFromOthers++;
#if !TARGET_OS_IPHONE
			[document updateChangeCount:NSChangeDone];
#endif
			NSString *who = [[c userInfo] objectForKey:@"id"];
			[self broadcast:[NSDictionary dictionaryWithObjectsAndKeys:@"ops", @"t", ops, @"ops", (who ? who : @""), @"from", nil] except:c];
			[c sendMessage:[NSDictionary dictionaryWithObjectsAndKeys:@"ack", @"t", n, @"n", nil]];
		}
		return;
	}

	if ([t isEqualToString:@"ops"])
	{
		NSArray *ops = [message objectForKey:@"ops"];
		if (![ops isKindOfClass:[NSArray class]])
			return;
		// Send ours (they reach the host after these), take theirs, then put
		// ours back over them: the order the host will have
		[self flushLocal];
		[sync applyOps:ops];
		for (NSDictionary *batch in pending)
			[sync reapplyOwnOps:[batch objectForKey:@"ops"]];
	}
	else if ([t isEqualToString:@"ack"])
	{
		NSNumber *n = [message objectForKey:@"n"];
		if (![n isKindOfClass:[NSNumber class]])
			return;
		while ([pending count] && [[[pending objectAtIndex:0] objectForKey:@"n"] integerValue] <= [n integerValue])
			[pending removeObjectAtIndex:0];
	}
}


#pragma mark Connections

- (void)shareConnectionDidOpen:(SWShareConnection *)c
{
	if (isHost)
		return;	// a guest says hello next

	if (isCloud)
	{
		// Our document is up as a new board
		if (c == link && document && state == SWShareStarting)
		{
			state = SWShareLive;
			[self beginTicking];
			[self changed];
		}
		return;
	}

	if (link)
	{
		[c close];
		return;
	}
	// The first address to answer wins; the others stop trying
	link = [c retain];
	for (SWShareConnection *other in attempts)
		if (other != c)
		{
			[other setDelegate:nil];
			[other close];
		}
	[attempts removeAllObjects];
	[link sendMessage:[NSDictionary dictionaryWithObjectsAndKeys:@"hello", @"t", [SWShareSession myName], @"name",
					   [NSNumber numberWithInteger:1], @"v", nil]];
}


- (void)shareConnection:(SWShareConnection *)c didReceiveMessage:(NSDictionary *)message
{
	if (state == SWShareEnded)
		return;
	NSString *t = [message objectForKey:@"t"];

	if (isHost)
	{
		if ([t isEqualToString:@"hello"])
		{
			if ([c userInfo])
				return;
			// Everything up to now goes to the others first; then the newcomer
			// gets the board as it is
			[self flushLocal];
			NSString *pid = [NSString stringWithFormat:@"p%ld", (long)nextPersonNumber++];
			[c setUserInfo:[NSDictionary dictionaryWithObjectsAndKeys:pid, @"id", SWCleanName([message objectForKey:@"name"]), @"name", nil]];
			NSData *board = [document sharedBoardArchive];
			if (!board)
			{
				[c close];
				[guests removeObject:c];
				return;
			}
			[c sendMessage:[NSDictionary dictionaryWithObjectsAndKeys:@"welcome", @"t", board, @"board", pid, @"you",
							[document displayName], @"name", hostName, @"host", [self peopleForGuest:c], @"people", nil]];
			[self sendPeople];
			[document showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ joined", nil), [[c userInfo] objectForKey:@"name"]]];
		}
		else if ([t isEqualToString:@"bye"])
		{
			[self shareConnection:c didCloseWithReason:nil];
		}
		else if ([c userInfo])
		{
			[inbox addObject:[NSArray arrayWithObjects:message, c, nil]];
			[self drainInbox];
		}
		return;
	}

	// Guest
	if ([t isEqualToString:@"welcome"])
	{
		if (state != SWShareStarting)
			return;
		NSData *board = [message objectForKey:@"board"];
		if (![board isKindOfClass:[NSData class]])
		{
			[self endWithProblem:NSLocalizedString(@"The board sent something broken", nil)];
			return;
		}
		[myID release];
		myID = [SWCleanName([message objectForKey:@"you"]) copy];
		[boardName release];
		boardName = [SWCleanName([message objectForKey:@"name"]) copy];
		[hostName release];
		hostName = isCloud ? nil : [SWCleanName([message objectForKey:@"host"]) copy];
		if ([[message objectForKey:@"people"] isKindOfClass:[NSArray class]])
			people = [[message objectForKey:@"people"] retain];
		state = SWShareLive;
		void (^handler)(SWShareSession *, NSData *) = [joined autorelease];
		joined = nil;
		[[self retain] autorelease];
		if (handler)
			handler(self, board);
		[self changed];
	}
	else if ([t isEqualToString:@"people"])
	{
		NSArray *list = [message objectForKey:@"list"];
		if ([list isKindOfClass:[NSArray class]])
		{
			NSMutableSet *before = [NSMutableSet set];
			for (NSDictionary *p in people)
				if ([p isKindOfClass:[NSDictionary class]] && [p objectForKey:@"id"])
					[before addObject:[p objectForKey:@"id"]];
			for (NSDictionary *p in list)
				if ([p isKindOfClass:[NSDictionary class]] && [p objectForKey:@"id"] && ![before containsObject:[p objectForKey:@"id"]]
					&& ![[p objectForKey:@"you"] boolValue] && [before count])
					[document showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ joined", nil), SWCleanName([p objectForKey:@"name"])]];
			[people release];
			people = [list retain];
			[self changed];
		}
	}
	else if ([t isEqualToString:@"end"])
	{
		[self endWithProblem:[NSString stringWithFormat:NSLocalizedString(@"%@ stopped sharing. This copy is yours to keep.", nil), hostName]];
	}
	else
	{
		[inbox addObject:[NSArray arrayWithObjects:message, c, nil]];
		[self drainInbox];
	}
}


- (void)shareConnection:(SWShareConnection *)c didCloseWithReason:(NSString *)reason
{
	if (state == SWShareEnded)
		return;
	[[c retain] autorelease];
	if (isHost)
	{
		NSString *name = [[c userInfo] objectForKey:@"name"];
		[c setDelegate:nil];
		[c close];
		[guests removeObject:c];
		if (name)
		{
			[self sendPeople];
			[document showToast:[NSString stringWithFormat:NSLocalizedString(@"%@ left", nil), name]];
		}
		return;
	}

	if (c == link && isCloud)
	{
		[self endWithProblem:reason];
		return;
	}
	if (c == link)
	{
		[self endWithProblem:hostName
			? [NSString stringWithFormat:NSLocalizedString(@"Lost the connection to %@'s board. This copy is yours to keep.", nil), hostName]
			: NSLocalizedString(@"Lost the connection to the board", nil)];
		return;
	}
	[attempts removeObject:c];
	if (![attempts count] && !link)
		[self endWithProblem:reason ? reason : NSLocalizedString(@"Couldn't reach the board", nil)];
}

@end
