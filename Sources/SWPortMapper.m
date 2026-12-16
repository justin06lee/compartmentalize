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


#import "SWPortMapper.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <sys/socket.h>
#import <unistd.h>

#define kSWMappingLifetime	3600
#define kSWUPnPLease		3600

static NSString *SWPrimaryInterface(NSString **routerOut)
{
	NSString *primary = nil;
	CFDictionaryRef global = SCDynamicStoreCopyValue(NULL, CFSTR("State:/Network/Global/IPv4"));
	if (global)
	{
		NSDictionary *d = (NSDictionary *)global;
		id iface = [d objectForKey:@"PrimaryInterface"];
		id router = [d objectForKey:@"Router"];
		if ([iface isKindOfClass:[NSString class]])
			primary = [[iface copy] autorelease];
		if (routerOut && [router isKindOfClass:[NSString class]])
			*routerOut = [[router copy] autorelease];
		CFRelease(global);
	}
	return primary;
}


// One UDP request/response with retries (NAT-PMP's 250 ms, doubling)
static NSData *SWUDPExchange(NSString *host, uint16_t port, NSData *request, int tries)
{
	int s = socket(AF_INET, SOCK_DGRAM, 0);
	if (s < 0)
		return nil;
	struct sockaddr_in to;
	memset(&to, 0, sizeof(to));
	to.sin_len = sizeof(to);
	to.sin_family = AF_INET;
	to.sin_port = htons(port);
	if (inet_pton(AF_INET, [host UTF8String], &to.sin_addr) != 1)
	{
		close(s);
		return nil;
	}
	NSData *answer = nil;
	int waitMs = 250;
	for (int i = 0; i < tries && !answer; i++, waitMs *= 2)
	{
		sendto(s, [request bytes], [request length], 0, (struct sockaddr *)&to, sizeof(to));
		struct timeval tv = { waitMs / 1000, (waitMs % 1000) * 1000 };
		setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
		unsigned char buf[512];
		struct sockaddr_in from;
		socklen_t fromLen = sizeof(from);
		ssize_t n = recvfrom(s, buf, sizeof(buf), 0, (struct sockaddr *)&from, &fromLen);
		if (n > 0 && from.sin_addr.s_addr == to.sin_addr.s_addr)
			answer = [NSData dataWithBytes:buf length:(NSUInteger)n];
	}
	close(s);
	return answer;
}


static NSString *SWXMLEscape(NSString *s)
{
	s = [s stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
	s = [s stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
	return [s stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
}


static NSData *SWHTTPSync(NSMutableURLRequest *request, NSInteger *statusOut)
{
	__block NSData *result = nil;
	__block NSInteger status = 0;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[request setTimeoutInterval:4];
	NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
		completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
			if ([response isKindOfClass:[NSHTTPURLResponse class]])
				status = [(NSHTTPURLResponse *)response statusCode];
			if (data && [data length] < 1024 * 1024)
				result = [data retain];
			dispatch_semaphore_signal(done);
		}];
	[task resume];
	dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)));
	dispatch_release(done);
	if (statusOut)
		*statusOut = status;
	return [result autorelease];
}


@interface SWPortMapper (Private)
- (BOOL)tryNATPMPWithLifetime:(uint32_t)lifetime;
- (BOOL)tryUPnP;
- (NSData *)soap:(NSString *)action arguments:(NSArray *)pairs status:(NSInteger *)status;
- (void)finish;
@end


@implementation SWPortMapper

@synthesize externalPort;
@synthesize publicAddress;
@synthesize method;
@synthesize problem;

- (id)initWithPort:(uint16_t)port
{
	self = [super init];
	if (self)
		internalPort = port;
	return self;
}


- (void)dealloc
{
	[renewTimer invalidate];
	[publicAddress release];
	[method release];
	[problem release];
	[gateway release];
	[localAddress release];
	[upnpControlURL release];
	[upnpServiceType release];
	[completion release];
	[super dealloc];
}


