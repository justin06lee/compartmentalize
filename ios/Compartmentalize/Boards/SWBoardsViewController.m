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


#import "SWBoardsViewController.h"
#import "SWBoardViewController.h"
#import "SWDocument.h"
#import "SWDocument+iOS.h"
#import "SWShareSession.h"
#import "SWAccount.h"
#import "SWAppearance.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static SWBoardsViewController *sShared;


@interface SWBoardCell : UICollectionViewCell
@property (retain) UIImageView *picture;
@property (retain) UILabel *title;
@property (retain) UILabel *detail;
@end

@implementation SWBoardCell
@synthesize picture, title, detail;
- (id)initWithFrame:(CGRect)frame
{
	if ((self = [super initWithFrame:frame]))
	{
		picture = [[UIImageView alloc] init];
		[picture setContentMode:UIViewContentModeScaleAspectFit];
		[picture setBackgroundColor:[UIColor secondarySystemBackgroundColor]];
		[[picture layer] setCornerRadius:14];
		[[picture layer] setCornerCurve:kCACornerCurveContinuous];
		[[picture layer] setBorderWidth:1.0 / [[UIScreen mainScreen] scale]];
		[[picture layer] setBorderColor:[[UIColor separatorColor] CGColor]];
		[picture setClipsToBounds:YES];
		[picture setTintColor:[UIColor tertiaryLabelColor]];
		title = [[UILabel alloc] init];
		[title setFont:[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]];
		[title setTextColor:[UIColor labelColor]];
		detail = [[UILabel alloc] init];
		[detail setFont:[UIFont systemFontOfSize:12]];
		[detail setTextColor:[UIColor secondaryLabelColor]];
		for (UIView *v in @[picture, title, detail])
			[[self contentView] addSubview:v];
	}
	return self;
}
- (void)layoutSubviews
{
	[super layoutSubviews];
	CGFloat w = CGRectGetWidth([[self contentView] bounds]);
	[picture setFrame:CGRectMake(0, 0, w, w * 0.75)];
	[title setFrame:CGRectMake(2, w * 0.75 + 8, w - 4, 18)];
	[detail setFrame:CGRectMake(2, w * 0.75 + 27, w - 4, 15)];
}
- (void)dealloc
{
	[picture release];
	[title release];
	[detail release];
	[super dealloc];
}
@end


@interface SWBoardsViewController () <UIDocumentPickerDelegate>
@end

@implementation SWBoardsViewController
{
	NSArray *files;			// NSURLs, newest first
	NSMutableSet *opening;	// cloud board ids on their way
	UILabel *empty;
}

+ (SWBoardsViewController *)shared
{
	return sShared;
}

