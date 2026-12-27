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


#import "SWFrontDoor.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <arpa/inet.h>
#import <pthread.h>
#import <stdatomic.h>
#import <unistd.h>
#import <poll.h>

// One connection through the door: the two sockets, and how many of its two
// directions are still running. The sockets close when both have stopped
typedef struct
{
	int outside, inside;
	atomic_int running;
} SWDoorPair;

typedef struct
{
	SWDoorPair *pair;
	int from, to;
} SWDoorWay;

typedef struct
{
	int outside;
	uint16_t inner;
} SWDoorArrival;

// The door itself, as the thread waiting at it has it: the socket, where to
// pass people on to, and the pipe that says it's been closed
typedef struct
{
	int listening, closed;
	uint16_t inner;
} SWDoorWatch;


static void SWDoorTune(int fd)
{
	int one = 1;
	setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
	setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
}


static void SWDoorDetached(void *(*run)(void *), void *arg)
{
	pthread_attr_t attr;
	pthread_attr_init(&attr);
	pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
	pthread_attr_setstacksize(&attr, 256 * 1024);
	pthread_t thread;
	if (pthread_create(&thread, &attr, run, arg) != 0)
		run(arg);
	pthread_attr_destroy(&attr);
}


// One direction: everything read from one socket written to the other, until
// either gives out; then the other direction is told there's no more
static void *SWDoorCarry(void *arg)
{
	SWDoorWay *way = arg;
	char *buffer = malloc(65536);
	for (;;)
	{
		ssize_t n = read(way->from, buffer, 65536);
		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			break;
		ssize_t sent = 0;
		while (sent < n)
		{
			ssize_t w = write(way->to, buffer + sent, (size_t)(n - sent));
			if (w < 0 && errno == EINTR)
				continue;
			if (w <= 0)
				break;
			sent += w;
		}
		if (sent < n)
			break;
	}
	free(buffer);
	shutdown(way->to, SHUT_WR);
	shutdown(way->from, SHUT_RD);
	SWDoorPair *pair = way->pair;
	free(way);
	if (atomic_fetch_sub(&pair->running, 1) == 1)
	{
		close(pair->outside);
		close(pair->inside);
		free(pair);
	}
	return NULL;
}


// Someone came to the door: reach the real listener, then carry both ways
static void *SWDoorLetIn(void *arg)
{
	SWDoorArrival *arrival = arg;
	int outside = arrival->outside;
	uint16_t inner = arrival->inner;
	free(arrival);

	int inside = socket(AF_INET, SOCK_STREAM, 0);
	struct sockaddr_in to;
	memset(&to, 0, sizeof(to));
	to.sin_len = sizeof(to);
	to.sin_family = AF_INET;
	to.sin_port = htons(inner);
	to.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (inside < 0 || connect(inside, (struct sockaddr *)&to, sizeof(to)) != 0)
	{
		if (inside >= 0)
			close(inside);
		close(outside);
		return NULL;
	}
	SWDoorTune(outside);
	SWDoorTune(inside);

	SWDoorPair *pair = malloc(sizeof(SWDoorPair));
	pair->outside = outside;
	pair->inside = inside;
	atomic_init(&pair->running, 2);
	SWDoorWay *in = malloc(sizeof(SWDoorWay)), *out = malloc(sizeof(SWDoorWay));
	in->pair = out->pair = pair;
	in->from = outside;
	in->to = inside;
	out->from = inside;
	out->to = outside;
	SWDoorDetached(SWDoorCarry, out);
	return SWDoorCarry(in);
}


// Waits at the door until it's closed
static void *SWDoorWait(void *arg)
{
	SWDoorWatch *door = arg;
	for (;;)
	{
		struct pollfd fds[2] = { { door->listening, POLLIN, 0 }, { door->closed, POLLIN, 0 } };
		if (poll(fds, 2, -1) < 0)
		{
			if (errno == EINTR)
				continue;
			break;
		}
		if (fds[1].revents)
			break;		// closed
		if (!(fds[0].revents & POLLIN))
		{
			if (fds[0].revents)
				break;
			continue;
		}
		int outside = accept(door->listening, NULL, NULL);
		if (outside < 0)
			continue;
		SWDoorArrival *arrival = malloc(sizeof(SWDoorArrival));
		arrival->outside = outside;
		arrival->inner = door->inner;
		SWDoorDetached(SWDoorLetIn, arrival);
	}
	close(door->listening);
	close(door->closed);
	free(door);
	return NULL;
}


@implementation SWFrontDoor

// Every address, IPv4 and IPv6, on one socket
static int SWDoorListen(uint16_t wanted, uint16_t *got)
{
	int fd = socket(AF_INET6, SOCK_STREAM, 0);
	if (fd < 0)
		return -1;
	int one = 1, zero = 0;
	setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &zero, sizeof(zero));
	setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	struct sockaddr_in6 at;
	memset(&at, 0, sizeof(at));
	at.sin6_len = sizeof(at);
	at.sin6_family = AF_INET6;
	at.sin6_port = htons(wanted);
	at.sin6_addr = in6addr_any;
	socklen_t length = sizeof(at);
	if (bind(fd, (struct sockaddr *)&at, sizeof(at)) != 0 || listen(fd, 16) != 0
		|| getsockname(fd, (struct sockaddr *)&at, &length) != 0)
	{
		close(fd);
		return -1;
	}
	*got = ntohs(at.sin6_port);
	return fd;
}


- (id)initOnPort:(uint16_t)wanted relayingToPort:(uint16_t)innerPort
{
	if ((self = [super init]))
	{
		closer = -1;
		int listening = innerPort ? SWDoorListen(wanted, &port) : -1;
		if (listening < 0 && wanted != 0 && innerPort)
			listening = SWDoorListen(0, &port);		// that port is taken: any will do
		int ends[2];
		if (listening < 0 || pipe(ends) != 0)
		{
			if (listening >= 0)
				close(listening);
			[self release];
			return nil;
		}
		// The socket is the waiting thread's from here on; this end of the pipe is how it's told to stop
		closer = ends[1];
		SWDoorWatch *door = malloc(sizeof(SWDoorWatch));
		door->listening = listening;
		door->closed = ends[0];
		door->inner = innerPort;
		SWDoorDetached(SWDoorWait, door);
	}
	return self;
}


- (void)dealloc
{
	[self close];
	[super dealloc];
}


- (uint16_t)port
{
	return port;
}


- (void)close
{
	if (closer < 0)
		return;
	close(closer);		// the thread at the door sees its end of the pipe close, and shuts the door
	closer = -1;
}

@end
