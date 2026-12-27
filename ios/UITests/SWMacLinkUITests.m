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


#import <XCTest/XCTest.h>
#import <UIKit/UIKit.h>
#import <Network/Network.h>
#import <CommonCrypto/CommonCrypto.h>
#import "SWShareConnection.h"

// A Mac's boards in the phone's list (Sources/SWMacLink).
//
// testAMacFoundOnTheNetwork needs no Mac: the test itself stands in for one,
// saying it's there over Bonjour and answering with one board, so what's
// checked is the finding (the app's browser, the name made from the code) and
// the list. testOpeningAMacsBoard is the real thing end to end, against the
// Mac app's test copy that `make linkcheck` starts: a board listed, opened,
// drawn on. Without that Mac it's skipped.

// What SWMacLink makes of a secret; written out again here so the test fails
// if the app's side drifts from what a Mac of another version would say
static NSString *SWTestServiceName(NSData *secret)
{
	NSMutableData *d = [NSMutableData dataWithData:[@"compartmentalize mac link" dataUsingEncoding:NSUTF8StringEncoding]];
	[d appendData:secret];
	unsigned char out[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256([d bytes], (CC_LONG)[d length], out);
	NSMutableString *s = [NSMutableString string];
	for (int i = 0; i < 8; i++)
		[s appendFormat:@"%02x", out[i]];
	return s;
}

static NSString *SWTestLink(NSData *secret, NSString *name)
{
	NSString *b = [secret base64EncodedStringWithOptions:0];
	b = [[b stringByReplacingOccurrencesOfString:@"+" withString:@"-"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
	b = [b stringByReplacingOccurrencesOfString:@"=" withString:@""];
	return [NSString stringWithFormat:@"compartment://mac/%@?name=%@", b,
			[name stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]]];
}


@interface SWStubMac : NSObject <SWShareConnectionDelegate>
{
	NSData *secret;
	nw_listener_t listener;
	NSMutableArray *phones;
	NSDate *started;	// when its board was last changed: new each run, so the app's kept picture of it is never this one
@public
	NSInteger hellos, lists, thumbs;
}
- (id)initWithSecret:(NSData *)aSecret;
- (void)start;
- (void)stop;
@end

@implementation SWStubMac

- (id)initWithSecret:(NSData *)aSecret
{
	if ((self = [super init]))
	{
		secret = [aSecret copy];
		phones = [[NSMutableArray alloc] init];
		started = [[NSDate date] retain];
	}
	return self;
}

- (void)dealloc
{
	[self stop];
	[secret release];
	[phones release];
	[started release];
	[super dealloc];
}

- (void)start
{
	nw_parameters_t params = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
	nw_listener_t l = nw_listener_create(params);
	nw_release(params);
	nw_advertise_descriptor_t ad = nw_advertise_descriptor_create_bonjour_service([SWTestServiceName(secret) UTF8String], "_compartment._tcp", NULL);
	nw_listener_set_advertise_descriptor(l, ad);
	nw_release(ad);
	listener = l;
	nw_listener_set_queue(l, dispatch_get_main_queue());
	nw_listener_set_new_connection_handler(l, ^(nw_connection_t incoming) {
		SWShareConnection *c = [[SWShareConnection alloc] initWithAcceptedConnection:incoming secret:secret];
		[c setDelegate:self];
		[phones addObject:c];
		[c start];
		[c release];
	});
	nw_listener_set_state_changed_handler(l, ^(nw_listener_state_t s, nw_error_t error) {});
	nw_listener_start(l);
}

- (void)stop
{
	if (listener)
	{
		nw_listener_cancel(listener);
		nw_release(listener);
		listener = NULL;
	}
	for (SWShareConnection *c in phones)
	{
		[c setDelegate:nil];
		[c close];
	}
	[phones removeAllObjects];
}

- (void)shareConnectionDidOpen:(SWShareConnection *)c
{
}

- (void)shareConnection:(SWShareConnection *)c didReceiveMessage:(NSDictionary *)message
{
	NSString *t = [message objectForKey:@"t"];
	if ([t isEqualToString:@"hello"])
	{
		hellos++;
		[c sendMessage:@{ @"t": @"hello", @"name": @"Test Mac" }];
	}
	else if ([t isEqualToString:@"list"])
	{
		lists++;
		[c sendMessage:@{ @"t": @"boards", @"boards": @[ @{ @"id": @"/Users/test/Documents/Stub board.compartment", @"name": @"Stub board",
															 @"where": @"Documents", @"modified": started, @"size": @1234 } ] }];
	}
	else if ([t isEqualToString:@"thumb"])
	{
		thumbs++;
		UIGraphicsImageRenderer *r = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(240, 180)] autorelease];
		NSData *png = [r PNGDataWithActions:^(UIGraphicsImageRendererContext *ctx) {
			[[UIColor systemTealColor] setFill];
			UIRectFill(CGRectMake(0, 0, 240, 180));
			[[UIColor whiteColor] setFill];
			UIRectFill(CGRectMake(60, 50, 120, 80));
		}];
		[c sendMessage:@{ @"t": @"thumb", @"id": [message objectForKey:@"id"], @"png": png }];
	}
}