+ (NSURL *)boardsFolder
{
	return [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
}

+ (NSURL *)thumbnailURLForBoard:(NSURL *)board
{
	NSURL *caches = [[[NSFileManager defaultManager] URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask] firstObject];
	NSURL *dir = [caches URLByAppendingPathComponent:@"Thumbnails" isDirectory:YES];
	[[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:NULL];
	return [dir URLByAppendingPathComponent:[[board lastPathComponent] stringByAppendingPathExtension:@"png"]];
}

// Boards that live elsewhere (joined, or kept in the cloud) are worked on in a scratch file
+ (NSURL *)scratchURL
{
	NSURL *caches = [[[NSFileManager defaultManager] URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask] firstObject];
	NSURL *dir = [caches URLByAppendingPathComponent:@"Shared" isDirectory:YES];
	[[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:NULL];
	return [dir URLByAppendingPathComponent:[[[NSUUID UUID] UUIDString] stringByAppendingPathExtension:@"compartment"]];
}

- (id)init
{
	UICollectionViewFlowLayout *layout = [[[UICollectionViewFlowLayout alloc] init] autorelease];
	[layout setMinimumInteritemSpacing:16];
	[layout setMinimumLineSpacing:22];
	[layout setSectionInset:UIEdgeInsetsMake(12, 20, 28, 20)];
	[layout setHeaderReferenceSize:CGSizeMake(0, 34)];
	if ((self = [super initWithCollectionViewLayout:layout]))
	{
		sShared = self;
		opening = [[NSMutableSet alloc] init];
		[self setTitle:NSLocalizedString(@"Boards", nil)];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountChanged:) name:SWAccountDidChangeNotification object:nil];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(wentToBackground:) name:UISceneDidEnterBackgroundNotification object:nil];
	}
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[files release];
	[opening release];
	[empty release];
	[super dealloc];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	[[self navigationItem] setLargeTitleDisplayMode:UINavigationItemLargeTitleDisplayModeAlways];
	[[self collectionView] setBackgroundColor:[UIColor systemBackgroundColor]];
	[[self collectionView] registerClass:[SWBoardCell class] forCellWithReuseIdentifier:@"board"];
	[[self collectionView] registerClass:[UICollectionReusableView class] forSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"header"];
	[[self collectionView] setAlwaysBounceVertical:YES];
	UIBarButtonItem *add = [[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] style:UIBarButtonItemStylePlain
															 target:self action:@selector(newBoardTapped:)] autorelease];
	[add setAccessibilityLabel:NSLocalizedString(@"New Board", nil)];
	UIBarButtonItem *more = [[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:nil] autorelease];
	[[self navigationItem] setRightBarButtonItems:@[add, more]];
	[self refreshMenu];
	empty = [[UILabel alloc] init];
	[empty setNumberOfLines:0];
	[empty setTextAlignment:NSTextAlignmentCenter];
	[empty setTextColor:[UIColor secondaryLabelColor]];
	[empty setText:NSLocalizedString(@"No boards yet.\nTap + to start one.", nil)];
	[[self collectionView] setBackgroundView:empty];
	UIRefreshControl *refresh = [[[UIRefreshControl alloc] init] autorelease];
	[refresh addTarget:self action:@selector(pulled:) forControlEvents:UIControlEventValueChanged];
	[[self collectionView] setRefreshControl:refresh];
	[self reload];
	if ([[SWAccount shared] isSignedIn])
		[[SWAccount shared] refresh];
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	[self reload];
}

- (void)viewWillLayoutSubviews
{
	[super viewWillLayoutSubviews];
	CGFloat w = CGRectGetWidth([[self collectionView] bounds]) - 40;
	NSInteger columns = MAX(2, (NSInteger)floor((w + 16) / 196));
	CGFloat side = floor((w - (columns - 1) * 16) / columns);
	[(UICollectionViewFlowLayout *)[self collectionViewLayout] setItemSize:CGSizeMake(side, side * 0.75 + 46)];
}

- (void)pulled:(UIRefreshControl *)r
{
	[self reload];
	if ([[SWAccount shared] isSignedIn])
		[[SWAccount shared] refresh];
	[r endRefreshing];
}

- (void)accountChanged:(NSNotification *)n
{
	[self refreshMenu];
	[[self collectionView] reloadData];
}

- (void)reload
{
	NSArray *all = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:[SWBoardsViewController boardsFolder]
												 includingPropertiesForKeys:@[NSURLContentModificationDateKey]
																	options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL];
	NSMutableArray *boards = [NSMutableArray array];
	for (NSURL *u in all)
		if ([[[u pathExtension] lowercaseString] isEqualToString:@"compartment"])
			[boards addObject:u];
	[boards sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
		NSDate *da = nil, *db = nil;
		[a getResourceValue:&da forKey:NSURLContentModificationDateKey error:NULL];
		[b getResourceValue:&db forKey:NSURLContentModificationDateKey error:NULL];
		return [db compare:da ? da : [NSDate distantPast]];
	}];
	[files release];
	files = [boards copy];
	[[self collectionView] reloadData];
}

- (NSArray *)cloudBoards
{
	return [[SWAccount shared] isSignedIn] ? [[SWAccount shared] boards] : @[];
}

