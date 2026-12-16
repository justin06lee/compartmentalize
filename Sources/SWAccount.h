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

// Posted whenever signing in or out, the plan, or the list of boards changes
extern NSString * const SWAccountDidChangeNotification;

typedef void (^SWAccountResponse)(NSInteger status, NSData *body, NSDictionary *headers, NSString *problem);
typedef void (^SWAccountJSON)(NSInteger status, id json, NSString *problem);

// The account on the Compartmentalize website that cloud boards belong to.
//
// Signing in happens on the website (Sign in with Apple, or a code by
// email), in a browser sheet: the site sends the app back a one-time code
// (compartment://auth?code=…&state=…), which the app trades for its own
// token. The token stays in the login keychain, one per server.
//
// The server is the SyncServer default if set (for testing against a local
// copy), else the one the app was built for (Info.plist SWSyncServer).
@interface SWAccount : NSObject
{
	NSString *token;
	NSDictionary *me;			// GET /api/me, as last seen
	NSArray *boards;			// GET /api/boards, as last seen
	NSString *pendingState;		// the sign-in we're waiting on
	id authSession;				// ASWebAuthenticationSession
	BOOL signingIn;
	BOOL loadingBoards;
	NSMutableArray *afterSignIn;	// blocks waiting for sign-in to finish
}

+ (SWAccount *)shared;

- (NSURL *)serverURL;
- (BOOL)isSignedIn;
- (BOOL)isSigningIn;
- (BOOL)isSubscribed;		// as of the last refresh
- (NSString *)email;		// or the name, for Apple accounts that hide it
- (NSArray *)boards;		// dictionaries from /api/boards: id, name, owner, …

// Sign in (if not already), then run the block with YES; NO if they gave up
- (void)signInThen:(void (^)(BOOL ok))then;
- (void)signOut;
- (void)refresh;			// account and boards
- (void)openWebPage:(NSString *)path;	// e.g. @"/account", in the browser

// compartment://auth?… arriving from outside the sign-in sheet
- (BOOL)handleCallbackURL:(NSURL *)url;

// Talking to the server, signed in. Paths start with "/api/". Body may be
// nil, NSData (sent as is) or a property list (sent as JSON).
- (void)send:(NSString *)method path:(NSString *)path body:(id)body headers:(NSDictionary *)headers
	 timeout:(NSTimeInterval)timeout completion:(SWAccountResponse)done;
- (void)sendJSON:(NSString *)method path:(NSString *)path body:(id)body completion:(SWAccountJSON)done;

// For tests: use this token and server instead of the keychain's
+ (void)useTestServer:(NSURL *)server token:(NSString *)token;

@end
