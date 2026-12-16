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


#import "SWAccount.h"
#import <AuthenticationServices/AuthenticationServices.h>
#import <Security/Security.h>

NSString * const SWAccountDidChangeNotification = @"SWAccountDidChange";

#define kSWKeychainService	@"dev.justin06lee.compartmentalize.sync"
#define kSWDefaultServer	@"https://compartmentalize.vercel.app"

static SWAccount *sShared = nil;
static NSURL *sTestServer = nil;
static NSString *sTestToken = nil;


@interface SWAccount () <ASWebAuthenticationPresentationContextProviding>
- (void)finishSignIn:(BOOL)ok;
- (void)tradeCode:(NSString *)code;
- (NSString *)keychainAccount;
- (NSString *)readToken;
- (void)storeToken:(NSString *)t;
- (void)changed;
@end


static NSString *SWRandomState(void)
{
	unsigned char bytes[18];
	if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess)
		arc4random_buf(bytes, sizeof(bytes));
	NSString *s = [[NSData dataWithBytes:bytes length:sizeof(bytes)] base64EncodedStringWithOptions:0];
	s = [s stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
	s = [s stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
	return [s stringByReplacingOccurrencesOfString:@"=" withString:@""];
}


static NSString *SWQueryValue(NSURL *url, NSString *name)
{
	NSURLComponents *c = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
	for (NSURLQueryItem *item in [c queryItems])
		if ([[item name] isEqualToString:name])
			return [item value];
	return nil;
}


@implementation SWAccount

+ (SWAccount *)shared
{
	if (!sShared)
		sShared = [[SWAccount alloc] init];
	return sShared;
}


+ (void)useTestServer:(NSURL *)server token:(NSString *)aToken
{
	[sTestServer release];
	sTestServer = [server retain];
	[sTestToken release];
	sTestToken = [aToken copy];
	if (sShared)
	{
		[sShared->token release];
		sShared->token = [aToken copy];
		[sShared->me release];
		sShared->me = nil;
		[sShared->boards release];
		sShared->boards = nil;
	}
}


- (id)init
{
	self = [super init];
	if (self)
	{
		afterSignIn = [[NSMutableArray alloc] init];
		token = [[self readToken] copy];
		if (token)
			[self refresh];
	}
	return self;
}


- (void)dealloc
{
	[token release];
	[me release];
	[boards release];
	[pendingState release];
	[authSession release];
	[afterSignIn release];
	[super dealloc];
}


- (void)changed
{
	[[NSNotificationCenter defaultCenter] postNotificationName:SWAccountDidChangeNotification object:self];
}


#pragma mark Where and who

- (NSURL *)serverURL
{
	if (sTestServer)
		return sTestServer;
	NSString *s = [[NSUserDefaults standardUserDefaults] stringForKey:@"SyncServer"];
	if (![s length])
		s = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"SWSyncServer"];
	if (![s isKindOfClass:[NSString class]] || ![s length])
		s = kSWDefaultServer;
	while ([s hasSuffix:@"/"])
		s = [s substringToIndex:[s length] - 1];
	NSURL *url = [NSURL URLWithString:s];
	// Tokens only ever go to an https server (or this Mac, for testing)
	NSString *scheme = [[url scheme] lowercaseString];
	NSString *host = [[url host] lowercaseString];
	BOOL local = [host isEqualToString:@"localhost"] || [host isEqualToString:@"127.0.0.1"];
	if (!url || !host || !([scheme isEqualToString:@"https"] || ([scheme isEqualToString:@"http"] && local)))
		url = [NSURL URLWithString:kSWDefaultServer];
	return url;
}


- (BOOL)isSignedIn		{ return token != nil; }
- (BOOL)isSigningIn		{ return signingIn; }
- (NSArray *)boards		{ return boards ? boards : [NSArray array]; }

- (BOOL)isSubscribed
{
	return [[me objectForKey:@"subscribed"] boolValue];
}


- (NSString *)email
{
	id e = [me objectForKey:@"email"];
	if ([e isKindOfClass:[NSString class]] && [e length])
		return e;
	id n = [me objectForKey:@"name"];
	if ([n isKindOfClass:[NSString class]] && [n length])
		return n;
	return nil;
}


#pragma mark Keychain

- (NSString *)keychainAccount
{
	NSURL *u = [self serverURL];
	return [u port] ? [NSString stringWithFormat:@"%@:%@", [u host], [u port]] : [u host];
}


- (NSDictionary *)keychainQuery
{
	return [NSDictionary dictionaryWithObjectsAndKeys:(id)kSecClassGenericPassword, (id)kSecClass,
			kSWKeychainService, (id)kSecAttrService, [self keychainAccount], (id)kSecAttrAccount, nil];
}