- (void)refreshMenu
{
	__block SWBoardsViewController *me = self;
	SWAccount *account = [SWAccount shared];
	NSMutableArray *items = [NSMutableArray array];
	[items addObject:[UIAction actionWithTitle:NSLocalizedString(@"Open from Files", nil) image:[UIImage systemImageNamed:@"folder"]
									identifier:nil handler:^(UIAction *a) { [me pickFile]; }]];
	[items addObject:[UIAction actionWithTitle:NSLocalizedString(@"Join with an Invite Link", nil) image:[UIImage systemImageNamed:@"person.badge.plus"]
									identifier:nil handler:^(UIAction *a) { [me askForInvite]; }]];
	NSMutableArray *looks = [NSMutableArray array];
	for (NSArray *m in @[ @[@(SWAppearanceSystem), NSLocalizedString(@"System", nil)], @[@(SWAppearanceLight), NSLocalizedString(@"Light", nil)],
						  @[@(SWAppearanceDark), NSLocalizedString(@"Dark", nil)] ])
	{
		UIAction *a = [UIAction actionWithTitle:[m objectAtIndex:1] image:nil identifier:nil handler:^(UIAction *x) {
			SWSetAppearanceMode((SWAppearanceMode)[[m objectAtIndex:0] integerValue]);
			[me refreshMenu];
		}];
		[a setState:SWCurrentAppearanceMode() == [[m objectAtIndex:0] integerValue] ? UIMenuElementStateOn : UIMenuElementStateOff];
		[looks addObject:a];
	}
	[items addObject:[UIMenu menuWithTitle:NSLocalizedString(@"Appearance", nil) image:[UIImage systemImageNamed:@"circle.lefthalf.filled"]
								identifier:nil options:0 children:looks]];
	if ([account isSignedIn])
	{
		[items addObject:[UIAction actionWithTitle:[account email] ? [account email] : NSLocalizedString(@"Account", nil)
											 image:[UIImage systemImageNamed:@"person.crop.circle"] identifier:nil
										   handler:^(UIAction *a) { [account openWebPage:@"/account"]; }]];
		[items addObject:[UIAction actionWithTitle:NSLocalizedString(@"Sign Out", nil) image:[UIImage systemImageNamed:@"rectangle.portrait.and.arrow.right"]
										identifier:nil handler:^(UIAction *a) { [account signOut]; }]];
	}
	else
		[items addObject:[UIAction actionWithTitle:NSLocalizedString(@"Sign In for Cloud Boards", nil) image:[UIImage systemImageNamed:@"person.crop.circle"]
										identifier:nil handler:^(UIAction *a) { [account signInThen:^(BOOL ok) { [me refreshMenu]; }]; }]];
	[[[[self navigationItem] rightBarButtonItems] lastObject] setMenu:[UIMenu menuWithTitle:@"" children:items]];
}