- (void)shareConnection:(SWShareConnection *)c didCloseWithReason:(NSString *)reason
{
	[phones removeObject:c];
}

@end


@interface SWMacLinkUITests : XCTestCase
{
	XCUIApplication *app;
	NSInteger shot;
}
@end

@implementation SWMacLinkUITests

- (void)setUp
{
	[self setContinueAfterFailure:NO];
	app = [[XCUIApplication alloc] init];
}

- (void)tearDown
{
	[app terminate];
	[app release];
	app = nil;
}

- (void)snap:(NSString *)name
{
	[NSThread sleepForTimeInterval:0.5];
	NSString *dir = [[[NSProcessInfo processInfo] environment] objectForKey:@"SW_SHOTS"];
	XCUIScreenshot *s = [[XCUIScreen mainScreen] screenshot];
	if ([dir length])
	{
		shot++;
		NSString *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"mac-%02ld-%@.png", (long)shot, name]];
		[[s PNGRepresentation] writeToFile:path atomically:YES];
	}
	XCTAttachment *a = [XCTAttachment attachmentWithScreenshot:s];
	[a setName:name];
	[a setLifetime:XCTAttachmentLifetimeKeepAlways];
	[self addAttachment:a];
}

// Lets the stub Mac (which lives on this thread's run loop) answer
- (BOOL)waitFor:(XCUIElement *)e seconds:(NSTimeInterval)seconds
{
	NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
	while ([until timeIntervalSinceNow] > 0)
	{
		if ([e exists])
			return YES;
		[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
	}
	return [e exists];
}

- (void)testAMacFoundOnTheNetwork
{
	unsigned char bytes[16] = { 7, 21, 99, 3, 250, 18, 64, 5, 77, 130, 9, 41, 200, 16, 2, 111 };
	NSData *secret = [NSData dataWithBytes:bytes length:sizeof(bytes)];
	SWStubMac *mac = [[[SWStubMac alloc] initWithSecret:secret] autorelease];
	[mac start];

	[app setLaunchEnvironment:@{ @"SW_TEST_MAC_LINK": SWTestLink(secret, @"Test Mac") }];
	[app launch];
	XCTAssertTrue([self waitFor:[[app staticTexts] objectForKeyedSubscript:@"On Test Mac"] seconds:15], @"a scanned Mac isn't in the boards list");
	XCTAssertTrue([self waitFor:[[app staticTexts] objectForKeyedSubscript:@"Stub board"] seconds:25],
				  @"the Mac was never found on the network (hello %ld, list %ld)", (long)mac->hellos, (long)mac->lists);
	// Its picture comes over too
	NSDate *until = [NSDate dateWithTimeIntervalSinceNow:8];
	while (mac->thumbs == 0 && [until timeIntervalSinceNow] > 0)
		[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
	XCTAssertGreaterThan(mac->thumbs, 0, @"the board's picture was never asked for");
	[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
	[self snap:@"found"];

	// The Mac goes: its boards stay listed, and the list says it's out of reach
	[mac stop];
	XCUIElement *gone = [[[app staticTexts] matchingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH 'Out of reach'"]] firstMatch];
	XCTAssertTrue([self waitFor:gone seconds:15], @"the list doesn't say the Mac went away");
	[self snap:@"out-of-reach"];

	// Forgetting it asks first, then it's gone from the list
	XCUIElement *more = [[app buttons] objectForKeyedSubscript:@"More"];
	XCTAssertTrue([more waitForExistenceWithTimeout:5], @"no ⋯ button on the boards list");
	[more tap];
	XCUIElement *macs = [[app buttons] objectForKeyedSubscript:@"Macs"];
	XCTAssertTrue([macs waitForExistenceWithTimeout:5], @"no Macs entry in the menu");
	[self snap:@"menu"];
	[macs tap];
	XCUIElement *forget = [[app buttons] objectForKeyedSubscript:@"Forget Test Mac"];
	XCTAssertTrue([forget waitForExistenceWithTimeout:5]);
	[forget tap];
	XCUIElement *confirm = [[[app alerts] buttons] objectForKeyedSubscript:@"Forget"];
	XCTAssertTrue([confirm waitForExistenceWithTimeout:5], @"forgetting a Mac should ask first");
	[self snap:@"forget"];
	[confirm tap];
	[NSThread sleepForTimeInterval:1];
	XCTAssertFalse([[[app staticTexts] objectForKeyedSubscript:@"On Test Mac"] exists], @"a forgotten Mac is still listed");
}

- (void)testOpeningAMacsBoard
{
	NSDictionary *env = [[NSProcessInfo processInfo] environment];
	NSString *link = [env objectForKey:@"SW_MAC_LINK"], *at = [env objectForKey:@"SW_MAC_AT"];
	if (![link length] || ![at length])
		XCTSkip(@"needs the Mac app's test copy: make linkcheck");
	// The code says where the Mac is (as a real one does), and that's how the
	// app gets to it: this Mac says nothing on the network
	NSArray *where = [at componentsSeparatedByString:@":"];
	link = [link stringByAppendingFormat:@"&port=%@&at=%@", [where lastObject], [where firstObject]];
	[app setLaunchEnvironment:@{ @"SW_TEST_MAC_LINK": link }];
	[app launch];

	XCUIElement *board = [[app staticTexts] objectForKeyedSubscript:@"Plans"];
	XCTAssertTrue([board waitForExistenceWithTimeout:20], @"the Mac's board isn't in the list");
	XCTAssertTrue([[[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"picture:Plans"] firstMatch] waitForExistenceWithTimeout:10],
				  @"the Mac's board has no picture");
	[self snap:@"boards"];

	[board tap];
	XCUIElement *undo = [[app buttons] objectForKeyedSubscript:@"Undo"];
	XCTAssertTrue([undo waitForExistenceWithTimeout:25], @"the Mac's board didn't open");
	[NSThread sleepForTimeInterval:1.5];
	[self snap:@"open"];

	// A stroke: it goes to the Mac (the Makefile checks the Mac's file changed)
	XCUICoordinate *from = [[[app windows] firstMatch] coordinateWithNormalizedOffset:CGVectorMake(0.25, 0.6)];
	XCUICoordinate *to = [[[app windows] firstMatch] coordinateWithNormalizedOffset:CGVectorMake(0.75, 0.7)];
	[from pressForDuration:0.05 thenDragToCoordinate:to withVelocity:600 thenHoldForDuration:0.05];
	XCTNSPredicateExpectation *x = [[[XCTNSPredicateExpectation alloc] initWithPredicate:[NSPredicate predicateWithFormat:@"enabled == YES"] object:undo] autorelease];
	XCTAssertEqual([XCTWaiter waitForExpectations:@[ x ] timeout:5], XCTWaiterResultCompleted, @"the stroke didn't land");
	[NSThread sleepForTimeInterval:4];
	[self snap:@"drawn"];

	[[[app buttons] objectForKeyedSubscript:@"Back"] tap];
	[NSThread sleepForTimeInterval:3];
	[self snap:@"back"];
	XCTAssertTrue([[[app navigationBars] objectForKeyedSubscript:@"Boards"] waitForExistenceWithTimeout:8], @"didn't get back to the boards");
	XCTAssertTrue([board waitForExistenceWithTimeout:5], @"the Mac's board left the list");
	// And its picture is there again, now with the stroke in it
	XCUIElement *picture = [[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"picture:Plans"] firstMatch];
	NSDate *asked = [NSDate date];
	XCTAssertTrue([picture waitForExistenceWithTimeout:30], @"the Mac's board has no picture after it was drawn on");
	NSLog(@"the board's new picture took %.1f s", -[asked timeIntervalSinceNow]);
	[self snap:@"back-pictured"];
}

@end
