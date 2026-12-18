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

// Drives the app with real touches in the simulator: a new board, strokes,
// shapes, the bucket, undo, a box to dive into, a freehand selection made an
// object, the panels, and back to the boards. `make check` runs it; with
// SW_SHOTS set, a screenshot of each step lands in that folder.
@interface SWBoardUITests : XCTestCase
{
	XCUIApplication *app;
	NSInteger shot;
}
@end

@implementation SWBoardUITests

- (void)setUp
{
	[self setContinueAfterFailure:NO];
	app = [[XCUIApplication alloc] init];
	NSMutableDictionary *env = [NSMutableDictionary dictionaryWithDictionary:@{ @"SW_NEW_BOARD": @"1" }];
	NSString *appearance = [[[NSProcessInfo processInfo] environment] objectForKey:@"SW_APPEARANCE"];
	if (appearance)
		[env setObject:appearance forKey:@"SW_APPEARANCE"];
	[app setLaunchEnvironment:env];
	[app launch];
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
		NSString *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%02ld-%@.png", (long)shot, name]];
		[[s PNGRepresentation] writeToFile:path atomically:YES];
	}
	XCTAttachment *a = [XCTAttachment attachmentWithScreenshot:s];
	[a setName:name];
	[a setLifetime:XCTAttachmentLifetimeKeepAlways];
	[self addAttachment:a];
}

- (XCUICoordinate *)at:(CGFloat)x :(CGFloat)y
{
	return [[[app windows] firstMatch] coordinateWithNormalizedOffset:CGVectorMake(x, y)];
}

- (void)drag:(CGFloat)x0 :(CGFloat)y0 to:(CGFloat)x1 :(CGFloat)y1
{
	[[self at:x0 :y0] pressForDuration:0.05 thenDragToCoordinate:[self at:x1 :y1]
						  withVelocity:600 thenHoldForDuration:0.05];
}

- (BOOL)waitForEnabled:(XCUIElement *)e
{
	XCTNSPredicateExpectation *x = [[[XCTNSPredicateExpectation alloc] initWithPredicate:[NSPredicate predicateWithFormat:@"enabled == YES"] object:e] autorelease];
	return [XCTWaiter waitForExpectations:@[ x ] timeout:3] == XCTWaiterResultCompleted;
}

- (void)tool:(NSString *)label
{
	XCUIElement *b = [[[app buttons] matchingIdentifier:label] firstMatch];
	XCTAssertTrue([b waitForExistenceWithTimeout:5], @"no tool button %@", label);
	if (![b isHittable])
		[[[app scrollViews] firstMatch] swipeLeft];
	[b tap];
}

