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


#import "SWMacLink.h"
#import "SWDocument.h"
#import "SWShareSession.h"
#import "SWLayer.h"
#import "SWObject.h"
#import "SWImageDataSource.h"
#if !TARGET_OS_IPHONE
#import "SWPortMapper.h"
#endif
#import <CommonCrypto/CommonCrypto.h>
#import <Security/Security.h>

#define kSWLinkServiceType		"_compartment._tcp"
#define kSWLinkKeychainService	@"dev.justin06lee.compartmentalize.link"
#define kSWLinkSecretLength		16
#define kSWLinkMaxBoards		400
#define kSWLinkMaxPhones		8
#define kSWLinkMaxHosts			8
#define kSWLinkPictureSide		480.0
#define kSWLinkMaxName			60

NSString * const SWLinkedMacsDidChangeNotification = @"SWLinkedMacsDidChange";

static BOOL sKeepsNothing = NO;
static NSMutableDictionary *sKeptInMemory = nil;


static NSString *SWLinkBase64URL(NSData *d)
{
	NSString *s = [d base64EncodedStringWithOptions:0];
	s = [s stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
	s = [s stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
	return [s stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

static NSData *SWLinkFromBase64URL(NSString *s)
{
	s = [s stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
	s = [s stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
	while ([s length] % 4)
		s = [s stringByAppendingString:@"="];
	return [[[NSData alloc] initWithBase64EncodedString:s options:0] autorelease];
}

static NSString *SWLinkCleanName(id name, NSString *fallback)
{
	if (![name isKindOfClass:[NSString class]])
		return fallback;
	NSString *s = [(NSString *)name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	s = [[s componentsSeparatedByCharactersInSet:[NSCharacterSet controlCharacterSet]] componentsJoinedByString:@""];
	if ([s length] > kSWLinkMaxName)
		s = [s substringToIndex:kSWLinkMaxName];
	return [s length] ? s : fallback;
}

static NSString *SWLinkHex(NSData *d)
{
	NSMutableString *s = [NSMutableString string];
	const unsigned char *p = [d bytes];
	for (NSUInteger i = 0; i < [d length]; i++)
		[s appendFormat:@"%02x", p[i]];
	return s;
}

static NSData *SWLinkSHA256(NSData *d)
{
	unsigned char out[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256([d bytes], (CC_LONG)[d length], out);
	return [NSData dataWithBytes:out length:sizeof(out)];
}

static NSString *SWLinkDeviceName(void)
{
#if TARGET_OS_IPHONE
	NSString *n = [[UIDevice currentDevice] name];
	return [n length] ? n : @"iPhone";
#else
	NSString *n = [[NSHost currentHost] localizedName];
	return [n length] ? n : @"Mac";
#endif
}


@implementation SWMacLink

+ (NSString *)linkForSecret:(NSData *)secret name:(NSString *)name
{
	return [self linkForSecret:secret name:name hosts:nil port:0];
}


// An address the link may carry: digits, dots, hex and colons, nothing else
static BOOL SWLinkIsAddress(NSString *host)
{
	static NSCharacterSet *bad = nil;
	if (!bad)
		bad = [[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF.:"] invertedSet] retain];
	return [host isKindOfClass:[NSString class]] && [host length] >= 2 && [host length] <= 45
		&& [host rangeOfCharacterFromSet:bad].location == NSNotFound;
}


static NSArray *SWLinkCleanHosts(id hosts)
{
	NSMutableArray *good = [NSMutableArray array];
	if ([hosts isKindOfClass:[NSArray class]])
		for (NSString *h in hosts)
			if (SWLinkIsAddress(h) && ![good containsObject:h] && [good count] < kSWLinkMaxHosts)
				[good addObject:h];
	return good;
}


+ (NSString *)linkForSecret:(NSData *)secret name:(NSString *)name hosts:(NSArray *)hosts port:(uint16_t)port
{
	NSString *n = [SWLinkCleanName(name, @"Mac") stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]];
	NSMutableString *link = [NSMutableString stringWithFormat:@"compartment://mac/%@?name=%@", SWLinkBase64URL(secret), n];
	hosts = SWLinkCleanHosts(hosts);
	if (port && [hosts count])
		[link appendFormat:@"&port=%u&at=%@", (unsigned)port, [hosts componentsJoinedByString:@","]];
	return link;
}


+ (BOOL)parseLink:(NSString *)text secret:(NSData **)secretOut name:(NSString **)nameOut
{
	return [self parseLink:text secret:secretOut name:nameOut hosts:NULL port:NULL];
}


+ (BOOL)parseLink:(NSString *)text secret:(NSData **)secretOut name:(NSString **)nameOut hosts:(NSArray **)hostsOut port:(uint16_t *)portOut
{
	if (![text isKindOfClass:[NSString class]])
		return NO;
	NSRange r = [text rangeOfString:@"compartment://mac/" options:NSCaseInsensitiveSearch];
	if (r.location == NSNotFound)
		return NO;
	NSString *rest = [text substringFromIndex:NSMaxRange(r)];
	NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:
						  @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"];
	NSUInteger end = 0;
	while (end < [rest length] && [ok characterIsMember:[rest characterAtIndex:end]])
		end++;
	NSData *secret = SWLinkFromBase64URL([rest substringToIndex:end]);
	if ([secret length] != kSWLinkSecretLength)
		return NO;
	NSString *name = nil;
	NSArray *hosts = [NSArray array];
	int port = 0;
	rest = [rest substringFromIndex:end];
	if ([rest hasPrefix:@"?"])
	{
		// name=…&port=…&at=…, up to whatever follows the link in the text
		rest = [rest substringFromIndex:1];
		NSRange e = [rest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"# \n\t\r"]];
		if (e.location != NSNotFound)
			rest = [rest substringToIndex:e.location];
		for (NSString *part in [rest componentsSeparatedByString:@"&"])
		{
			NSRange eq = [part rangeOfString:@"="];
			if (eq.location == NSNotFound)
				continue;
			NSString *key = [part substringToIndex:eq.location], *value = [part substringFromIndex:NSMaxRange(eq)];
			if ([key isEqualToString:@"name"])
				name = [value stringByRemovingPercentEncoding];
			else if ([key isEqualToString:@"port"])
				port = [value intValue];
			else if ([key isEqualToString:@"at"])
				hosts = SWLinkCleanHosts([value componentsSeparatedByString:@","]);
		}
	}
	if (port < 1 || port > 65535 || ![hosts count])
	{
		port = 0;
		hosts = [NSArray array];
	}
	if (secretOut)
		*secretOut = secret;
	if (nameOut)
		*nameOut = SWLinkCleanName(name, @"Mac");
	if (hostsOut)
		*hostsOut = hosts;
	if (portOut)
		*portOut = (uint16_t)port;
	return YES;
}


// Where the Mac listens: the same port every launch (so an address in a link
// keeps working), and a different one for each code
+ (uint16_t)portForSecret:(NSData *)secret
{
	NSMutableData *d = [NSMutableData dataWithData:[@"compartmentalize mac port" dataUsingEncoding:NSUTF8StringEncoding]];
	[d appendData:secret];
	const unsigned char *b = [SWLinkSHA256(d) bytes];
	return (uint16_t)(49152 + (((unsigned)b[0] << 8 | b[1]) % 16000));
}


+ (NSString *)serviceNameForSecret:(NSData *)secret
{
	NSMutableData *d = [NSMutableData dataWithData:[@"compartmentalize mac link" dataUsingEncoding:NSUTF8StringEncoding]];
	[d appendData:secret];
	return SWLinkHex([SWLinkSHA256(d) subdataWithRange:NSMakeRange(0, 8)]);
}


+ (void)setKeepsNothing:(BOOL)flag
{
	sKeepsNothing = flag;
}


+ (NSDictionary *)keychainQueryFor:(NSString *)what
{
	return [NSDictionary dictionaryWithObjectsAndKeys:(id)kSecClassGenericPassword, (id)kSecClass,
			kSWLinkKeychainService, (id)kSecAttrService, what, (id)kSecAttrAccount, nil];
}


+ (NSData *)storedDataFor:(NSString *)what
{
	if (sKeepsNothing)
		return [sKeptInMemory objectForKey:what];
	NSMutableDictionary *q = [[[self keychainQueryFor:what] mutableCopy] autorelease];
	[q setObject:(id)kCFBooleanTrue forKey:(id)kSecReturnData];
	[q setObject:(id)kSecMatchLimitOne forKey:(id)kSecMatchLimit];
	CFTypeRef result = NULL;
	if (SecItemCopyMatching((CFDictionaryRef)q, &result) != errSecSuccess || !result)
		return nil;
	NSData *d = [NSData dataWithData:(NSData *)result];
	CFRelease(result);
	return [d length] ? d : nil;
}


+ (void)storeData:(NSData *)data for:(NSString *)what
{
	if (sKeepsNothing)
	{
		if (!sKeptInMemory)
			sKeptInMemory = [[NSMutableDictionary alloc] init];
		if (data)
			[sKeptInMemory setObject:data forKey:what];
		else
			[sKeptInMemory removeObjectForKey:what];
		return;
	}
	SecItemDelete((CFDictionaryRef)[self keychainQueryFor:what]);
	if (!data)
		return;
	NSMutableDictionary *add = [[[self keychainQueryFor:what] mutableCopy] autorelease];
	[add setObject:data forKey:(id)kSecValueData];
	[add setObject:@"Compartmentalize link" forKey:(id)kSecAttrLabel];
	[add setObject:(id)kSecAttrAccessibleAfterFirstUnlock forKey:(id)kSecAttrAccessible];
	SecItemAdd((CFDictionaryRef)add, NULL);
}

@end



#if !TARGET_OS_IPHONE
#pragma mark - The Mac's side

NSString * const SWLinkHostDidChangeNotification = @"SWLinkHostDidChange";

static NSTimeInterval sLingerTime = 20.0;
static BOOL sStaysQuiet = NO;

// A board's top canvas as the phone's list shows it: what's drawn and the
// objects on it, widened to 4:3, no bigger than it needs to be
static NSData *SWLinkPictureOfCanvas(SWLayer *canvas)
{
	if (!canvas)
		return nil;
	SWImageDataSource *ds = [canvas dataSource];
	NSRect content = [ds contentBounds];
	NSPoint o = [ds origin];
	if (!NSIsEmptyRect(content))
		content = NSOffsetRect(content, o.x, o.y);
	for (SWObjectInstance *i in [canvas instances])
	{
		NSRect r = [canvas worldRectOfInstance:i];
		if (!NSIsEmptyRect(r))
			content = NSIsEmptyRect(content) ? r : NSUnionRect(content, r);
	}
	if (NSIsEmptyRect(content))
		return nil;
	content = NSIntegralRect(NSInsetRect(content, -16, -16));
	CGFloat aspect = 4.0 / 3.0;
	if (NSWidth(content) / NSHeight(content) < aspect)
		content = NSInsetRect(content, -(NSHeight(content) * aspect - NSWidth(content)) / 2, 0);
	else
		content = NSInsetRect(content, 0, -(NSWidth(content) / aspect - NSHeight(content)) / 2);
	content = NSIntegralRect(content);
	CGFloat k = MIN(1, kSWLinkPictureSide / MAX(NSWidth(content), NSHeight(content)));
	size_t w = (size_t)MAX(1, round(NSWidth(content) * k)), h = (size_t)MAX(1, round(NSHeight(content) * k));

	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
	CGColorSpaceRelease(space);
	if (!ctx)
		return nil;
	// The canvas's world runs down the screen
	CGContextTranslateCTM(ctx, 0, h);
	CGContextScaleCTM(ctx, 1, -1);
	CGContextScaleCTM(ctx, w / NSWidth(content), h / NSHeight(content));
	CGContextTranslateCTM(ctx, -NSMinX(content), -NSMinY(content));
	CGContextSetInterpolationQuality(ctx, k >= 1 ? kCGInterpolationNone : kCGInterpolationMedium);
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES]];
	[canvas drawInContext:ctx worldRect:content includeBuffer:NO highlighting:nil];
	[NSGraphicsContext restoreGraphicsState];
	CGImageRef image = CGBitmapContextCreateImage(ctx);
	CGContextRelease(ctx);
	if (!image)
		return nil;
	NSBitmapImageRep *rep = [[[NSBitmapImageRep alloc] initWithCGImage:image] autorelease];
	CGImageRelease(image);
	return [rep representationUsingType:NSBitmapImageFileTypePNG properties:[NSDictionary dictionary]];
}


@interface SWLinkHost ()
- (void)listen;
- (void)stopListening;
- (void)changed;
- (void)listSoon;
- (NSArray *)boardsNow;
- (void)send:(NSDictionary *)message to:(SWShareConnection *)phone;
- (void)nextPicture;
- (void)openBoard:(NSString *)path for:(SWShareConnection *)phone;
- (void)answerOpen:(NSMutableDictionary *)entry;
- (void)tick:(NSTimer *)timer;
- (void)putAway:(NSMutableDictionary *)entry;
@end

@implementation SWLinkHost

+ (SWLinkHost *)shared
{
	static SWLinkHost *host = nil;
	if (!host)
		host = [[SWLinkHost alloc] init];
	return host;
}


+ (void)setLingerTime:(NSTimeInterval)seconds
{
	sLingerTime = seconds;
}


+ (void)setStaysQuiet:(BOOL)flag
{
	sStaysQuiet = flag;
}


- (id)init
{
	if ((self = [super init]))
	{
		phones = [[NSMutableArray alloc] init];
		pictures = [[NSMutableDictionary alloc] init];
		pictureQueue = [[NSMutableArray alloc] init];
		opened = [[NSMutableArray alloc] init];
		secret = [[SWMacLink storedDataFor:@"mac"] copy];
		if ([secret length] != kSWLinkSecretLength)
		{
			[secret release];
			secret = nil;
		}
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionChanged:)
													 name:SWShareSessionDidChangeNotification object:nil];
	}
	return self;
}


- (void)changed
{
	[[NSNotificationCenter defaultCenter] postNotificationName:SWLinkHostDidChangeNotification object:self];
}


- (BOOL)isOn
{
	return secret != nil;
}


- (uint16_t)port
{
	return port;
}


- (NSString *)link
{
	// With where this Mac is, so a phone on another network that still reaches it (a VPN) finds it too
	return secret ? [SWMacLink linkForSecret:secret name:SWLinkDeviceName() hosts:[self addresses] port:port] : nil;
}


- (NSArray *)addresses
{
	return sStaysQuiet ? [NSArray arrayWithObject:@"127.0.0.1"] : SWLinkCleanHosts([SWPortMapper localAddresses]);
}


- (NSArray *)phoneNames
{
	NSMutableArray *names = [NSMutableArray array];
	for (SWShareConnection *c in phones)
		if ([[c userInfo] isKindOfClass:[NSString class]])
			[names addObject:[c userInfo]];
	return names;
}


- (void)turnOn
{
	if (!secret)
	{
		secret = [SWShareConnection newSecret];
		[SWMacLink storeData:secret for:@"mac"];
	}
	[self startIfOn];
}


- (void)startIfOn
{
	if (secret && !listener)
		[self listen];
}


- (void)forgetPhones
{
	[self stopListening];
	for (SWShareConnection *c in [[phones copy] autorelease])
	{
		[c setDelegate:nil];
		[c close];
	}
	[phones removeAllObjects];
	[pictureQueue removeAllObjects];
	[secret release];
	secret = [SWShareConnection newSecret];
	[SWMacLink storeData:secret for:@"mac"];
	anyPort = NO;
	[self listen];
	[self changed];
}


#pragma mark Being found

- (void)listen
{
	nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
															 NW_PARAMETERS_DEFAULT_CONFIGURATION);
	// The port the code stands for, unless something else has it
	char wanted[8];
	snprintf(wanted, sizeof(wanted), "%u", (unsigned)[SWMacLink portForSecret:secret]);
	nw_listener_t l = anyPort ? nw_listener_create(params) : nw_listener_create_with_port(wanted, params);
	nw_release(params);
	if (!l)
		return;
	nw_advertise_descriptor_t ad = sStaysQuiet ? NULL : nw_advertise_descriptor_create_bonjour_service(
		[[SWMacLink serviceNameForSecret:secret] UTF8String], kSWLinkServiceType, NULL);
	if (ad)
	{
		nw_listener_set_advertise_descriptor(l, ad);
		nw_release(ad);
	}
	listener = l;
	NSData *mine = [[secret retain] autorelease];
	nw_listener_set_queue(l, dispatch_get_main_queue());
	nw_listener_set_new_connection_handler(l, ^(nw_connection_t incoming) {
		if (l != listener || [phones count] >= kSWLinkMaxPhones)
		{
			nw_connection_cancel(incoming);
			return;
		}
		SWShareConnection *c = [[SWShareConnection alloc] initWithAcceptedConnection:incoming secret:mine];
		[c setDelegate:self];
		[phones addObject:c];
		[c start];
		[c release];
	});
	nw_listener_set_state_changed_handler(l, ^(nw_listener_state_t s, nw_error_t error) {
		if (s == nw_listener_state_cancelled)
		{
			nw_listener_set_state_changed_handler(l, NULL);
			nw_release(l);
			return;
		}
		if (l != listener)
			return;
		if (s == nw_listener_state_ready)
		{
			port = nw_listener_get_port(l);
			[self changed];
		}
		else if (s == nw_listener_state_failed)
		{
			[self stopListening];
			if (!anyPort && error && nw_error_get_error_domain(error) == nw_error_domain_posix && nw_error_get_error_code(error) == EADDRINUSE)
			{
				// Its own port is taken: any port, and the code says which
				anyPort = YES;
				[self startIfOn];
				return;
			}
			// The network went away under it: try again in a while
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
				[self startIfOn];
			});
		}
	});
	nw_listener_start(l);

	// Every board on this Mac, as Spotlight knows them, and as they change
	if (!query && !testBoards)
	{
		query = [[NSMetadataQuery alloc] init];
		[query setPredicate:[NSPredicate predicateWithFormat:@"kMDItemFSName LIKE[c] '*.compartment'"]];
		[query setSearchScopes:[NSArray arrayWithObject:NSMetadataQueryUserHomeScope]];
		NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
		[nc addObserver:self selector:@selector(listSoon) name:NSMetadataQueryDidFinishGatheringNotification object:query];
		[nc addObserver:self selector:@selector(listSoon) name:NSMetadataQueryDidUpdateNotification object:query];
		[query startQuery];
	}
}


- (void)stopListening
{
	if (listener)
	{
		nw_listener_t l = listener;
		listener = NULL;
		port = 0;
		nw_listener_cancel(l);	// released when it says it's cancelled
	}
}


#pragma mark The boards

- (void)setTestBoards:(NSArray *)urls
{
	[testBoards release];
	testBoards = [urls copy];
	[self listSoon];
}


// Not a board anyone made: caches, the bin, packages' insides
static BOOL SWLinkIsOutOfSight(NSString *path)
{
	for (NSString *part in [path pathComponents])
		if ([part hasPrefix:@"."] || [part isEqualToString:@"Library"] || [part isEqualToString:@"node_modules"])
			return YES;
	return NO;
}


- (NSArray *)boardsNow
{
	NSMutableOrderedSet *paths = [NSMutableOrderedSet orderedSet];
	if (testBoards)
	{
		for (NSURL *u in testBoards)
			[paths addObject:[u path]];
	}
	else
	{
		NSString *home = NSHomeDirectory();
		[query disableUpdates];
		for (NSMetadataItem *item in [query results])
		{
			NSString *path = [item valueForAttribute:NSMetadataItemPathKey];
			if ([path isKindOfClass:[NSString class]] && [path hasPrefix:home]
				&& !SWLinkIsOutOfSight([path substringFromIndex:[home length]]))
				[paths addObject:path];
		}
		[query enableUpdates];
		// And what Spotlight may not have caught up with: what's open, what was open lately
		NSDocumentController *dc = [NSDocumentController sharedDocumentController];
		for (NSDocument *d in [dc documents])
			if ([[d fileURL] isFileURL] && [[[[d fileURL] pathExtension] lowercaseString] isEqualToString:@"compartment"])
				[paths addObject:[[d fileURL] path]];
		for (NSURL *u in [dc recentDocumentURLs])
			if ([u isFileURL] && [[[u pathExtension] lowercaseString] isEqualToString:@"compartment"])
				[paths addObject:[u path]];
	}

	NSMutableArray *list = [NSMutableArray array];
	NSFileManager *fm = [NSFileManager defaultManager];
	for (NSString *path in paths)
	{
		NSDictionary *attrs = [fm attributesOfItemAtPath:path error:NULL];
		if (!attrs || ![[attrs fileType] isEqualToString:NSFileTypeRegular])
			continue;
		NSString *folder = [[path stringByDeletingLastPathComponent] lastPathComponent];
		[list addObject:[NSDictionary dictionaryWithObjectsAndKeys:path, @"id",
						 [[path lastPathComponent] stringByDeletingPathExtension], @"name",
						 folder ? folder : @"", @"where",
						 [attrs fileModificationDate] ? [attrs fileModificationDate] : [NSDate distantPast], @"modified",
						 [NSNumber numberWithUnsignedLongLong:[attrs fileSize]], @"size", nil]];
	}
	[list sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
		return [[b objectForKey:@"modified"] compare:[a objectForKey:@"modified"]];
	}];
	if ([list count] > kSWLinkMaxBoards)
		[list removeObjectsInRange:NSMakeRange(kSWLinkMaxBoards, [list count] - kSWLinkMaxBoards)];
	return list;
}