#pragma mark The grid

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)collectionView
{
	return 2;
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section
{
	NSInteger n = section == 0 ? (NSInteger)[[self cloudBoards] count] : (NSInteger)[files count];
	[empty setHidden:[files count] + [[self cloudBoards] count] > 0];
	return n;
}

- (CGSize)collectionView:(UICollectionView *)cv layout:(UICollectionViewLayout *)layout referenceSizeForHeaderInSection:(NSInteger)section
{
	BOOL shown = section == 0 ? [[self cloudBoards] count] > 0 : ([files count] > 0 && [[self cloudBoards] count] > 0);
	return shown ? CGSizeMake(CGRectGetWidth([cv bounds]), 34) : CGSizeZero;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)cv viewForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)indexPath
{
	UICollectionReusableView *v = [cv dequeueReusableSupplementaryViewOfKind:kind withReuseIdentifier:@"header" forIndexPath:indexPath];
	UILabel *label = [[v subviews] firstObject];
	if (![label isKindOfClass:[UILabel class]])
	{
		label = [[[UILabel alloc] initWithFrame:CGRectInset([v bounds], 22, 0)] autorelease];
		[label setAutoresizingMask:UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight];
		[label setFont:[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]];
		[label setTextColor:[UIColor secondaryLabelColor]];
		[v addSubview:label];
	}
	[label setText:[indexPath section] == 0 ? NSLocalizedString(@"In the cloud", nil) : NSLocalizedString(@"On this device", nil)];
	return v;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath
{
	SWBoardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"board" forIndexPath:indexPath];
	if ([indexPath section] == 0)
	{
		NSDictionary *board = [[self cloudBoards] objectAtIndex:(NSUInteger)[indexPath item]];
		[[cell title] setText:[board objectForKey:@"name"] ? [board objectForKey:@"name"] : NSLocalizedString(@"Cloud board", nil)];
		NSString *owner = [board objectForKey:@"owner"];
		[[cell detail] setText:[owner isKindOfClass:[NSString class]] ? owner : NSLocalizedString(@"Cloud board", nil)];
		[[cell picture] setContentMode:UIViewContentModeCenter];
		[[cell picture] setImage:[UIImage systemImageNamed:@"icloud" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:30]]];
		return cell;
	}
	NSURL *url = [files objectAtIndex:(NSUInteger)[indexPath item]];
	[[cell title] setText:[[url lastPathComponent] stringByDeletingPathExtension]];
	NSDate *date = nil;
	[url getResourceValue:&date forKey:NSURLContentModificationDateKey error:NULL];
	[[cell detail] setText:date ? [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle] : @""];
	UIImage *thumb = [UIImage imageWithContentsOfFile:[[SWBoardsViewController thumbnailURLForBoard:url] path]];
	[[cell picture] setContentMode:thumb ? UIViewContentModeScaleAspectFit : UIViewContentModeCenter];
	[[cell picture] setImage:thumb ? thumb : [UIImage systemImageNamed:@"square.on.square.dashed" withConfiguration:
											  [UIImageSymbolConfiguration configurationWithPointSize:30]]];
	return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath
{
	if ([indexPath section] == 0)
		[self openCloudBoard:[[self cloudBoards] objectAtIndex:(NSUInteger)[indexPath item]]];
	else
		[self openBoardAtURL:[files objectAtIndex:(NSUInteger)[indexPath item]]];
}

- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)cv contextMenuConfigurationForItemsAtIndexPaths:(NSArray *)paths point:(CGPoint)point
{
	NSIndexPath *ip = [paths firstObject];
	if ([paths count] != 1 || [ip section] != 1)
		return nil;
	NSURL *url = [files objectAtIndex:(NSUInteger)[ip item]];
	__block SWBoardsViewController *me = self;
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *suggested) {
		UIAction *rename = [UIAction actionWithTitle:NSLocalizedString(@"Rename", nil) image:[UIImage systemImageNamed:@"pencil"] identifier:nil
											 handler:^(UIAction *a) { [me renameBoard:url]; }];
		UIAction *dup = [UIAction actionWithTitle:NSLocalizedString(@"Duplicate", nil) image:[UIImage systemImageNamed:@"plus.square.on.square"] identifier:nil
										  handler:^(UIAction *a) {
			NSURL *copy = [me freshBoardURLNamed:[NSString stringWithFormat:NSLocalizedString(@"%@ copy", nil), [[url lastPathComponent] stringByDeletingPathExtension]]];
			[[NSFileManager defaultManager] copyItemAtURL:url toURL:copy error:NULL];
			[[NSFileManager defaultManager] copyItemAtURL:[SWBoardsViewController thumbnailURLForBoard:url]
													toURL:[SWBoardsViewController thumbnailURLForBoard:copy] error:NULL];
			[me reload];
		}];
		UIAction *share = [UIAction actionWithTitle:NSLocalizedString(@"Share", nil) image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil
											handler:^(UIAction *a) {
			UIActivityViewController *s = [[[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil] autorelease];
			[[s popoverPresentationController] setSourceView:[[me collectionView] cellForItemAtIndexPath:ip]];
			[me presentViewController:s animated:YES completion:nil];
		}];
		UIAction *del = [UIAction actionWithTitle:NSLocalizedString(@"Delete", nil) image:[UIImage systemImageNamed:@"trash"] identifier:nil
										  handler:^(UIAction *a) {
			[[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
			[[NSFileManager defaultManager] removeItemAtURL:[SWBoardsViewController thumbnailURLForBoard:url] error:NULL];
			[me reload];
		}];
		[del setAttributes:UIMenuElementAttributesDestructive];
		return [UIMenu menuWithTitle:@"" children:@[rename, dup, share, del]];
	}];
}

- (void)renameBoard:(NSURL *)url
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Rename Board", nil) message:nil
															 preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *f) { [f setText:[[url lastPathComponent] stringByDeletingPathExtension]]; }];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
	__block SWBoardsViewController *me = self;
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Rename", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		NSString *name = [[[[alert textFields] firstObject] text] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:"]] componentsJoinedByString:@"-"];
		if (![name length])
			return;
		NSURL *to = [me freshBoardURLNamed:name];
		if ([[NSFileManager defaultManager] moveItemAtURL:url toURL:to error:NULL])
			[[NSFileManager defaultManager] moveItemAtURL:[SWBoardsViewController thumbnailURLForBoard:url]
													toURL:[SWBoardsViewController thumbnailURLForBoard:to] error:NULL];
		[me reload];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}