+ (BOOL)isPrivateIPv4:(NSString *)address
{
	struct in_addr a;
	if (inet_pton(AF_INET, [address UTF8String], &a) != 1)
		return YES;
	uint32_t ip = ntohl(a.s_addr);
	return (ip >> 24) == 10 || (ip >> 20) == (172 << 4 | 1) || (ip >> 16) == (192 << 8 | 168) ||
		(ip >> 22) == (100 << 2 | 1) || (ip >> 16) == (169 << 8 | 254) || (ip >> 24) == 127 || ip == 0;
}


+ (NSArray *)localAddresses
{
	NSString *primary = SWPrimaryInterface(NULL);
	NSMutableArray *first = [NSMutableArray array], *rest = [NSMutableArray array];
	struct ifaddrs *list = NULL;
	if (getifaddrs(&list) != 0)
		return first;
	for (struct ifaddrs *i = list; i; i = i->ifa_next)
	{
		if (!i->ifa_addr || !(i->ifa_flags & IFF_UP) || (i->ifa_flags & IFF_LOOPBACK))
			continue;
		NSString *name = [NSString stringWithUTF8String:i->ifa_name];
		// Virtual interfaces (VMs, AirDrop, tunnels other than VPN-ish utun) aren't reachable by friends
		if ([name hasPrefix:@"awdl"] || [name hasPrefix:@"llw"] || [name hasPrefix:@"bridge"] ||
			[name hasPrefix:@"anpi"] || [name hasPrefix:@"ap"] || [name hasPrefix:@"vmenet"])
			continue;
		char buf[INET6_ADDRSTRLEN];
		NSString *address = nil;
		if (i->ifa_addr->sa_family == AF_INET)
		{
			struct sockaddr_in *sin = (struct sockaddr_in *)i->ifa_addr;
			inet_ntop(AF_INET, &sin->sin_addr, buf, sizeof(buf));
			address = [NSString stringWithUTF8String:buf];
			uint32_t ip = ntohl(sin->sin_addr.s_addr);
			if ((ip >> 16) == (169 << 8 | 254))
				continue;
		}
		else if (i->ifa_addr->sa_family == AF_INET6)
		{
			struct sockaddr_in6 *sin6 = (struct sockaddr_in6 *)i->ifa_addr;
			const uint8_t *b = sin6->sin6_addr.s6_addr;
			// Global unicast only (2000::/3): no link-local, no unique-local
			if ((b[0] & 0xE0) != 0x20)
				continue;
			inet_ntop(AF_INET6, &sin6->sin6_addr, buf, sizeof(buf));
			address = [NSString stringWithUTF8String:buf];
		}
		if (!address)
			continue;
		NSMutableArray *bucket = (primary && [name isEqualToString:primary]) ? first : rest;
		if (![bucket containsObject:address])
			[bucket addObject:address];
	}
	freeifaddrs(list);
	// IPv4 before IPv6 within each group
	NSComparator v4First = ^NSComparisonResult(NSString *a, NSString *b) {
		BOOL a6 = [a rangeOfString:@":"].location != NSNotFound, b6 = [b rangeOfString:@":"].location != NSNotFound;
		return a6 == b6 ? NSOrderedSame : (a6 ? NSOrderedDescending : NSOrderedAscending);
	};
	[first sortWithOptions:NSSortStable usingComparator:v4First];
	[rest sortWithOptions:NSSortStable usingComparator:v4First];
	[first addObjectsFromArray:rest];
	return first;
}