- (void)testDrawingOnABoard
{
	XCUIElement *undo = [[app buttons] objectForKeyedSubscript:@"Undo"];
	XCTAssertTrue([undo waitForExistenceWithTimeout:15], @"the board didn't open");
	XCTAssertFalse([undo isEnabled], @"a new board has nothing to undo");
	[self snap:@"board"];

	// A brush stroke
	[self drag:0.2 :0.35 to:0.8 :0.42];
	XCTAssertTrue([self waitForEnabled:undo], @"a stroke should be undoable");
	[self snap:@"stroke"];

	// Shapes
	[self tool:@"Rectangle"];
	[self drag:0.2 :0.5 to:0.55 :0.65];
	[self tool:@"Ellipse"];
	[self drag:0.6 :0.5 to:0.85 :0.62];
	[self snap:@"shapes"];

	// The bucket fills the rectangle
	[self tool:@"Paint Bucket"];
	[[self at:0.35 :0.57] tap];
	[self snap:@"fill"];

	// A two-finger tap undoes the fill
	[[[app windows] firstMatch] twoFingerTap];
	[self snap:@"two-finger-undo"];

	// The ellipse becomes a box; a tap on it dives in
	[self tool:@"Dream: tap a closed shape to make it a box"];
	[[self at:0.72 :0.56] tap];
	[self snap:@"box"];
	[self tool:@"Brush"];
	[[self at:0.72 :0.56] tap];
	[NSThread sleepForTimeInterval:1.2];
	[self snap:@"inside-box"];
	[self drag:0.3 :0.4 to:0.7 :0.45];
	[self snap:@"inside-drawn"];
	[[[app buttons] objectForKeyedSubscript:@"Back"] tap];
	[NSThread sleepForTimeInterval:1.2];
	[self snap:@"back-out"];

	// Hold still on the stroke: a selection of it
	[[self at:0.5 :0.385] pressForDuration:1.0];
	[self snap:@"held"];
	XCUIElement *make = [[app buttons] objectForKeyedSubscript:@"Make Object"];
	XCTAssertTrue([make waitForExistenceWithTimeout:3], @"holding still didn't select the stroke");
	[make tap];
	[self snap:@"object-made"];

	// The objects list: tap one to place a copy
	[[[app buttons] objectForKeyedSubscript:@"Objects"] tap];
	XCUIElement *listed = [[app staticTexts] objectForKeyedSubscript:@"Object 1"];
	XCTAssertTrue([listed waitForExistenceWithTimeout:3], @"the new object isn't in the list");
	[self snap:@"objects"];
	[listed tap];
	[NSThread sleepForTimeInterval:0.8];
	[self snap:@"object-placed"];

	// Tap the first copy: picked, with its actions; Uses: everywhere it's used
	[[self at:0.5 :0.385] tap];
	XCTAssertTrue([[[app buttons] objectForKeyedSubscript:@"Uses"] waitForExistenceWithTimeout:3], @"tapping the object didn't pick it");
	[self snap:@"object-picked"];
	[[[app buttons] objectForKeyedSubscript:@"Uses"] tap];
	XCTAssertTrue([[[app scrollViews] objectForKeyedSubscript:@"uses-grid"] waitForExistenceWithTimeout:3], @"the uses grid didn't open");
	[NSThread sleepForTimeInterval:0.8];
	[self snap:@"uses"];
	[[self at:0.5 :0.95] tap];
	[NSThread sleepForTimeInterval:1.0];
	[self snap:@"uses-closed"];

	// The layers
	[[[app buttons] objectForKeyedSubscript:@"Layers"] tap];
	[NSThread sleepForTimeInterval:0.8];
	[self snap:@"layers"];
	[[self at:0.5 :0.1] tap];
	[NSThread sleepForTimeInterval:0.6];

	// A corner handle resizes the picked object
	XCUIElement *one = [[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Object 1"] firstMatch];
	XCTAssertTrue([one waitForExistenceWithTimeout:3], @"no object on the canvas");
	[[one coordinateWithNormalizedOffset:CGVectorMake(0.5, 0.5)] tap];
	XCTAssertTrue([[[app buttons] objectForKeyedSubscript:@"Uses"] waitForExistenceWithTimeout:3], @"tapping a copy didn't pick it");
	CGRect before = [one frame];
	XCUICoordinate *corner = [one coordinateWithNormalizedOffset:CGVectorMake(1, 1)];
	[corner pressForDuration:0.05 thenDragToCoordinate:[corner coordinateWithOffset:CGVectorMake(before.size.width * 0.5, before.size.height * 0.5)]
			   withVelocity:300 thenHoldForDuration:0.05];
	[NSThread sleepForTimeInterval:0.4];
	CGRect after = [[[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Object 1"] elementBoundByIndex:0] frame];
	XCTAssertGreaterThan(after.size.width, before.size.width * 1.3, @"dragging the corner didn't make it bigger (%.0f → %.0f)", before.size.width, after.size.width);
	[self snap:@"object-resized"];

	// The round handle above it turns it: dragged from straight up round to
	// the right, a quarter turn. Its menu can then put it upright again.
	XCUIElement *turning = [[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Object 1"] firstMatch];
	CGRect upright = [turning frame];
	CGFloat reach = upright.size.height / 2 + 25;
	XCUICoordinate *middle = [turning coordinateWithNormalizedOffset:CGVectorMake(0.5, 0.5)];
	[[middle coordinateWithOffset:CGVectorMake(0, -reach)] pressForDuration:0.05
													 thenDragToCoordinate:[middle coordinateWithOffset:CGVectorMake(reach, 0)]
															 withVelocity:300 thenHoldForDuration:0.05];
	[NSThread sleepForTimeInterval:0.4];
	[self snap:@"object-turned"];
	CGRect turned = [[[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Object 1"] firstMatch] frame];
	[[[app buttons] objectForKeyedSubscript:@"Object Options"] tap];
	XCUIElement *straighten = [[app buttons] objectForKeyedSubscript:@"Straighten"];
	XCTAssertTrue([straighten waitForExistenceWithTimeout:3], @"dragging the round handle didn't turn the object (%@ → %@)",
				  NSStringFromCGRect(upright), NSStringFromCGRect(turned));
	[straighten tap];
	[NSThread sleepForTimeInterval:0.5];
	[self snap:@"object-straightened"];

	// Renaming it, from its menu
	[[[app buttons] objectForKeyedSubscript:@"Object Options"] tap];
	XCUIElement *rename = [[app buttons] objectForKeyedSubscript:@"Rename"];
	XCTAssertTrue([rename waitForExistenceWithTimeout:3], @"no Rename in the object's menu");
	[rename tap];
	XCUIElement *field = [[[app alerts] textFields] firstMatch];
	if (![field waitForExistenceWithTimeout:4])
	{
		// The simulator sometimes takes the tap while the menu is still opening
		[[[app buttons] objectForKeyedSubscript:@"Object Options"] tap];
		if ([rename waitForExistenceWithTimeout:3])
			[rename tap];
	}
	XCTAssertTrue([field waitForExistenceWithTimeout:4], @"no name field");
	[field tap];
	// Rub out the old name a key at a time: the field's Clear button can be
	// slow to turn up on a busy simulator, and the names would run together
	NSString *old = [[field value] isKindOfClass:[NSString class]] ? (NSString *)[field value] : @"";
	NSMutableString *typed = [NSMutableString string];
	for (NSUInteger i = 0; i < [old length]; i++)
		[typed appendString:XCUIKeyboardKeyDelete];
	[typed appendString:@"Lamp"];
	[field typeText:typed];
	[self snap:@"rename-object"];
	[[[[app alerts] buttons] objectForKeyedSubscript:@"Rename"] tap];
	XCTAssertTrue([[[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Lamp"] firstMatch] waitForExistenceWithTimeout:3], @"the object wasn't renamed");

	// Select All picks the drawing and both copies
	[[[app buttons] objectForKeyedSubscript:@"More"] tap];
	XCUIElement *all = [[app buttons] objectForKeyedSubscript:@"Select All"];
	XCTAssertTrue([all waitForExistenceWithTimeout:3], @"no Select All in the menu");
	[all tap];
	[NSThread sleepForTimeInterval:0.6];
	[self snap:@"select-all"];
	XCTAssertTrue([[[app buttons] objectForKeyedSubscript:@"Make Object"] waitForExistenceWithTimeout:3], @"Select All didn't select");
	[[[app buttons] objectForKeyedSubscript:@"Done"] tap];
	[NSThread sleepForTimeInterval:0.4];
	XCTAssertFalse([[[app buttons] objectForKeyedSubscript:@"Copy"] exists], @"Done should put everything down");

	// Two fingers pinch to zoom round where they are, even starting on an
	// object (it isn't dragged); the simulated fingers start 8pt apart.
	// Heights, since the copy runs off the right edge and is cut there
	XCUIElement *lamp = [[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Lamp"] firstMatch];
	CGRect lampBefore = [lamp frame];
	[lamp pinchWithScale:2.0 velocity:1.0];
	[NSThread sleepForTimeInterval:0.4];
	[self snap:@"pinched-out"];
	CGRect lampAfter = [[[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Lamp"] firstMatch] frame];
	XCTAssertGreaterThan(lampAfter.size.height, lampBefore.size.height * 1.15, @"pinching out didn't zoom in (%.0f → %.0f tall)", lampBefore.size.height, lampAfter.size.height);
	XCTAssertLessThan(fabs(CGRectGetMidY(lampAfter) - CGRectGetMidY(lampBefore)), 60, @"the pinch moved the object instead of zooming round it");
	XCUIElement *lampNow = [[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Lamp"] firstMatch];
	[lampNow pinchWithScale:0.4 velocity:-1.0];
	[NSThread sleepForTimeInterval:0.4];
	[self snap:@"pinched-in"];
	CGRect lampIn = [[[[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"object:Lamp"] firstMatch] frame];
	XCTAssertLessThan(lampIn.size.height, lampAfter.size.height * 0.85, @"pinching in didn't zoom out (%.0f → %.0f tall)", lampAfter.size.height, lampIn.size.height);
	XCTAssertFalse([[[app buttons] objectForKeyedSubscript:@"Copy"] exists], @"pinching on an object shouldn't pick it");
	XCTAssertTrue([[[app buttons] objectForKeyedSubscript:@"Undo"] isEnabled]);

	// Back to the boards: the new one is there
	[[[app buttons] objectForKeyedSubscript:@"Back"] tap];
	[NSThread sleepForTimeInterval:3];
	[self snap:@"boards"];
	XCTAssertTrue([[[app navigationBars] objectForKeyedSubscript:@"Boards"] waitForExistenceWithTimeout:5], @"didn't get back to the boards");
}

@end
