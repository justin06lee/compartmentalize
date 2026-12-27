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
#import "SWMacLink.h"
#import "SWAppearance.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static SWBoardsViewController *sShared;


@interface SWBoardCell : UICollectionViewCell
@property (retain) UIImageView *picture;
@property (retain) UILabel *title;
@property (retain) UILabel *detail;
@property (copy) NSString *showing;		// a Mac's board: which one, while its picture is on the way
@end

@implementation SWBoardCell
@synthesize picture, title, detail, showing;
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
	[showing release];
	[super dealloc];
}
@end


// A section's name, and under it a line when there's something to say about it
@interface SWBoardsHeader : UICollectionReusableView
@property (retain) UILabel *title;
@property (retain) UILabel *note;
@end

@implementation SWBoardsHeader
@synthesize title, note;
- (id)initWithFrame:(CGRect)frame
{
	if ((self = [super initWithFrame:frame]))
	{
		title = [[UILabel alloc] init];
		[title setFont:[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]];
		[title setTextColor:[UIColor secondaryLabelColor]];
		note = [[UILabel alloc] init];
		[note setFont:[UIFont systemFontOfSize:13]];
		[note setTextColor:[UIColor tertiaryLabelColor]];
		[note setNumberOfLines:2];
		[self addSubview:title];
		[self addSubview:note];
	}
	return self;
}
- (void)layoutSubviews
{
	[super layoutSubviews];
	CGFloat w = CGRectGetWidth([self bounds]) - 44;
	[title setFrame:CGRectMake(22, 0, w, 34)];
	[note setFrame:CGRectMake(22, 30, w, MAX(0, CGRectGetHeight([self bounds]) - 34))];
	[note setHidden:CGRectGetHeight([self bounds]) < 50];
}
- (void)dealloc
{
	[title release];
	[note release];
	[super dealloc];
}
@end


@interface SWBoardsViewController () <UIDocumentPickerDelegate>
@end

@implementation SWBoardsViewController
{
	NSArray *files;			// NSURLs, newest first
	NSMutableSet *opening;	// cloud board ids, and Mac boards, on their way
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
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(macsChanged:) name:SWLinkedMacsDidChangeNotification object:nil];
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
	[[self collectionView] registerClass:[SWBoardsHeader class] forSupplementaryViewOfKind:UICollectionElementKindSectionHeader withReuseIdentifier:@"header"];
	[[self collectionView] setAlwaysBounceVertical:YES];
	UIBarButtonItem *add = [[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] style:UIBarButtonItemStylePlain
															 target:self action:@selector(newBoardTapped:)] autorelease];
	[add setAccessibilityLabel:NSLocalizedString(@"New Board", nil)];
	UIBarButtonItem *more = [[[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:nil] autorelease];
	[more setAccessibilityLabel:NSLocalizedString(@"More", nil)];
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
	[[SWLinkedMacs shared] pause];		// look for the Macs afresh
	[[SWLinkedMacs shared] resume];
	if ([[SWAccount shared] isSignedIn])
		[[SWAccount shared] refresh];
	[r endRefreshing];
}

- (void)accountChanged:(NSNotification *)n
{
	[self refreshMenu];
	[[self collectionView] reloadData];
}

- (void)macsChanged:(NSNotification *)n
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

// The grid, top to bottom: the cloud, each Mac this device is linked to, this device
- (SWLinkedMac *)macForSection:(NSInteger)section
{
	NSArray *macs = [[SWLinkedMacs shared] macs];
	return section >= 1 && section <= (NSInteger)[macs count] ? [macs objectAtIndex:(NSUInteger)section - 1] : nil;
}

- (BOOL)isFilesSection:(NSInteger)section
{
	return section == (NSInteger)[[[SWLinkedMacs shared] macs] count] + 1;
}