// Tells every phone what's here now, a moment after the last change (files change in bursts)
- (void)listSoon
{
	if (listPending)
		return;
	listPending = YES;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		listPending = NO;
		NSArray *now = [self boardsNow];
		if ([now isEqualToArray:boards])
			return;
		[boards release];
		boards = [now copy];
		for (SWShareConnection *c in phones)
			if ([c userInfo])
				[self send:[NSDictionary dictionaryWithObjectsAndKeys:@"boards", @"t", boards, @"boards", nil] to:c];
	});
}


- (BOOL)knows:(NSString *)path
{
	for (NSDictionary *b in boards)
		if ([[b objectForKey:@"id"] isEqualToString:path])
			return YES;
	return NO;
}


- (void)send:(NSDictionary *)message to:(SWShareConnection *)phone
{
	if ([phone isOpen])
		[phone sendMessage:message];
}


#pragma mark Phones

- (void)shareConnectionDidOpen:(SWShareConnection *)c
{
}


- (void)shareConnection:(SWShareConnection *)c didReceiveMessage:(NSDictionary *)message
{
	NSString *t = [message objectForKey:@"t"];
	if (![t isKindOfClass:[NSString class]])
		return;
	if ([t isEqualToString:@"hello"])
	{
		[c setUserInfo:SWLinkCleanName([message objectForKey:@"name"], @"iPhone")];
		// With where it is now: the phone keeps that for when it can't find the Mac by looking
		[self send:[NSDictionary dictionaryWithObjectsAndKeys:@"hello", @"t", SWLinkDeviceName(), @"name",
					[self addresses], @"hosts", [NSNumber numberWithUnsignedInt:port], @"port", nil] to:c];
		[self changed];
		return;
	}
	if (![c userInfo])
		return;		// says hello first
	if ([t isEqualToString:@"list"])
	{
		[boards release];
		boards = [[self boardsNow] copy];
		[self send:[NSDictionary dictionaryWithObjectsAndKeys:@"boards", @"t", boards, @"boards", nil] to:c];
	}
	else if ([t isEqualToString:@"thumb"])
	{
		NSString *path = [message objectForKey:@"id"];
		if (![path isKindOfClass:[NSString class]])
			return;
		[pictureQueue addObject:[NSArray arrayWithObjects:path, c, nil]];
		[self nextPicture];
	}
	else if ([t isEqualToString:@"open"])
	{
		NSString *path = [message objectForKey:@"id"];
		if ([path isKindOfClass:[NSString class]])
			[self openBoard:path for:c];
	}
}


