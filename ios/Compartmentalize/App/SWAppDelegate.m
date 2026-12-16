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
#import "SWAppearance.h"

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

	// Launched by a link or a file
	if ([[options URLContexts] count])
		[self scene:scene openURLContexts:[options URLContexts]];
	else if (getenv("SW_NEW_BOARD"))	// the simulator check in the Makefile
		dispatch_async(dispatch_get_main_queue(), ^{ [boards newBoard]; });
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
		[[SWBoardsViewController shared] joinInvite:[url absoluteString]];
	}
}

- (void)dealloc
{
	[window release];
	[super dealloc];
}

@end
