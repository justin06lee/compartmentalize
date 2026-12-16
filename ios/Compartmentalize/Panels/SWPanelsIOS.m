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


#import "SWPanelsIOS.h"
#import "SWDocument.h"
#import "SWImageDataSource.h"
#import "SWObject.h"
#import "SWShareSession.h"
#import "SWAccount.h"
#import "SWBoardsViewController.h"
#import "SWCanvasChrome.h"

NSString * const SWLayersPanelShouldReloadNotification = @"SWLayersPanelShouldReload";
NSString * const SWSharePanelShouldReloadNotification = @"SWSharePanelShouldReload";


#pragma mark Layers

@implementation SWLayersPanel
{
	SWDocument *document;	// weak: the panel closes with the board
}

- (id)initWithDocument:(SWDocument *)doc
{
	if ((self = [super initWithStyle:UITableViewStyleInsetGrouped]))
	{
		document = doc;
		[self setTitle:NSLocalizedString(@"Layers", nil)];
		[self setPreferredContentSize:CGSizeMake(340, 420)];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload:) name:SWLayersPanelShouldReloadNotification object:doc];
	}
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[super dealloc];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	UIBarButtonItem *add = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addLayer:)] autorelease];
	[[self navigationItem] setRightBarButtonItem:add];
	[[self navigationItem] setLeftBarButtonItem:[self editButtonItem]];
}

- (void)reload:(NSNotification *)n
{
	if (![[self tableView] isEditing])
		[[self tableView] reloadData];
}

- (void)addLayer:(id)sender
{
	[document newLayer:nil];
	[[self tableView] reloadData];
}