- (void)shareConnection:(SWShareConnection *)c didCloseWithReason:(NSString *)reason
{
	[[c retain] autorelease];
	[c setDelegate:nil];
	[phones removeObject:c];
	for (NSMutableDictionary *entry in opened)
		[[entry objectForKey:@"asking"] removeObject:c];
	[self changed];
}


#pragma mark Pictures

// One at a time, a turn of the run loop each: reading a big board takes a moment
- (void)nextPicture
{
	if (picturing || ![pictureQueue count])
		return;
	picturing = YES;
	dispatch_async(dispatch_get_main_queue(), ^{
		picturing = NO;
		if (![pictureQueue count])
			return;
		NSArray *item = [[[pictureQueue objectAtIndex:0] retain] autorelease];
		[pictureQueue removeObjectAtIndex:0];
		NSString *path = [item objectAtIndex:0];
		SWShareConnection *phone = [item objectAtIndex:1];
		if ([phone isOpen])
		{
			NSData *png = [self knows:path] ? [self pictureOfBoardAtPath:path] : nil;
			NSMutableDictionary *reply = [NSMutableDictionary dictionaryWithObjectsAndKeys:@"thumb", @"t", path, @"id", nil];
			if (png)
				[reply setObject:png forKey:@"png"];
			[self send:reply to:phone];
		}
		[self nextPicture];
	});
}