#pragma mark Opening

- (NSURL *)freshBoardURLNamed:(NSString *)base
{
	NSURL *dir = [SWBoardsViewController boardsFolder];
	NSURL *url = [dir URLByAppendingPathComponent:[base stringByAppendingPathExtension:@"compartment"]];
	for (NSInteger n = 2; [[NSFileManager defaultManager] fileExistsAtPath:[url path]]; n++)
		url = [dir URLByAppendingPathComponent:[[NSString stringWithFormat:@"%@ %ld", base, (long)n] stringByAppendingPathExtension:@"compartment"]];
	return url;
}

- (void)newBoardTapped:(id)sender
{
	[self newBoard];
}

- (void)newBoard
{
	NSURL *url = [self freshBoardURLNamed:NSLocalizedString(@"Untitled", nil)];
	SWDocument *doc = [[[SWDocument alloc] initWithFileURL:url] autorelease];
	[self presentDocument:doc session:nil isNew:YES];
}

- (void)openBoardAtURL:(NSURL *)url
{
	SWDocument *doc = [[[SWDocument alloc] initWithFileURL:url] autorelease];
	__block SWBoardsViewController *me = self;
	[doc openWithCompletionHandler:^(BOOL ok) {
		if (ok)
			[me presentDocument:doc session:nil isNew:NO];
		else
			[me showProblem:NSLocalizedString(@"That board couldn't be opened", nil)];
	}];
}

- (void)presentDocument:(SWDocument *)doc session:(SWShareSession *)session isNew:(BOOL)isNew
{
	if ([self presentedViewController])
	{
		// Another board is open: it goes first
		UIViewController *top = [self presentedViewController];
		if ([top isKindOfClass:[SWBoardViewController class]])
		{
			__block SWBoardsViewController *me = self;
			[(SWBoardViewController *)top setOnClose:^(SWBoardViewController *c) {
				[me boardClosed:c];
				[me dismissViewControllerAnimated:NO completion:^{ [me presentDocument:doc session:session isNew:isNew]; }];
			}];
			[(SWBoardViewController *)top closeBoard];
			return;
		}
		[self dismissViewControllerAnimated:NO completion:nil];
	}
	SWBoardViewController *vc = [[[SWBoardViewController alloc] initWithDocument:doc] autorelease];
	__block SWBoardsViewController *me = self;
	[vc setOnClose:^(SWBoardViewController *c) {
		[me boardClosed:c];
		[me dismissViewControllerAnimated:YES completion:nil];
	}];
	[self presentViewController:vc animated:YES completion:^{
		if (session)
			[doc adoptShareSession:session];
		if (isNew)
			[doc saveToURL:[doc fileURL] forSaveOperation:UIDocumentSaveForCreating completionHandler:^(BOOL ok) { [me reload]; }];
	}];
}

- (BOOL)saveThumbnailOfDocument:(SWDocument *)doc
{
	NSURL *url = [doc fileURL];
	if (![[[url URLByDeletingLastPathComponent] path] isEqualToString:[[SWBoardsViewController boardsFolder] path]])
		return NO;
	NSData *png = UIImagePNGRepresentation([doc thumbnailOfSize:480]);
	NSURL *thumb = [SWBoardsViewController thumbnailURLForBoard:url];
	if (png)
		[png writeToURL:thumb atomically:YES];
	else
		[[NSFileManager defaultManager] removeItemAtURL:thumb error:NULL];
	return YES;
}