- (void)startWithCompletion:(void (^)(SWPortMapper *))handler
{
	if (running)
		return;
	running = YES;
	[completion release];
	completion = [handler copy];

	NSString *router = nil;
	NSString *iface = SWPrimaryInterface(&router);
	[gateway release];
	gateway = [router copy];
	for (NSString *a in [SWPortMapper localAddresses])
		if ([a rangeOfString:@":"].location == NSNotFound)
		{
			[localAddress release];
			localAddress = [a copy];
			break;
		}

	if (!gateway || !iface || !localAddress)
	{
		problem = [NSLocalizedString(@"No router found: only people on this Mac's network can join", nil) retain];
		running = NO;
		[self finish];
		return;
	}

	[self retain];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		BOOL mapped = [self tryNATPMPWithLifetime:kSWMappingLifetime];
		if (!mapped && !stopped)
			mapped = [self tryUPnP];
		dispatch_async(dispatch_get_main_queue(), ^{
			running = NO;
			if (!stopped)
			{
				if (!mapped && !problem)
					problem = [NSLocalizedString(@"Your router didn't open a port (UPnP / NAT-PMP may be off): friends on other networks can't join", nil) retain];
				else if (mapped && [SWPortMapper isPrivateIPv4:publicAddress])
				{
					// Mapped on a router that is itself behind another NAT
					problem = [[NSString stringWithFormat:NSLocalizedString(@"Your router is behind another one (%@): friends on other networks probably can't join", nil),
								publicAddress] retain];
				}
				if (mapped && [method isEqualToString:@"NAT-PMP"])
				{
					renewTimer = [NSTimer scheduledTimerWithTimeInterval:kSWMappingLifetime / 2 target:self
																selector:@selector(renew:) userInfo:nil repeats:YES];
				}
				[self finish];
			}
			[self release];
		});
	});
}


- (void)finish
{
	void (^handler)(SWPortMapper *) = [completion autorelease];
	completion = nil;
	if (handler)
		handler(self);
}


- (void)renew:(NSTimer *)timer
{
	if (stopped)
		return;
	[self retain];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		[self tryNATPMPWithLifetime:kSWMappingLifetime];
		[self release];
	});
}


- (void)stop
{
	if (stopped)
		return;
	stopped = YES;
	[renewTimer invalidate];
	renewTimer = nil;
	NSString *how = [[method copy] autorelease];
	if (!how)
		return;
	[self retain];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		if ([how isEqualToString:@"NAT-PMP"])
			[self tryNATPMPWithLifetime:0];
		else if ([how isEqualToString:@"UPnP"])
		{
			char port[8];
			snprintf(port, sizeof(port), "%u", (unsigned)externalPort);
			[self soap:@"DeletePortMapping"
			 arguments:[NSArray arrayWithObjects:@"NewRemoteHost", @"", @"NewExternalPort",
						[NSString stringWithUTF8String:port], @"NewProtocol", @"TCP", nil]
				status:NULL];
		}
		[self release];
	});
}


#pragma mark NAT-PMP (RFC 6886)

- (BOOL)tryNATPMPWithLifetime:(uint32_t)lifetime
{
	// The public address
	if (lifetime > 0 && !publicAddress)
	{
		unsigned char ask[2] = { 0, 0 };
		NSData *reply = SWUDPExchange(gateway, 5351, [NSData dataWithBytes:ask length:2], 4);
		const unsigned char *r = [reply bytes];
		if ([reply length] < 12 || r[0] != 0 || r[1] != 128 || r[2] != 0 || r[3] != 0)
			return NO;
		char buf[INET_ADDRSTRLEN];
		inet_ntop(AF_INET, r + 8, buf, sizeof(buf));
		NSString *address = [NSString stringWithUTF8String:buf];
		dispatch_sync(dispatch_get_main_queue(), ^{
			[publicAddress release];
			publicAddress = [address copy];
		});
	}

	// The mapping (TCP)
	uint16_t suggested = externalPort ? externalPort : internalPort;
	unsigned char map[12] = { 0, 2, 0, 0,
		(unsigned char)(internalPort >> 8), (unsigned char)internalPort,
		(unsigned char)(suggested >> 8), (unsigned char)suggested,
		(unsigned char)(lifetime >> 24), (unsigned char)(lifetime >> 16),
		(unsigned char)(lifetime >> 8), (unsigned char)lifetime };
	NSData *reply = SWUDPExchange(gateway, 5351, [NSData dataWithBytes:map length:12], lifetime ? 4 : 2);
	const unsigned char *r = [reply bytes];
	if ([reply length] < 16 || r[0] != 0 || r[1] != 130 || r[2] != 0 || r[3] != 0)
		return NO;
	if (lifetime == 0)
		return YES;
	uint16_t mapped = (uint16_t)((r[10] << 8) | r[11]);
	dispatch_sync(dispatch_get_main_queue(), ^{
		externalPort = mapped;
		[method release];
		method = [@"NAT-PMP" retain];
	});
	return mapped != 0;
}