- (NSData *)pictureOfBoardAtPath:(NSString *)path
{
	NSURL *url = [NSURL fileURLWithPath:path];
	// Open here: as it is right now, saved or not
	NSDocument *open = [[NSDocumentController sharedDocumentController] documentForURL:url];
	if ([open isKindOfClass:[SWDocument class]])
		return SWLinkPictureOfCanvas([(SWDocument *)open rootLayer]);

	NSDate *modified = [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] fileModificationDate];
	NSDictionary *kept = [pictures objectForKey:path];
	if (modified && [[kept objectForKey:@"modified"] isEqualToDate:modified])
		return [kept objectForKey:@"png"];
	NSData *data = [NSData dataWithContentsOfURL:url];
	if (!data)
		return nil;
	NSData *png = nil;
	NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
	SWDocument *doc = [[SWDocument alloc] init];
	if ([doc readFromData:data ofType:kSWCanvasDocumentType error:NULL])
		png = [SWLinkPictureOfCanvas([doc rootLayer]) retain];
	[doc close];
	[doc release];
	[pool release];
	[png autorelease];
	if (png && modified)
	{
		if ([pictures count] > 200)
			[pictures removeAllObjects];
		[pictures setObject:[NSDictionary dictionaryWithObjectsAndKeys:modified, @"modified", png, @"png", nil] forKey:path];
	}
	return png;
}


#pragma mark Opening a board for a phone

- (NSMutableDictionary *)entryForDocument:(SWDocument *)doc
{
	for (NSMutableDictionary *entry in opened)
		if ([entry objectForKey:@"doc"] == doc)
			return entry;
	return nil;
}