// Leaving the app with a board open: its picture is kept too, in case it's never closed
- (void)wentToBackground:(NSNotification *)n
{
	UIViewController *top = [self presentedViewController];
	if ([top isKindOfClass:[SWBoardViewController class]])
		[self saveThumbnailOfDocument:[(SWBoardViewController *)top document]];
}

- (void)boardClosed:(SWBoardViewController *)c
{
	SWDocument *doc = [c document];
	NSURL *url = [doc fileURL];
	if (![self saveThumbnailOfDocument:doc])
		[[NSFileManager defaultManager] removeItemAtURL:url error:NULL];	// a scratch copy of a shared board
	[self reload];
}

- (void)showProblem:(NSString *)problem
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:problem message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
	UIViewController *top = self;
	while ([top presentedViewController])
		top = [top presentedViewController];
	[top presentViewController:alert animated:YES completion:nil];
}


#pragma mark From elsewhere

- (void)pickFile
{
	NSArray *types = @[[UTType typeWithIdentifier:kSWCanvasDocumentType], UTTypePNG, UTTypeJPEG];
	UIDocumentPickerViewController *picker = [[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES] autorelease];
	[picker setDelegate:self];
	[self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
	if ([urls count])
		[self openFileURL:[urls firstObject]];
}

- (void)openFileURL:(NSURL *)url
{
	BOOL scoped = [url startAccessingSecurityScopedResource];
	NSData *data = [NSData dataWithContentsOfURL:url];
	if (scoped)
		[url stopAccessingSecurityScopedResource];
	if (!data)
	{
		[self showProblem:NSLocalizedString(@"That file couldn't be read", nil)];
		return;
	}
	NSString *ext = [[url pathExtension] lowercaseString];
	BOOL isBoard = [ext isEqualToString:@"compartment"];
	NSURL *dest = [self freshBoardURLNamed:[[url lastPathComponent] stringByDeletingPathExtension]];
	SWDocument *doc = [[[SWDocument alloc] initWithFileURL:dest] autorelease];
	NSError *error = nil;
	// A picture becomes the corner of a new board
	if (![doc readFromData:data ofType:isBoard ? kSWCanvasDocumentType : @"public.image" error:&error])
	{
		[self showProblem:NSLocalizedString(@"That file couldn't be opened", nil)];
		return;
	}
	[self presentDocument:doc session:nil isNew:YES];
}

- (void)askForInvite
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Join a board", nil)
																	message:NSLocalizedString(@"Paste the link a friend sent you", nil)
															 preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
		[f setPlaceholder:@"https://… or compartment://…"];
		NSString *clip = [[UIPasteboard generalPasteboard] hasStrings] ? [[UIPasteboard generalPasteboard] string] : nil;
		if ([clip rangeOfString:@"/join/"].location != NSNotFound || [clip hasPrefix:@"compartment://"])
			[f setText:clip];
	}];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
	__block SWBoardsViewController *me = self;
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Join", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[me joinInvite:[[[alert textFields] firstObject] text]];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}


#pragma mark Shared and cloud boards

- (void)openJoinedBoard:(NSData *)board named:(NSString *)name session:(SWShareSession *)s
{
	NSURL *scratch = [[[SWBoardsViewController scratchURL] URLByDeletingLastPathComponent]
					  URLByAppendingPathComponent:[[name ? name : @"Board" stringByReplacingOccurrencesOfString:@"/" withString:@"-"]
												   stringByAppendingPathExtension:@"compartment"]];
	[[NSFileManager defaultManager] removeItemAtURL:scratch error:NULL];
	SWDocument *doc = [[[SWDocument alloc] initWithFileURL:scratch] autorelease];
	NSError *error = nil;
	// A cloud board that never had a snapshot starts blank
	if ([board length] && ![doc readFromData:board ofType:kSWCanvasDocumentType error:&error])
	{
		[s stop];
		[self showProblem:NSLocalizedString(@"That board couldn't be opened", nil)];
		return;
	}
	[doc setReplacesBlankWindow:YES];
	[self presentDocument:doc session:s isNew:NO];
}