// What to say under a Mac's name: only when its boards aren't simply there
- (NSString *)noteForMac:(SWLinkedMac *)mac
{
	if (![mac isConnected])
	{
		// Without Local Network it can still be reached at the addresses it gave, through a VPN; nearby, it can't
		if ([[SWLinkedMacs shared] isNotAllowed])
			return NSLocalizedString(@"Allow Local Network for Compartmentalize in Settings to see its boards.", nil);
		return [[mac boards] count] ? NSLocalizedString(@"Out of reach. Open Compartmentalize on it, on this Wi‑Fi or your VPN.", nil)
									: NSLocalizedString(@"Open Compartmentalize on it, on this Wi‑Fi or your VPN.", nil);
	}
	return [[mac boards] count] ? nil : NSLocalizedString(@"No boards on it yet.", nil);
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
	NSArray *macs = [[SWLinkedMacs shared] macs];
	if (![macs count])
		[items addObject:[UIAction actionWithTitle:NSLocalizedString(@"Connect to a Mac", nil) image:[UIImage systemImageNamed:@"laptopcomputer.and.iphone"]
										identifier:nil handler:^(UIAction *a) { [me explainMacLink]; }]];
	else
	{
		NSMutableArray *each = [NSMutableArray array];
		for (SWLinkedMac *mac in macs)
		{
			UIAction *forget = [UIAction actionWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Forget %@", nil), [mac name]]
												   image:[UIImage systemImageNamed:@"minus.circle"] identifier:nil
												 handler:^(UIAction *a) { [me askToForgetMac:mac]; }];
			[forget setAttributes:UIMenuElementAttributesDestructive];
			[each addObject:forget];
		}
		[each addObject:[UIAction actionWithTitle:NSLocalizedString(@"Connect to Another Mac", nil) image:[UIImage systemImageNamed:@"plus"]
									   identifier:nil handler:^(UIAction *a) { [me explainMacLink]; }]];
		[items addObject:[UIMenu menuWithTitle:NSLocalizedString(@"Macs", nil) image:[UIImage systemImageNamed:@"laptopcomputer.and.iphone"]
									identifier:nil options:0 children:each]];
	}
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
	return 2 + (NSInteger)[[[SWLinkedMacs shared] macs] count];
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section
{
	NSUInteger macs = [[[SWLinkedMacs shared] macs] count];
	[empty setHidden:[files count] + [[self cloudBoards] count] + macs > 0];
	SWLinkedMac *mac = [self macForSection:section];
	if (mac)
		return (NSInteger)[[mac boards] count];
	return section == 0 ? (NSInteger)[[self cloudBoards] count] : (NSInteger)[files count];
}

- (CGSize)collectionView:(UICollectionView *)cv layout:(UICollectionViewLayout *)layout referenceSizeForHeaderInSection:(NSInteger)section
{
	SWLinkedMac *mac = [self macForSection:section];
	if (mac)	// always named, boards or not: it says where they are
		return CGSizeMake(CGRectGetWidth([cv bounds]), [self noteForMac:mac] ? 68 : 34);
	BOOL others = [[self cloudBoards] count] > 0 || [[[SWLinkedMacs shared] macs] count] > 0;
	BOOL shown = section == 0 ? [[self cloudBoards] count] > 0 : ([files count] > 0 && others);
	return shown ? CGSizeMake(CGRectGetWidth([cv bounds]), 34) : CGSizeZero;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)cv viewForSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)indexPath
{
	SWBoardsHeader *v = [cv dequeueReusableSupplementaryViewOfKind:kind withReuseIdentifier:@"header" forIndexPath:indexPath];
	SWLinkedMac *mac = [self macForSection:[indexPath section]];
	if (mac)
	{
		[[v title] setText:[NSString stringWithFormat:NSLocalizedString(@"On %@", nil), [mac name]]];
		[[v note] setText:[self noteForMac:mac]];
	}
	else
	{
		[[v title] setText:[indexPath section] == 0 ? NSLocalizedString(@"In the cloud", nil) : NSLocalizedString(@"On this device", nil)];
		[[v note] setText:nil];
	}
	[v setNeedsLayout];
	return v;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath
{
	SWBoardCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"board" forIndexPath:indexPath];
	[cell setShowing:nil];
	[[cell picture] setAlpha:1];
	[[cell picture] setAccessibilityIdentifier:nil];
	SWLinkedMac *mac = [self macForSection:[indexPath section]];
	if (mac)
	{
		NSDictionary *board = [[mac boards] objectAtIndex:(NSUInteger)[indexPath item]];
		NSString *boardID = [board objectForKey:@"id"];
		[[cell title] setText:[board objectForKey:@"name"]];
		NSDate *date = [board objectForKey:@"modified"];
		[[cell detail] setText:[date isKindOfClass:[NSDate class]] ? [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle
																									   timeStyle:NSDateFormatterShortStyle] : @""];
		[[cell picture] setContentMode:UIViewContentModeCenter];
		[[cell picture] setImage:[UIImage systemImageNamed:@"square.on.square.dashed" withConfiguration:
								  [UIImageSymbolConfiguration configurationWithPointSize:30]]];
		// Dimmed while it's on its way open, and while the Mac can't be reached (a tap says so)
		[[cell picture] setAlpha:([opening containsObject:[[mac serviceName] stringByAppendingString:boardID]] || ![mac isConnected]) ? 0.45 : 1];
		// Its picture: kept from last time, or on its way from the Mac (the cell may show something else by then).
		// Till it comes, the picture of how the board was
		NSData *before = [mac lastPictureOfBoard:board];
		UIImage *was = before ? [UIImage imageWithData:before] : nil;
		if (was)
		{
			[[cell picture] setContentMode:UIViewContentModeScaleAspectFit];
			[[cell picture] setImage:was];
		}
		[cell setShowing:boardID];
		[mac pictureOfBoard:board handler:^(NSData *png) {
			UIImage *image = png ? [UIImage imageWithData:png] : nil;
			if (!image || ![[cell showing] isEqualToString:boardID])
				return;
			[[cell picture] setContentMode:UIViewContentModeScaleAspectFit];
			[[cell picture] setImage:image];
			[[cell picture] setAccessibilityIdentifier:[@"picture:" stringByAppendingString:[board objectForKey:@"name"]]];	// the UI test looks for it
		}];
		return cell;
	}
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
	SWLinkedMac *mac = [self macForSection:[indexPath section]];
	if (mac)
		[self openBoard:[[mac boards] objectAtIndex:(NSUInteger)[indexPath item]] onMac:mac];
	else if ([indexPath section] == 0)
		[self openCloudBoard:[[self cloudBoards] objectAtIndex:(NSUInteger)[indexPath item]]];
	else
		[self openBoardAtURL:[files objectAtIndex:(NSUInteger)[indexPath item]]];
}

- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)cv contextMenuConfigurationForItemsAtIndexPaths:(NSArray *)paths point:(CGPoint)point
{
	NSIndexPath *ip = [paths firstObject];
	if ([paths count] != 1 || ![self isFilesSection:[ip section]])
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
	[self follow:session opening:[session cloudBoardID]];
}

// "key" is what the board is listed under in -opening while it's on its way
- (void)follow:(SWShareSession *)session opening:(NSString *)key
{
	key = [[key copy] autorelease];
	[session retain];
	__block id token = nil;
	__block SWBoardsViewController *me = self;
	token = [[[NSNotificationCenter defaultCenter] addObserverForName:SWShareSessionDidChangeNotification object:session queue:nil
														   usingBlock:^(NSNotification *n) {
		if ([session state] == SWShareEnded && ![session document])
		{
			if (key)
			{
				[me->opening removeObject:key];
				[[me collectionView] reloadData];
			}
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


#pragma mark Boards on a Mac

// A Mac's board isn't copied here: the Mac opens it and this device joins it,
// so what's drawn lands in the Mac's file
- (void)openBoard:(NSDictionary *)board onMac:(SWLinkedMac *)mac
{
	NSString *boardID = [board objectForKey:@"id"];
	NSString *name = [[[board objectForKey:@"name"] copy] autorelease];
	NSString *key = [[mac serviceName] stringByAppendingString:boardID ? boardID : @""];
	if (!boardID || [opening containsObject:key])
		return;
	[opening addObject:key];
	[[self collectionView] reloadData];
	__block SWBoardsViewController *me = self;
	[mac openBoard:board handler:^(NSString *invite, NSString *problem) {
		SWShareSession *session = invite ? [[[SWShareSession alloc] initJoiningInvite:invite whenJoined:^(SWShareSession *s, NSData *data) {
			[me->opening removeObject:key];
			[[me collectionView] reloadData];
			[me openJoinedBoard:data named:name session:s];
		}] autorelease] : nil;
		if (!session)
		{
			[me->opening removeObject:key];
			[[me collectionView] reloadData];
			[me showProblem:problem ? problem : NSLocalizedString(@"The Mac couldn't open that board", nil)];
			return;
		}
		[me follow:session opening:key];
	}];
}

// A scanned code (compartment://mac/…), or one pasted; NO if it isn't one
- (BOOL)connectMac:(NSString *)link
{
	SWLinkedMac *mac = [[SWLinkedMacs shared] addLink:link];
	if (!mac)
		return NO;
	[[SWLinkedMacs shared] resume];
	[self refreshMenu];
	[[self collectionView] reloadData];
	return YES;
}

- (void)explainMacLink
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Connect to a Mac", nil)
		message:NSLocalizedString(@"On the Mac, open Compartmentalize and choose File ▸ Connect iPhone…, then point this device's camera at the code.", nil)
																 preferredStyle:UIAlertControllerStyleAlert];
	__block SWBoardsViewController *me = self;
	// The Mac's Copy Link, carried over by the shared clipboard
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Paste Link", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		if (![me connectMac:[[UIPasteboard generalPasteboard] string]])
			[me showProblem:NSLocalizedString(@"That isn't a Mac's link", nil)];
	}]];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"OK", nil) style:UIAlertActionStyleCancel handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)askToForgetMac:(SWLinkedMac *)mac
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Forget %@?", nil), [mac name]]
		message:NSLocalizedString(@"Its boards stop showing here. Scan its code again to bring them back.", nil)
																 preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Forget", nil) style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		[[SWLinkedMacs shared] forget:mac];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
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