- (void)openBoard:(NSString *)path for:(SWShareConnection *)phone
{
	if (![self knows:path] || ![[NSFileManager defaultManager] fileExistsAtPath:path])
	{
		[self send:[NSDictionary dictionaryWithObjectsAndKeys:@"problem", @"t", path, @"id",
					NSLocalizedString(@"That board isn't on the Mac any more", nil), @"why", nil] to:phone];
		return;
	}
	NSURL *url = [NSURL fileURLWithPath:path];
	NSDocumentController *dc = [NSDocumentController sharedDocumentController];
	void (^share)(NSDocument *) = ^(NSDocument *found) {
		SWDocument *doc = [found isKindOfClass:[SWDocument class]] ? (SWDocument *)found : nil;
		BOOL wasSharing = [doc shareSession] && [[doc shareSession] state] != SWShareEnded;
		SWShareSession *session = [doc shareOnThisNetwork];
		if (!session)
		{
			[self send:[NSDictionary dictionaryWithObjectsAndKeys:@"problem", @"t", path, @"id",
						(doc ? NSLocalizedString(@"That board is open from somewhere else on the Mac", nil)
							 : NSLocalizedString(@"The Mac couldn't open that board", nil)), @"why", nil] to:phone];
			return;
		}
		NSMutableDictionary *entry = [self entryForDocument:doc];
		if (!entry)
		{
			entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:doc, @"doc", session, @"session", path, @"id",
					 [NSNumber numberWithBool:!wasSharing], @"ours", [NSMutableArray array], @"asking",
					 [NSNumber numberWithUnsignedInteger:[session changesFromOthers]], @"saved", nil];
			[opened addObject:entry];
		}
		else if ([entry objectForKey:@"session"] != session)
		{
			// The sharing it had ended, and this is a new one
			[entry setObject:session forKey:@"session"];
			[entry setObject:[NSNumber numberWithBool:!wasSharing] forKey:@"ours"];
			[entry setObject:[NSNumber numberWithUnsignedInteger:[session changesFromOthers]] forKey:@"saved"];
		}
		[entry setObject:[NSNumber numberWithDouble:CFAbsoluteTimeGetCurrent()] forKey:@"busy"];
		[[entry objectForKey:@"asking"] addObject:phone];
		if (!upkeep)
		{
			upkeep = [NSTimer timerWithTimeInterval:1.0 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
			[[NSRunLoop currentRunLoop] addTimer:upkeep forMode:NSRunLoopCommonModes];
		}
		[self answerOpen:entry];
	};

	NSDocument *open = [dc documentForURL:url];
	if (open)
	{
		share(open);
		return;
	}
	// No window: the phone is the one looking at it
	[dc openDocumentWithContentsOfURL:url display:NO completionHandler:^(NSDocument *doc, BOOL wasOpen, NSError *error) {
		share(doc);
	}];
}


// The invite, once the board is open to the network
- (void)answerOpen:(NSMutableDictionary *)entry
{
	SWShareSession *session = [entry objectForKey:@"session"];
	NSMutableArray *asking = [entry objectForKey:@"asking"];
	if (![asking count])
		return;
	NSDictionary *reply = nil;
	if ([session state] == SWShareEnded)
		reply = [NSDictionary dictionaryWithObjectsAndKeys:@"problem", @"t", [entry objectForKey:@"id"], @"id",
				 ([session problem] ? [session problem] : NSLocalizedString(@"The Mac couldn't open that board", nil)), @"why", nil];
	else if ([session inviteLink])
		reply = [NSDictionary dictionaryWithObjectsAndKeys:@"invite", @"t", [entry objectForKey:@"id"], @"id",
				 [session inviteLink], @"link", nil];
	if (!reply)
		return;
	for (SWShareConnection *phone in asking)
		[self send:reply to:phone];
	[asking removeAllObjects];
}


- (void)sessionChanged:(NSNotification *)note
{
	for (NSMutableDictionary *entry in [[opened copy] autorelease])
		if ([entry objectForKey:@"session"] == [note object])
			[self answerOpen:entry];
}


// A board with no window is ours to look after: saved as the phone changes
// it, and put away once the phone has left it
- (void)tick:(NSTimer *)timer
{
	CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
	for (NSMutableDictionary *entry in [[opened copy] autorelease])
	{
		SWDocument *doc = [entry objectForKey:@"doc"];
		SWShareSession *session = [entry objectForKey:@"session"];
		BOOL hasWindow = [[doc windowControllers] count] > 0;
		BOOL live = [doc shareSession] == session && [session state] != SWShareEnded;
		if (live && ([[session people] count] > 1 || [[entry objectForKey:@"asking"] count]))
			[entry setObject:[NSNumber numberWithDouble:now] forKey:@"busy"];
		if (!hasWindow && live && [session changesFromOthers] != [[entry objectForKey:@"saved"] unsignedIntegerValue])
		{
			[entry setObject:[NSNumber numberWithUnsignedInteger:[session changesFromOthers]] forKey:@"saved"];
			// The phone hears of the new version now, not when Spotlight gets round to it
			[doc saveToURL:[doc fileURL] ofType:[doc fileType] forSaveOperation:NSSaveOperation completionHandler:^(NSError *error) { [self listSoon]; }];
		}
		if (!live || now - [[entry objectForKey:@"busy"] doubleValue] > sLingerTime)
			[self putAway:entry];
	}
	if (![opened count])
	{
		[upkeep invalidate];
		upkeep = nil;
	}
}


- (void)putAway:(NSMutableDictionary *)entry
{
	[[entry retain] autorelease];
	[opened removeObject:entry];
	SWDocument *doc = [entry objectForKey:@"doc"];
	SWShareSession *session = [entry objectForKey:@"session"];
	BOOL live = [doc shareSession] == session && [session state] != SWShareEnded;
	// Sharing we started stops with the phone; sharing that was already on is the person's own
	if (live && [[entry objectForKey:@"ours"] boolValue])
		[session stop];
	if ([[doc windowControllers] count])
		return;
	if ([doc shareSession] && [[doc shareSession] state] != SWShareEnded)
		return;		// still shared with someone: theirs to close
	if ([doc isDocumentEdited] && [doc fileURL])
		[doc saveToURL:[doc fileURL] ofType:[doc fileType] forSaveOperation:NSSaveOperation completionHandler:^(NSError *error) { [self listSoon]; }];
	[doc close];
}


- (void)finish
{
	for (NSMutableDictionary *entry in [[opened copy] autorelease])
		[self putAway:entry];
	[upkeep invalidate];
	upkeep = nil;
}

@end

#endif



#pragma mark - The phone's side

@interface SWLinkedMacs ()
- (void)keep;
@end

@interface SWLinkedMac ()
- (id)initWithName:(NSString *)aName secret:(NSData *)aSecret;
- (NSData *)secret;
- (void)setEndpoint:(nw_endpoint_t)found;
- (BOOL)setHosts:(NSArray *)theirs port:(uint16_t)aPort;
- (void)dropAttempts;
- (void)setPaused:(BOOL)flag;
- (void)connect;
- (void)drop;
- (void)forget;
@end