// Top layer first, as they're stacked
- (NSInteger)indexForRow:(NSInteger)row
{
	return (NSInteger)[[document dataSource] layerCount] - 1 - row;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return (NSInteger)[[document dataSource] layerCount];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"layer"];
	if (!cell)
		cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"layer"] autorelease];
	SWImageDataSource *ds = [document dataSource];
	NSInteger index = [self indexForRow:[indexPath row]];
	SWPaintLayer *sheet = [[ds paintLayers] objectAtIndex:(NSUInteger)index];
	UIListContentConfiguration *c = [cell defaultContentConfiguration];
	[c setText:[sheet name]];
	[[c textProperties] setColor:[sheet visible] ? [UIColor labelColor] : [UIColor secondaryLabelColor]];
	[cell setContentConfiguration:c];
	[cell setAccessoryType:index == [ds activeLayerIndex] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone];
	UIButton *eye = [UIButton systemButtonWithImage:[UIImage systemImageNamed:[sheet visible] ? @"eye" : @"eye.slash"] target:nil action:nil];
	[eye setTintColor:[sheet visible] ? [UIColor labelColor] : [UIColor tertiaryLabelColor]];
	[eye addAction:[UIAction actionWithHandler:^(UIAction *a) {
		[document setLayer:sheet visible:![sheet visible]];
		[tableView reloadData];
	}] forControlEvents:UIControlEventTouchUpInside];
	[eye sizeToFit];
	[eye setFrame:CGRectInset([eye frame], -8, -8)];
	[cell setEditingAccessoryView:nil];
	[cell setAccessoryView:index == [ds activeLayerIndex] ? nil : eye];
	if (index == [ds activeLayerIndex])
	{
		// The chosen one shows a check and its eye side by side
		UIStackView *both = [[[UIStackView alloc] initWithArrangedSubviews:@[eye, [[[UIImageView alloc] initWithImage:
							  [UIImage systemImageNamed:@"checkmark"]] autorelease]]] autorelease];
		[both setSpacing:12];
		[both setFrame:CGRectMake(0, 0, 64, 36)];
		[cell setAccessoryView:both];
	}
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[document selectLayerAtIndex:[self indexForRow:[indexPath row]]];
	[tableView reloadData];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath
{
	return [self indexForRow:[indexPath row]] > 0;	// the Background stays at the bottom
}

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to
{
	NSInteger last = (NSInteger)[[document dataSource] layerCount] - 1;
	return [to row] >= last ? [NSIndexPath indexPathForRow:last - 1 inSection:0] : to;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to
{
	NSInteger a = [self indexForRow:[from row]], b = [self indexForRow:[to row]];
	[document selectLayerAtIndex:a];
	while ([[document dataSource] activeLayerIndex] < b)
	{
		NSInteger before = [[document dataSource] activeLayerIndex];
		[document moveLayerUp:nil];
		if ([[document dataSource] activeLayerIndex] == before)
			break;
	}
	while ([[document dataSource] activeLayerIndex] > b)
	{
		NSInteger before = [[document dataSource] activeLayerIndex];
		[document moveLayerDown:nil];
		if ([[document dataSource] activeLayerIndex] == before)
			break;
	}
	dispatch_async(dispatch_get_main_queue(), ^{ [tableView reloadData]; });
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath
{
	return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath
{
	return NO;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	NSInteger index = [self indexForRow:[indexPath row]];
	NSMutableArray *actions = [NSMutableArray array];
	SWDocument *doc = document;
	if (index > 0)
	{
		UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:NSLocalizedString(@"Delete", nil)
																		handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
			[doc selectLayerAtIndex:index];
			[doc deleteLayer:nil];
			[tableView reloadData];
			done(YES);
		}];
		UIContextualAction *merge = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:NSLocalizedString(@"Merge Down", nil)
																		  handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
			[doc selectLayerAtIndex:index];
			[doc mergeLayerDown:nil];
			[tableView reloadData];
			done(YES);
		}];
		[merge setBackgroundColor:[UIColor systemIndigoColor]];
		[actions addObject:del];
		[actions addObject:merge];
	}
	UIContextualAction *dup = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:NSLocalizedString(@"Duplicate", nil)
																	handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
		[doc selectLayerAtIndex:index];
		[doc duplicateLayer:nil];
		[tableView reloadData];
		done(YES);
	}];
	[dup setBackgroundColor:[UIColor systemGrayColor]];
	[actions addObject:dup];
	return [UISwipeActionsConfiguration configurationWithActions:actions];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	NSInteger index = [self indexForRow:[indexPath row]];
	SWPaintLayer *sheet = [[[document dataSource] paintLayers] objectAtIndex:(NSUInteger)index];
	SWDocument *doc = document;
	__block SWLayersPanel *me = self;
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *suggested) {
		UIAction *rename = [UIAction actionWithTitle:NSLocalizedString(@"Rename", nil) image:[UIImage systemImageNamed:@"pencil"] identifier:nil
											handler:^(UIAction *a) {
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Rename Layer", nil) message:nil
																	 preferredStyle:UIAlertControllerStyleAlert];
			[alert addTextFieldWithConfigurationHandler:^(UITextField *f) { [f setText:[sheet name]]; }];
			[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
			[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Rename", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
				[doc renameLayer:sheet to:[[[alert textFields] firstObject] text]];
				[tableView reloadData];
			}]];
			[me presentViewController:alert animated:YES completion:nil];
		}];
		return [UIMenu menuWithTitle:@"" children:@[rename]];
	}];
}

@end


#pragma mark Objects

@interface SWObjectCell : UICollectionViewCell
@property (retain) UIImageView *picture;
@property (retain) UILabel *label;
@end

