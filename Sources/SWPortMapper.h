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

// Opening a door in the home router so friends on other networks can reach
// a board hosted on this Mac, with no outside service: NAT-PMP (Apple and
// many other routers) first, then UPnP IGD (most of the rest). The mapping
// is renewed while it's needed and removed when it isn't.
@interface SWPortMapper : NSObject
{
	uint16_t internalPort;
	uint16_t externalPort;
	NSString *publicAddress;
	NSString *method;		// "NAT-PMP" or "UPnP", once mapped
	NSString *problem;		// why there's no mapping, for people
	NSString *gateway;
	NSString *localAddress;
	NSString *upnpControlURL;
	NSString *upnpServiceType;
	NSTimer *renewTimer;
	BOOL running, stopped;
	void (^completion)(SWPortMapper *);
}

- (id)initWithPort:(uint16_t)port;

// Tries to map the port; calls back on the main queue either way
- (void)startWithCompletion:(void (^)(SWPortMapper *mapper))handler;
- (void)stop;	// removes the mapping

@property (readonly) uint16_t externalPort;
@property (readonly) NSString *publicAddress;	// nil if no mapping
@property (readonly) NSString *method;
@property (readonly) NSString *problem;

// This Mac's addresses a friend could connect to: private IPv4 for the same
// network, global IPv6 (which needs no router mapping, if the router lets it
// in). Primary interface first.
+ (NSArray *)localAddresses;

// 10/8, 172.16/12, 192.168/16, 100.64/10 (carrier NAT), 169.254/16, 127/8
+ (BOOL)isPrivateIPv4:(NSString *)address;

@end
