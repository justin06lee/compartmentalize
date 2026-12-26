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


#import "SWAppDelegate.h"
#import "SWBoardsViewController.h"
#import "SWAccount.h"
#import "SWMacLink.h"
#import "SWAppearance.h"
#import "SWToolboxController.h"

@implementation SWAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
	return YES;
}

- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)session
							  options:(UISceneConnectionOptions *)options
{
	return [[[UISceneConfiguration alloc] initWithName:@"Default" sessionRole:[session role]] autorelease];
}

@end


@implementation SWSceneDelegate

@synthesize window;

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options
{
	if (![scene isKindOfClass:[UIWindowScene class]])
		return;
	window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
	SWBoardsViewController *boards = [[[SWBoardsViewController alloc] init] autorelease];
	UINavigationController *nav = [[[UINavigationController alloc] initWithRootViewController:boards] autorelease];
	[[nav navigationBar] setPrefersLargeTitles:YES];
	[window setRootViewController:nav];
	[window makeKeyAndVisible];
	SWApplyAppearance();

	// The UI test's Mac: its code as if scanned, kept nowhere; reached straight at an address if one is given
	if (getenv("SW_TEST_MAC_LINK"))
	{
		[SWMacLink setKeepsNothing:YES];
		SWLinkedMac *mac = [[SWLinkedMacs shared] addLink:[NSString stringWithUTF8String:getenv("SW_TEST_MAC_LINK")]];
		NSArray *at = getenv("SW_TEST_MAC_AT") ? [[NSString stringWithUTF8String:getenv("SW_TEST_MAC_AT")] componentsSeparatedByString:@":"] : nil;
		if ([at count] == 2)
			[mac connectToHost:[at objectAtIndex:0] port:(uint16_t)[[at objectAtIndex:1] intValue]];
		// An ink that shows on any paper: the Mac's board may be light where this device's ink is white
		[[SWToolboxController sharedToolboxPanelController] setForegroundColor:[UIColor colorWithRed:0.85 green:0.1 blue:0.2 alpha:1]];
	}

	// Launched by a link or a file
	if ([[options URLContexts] count])
		[self scene:scene openURLContexts:[options URLContexts]];
	else if (getenv("SW_NEW_BOARD"))	// the simulator check in the Makefile
		dispatch_async(dispatch_get_main_queue(), ^{ [boards newBoard]; });
}

// The Macs this device is linked to are looked for only while the app is in front
- (void)sceneDidBecomeActive:(UIScene *)scene
{
	[[SWLinkedMacs shared] resume];
}

- (void)sceneDidEnterBackground:(UIScene *)scene
{
	[[SWLinkedMacs shared] pause];
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts
{
	for (UIOpenURLContext *context in contexts)
	{
		NSURL *url = [context URL];
		if ([url isFileURL])
		{
			[[SWBoardsViewController shared] openFileURL:url];
			continue;
		}
		if (![[[url scheme] lowercaseString] isEqualToString:@"compartment"])
			continue;
		// compartment://auth?… : the website handing a sign-in back
		if ([[SWAccount shared] handleCallbackURL:url])
			continue;
		// compartment://mac/… : the code on a Mac's screen, scanned with the camera
		if ([[SWBoardsViewController shared] connectMac:[url absoluteString]])
			continue;
		[[SWBoardsViewController shared] joinInvite:[url absoluteString]];
	}
}

- (void)dealloc
{
	[window release];
	[super dealloc];
}

@end