@implementation SWObjectCell
@synthesize picture, label;
- (id)initWithFrame:(CGRect)frame
{
	if ((self = [super initWithFrame:frame]))
	{
		picture = [[UIImageView alloc] init];
		[picture setContentMode:UIViewContentModeScaleAspectFit];
		[picture setBackgroundColor:[UIColor tertiarySystemFillColor]];
		[[picture layer] setCornerRadius:12];
		[[picture layer] setCornerCurve:kCACornerCurveContinuous];
		[picture setClipsToBounds:YES];
		[[picture layer] setMagnificationFilter:kCAFilterNearest];
		label = [[UILabel alloc] init];
		[label setFont:[UIFont systemFontOfSize:12 weight:UIFontWeightMedium]];
		[label setTextColor:[UIColor secondaryLabelColor]];
		[label setTextAlignment:NSTextAlignmentCenter];
		[[self contentView] addSubview:picture];
		[[self contentView] addSubview:label];
	}
	return self;
}
- (void)layoutSubviews
{
	[super layoutSubviews];
	CGFloat w = CGRectGetWidth([[self contentView] bounds]);
	[picture setFrame:CGRectMake(0, 0, w, w)];
	[label setFrame:CGRectMake(-4, w + 4, w + 8, 16)];
}
- (void)dealloc
{
	[picture release];
	[label release];
	[super dealloc];
}
@end


@implementation SWObjectsPanel
{
	SWDocument *document;
	UILabel *empty;
}

- (id)initWithDocument:(SWDocument *)doc
{
	UICollectionViewFlowLayout *layout = [[[UICollectionViewFlowLayout alloc] init] autorelease];
	[layout setItemSize:CGSizeMake(84, 106)];
	[layout setMinimumInteritemSpacing:14];
	[layout setMinimumLineSpacing:14];
	[layout setSectionInset:UIEdgeInsetsMake(16, 18, 16, 18)];
	if ((self = [super initWithCollectionViewLayout:layout]))
	{
		document = doc;
		[self setTitle:NSLocalizedString(@"Objects", nil)];
		[self setPreferredContentSize:CGSizeMake(420, 360)];
		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload:) name:SWObjectsDidChangeNotification object:doc];
	}
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[empty release];
	[super dealloc];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	[[self collectionView] setBackgroundColor:[UIColor systemGroupedBackgroundColor]];
	[[self collectionView] registerClass:[SWObjectCell class] forCellWithReuseIdentifier:@"object"];
	empty = [[UILabel alloc] init];
	[empty setText:NSLocalizedString(@"Select a drawing, then Make Object", nil)];
	[empty setTextColor:[UIColor secondaryLabelColor]];
	[empty setFont:[UIFont systemFontOfSize:15]];
	[empty setTextAlignment:NSTextAlignmentCenter];
	[[self collectionView] setBackgroundView:empty];
	[self refreshMakeButton];
}