- (NSString *)readToken
{
	if (sTestServer)
		return sTestToken;
	NSMutableDictionary *q = [[[self keychainQuery] mutableCopy] autorelease];
	[q setObject:(id)kCFBooleanTrue forKey:(id)kSecReturnData];
	[q setObject:(id)kSecMatchLimitOne forKey:(id)kSecMatchLimit];
	CFTypeRef result = NULL;
	if (SecItemCopyMatching((CFDictionaryRef)q, &result) != errSecSuccess || !result)
		return nil;
	NSString *t = [[[NSString alloc] initWithData:(NSData *)result encoding:NSUTF8StringEncoding] autorelease];
	CFRelease(result);
	return [t length] ? t : nil;
}


- (void)storeToken:(NSString *)t
{
	[token release];
	token = [t copy];
	if (sTestServer)
		return;
	SecItemDelete((CFDictionaryRef)[self keychainQuery]);
	if (!t)
		return;
	NSMutableDictionary *add = [[[self keychainQuery] mutableCopy] autorelease];
	[add setObject:[t dataUsingEncoding:NSUTF8StringEncoding] forKey:(id)kSecValueData];
	[add setObject:@"Compartmentalize Sync" forKey:(id)kSecAttrLabel];
	[add setObject:(id)kSecAttrAccessibleAfterFirstUnlock forKey:(id)kSecAttrAccessible];
	SecItemAdd((CFDictionaryRef)add, NULL);
}


#pragma mark Signing in

- (void)signInThen:(void (^)(BOOL))then
{
	if (token)
	{
		if (then)
			then(YES);
		return;
	}
	if (then)
		[afterSignIn addObject:[[then copy] autorelease]];
	if (signingIn)
		return;
	signingIn = YES;
	[pendingState release];
	pendingState = [SWRandomState() copy];
	[self changed];

	NSURLComponents *c = [NSURLComponents componentsWithURL:[[self serverURL] URLByAppendingPathComponent:@"api/auth/app/handoff"]
									resolvingAgainstBaseURL:NO];
	[c setQueryItems:[NSArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"state" value:pendingState]]];

	ASWebAuthenticationSession *s = [[ASWebAuthenticationSession alloc] initWithURL:[c URL] callbackURLScheme:@"compartment"
		completionHandler:^(NSURL *callbackURL, NSError *error) {
			dispatch_async(dispatch_get_main_queue(), ^{
				if (callbackURL)
					[self handleCallbackURL:callbackURL];
				else if (signingIn)
					[self finishSignIn:NO];
			});
		}];
	[s setPresentationContextProvider:self];
	[s setPrefersEphemeralWebBrowserSession:NO];
	[authSession release];
	authSession = s;
	if (![s start])
	{
		// No sheet (no window to hang it on): the browser does it instead
		[authSession release];
		authSession = nil;
		[[NSWorkspace sharedWorkspace] openURL:[c URL]];
	}
}


- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session
{
#if TARGET_OS_IPHONE
	for (UIScene *scene in [[UIApplication sharedApplication] connectedScenes])
		if ([scene isKindOfClass:[UIWindowScene class]])
			for (UIWindow *w in [(UIWindowScene *)scene windows])
				if ([w isKeyWindow])
					return w;
	return [[[[[UIApplication sharedApplication] connectedScenes] anyObject] windows] firstObject];
#else
	NSWindow *w = [NSApp keyWindow];
	if (!w)
		w = [NSApp mainWindow];
	if (!w)
		w = [[NSApp orderedWindows] firstObject];
	return w;
#endif
}


- (BOOL)handleCallbackURL:(NSURL *)url
{
	if (![[[url scheme] lowercaseString] isEqualToString:@"compartment"] || ![[[url host] lowercaseString] isEqualToString:@"auth"])
		return NO;
	NSString *state = SWQueryValue(url, @"state");
	NSString *code = SWQueryValue(url, @"code");
	if (!signingIn || !pendingState || ![state isEqualToString:pendingState] || ![code length])
		return YES;	// not the sign-in we started; ignore it
	[pendingState release];
	pendingState = nil;
	[authSession cancel];
	[authSession release];
	authSession = nil;
	[self tradeCode:code];
	return YES;
}


- (void)tradeCode:(NSString *)code
{
	NSString *device = [[NSHost currentHost] localizedName];
	NSDictionary *body = [NSDictionary dictionaryWithObjectsAndKeys:code, @"code", device ? device : @"Mac", @"device", nil];
	[self sendJSON:@"POST" path:@"/api/auth/app/token" body:body completion:^(NSInteger status, id json, NSString *problem) {
		NSString *t = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"token"] : nil;
		if (status == 200 && [t isKindOfClass:[NSString class]] && [t length])
		{
			[self storeToken:t];
			[self refresh];
			[self finishSignIn:YES];
		}
		else
			[self finishSignIn:NO];
	}];
}