@implementation SWLinkedMac

@synthesize name;
@synthesize serviceName;
@synthesize boards;

- (id)initWithName:(NSString *)aName secret:(NSData *)aSecret
{
	if ((self = [super init]))
	{
		name = [aName copy];
		secret = [aSecret copy];
		serviceName = [[SWMacLink serviceNameForSecret:secret] copy];
		pictureWaiters = [[NSMutableDictionary alloc] init];
		openWaiters = [[NSMutableDictionary alloc] init];
		boards = [[NSArray alloc] init];
		attempts = [[NSMutableArray alloc] init];
		hosts = [[NSArray alloc] init];
	}
	return self;
}


- (void)dealloc
{
	[self drop];
	if (endpoint)
		nw_release(endpoint);
	[name release];
	[secret release];
	[serviceName release];
	[hosts release];
	[attempts release];
	[boards release];
	[pictureWaiters release];
	[openWaiters release];
	[super dealloc];
}


- (NSData *)secret
{
	return secret;
}


- (BOOL)isConnected
{
	return greeted && [connection isOpen];
}


- (void)changed
{
	[[NSNotificationCenter defaultCenter] postNotificationName:SWLinkedMacsDidChangeNotification object:self];
}


- (void)setEndpoint:(nw_endpoint_t)found
{
	if (found)
		nw_retain(found);
	if (endpoint)
		nw_release(endpoint);
	endpoint = found;
	if (endpoint && !connection)
	{
		// Found nearby: that way too, alongside whatever is being tried
		backoff = 0;
		[self dropAttempts];
		[self connect];
	}
}


- (NSArray *)hosts
{
	return hosts;
}


- (uint16_t)port
{
	return directPort;
}


// Where the Mac said it is (in its code, or the last time it was reached): NO if that's what was known
- (BOOL)setHosts:(NSArray *)theirs port:(uint16_t)aPort
{
	theirs = SWLinkCleanHosts(theirs);
	if (!aPort || ![theirs count] || (aPort == directPort && [theirs isEqualToArray:hosts]))
		return NO;
	[hosts release];
	hosts = [theirs copy];
	directPort = aPort;
	return YES;
}


- (void)connectToHost:(NSString *)host port:(uint16_t)aPort
{
	[hosts release];
	hosts = [[NSArray alloc] initWithObjects:host, nil];
	directPort = aPort;
	paused = NO;
	[self dropAttempts];
	[self connect];
}


- (void)setPaused:(BOOL)flag
{
	paused = flag;
	if (paused)
		[self drop];
	else if (!connection)
		[self connect];
}


- (void)connect
{
	[retry invalidate];
	retry = nil;
	if (paused || connection || [attempts count])
		return;
	// Every way there is at once: where it was found nearby, and each address
	// it gave. The first to answer with the secret is the Mac
	if (endpoint)
		[attempts addObject:[[[SWShareConnection alloc] initToEndpoint:endpoint secret:secret] autorelease]];
	if (directPort)
		for (NSString *host in hosts)
			[attempts addObject:[[[SWShareConnection alloc] initToHost:host port:directPort secret:secret] autorelease]];
	greeted = NO;
	for (SWShareConnection *c in [[attempts copy] autorelease])
	{
		[c setDelegate:self];
		[c start];
	}
}


- (void)dropAttempts
{
	for (SWShareConnection *c in [[attempts copy] autorelease])
	{
		[c setDelegate:nil];
		[c close];
	}
	[attempts removeAllObjects];
}


// Lets go of the Mac; everything waiting on it hears there's nothing
- (void)drop
{
	[retry invalidate];
	retry = nil;
	[pulse invalidate];
	pulse = nil;
	[self dropAttempts];
	if (connection)
	{
		[connection setDelegate:nil];
		[connection close];
		[connection release];
		connection = nil;
	}
	BOOL was = greeted;
	greeted = NO;
	NSDictionary *pictureBlocks = [[pictureWaiters copy] autorelease];
	[pictureWaiters removeAllObjects];
	for (NSArray *blocks in [pictureBlocks allValues])
		for (void (^b)(NSData *) in blocks)
			b(nil);
	NSDictionary *openBlocks = [[openWaiters copy] autorelease];
	[openWaiters removeAllObjects];
	for (void (^b)(NSString *, NSString *) in [openBlocks allValues])
		b(nil, NSLocalizedString(@"The Mac went out of reach", nil));
	if (was)
		[self changed];
}


- (void)forget
{
	paused = YES;
	[self drop];
	[[NSFileManager defaultManager] removeItemAtURL:[self picturesFolder] error:NULL];
}


- (void)retryLater
{
	if (paused || retry || (!endpoint && !(directPort && [hosts count])))
		return;
	backoff = backoff ? MIN(backoff * 2, 12) : 1.5;
	retry = [NSTimer timerWithTimeInterval:backoff target:self selector:@selector(retryFired:) userInfo:nil repeats:NO];
	[[NSRunLoop currentRunLoop] addTimer:retry forMode:NSRunLoopCommonModes];
}


- (void)retryFired:(NSTimer *)t
{
	retry = nil;
	[self connect];
}


// A Mac that went to sleep says nothing: ask now and then, and let go of one that's gone quiet
- (void)pulseFired:(NSTimer *)t
{
	if (CFAbsoluteTimeGetCurrent() - lastHeard > 50)
	{
		[self drop];
		[self retryLater];
		return;
	}
	[connection sendMessage:[NSDictionary dictionaryWithObject:@"list" forKey:@"t"]];
}


#pragma mark Its link

- (void)shareConnectionDidOpen:(SWShareConnection *)c
{
	NSString *me = SWLinkDeviceName();
	[c sendMessage:[NSDictionary dictionaryWithObjectsAndKeys:@"hello", @"t", me, @"name", nil]];
}


