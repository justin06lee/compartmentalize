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


// A phone doesn't host shared boards (it joins them, or keeps them in the
// cloud), so there's no router port to map: the Mac's SWPortMapper, minus the
// router.

#import "SWPortMapper.h"
#import <arpa/inet.h>

@implementation SWPortMapper

@synthesize externalPort;
@synthesize publicAddress;
@synthesize method;
@synthesize problem;

- (id)initWithPort:(uint16_t)port
{
	if ((self = [super init]))
		internalPort = port;
	return self;
}

- (void)dealloc
{
	[completion release];
	[problem release];
	[super dealloc];
}

- (void)startWithCompletion:(void (^)(SWPortMapper *))handler
{
	[problem release];
	problem = [NSLocalizedString(@"Sharing from an iPhone or iPad works on the same network only", nil) copy];
	if (!handler)
		return;
	void (^done)(SWPortMapper *) = [[handler copy] autorelease];
	dispatch_async(dispatch_get_main_queue(), ^{ done(self); });
}

- (void)stop
{
}

+ (NSArray *)localAddresses
{
	return [NSArray array];
}

+ (BOOL)isPrivateIPv4:(NSString *)address
{
	struct in_addr a;
	if (inet_pton(AF_INET, [address UTF8String], &a) != 1)
		return NO;
	uint32_t ip = ntohl(a.s_addr);
	return (ip >> 24) == 10 || (ip >> 20) == (172 << 4 | 1) || (ip >> 16) == (192 << 8 | 168)
		|| (ip >> 22) == (100 << 2 | 1) || (ip >> 16) == (169 << 8 | 254) || (ip >> 24) == 127;
}

@end
