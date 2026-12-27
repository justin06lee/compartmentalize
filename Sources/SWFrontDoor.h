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


#import <Foundation/Foundation.h>

// The port other devices connect to, on every address this Mac has.
//
// The boards' own listeners are Network.framework's, and those tie each
// connection to the interface it came in on. On a VPN's interface (Tailscale's
// utun) that goes wrong: a connection to the Mac's VPN address is accepted and
// then never finishes opening, where a plain socket on the same port answers
// at once. So what's open to the world is a plain socket, and it passes every
// connection, byte for byte, to the real listener over loopback. What goes
// through is already encrypted end to end (SWShareConnection); the door reads
// none of it.
@interface SWFrontDoor : NSObject
{
	int closer;			// closing it tells the thread at the door to stop
	uint16_t port;
}

// Listens on `wanted` (any port if that's 0, or taken) and passes connections
// on to 127.0.0.1:`innerPort`. Nil if it can't listen at all
- (id)initOnPort:(uint16_t)wanted relayingToPort:(uint16_t)innerPort;
- (uint16_t)port;
// No new connections; the ones open stay until either end closes them
- (void)close;

@end