- (void)shareConnection:(SWShareConnection *)c didReceiveMessage:(NSDictionary *)message
{
	NSString *t = [message objectForKey:@"t"];
	if (![t isKindOfClass:[NSString class]])
		return;
	if (!connection && [attempts containsObject:c] && [t isEqualToString:@"hello"])
	{
		// The first way through: this is the link, and the other tries stop
		connection = [c retain];
		[attempts removeObject:c];
		[self dropAttempts];
	}
	if (c != connection)
		return;
	lastHeard = CFAbsoluteTimeGetCurrent();
	if ([t isEqualToString:@"hello"])
	{
		greeted = YES;
		backoff = 0;
		NSString *theirs = SWLinkCleanName([message objectForKey:@"name"], nil);
		BOOL renamed = theirs && ![theirs isEqualToString:name];
		if (renamed)
		{
			// It was renamed since the code was scanned
			[name release];
			name = [theirs copy];
		}
		// Where it is now, for the next time it can't be found by looking
		id port = [message objectForKey:@"port"];
		BOOL moved = [port isKindOfClass:[NSNumber class]] && [port intValue] > 0 && [port intValue] < 65536
			&& [self setHosts:[message objectForKey:@"hosts"] port:(uint16_t)[port intValue]];
		if (renamed || moved)
			[[SWLinkedMacs shared] keep];
		[c sendMessage:[NSDictionary dictionaryWithObject:@"list" forKey:@"t"]];
		if (!pulse)
		{
			pulse = [NSTimer timerWithTimeInterval:20 target:self selector:@selector(pulseFired:) userInfo:nil repeats:YES];
			[[NSRunLoop currentRunLoop] addTimer:pulse forMode:NSRunLoopCommonModes];
		}
		[self changed];
	}
	else if ([t isEqualToString:@"boards"])
	{
		NSArray *list = [message objectForKey:@"boards"];
		if (![list isKindOfClass:[NSArray class]])
			return;
		NSMutableArray *good = [NSMutableArray array];
		for (NSDictionary *b in list)
			if ([b isKindOfClass:[NSDictionary class]] && [[b objectForKey:@"id"] isKindOfClass:[NSString class]]
				&& [[b objectForKey:@"name"] isKindOfClass:[NSString class]])
				[good addObject:b];
		if ([good isEqualToArray:boards])
			return;
		[boards release];
		boards = [good copy];
		[self changed];
	}
	else if ([t isEqualToString:@"thumb"])
	{
		NSString *boardID = [message objectForKey:@"id"];
		NSData *png = [message objectForKey:@"png"];
		if (![boardID isKindOfClass:[NSString class]])
			return;
		if (![png isKindOfClass:[NSData class]])
			png = nil;
		NSArray *blocks = [[[pictureWaiters objectForKey:boardID] retain] autorelease];
		[pictureWaiters removeObjectForKey:boardID];
		for (NSDictionary *b in boards)
			if (png && [[b objectForKey:@"id"] isEqualToString:boardID])
			{
				// One picture a board: the versions before this one go
				NSURL *to = [self pictureURLForBoard:b];
				NSString *prefix = [[[to lastPathComponent] componentsSeparatedByString:@"-"] firstObject];
				NSFileManager *fm = [NSFileManager defaultManager];
				for (NSURL *u in [fm contentsOfDirectoryAtURL:[to URLByDeletingLastPathComponent] includingPropertiesForKeys:nil options:0 error:NULL])
					if ([[u lastPathComponent] hasPrefix:prefix])
						[fm removeItemAtURL:u error:NULL];
				[png writeToURL:to atomically:YES];
			}
		for (void (^b)(NSData *) in blocks)
			b(png);
	}
	else if ([t isEqualToString:@"invite"] || [t isEqualToString:@"problem"])
	{
		NSString *boardID = [message objectForKey:@"id"];
		if (![boardID isKindOfClass:[NSString class]])
			return;
		void (^b)(NSString *, NSString *) = [[[openWaiters objectForKey:boardID] retain] autorelease];
		[openWaiters removeObjectForKey:boardID];
		if (!b)
			return;
		NSString *link = [message objectForKey:@"link"], *why = [message objectForKey:@"why"];
		if ([t isEqualToString:@"invite"] && [link isKindOfClass:[NSString class]])
			b(link, nil);
		else
			b(nil, [why isKindOfClass:[NSString class]] ? why : NSLocalizedString(@"The Mac couldn't open that board", nil));
	}
}


- (void)shareConnection:(SWShareConnection *)c didCloseWithReason:(NSString *)reason
{
	if (c == connection)
	{
		[self drop];
		[self retryLater];
		return;
	}
	if (![attempts containsObject:c])
		return;
	[[c retain] autorelease];
	[c setDelegate:nil];
	[attempts removeObject:c];
	if (!connection && ![attempts count])
		[self retryLater];		// no way through this time
}


#pragma mark Pictures and opening

- (NSURL *)picturesFolder
{
	NSURL *caches = [[[NSFileManager defaultManager] URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask] firstObject];
	return [[caches URLByAppendingPathComponent:@"Macs" isDirectory:YES] URLByAppendingPathComponent:serviceName isDirectory:YES];
}