- (void)refreshMakeButton
{
	UIBarButtonItem *make = nil;
	if ([document editingObject])
		make = [[[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Done Editing", nil) style:UIBarButtonItemStyleDone
												target:self action:@selector(doneEditing:)] autorelease];
	else if ([document canMakeObject])
		make = [[[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Make Object", nil) style:UIBarButtonItemStyleDone
												target:self action:@selector(makeObject:)] autorelease];
	[[self navigationItem] setRightBarButtonItem:make];
	[empty setHidden:[[[document objectLibrary] objects] count] > 0];
}

- (void)reload:(NSNotification *)n
{
	[[self collectionView] reloadData];
	[self refreshMakeButton];
}

- (void)makeObject:(id)sender
{
	[document makeObject:nil];
	[self reload:nil];
}

- (void)doneEditing:(id)sender
{
	[document finishEditingObject:nil];
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section
{
	return (NSInteger)[[[document objectLibrary] objects] count];
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath
{
	SWObjectCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"object" forIndexPath:indexPath];
	SWObject *object = [[[document objectLibrary] objects] objectAtIndex:(NSUInteger)[indexPath item]];
	[[cell picture] setImage:[[object thumbnailOfSize:84] UIImageWithScale:2]];
	[[cell label] setText:[object name]];
	return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath
{
	SWObject *object = [[[document objectLibrary] objects] objectAtIndex:(NSUInteger)[indexPath item]];
	SWDocument *doc = document;
	[self dismissViewControllerAnimated:YES completion:^{ [doc placeObject:object]; }];
}

- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)collectionView contextMenuConfigurationForItemsAtIndexPaths:(NSArray *)paths point:(CGPoint)point
{
	if ([paths count] != 1)
		return nil;
	SWObject *object = [[[document objectLibrary] objects] objectAtIndex:(NSUInteger)[[paths firstObject] item]];
	SWDocument *doc = document;
	__block SWObjectsPanel *me = self;
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *suggested) {
		UIAction *edit = [UIAction actionWithTitle:NSLocalizedString(@"Edit", nil) image:[UIImage systemImageNamed:@"pencil"] identifier:nil
										   handler:^(UIAction *a) {
			[me dismissViewControllerAnimated:YES completion:^{ [doc editObject:object]; }];
		}];
		UIAction *rename = [UIAction actionWithTitle:NSLocalizedString(@"Rename", nil) image:[UIImage systemImageNamed:@"character.cursor.ibeam"] identifier:nil
											 handler:^(UIAction *a) { [(SWCanvasChrome *)[doc valueForKey:@"chrome"] renameObject:object]; }];
		UIAction *del = [UIAction actionWithTitle:NSLocalizedString(@"Delete Everywhere", nil) image:[UIImage systemImageNamed:@"trash"] identifier:nil
										  handler:^(UIAction *a) { [doc deleteObject:object]; }];
		[del setAttributes:UIMenuElementAttributesDestructive];
		return [UIMenu menuWithTitle:@"" children:[doc editingObject] ? @[rename, del] : @[edit, rename, del]];
	}];
}

@end


#pragma mark Sharing

@implementation SWSharePanel
{
	SWDocument *document;
	NSArray *rows;	// [title, subtitle, symbol, block, style]
}

- (id)initWithDocument:(SWDocument *)doc
{
	if ((self = [super initWithStyle:UITableViewStyleInsetGrouped]))
	{
		document = doc;
		[self setTitle:NSLocalizedString(@"Share & Sync", nil)];
		[self setPreferredContentSize:CGSizeMake(360, 380)];
		NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
		[nc addObserver:self selector:@selector(reload:) name:SWSharePanelShouldReloadNotification object:doc];
		[nc addObserver:self selector:@selector(reload:) name:SWShareSessionDidChangeNotification object:nil];
		[nc addObserver:self selector:@selector(reload:) name:SWAccountDidChangeNotification object:nil];
	}
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[rows release];
	[super dealloc];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	[self build];
}

- (void)reload:(NSNotification *)n
{
	[self build];
	[[self tableView] reloadData];
}

- (NSArray *)row:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol action:(void (^)(void))action
{
	return @[title ? title : @"", detail ? detail : @"", symbol ? symbol : @"", action ? [[action copy] autorelease] : [NSNull null]];
}

- (void)build
{
	__block SWSharePanel *me = self;
	SWDocument *doc = document;
	SWShareSession *s = [doc shareSession];
	SWAccount *account = [SWAccount shared];
	NSMutableArray *board = [NSMutableArray array], *join = [NSMutableArray array], *you = [NSMutableArray array];
	if (s)
	{
		NSString *status = [s isCloud]
			? ([s isOffline] ? NSLocalizedString(@"Offline: changes go up when you're back", nil)
			   : ([s hasUnsentChanges] ? NSLocalizedString(@"Syncing…", nil) : NSLocalizedString(@"Synced", nil)))
			: ([s state] == SWShareLive ? NSLocalizedString(@"Drawing together", nil) : NSLocalizedString(@"Connecting…", nil));
		NSUInteger people = [[s people] count];
		[board addObject:[self row:[s isCloud] ? ([s boardName] ? [s boardName] : NSLocalizedString(@"Cloud board", nil)) : [s hostName]
							detail:people > 1 ? [NSString stringWithFormat:NSLocalizedString(@"%@ · %lu here", nil), status, (unsigned long)people] : status
							symbol:[s isCloud] ? @"icloud" : @"person.2" action:nil]];
		if ([s isCloud])
		{
			NSString *link = [s cloudInviteLink];
			[board addObject:[self row:NSLocalizedString(@"Invite friends", nil)
								detail:link ? NSLocalizedString(@"Send them the link", nil) : NSLocalizedString(@"Getting the link…", nil)
								symbol:@"link" action:link ? ^{
				UIActivityViewController *share = [[[UIActivityViewController alloc] initWithActivityItems:@[[NSURL URLWithString:link]]
																					  applicationActivities:nil] autorelease];
				[[share popoverPresentationController] setSourceView:[me view]];
				[me presentViewController:share animated:YES completion:nil];
			} : nil]];
			if (!link)
				dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
					if ([me isViewLoaded] && [[me view] window])
						[me reload:nil];
				});
		}
		[board addObject:[self row:[s isCloud] ? NSLocalizedString(@"Stop syncing", nil) : NSLocalizedString(@"Leave", nil)
							detail:NSLocalizedString(@"The drawing stays on this device", nil) symbol:@"xmark.circle" action:^{
			[doc stopSharing:nil];
		}]];
	}
	else
	{
		[board addObject:[self row:NSLocalizedString(@"Save to the cloud", nil)
							detail:NSLocalizedString(@"Keep it in step on every device, and invite friends", nil)
							symbol:@"icloud.and.arrow.up" action:^{ [doc saveToCloud:nil]; }]];
	}
	[join addObject:[self row:NSLocalizedString(@"Join with an invite link", nil) detail:nil symbol:@"person.badge.plus" action:^{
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
		[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Join", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
			NSString *text = [[[alert textFields] firstObject] text];
			[me dismissViewControllerAnimated:YES completion:^{ [[SWBoardsViewController shared] joinInvite:text]; }];
		}]];
		[me presentViewController:alert animated:YES completion:nil];
	}]];
	if ([account isSignedIn])
	{
		[you addObject:[self row:[account email] ? [account email] : NSLocalizedString(@"Signed in", nil)
						  detail:[account isSubscribed] ? NSLocalizedString(@"Sync is on", nil) : NSLocalizedString(@"No Sync subscription", nil)
						  symbol:@"person.crop.circle" action:^{ [account openWebPage:@"/account"]; }]];
		[you addObject:[self row:NSLocalizedString(@"Sign out", nil) detail:nil symbol:@"rectangle.portrait.and.arrow.right" action:^{
			[account signOut];
			[me reload:nil];
		}]];
	}
	else
		[you addObject:[self row:NSLocalizedString(@"Sign in", nil) detail:NSLocalizedString(@"With Apple, or a code by email", nil)
						  symbol:@"person.crop.circle" action:^{ [account signInThen:^(BOOL ok) { [me reload:nil]; }]; }]];
	[rows release];
	rows = [@[board, join, you] retain];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return (NSInteger)[rows count];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return (NSInteger)[[rows objectAtIndex:(NSUInteger)section] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	return @[NSLocalizedString(@"This board", nil), NSLocalizedString(@"A friend's board", nil), NSLocalizedString(@"Account", nil)][(NSUInteger)section];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	NSArray *row = [[rows objectAtIndex:(NSUInteger)[indexPath section]] objectAtIndex:(NSUInteger)[indexPath row]];
	UITableViewCell *cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil] autorelease];
	UIListContentConfiguration *c = [UIListContentConfiguration subtitleCellConfiguration];
	[c setText:[row objectAtIndex:0]];
	if ([[row objectAtIndex:1] length])
		[c setSecondaryText:[row objectAtIndex:1]];
	[[c secondaryTextProperties] setColor:[UIColor secondaryLabelColor]];
	if ([[row objectAtIndex:2] length])
		[c setImage:[UIImage systemImageNamed:[row objectAtIndex:2]]];
	[[c imageProperties] setTintColor:[UIColor labelColor]];
	[cell setContentConfiguration:c];
	[cell setSelectionStyle:[row objectAtIndex:3] == [NSNull null] ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault];
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	id action = [[[rows objectAtIndex:(NSUInteger)[indexPath section]] objectAtIndex:(NSUInteger)[indexPath row]] objectAtIndex:3];
	if (action != [NSNull null])
		((void (^)(void))action)();
}

@end