- (void)finishSignIn:(BOOL)ok
{
	signingIn = NO;
	[pendingState release];
	pendingState = nil;
	[authSession release];
	authSession = nil;
	NSArray *waiting = [[afterSignIn copy] autorelease];
	[afterSignIn removeAllObjects];
	[self changed];
	for (void (^then)(BOOL) in waiting)
		then(ok && token != nil);
}


- (void)signOut
{
	if (token)
		[self send:@"POST" path:@"/api/auth/signout" body:nil headers:nil timeout:15 completion:nil];
	[self storeToken:nil];
	[me release];
	me = nil;
	[boards release];
	boards = nil;
	[self changed];
}


- (void)refresh
{
	if (!token)
		return;
	[self sendJSON:@"GET" path:@"/api/me" body:nil completion:^(NSInteger status, id json, NSString *problem) {
		if (status == 200 && [json isKindOfClass:[NSDictionary class]])
		{
			if ([[json objectForKey:@"signedIn"] boolValue])
			{
				[me release];
				me = [json retain];
			}
			else
			{
				[self storeToken:nil];
				[me release];
				me = nil;
			}
			[self changed];
		}
	}];
	if (loadingBoards)
		return;
	loadingBoards = YES;
	[self sendJSON:@"GET" path:@"/api/boards" body:nil completion:^(NSInteger status, id json, NSString *problem) {
		loadingBoards = NO;
		NSArray *list = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"boards"] : nil;
		if (status == 200 && [list isKindOfClass:[NSArray class]])
		{
			NSMutableArray *clean = [NSMutableArray array];
			for (NSDictionary *b in list)
				if ([b isKindOfClass:[NSDictionary class]] && [[b objectForKey:@"id"] isKindOfClass:[NSString class]]
					&& [[b objectForKey:@"name"] isKindOfClass:[NSString class]])
					[clean addObject:b];
			[boards release];
			boards = [clean retain];
			[self changed];
		}
	}];
}


- (void)openWebPage:(NSString *)path
{
	NSURL *url = [NSURL URLWithString:path relativeToURL:[self serverURL]];
	if (url)
		[[NSWorkspace sharedWorkspace] openURL:[url absoluteURL]];
}


#pragma mark Requests

- (void)send:(NSString *)method path:(NSString *)path body:(id)body headers:(NSDictionary *)headers
	 timeout:(NSTimeInterval)timeout completion:(SWAccountResponse)done
{
	NSURL *url = [NSURL URLWithString:path relativeToURL:[self serverURL]];
	NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[url absoluteURL]
													   cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
												   timeoutInterval:timeout > 0 ? timeout : 30];
	[req setHTTPMethod:method];
	if (token)
		[req setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
	if ([body isKindOfClass:[NSData class]])
	{
		[req setHTTPBody:body];
		[req setValue:@"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
	}
	else if (body)
	{
		[req setHTTPBody:[NSJSONSerialization dataWithJSONObject:body options:0 error:NULL]];
		[req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
	}
	for (NSString *h in headers)
		[req setValue:[headers objectForKey:h] forHTTPHeaderField:h];

	NSString *sentToken = [[token copy] autorelease];
	done = [[done copy] autorelease];
	NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
		completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
			dispatch_async(dispatch_get_main_queue(), ^{
				NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
				NSInteger status = http ? [http statusCode] : 0;
				NSString *problem = nil;
				if (!http)
					problem = [error code] == NSURLErrorTimedOut ? NSLocalizedString(@"The server took too long", nil)
						: NSLocalizedString(@"Can't reach the server", nil);
				else if (status >= 400)
				{
					id j = [data length] ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
					id e = [j isKindOfClass:[NSDictionary class]] ? [j objectForKey:@"error"] : nil;
					problem = [e isKindOfClass:[NSString class]] ? e : [NSHTTPURLResponse localizedStringForStatusCode:status];
				}
				// The token stopped working (signed out on the web): forget it
				if (status == 401 && sentToken && [sentToken isEqualToString:token])
				{
					[self storeToken:nil];
					[me release];
					me = nil;
					[self changed];
				}
				if (done)
					done(status, data, [http allHeaderFields], problem);
			});
		}];
	[task resume];
}


- (void)sendJSON:(NSString *)method path:(NSString *)path body:(id)body completion:(SWAccountJSON)done
{
	done = [[done copy] autorelease];
	[self send:method path:path body:body headers:[NSDictionary dictionaryWithObject:@"application/json" forKey:@"Accept"]
	   timeout:30 completion:^(NSInteger status, NSData *data, NSDictionary *headers, NSString *problem) {
		   id json = [data length] ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
		   if (done)
			   done(status, json, problem);
	   }];
}

@end