// One file per version of a board: a board that changed on the Mac gets a new picture
- (NSURL *)pictureURLForBoard:(NSDictionary *)board
{
	NSURL *dir = [self picturesFolder];
	[[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:NULL];
	NSString *boardID = [board objectForKey:@"id"];
	NSDate *modified = [board objectForKey:@"modified"];
	NSString *key = SWLinkHex([SWLinkSHA256([boardID dataUsingEncoding:NSUTF8StringEncoding]) subdataWithRange:NSMakeRange(0, 10)]);
	long long stamp = [modified isKindOfClass:[NSDate class]] ? (long long)([modified timeIntervalSince1970] * 1000) : 0;
	return [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-%lld.png", key, stamp]];
}


// The newest picture kept of a board, whichever version of it that was:
// something to show while the picture of how it is now comes over
- (NSData *)lastPictureOfBoard:(NSDictionary *)board
{
	NSURL *now = [self pictureURLForBoard:board];
	NSString *prefix = [[[now lastPathComponent] componentsSeparatedByString:@"-"] firstObject];
	NSURL *newest = nil;
	NSDate *newestDate = nil;
	for (NSURL *u in [[NSFileManager defaultManager] contentsOfDirectoryAtURL:[now URLByDeletingLastPathComponent]
												  includingPropertiesForKeys:[NSArray arrayWithObject:NSURLContentModificationDateKey] options:0 error:NULL])
	{
		if (![[u lastPathComponent] hasPrefix:prefix])
			continue;
		NSDate *d = nil;
		[u getResourceValue:&d forKey:NSURLContentModificationDateKey error:NULL];
		if (!newest || (d && [d compare:newestDate] == NSOrderedDescending))
		{
			newest = u;
			newestDate = d;
		}
	}
	return newest ? [NSData dataWithContentsOfURL:newest] : nil;
}


- (void)pictureOfBoard:(NSDictionary *)board handler:(void (^)(NSData *))handler
{
	NSData *kept = [NSData dataWithContentsOfURL:[self pictureURLForBoard:board]];
	if (kept)
	{
		handler(kept);
		return;
	}
	NSString *boardID = [board objectForKey:@"id"];
	if (![self isConnected] || !boardID)
	{
		handler(nil);
		return;
	}
	handler = [[handler copy] autorelease];
	NSMutableArray *blocks = [pictureWaiters objectForKey:boardID];
	if (blocks)
	{
		[blocks addObject:handler];
		return;
	}
	[pictureWaiters setObject:[NSMutableArray arrayWithObject:handler] forKey:boardID];
	[connection sendMessage:[NSDictionary dictionaryWithObjectsAndKeys:@"thumb", @"t", boardID, @"id", nil]];
}


- (void)openBoard:(NSDictionary *)board handler:(void (^)(NSString *, NSString *))handler
{
	NSString *boardID = [board objectForKey:@"id"];
	if (![self isConnected] || !boardID)
	{
		handler(nil, NSLocalizedString(@"The Mac is out of reach", nil));
		return;
	}
	if ([openWaiters objectForKey:boardID])
		return;		// already on its way
	[openWaiters setObject:[[handler copy] autorelease] forKey:boardID];
	[connection sendMessage:[NSDictionary dictionaryWithObjectsAndKeys:@"open", @"t", boardID, @"id", nil]];
}

@end



@implementation SWLinkedMacs

+ (SWLinkedMacs *)shared
{
	static SWLinkedMacs *all = nil;
	if (!all)
		all = [[SWLinkedMacs alloc] init];
	return all;
}


- (id)init
{
	if ((self = [super init]))
	{
		macs = [[NSMutableArray alloc] init];
		paused = YES;
		NSData *kept = [SWMacLink storedDataFor:@"macs"];
		NSArray *list = kept ? [NSPropertyListSerialization propertyListWithData:kept options:0 format:NULL error:NULL] : nil;
		if ([list isKindOfClass:[NSArray class]])
			for (NSDictionary *d in list)
			{
				if (![d isKindOfClass:[NSDictionary class]])
					continue;
				NSData *secret = [d objectForKey:@"secret"];
				if (![secret isKindOfClass:[NSData class]] || [secret length] != kSWLinkSecretLength)
					continue;
				SWLinkedMac *mac = [[[SWLinkedMac alloc] initWithName:SWLinkCleanName([d objectForKey:@"name"], @"Mac") secret:secret] autorelease];
				id port = [d objectForKey:@"port"];
				if ([port isKindOfClass:[NSNumber class]] && [port intValue] > 0 && [port intValue] < 65536)
					[mac setHosts:[d objectForKey:@"hosts"] port:(uint16_t)[port intValue]];
				[mac setPaused:YES];
				[macs addObject:mac];
			}
	}
	return self;
}


- (NSArray *)macs
{
	return [[macs copy] autorelease];
}


- (BOOL)isNotAllowed
{
	return notAllowed;
}


- (void)keep
{
	NSMutableArray *list = [NSMutableArray array];
	for (SWLinkedMac *mac in macs)
		[list addObject:[NSDictionary dictionaryWithObjectsAndKeys:[mac name], @"name", [mac secret], @"secret",
						 [mac hosts], @"hosts", [NSNumber numberWithUnsignedInt:[mac port]], @"port", nil]];
	[SWMacLink storeData:([list count] ? [NSPropertyListSerialization dataWithPropertyList:list format:NSPropertyListBinaryFormat_v1_0
																					  options:0 error:NULL] : nil)
					 for:@"macs"];
}


- (SWLinkedMac *)addLink:(NSString *)text
{
	NSData *secret = nil;
	NSString *name = nil;
	NSArray *hosts = nil;
	uint16_t port = 0;
	if (![SWMacLink parseLink:text secret:&secret name:&name hosts:&hosts port:&port])
		return nil;
	for (SWLinkedMac *mac in macs)
		if ([[mac secret] isEqualToData:secret])
		{
			// Linked already: the code may say where the Mac is now
			if ([mac setHosts:hosts port:port])
			{
				[self keep];
				if (![mac isConnected])
				{
					[mac drop];
					[mac connect];
				}
			}
			return mac;
		}
	SWLinkedMac *mac = [[[SWLinkedMac alloc] initWithName:name secret:secret] autorelease];
	[mac setHosts:hosts port:port];
	[mac setPaused:paused];
	[macs addObject:mac];
	[self keep];
	// Look again: it may be right there
	if (!paused)
	{
		[self pause];
		[self resume];
	}
	[[NSNotificationCenter defaultCenter] postNotificationName:SWLinkedMacsDidChangeNotification object:self];
	return mac;
}


- (void)forget:(SWLinkedMac *)mac
{
	if (![macs containsObject:mac])
		return;
	[[mac retain] autorelease];
	[mac forget];
	[macs removeObject:mac];
	[self keep];
	if (![macs count])
		[self pause];
	[[NSNotificationCenter defaultCenter] postNotificationName:SWLinkedMacsDidChangeNotification object:self];
}


- (void)resume
{
	paused = NO;
	for (SWLinkedMac *mac in macs)
		[mac setPaused:NO];
	if (browser || ![macs count])
		return;
	nw_browse_descriptor_t what = nw_browse_descriptor_create_bonjour_service(kSWLinkServiceType, NULL);
	nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
															 NW_PARAMETERS_DEFAULT_CONFIGURATION);
	nw_browser_t b = nw_browser_create(what, params);
	nw_release(what);
	nw_release(params);
	if (!b)
		return;
	browser = b;
	nw_browser_set_queue(b, dispatch_get_main_queue());
	nw_browser_set_browse_results_changed_handler(b, ^(nw_browse_result_t before, nw_browse_result_t after, bool done) {
		if (b != browser)
			return;
		nw_browse_result_change_t change = nw_browse_result_get_changes(before, after);
		nw_browse_result_t which = (change & nw_browse_result_change_result_removed) ? before : after;
		nw_endpoint_t e = which ? nw_browse_result_copy_endpoint(which) : NULL;
		if (!e)
			return;
		const char *found = nw_endpoint_get_type(e) == nw_endpoint_type_bonjour_service ? nw_endpoint_get_bonjour_service_name(e) : NULL;
		NSString *service = found ? [NSString stringWithUTF8String:found] : nil;
		for (SWLinkedMac *mac in macs)
			if ([[mac serviceName] isEqualToString:service])
			{
				if (change & nw_browse_result_change_result_removed)
					[mac setEndpoint:NULL];
				else if (change & (nw_browse_result_change_result_added | nw_browse_result_change_interface_added))
					[mac setEndpoint:e];
			}
		nw_release(e);
	});
	nw_browser_set_state_changed_handler(b, ^(nw_browser_state_t s, nw_error_t error) {
		// iOS asks before an app may look round the local network: "no" shows up here
		BOOL refused = (s == nw_browser_state_waiting || s == nw_browser_state_failed) && error
			&& nw_error_get_error_domain(error) == nw_error_domain_dns && nw_error_get_error_code(error) == -65570;
		if (b == browser && refused != notAllowed)
		{
			notAllowed = refused;
			[[NSNotificationCenter defaultCenter] postNotificationName:SWLinkedMacsDidChangeNotification object:self];
		}
		if (s == nw_browser_state_cancelled)
		{
			nw_browser_set_state_changed_handler(b, NULL);
			nw_browser_set_browse_results_changed_handler(b, NULL);
			nw_release(b);
		}
	});
	nw_browser_start(b);
}


- (void)pause
{
	paused = YES;
	for (SWLinkedMac *mac in macs)
	{
		[mac setPaused:YES];
		[mac setEndpoint:NULL];
	}
	if (browser)
	{
		nw_browser_t b = browser;
		browser = NULL;
		nw_browser_cancel(b);	// released when it says it's cancelled
	}
}

@end