#pragma mark UPnP IGD

- (NSArray *)discoverGatewayDescriptions
{
	int s = socket(AF_INET, SOCK_DGRAM, 0);
	if (s < 0)
		return nil;
	struct sockaddr_in to;
	memset(&to, 0, sizeof(to));
	to.sin_len = sizeof(to);
	to.sin_family = AF_INET;
	to.sin_port = htons(1900);
	inet_pton(AF_INET, "239.255.255.250", &to.sin_addr);

	NSArray *targets = [NSArray arrayWithObjects:@"urn:schemas-upnp-org:device:InternetGatewayDevice:1",
						@"urn:schemas-upnp-org:service:WANIPConnection:1",
						@"urn:schemas-upnp-org:device:InternetGatewayDevice:2", nil];
	for (NSString *st in targets)
	{
		NSString *search = [NSString stringWithFormat:@"M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n"
							@"MAN: \"ssdp:discover\"\r\nMX: 2\r\nST: %@\r\n\r\n", st];
		NSData *d = [search dataUsingEncoding:NSUTF8StringEncoding];
		sendto(s, [d bytes], [d length], 0, (struct sockaddr *)&to, sizeof(to));
	}

	NSMutableArray *locations = [NSMutableArray array];
	struct timeval tv = { 0, 300 * 1000 };
	setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	CFAbsoluteTime until = CFAbsoluteTimeGetCurrent() + 2.5;
	while (CFAbsoluteTimeGetCurrent() < until && !stopped)
	{
		char buf[2048];
		struct sockaddr_in from;
		socklen_t fromLen = sizeof(from);
		ssize_t n = recvfrom(s, buf, sizeof(buf) - 1, 0, (struct sockaddr *)&from, &fromLen);
		if (n <= 0)
			continue;
		buf[n] = 0;
		NSString *reply = [[[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding] autorelease];
		for (NSString *line in [reply componentsSeparatedByString:@"\r\n"])
		{
			if ([[line lowercaseString] hasPrefix:@"location:"])
			{
				NSString *loc = [[line substringFromIndex:9] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
				NSURL *url = [NSURL URLWithString:loc];
				// Only devices on our own network, and only plain HTTP to them
				char fromBuf[INET_ADDRSTRLEN];
				inet_ntop(AF_INET, &from.sin_addr, fromBuf, sizeof(fromBuf));
				if (url && [[url scheme] isEqualToString:@"http"] &&
					[[url host] isEqualToString:[NSString stringWithUTF8String:fromBuf]] &&
					![locations containsObject:url])
					[locations addObject:url];
			}
		}
		if ([locations count] && CFAbsoluteTimeGetCurrent() + 1.5 < until)
			until = CFAbsoluteTimeGetCurrent() + 0.6;	// got one; a moment more for others
	}
	close(s);
	return locations;
}


- (BOOL)findControlURLAt:(NSURL *)location
{
	NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:location];
	NSData *xml = SWHTTPSync(req, NULL);
	if (!xml)
		return NO;
	NSXMLDocument *doc = [[[NSXMLDocument alloc] initWithData:xml options:0 error:NULL] autorelease];
	if (!doc)
		return NO;
	NSArray *services = [doc nodesForXPath:@"//*[local-name()='service']" error:NULL];
	for (NSString *wanted in [NSArray arrayWithObjects:@"WANIPConnection", @"WANPPPConnection", nil])
	{
		for (NSXMLElement *service in services)
		{
			NSString *type = [[[service nodesForXPath:@"./*[local-name()='serviceType']" error:NULL] firstObject] stringValue];
			NSString *control = [[[service nodesForXPath:@"./*[local-name()='controlURL']" error:NULL] firstObject] stringValue];
			if ([type rangeOfString:wanted].location == NSNotFound || [control length] == 0)
				continue;
			NSString *base = [[[doc nodesForXPath:@"//*[local-name()='URLBase']" error:NULL] firstObject] stringValue];
			NSURL *baseURL = [base length] ? [NSURL URLWithString:base] : location;
			NSURL *url = [NSURL URLWithString:[control stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
								relativeToURL:baseURL];
			if (!url || ![[[url absoluteURL] host] isEqualToString:[location host]])
				continue;
			[upnpControlURL release];
			upnpControlURL = [[[url absoluteURL] absoluteString] copy];
			[upnpServiceType release];
			upnpServiceType = [[type stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] copy];
			return YES;
		}
	}
	return NO;
}


- (NSData *)soap:(NSString *)action arguments:(NSArray *)pairs status:(NSInteger *)status
{
	if (!upnpControlURL || !upnpServiceType)
		return nil;
	NSMutableString *args = [NSMutableString string];
	for (NSUInteger i = 0; i + 1 < [pairs count]; i += 2)
		[args appendFormat:@"<%@>%@</%@>", [pairs objectAtIndex:i], SWXMLEscape([pairs objectAtIndex:i + 1]), [pairs objectAtIndex:i]];
	NSString *body = [NSString stringWithFormat:
		@"<?xml version=\"1.0\"?>\r\n<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
		@"s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>"
		@"<u:%@ xmlns:u=\"%@\">%@</u:%@></s:Body></s:Envelope>\r\n",
		action, upnpServiceType, args, action];
	NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:upnpControlURL]];
	[req setHTTPMethod:@"POST"];
	[req setValue:@"text/xml; charset=\"utf-8\"" forHTTPHeaderField:@"Content-Type"];
	[req setValue:[NSString stringWithFormat:@"\"%@#%@\"", upnpServiceType, action] forHTTPHeaderField:@"SOAPAction"];
	[req setHTTPBody:[body dataUsingEncoding:NSUTF8StringEncoding]];
	return SWHTTPSync(req, status);
}