- (void)follow:(SWShareSession *)session
{
	[session retain];
	__block id token = nil;
	__block SWBoardsViewController *me = self;
	token = [[[NSNotificationCenter defaultCenter] addObserverForName:SWShareSessionDidChangeNotification object:session queue:nil
														   usingBlock:^(NSNotification *n) {
		if ([session state] == SWShareEnded && ![session document])
		{
			if ([session cloudBoardID])
				[me->opening removeObject:[session cloudBoardID]];
			[me showProblem:[session problem] ? [session problem] : NSLocalizedString(@"Couldn't reach the board", nil)];
			[[NSNotificationCenter defaultCenter] removeObserver:token];
			[token release];
			[session release];
		}
		else if ([session document])
		{
			[[NSNotificationCenter defaultCenter] removeObserver:token];
			[token release];
			[session release];
		}
	}] retain];
	[session start];
}

+ (NSString *)cloudInviteToken:(NSString *)text
{
	NSString *t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSString *lower = [t lowercaseString];
	NSRange r = NSMakeRange(NSNotFound, 0);
	if ([lower hasPrefix:@"compartment://board/"])
		r = [t rangeOfString:@"board/"];
	else if ([lower hasPrefix:@"https://"] || [lower hasPrefix:@"http://"])
		r = [t rangeOfString:@"/join/"];
	if (r.location == NSNotFound)
		return nil;
	t = [t substringFromIndex:NSMaxRange(r)];
	NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"];
	NSUInteger end = 0;
	while (end < [t length] && [ok characterIsMember:[t characterAtIndex:end]])
		end++;
	t = [t substringToIndex:end];
	return [t length] >= 16 && [t length] <= 100 ? t : nil;
}

- (void)joinInvite:(NSString *)invite
{
	if (![invite length])
		return;
	NSString *token = [SWBoardsViewController cloudInviteToken:invite];
	__block SWBoardsViewController *me = self;
	if (token)
	{
		SWAccount *account = [SWAccount shared];
		[account signInThen:^(BOOL ok) {
			if (!ok)
			{
				[me showProblem:NSLocalizedString(@"Sign in to join this board", nil)];
				return;
			}
			[account sendJSON:@"POST" path:@"/api/boards/join" body:@{@"token": token} completion:^(NSInteger status, id json, NSString *problem) {
				if (status != 200 || ![json isKindOfClass:[NSDictionary class]])
				{
					[me showProblem:problem ? problem : NSLocalizedString(@"That invite doesn't work any more", nil)];
					return;
				}
				[account refresh];
				[me openCloudBoard:json];
			}];
		}];
		return;
	}
	SWShareSession *session = [[[SWShareSession alloc] initJoiningInvite:invite whenJoined:^(SWShareSession *s, NSData *board) {
		[me openJoinedBoard:board named:[NSString stringWithFormat:NSLocalizedString(@"%@'s board", nil), [s hostName]] session:s];
	}] autorelease];
	if (!session)
	{
		[self showProblem:NSLocalizedString(@"That isn't an invite link", nil)];
		return;
	}
	[self follow:session];
}

- (void)openCloudBoard:(NSDictionary *)board
{
	NSString *boardID = [board objectForKey:@"id"];
	if (![boardID isKindOfClass:[NSString class]] || [opening containsObject:boardID])
		return;
	[opening addObject:boardID];
	__block SWBoardsViewController *me = self;
	SWShareSession *session = [[[SWShareSession alloc] initOpeningCloudBoard:board whenJoined:^(SWShareSession *s, NSData *data) {
		[me->opening removeObject:boardID];
		[me openJoinedBoard:data named:[s boardName] session:s];
	}] autorelease];
	if (!session)
	{
		[opening removeObject:boardID];
		[self showProblem:NSLocalizedString(@"Couldn't open the board", nil)];
		return;
	}
	[self follow:session];
}

@end