- (BOOL)tryUPnP
{
	NSArray *locations = [self discoverGatewayDescriptions];
	BOOL found = NO;
	for (NSURL *location in locations)
		if ((found = [self findControlURLAt:location]))
			break;
	if (!found || stopped)
		return NO;

	char port[8], local[8];
	snprintf(port, sizeof(port), "%u", (unsigned)internalPort);
	snprintf(local, sizeof(local), "%u", (unsigned)internalPort);
	BOOL ok = NO;
	// Some routers only take permanent leases (0); try a timed one first
	for (NSString *lease in [NSArray arrayWithObjects:@"3600", @"0", nil])
	{
		NSInteger status = 0;
		[self soap:@"AddPortMapping"
		 arguments:[NSArray arrayWithObjects:
					@"NewRemoteHost", @"",
					@"NewExternalPort", [NSString stringWithUTF8String:port],
					@"NewProtocol", @"TCP",
					@"NewInternalPort", [NSString stringWithUTF8String:local],
					@"NewInternalClient", localAddress,
					@"NewEnabled", @"1",
					@"NewPortMappingDescription", @"Compartmentalize shared board",
					@"NewLeaseDuration", lease, nil]
			status:&status];
		if (status == 200)
		{
			ok = YES;
			break;
		}
	}
	if (!ok)
		return NO;

	NSData *reply = [self soap:@"GetExternalIPAddress" arguments:[NSArray array] status:NULL];
	NSString *address = nil;
	if (reply)
	{
		NSXMLDocument *doc = [[[NSXMLDocument alloc] initWithData:reply options:0 error:NULL] autorelease];
		address = [[[doc nodesForXPath:@"//*[local-name()='NewExternalIPAddress']" error:NULL] firstObject] stringValue];
		address = [address stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		struct in_addr check;
		if (address && inet_pton(AF_INET, [address UTF8String], &check) != 1)
			address = nil;
	}
	uint16_t mapped = internalPort;
	dispatch_sync(dispatch_get_main_queue(), ^{
		externalPort = mapped;
		[method release];
		method = [@"UPnP" retain];
		[publicAddress release];
		publicAddress = [address copy];
	});
	return address != nil;
}

@end
