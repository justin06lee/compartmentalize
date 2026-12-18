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


#import "SWCanvasChrome.h"
#import "SWDocument.h"
#import "SWDocument+iOS.h"
#import "SWBoardViewController.h"
#import "SWPaintView.h"
#import "SWToolbox.h"
#import "SWToolboxController.h"
#import "SWToolList.h"
#import "SWLayer.h"
#import "SWImageDataSource.h"
#import "SWShareSession.h"
#import "SWAppearance.h"
#import "SWPanelsIOS.h"
#import "SWObject.h"

// The tools on the bar, in order: name, SF Symbol
static NSArray *SWToolBarItems(void)
{
	return @[ @[@"Brush", @"paintbrush.pointed"], @[@"Eraser", @"eraser"], @[@"Fill", @"drop"],
			  @[@"Airbrush", @"aqi.medium"], @[@"Line", @"line.diagonal"], @[@"Rectangle", @"rectangle"],
			  @[@"Ellipse", @"circle"], @[@"Rounded Rectangle", @"app"], @[@"Selection", @"lasso"],
			  @[@"Eyedropper", @"eyedropper"], @[@"Text", @"textformat"], @[@"Dream", @"square.on.square.dashed"] ];
}

static NSString *SWToolTitle(NSString *name)
{
	NSDictionary *titles = @{ @"Brush": NSLocalizedString(@"Brush", nil), @"Eraser": NSLocalizedString(@"Eraser", nil),
							  @"Fill": NSLocalizedString(@"Paint Bucket", nil), @"Airbrush": NSLocalizedString(@"Airbrush", nil),
							  @"Line": NSLocalizedString(@"Line", nil), @"Rectangle": NSLocalizedString(@"Rectangle", nil),
							  @"Ellipse": NSLocalizedString(@"Ellipse", nil), @"Rounded Rectangle": NSLocalizedString(@"Rounded Rectangle", nil),
							  @"Selection": NSLocalizedString(@"Selection", nil), @"Eyedropper": NSLocalizedString(@"Eyedropper", nil),
							  @"Text": NSLocalizedString(@"Text", nil),
							  @"Dream": NSLocalizedString(@"Dream: tap a closed shape to make it a box", nil) };
	return [titles objectForKey:name] ? [titles objectForKey:name] : name;
}


@interface SWCanvasChrome ()
- (void)refreshTools;
- (void)refreshSelectionActions;
@end


@implementation SWCanvasChrome
{
	UIView *actionBar;
	UIStackView *actionStack;
	UIButton *doneEditingButton;
}

@synthesize pinned;
@synthesize expanded;

static UIView *SWGlass(void)
{
	UIVisualEffectView *v = [[[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]] autorelease];
	[v setClipsToBounds:YES];
	[[v layer] setCornerCurve:kCACornerCurveContinuous];
	[[v layer] setBorderWidth:1.0 / [[UIScreen mainScreen] scale]];
	[[v layer] setBorderColor:[[UIColor separatorColor] CGColor]];
	[v setTranslatesAutoresizingMaskIntoConstraints:NO];
	return v;
}

- (UIButton *)iconButton:(NSString *)symbol action:(SEL)action label:(NSString *)label
{
	UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
	[c setImage:[UIImage systemImageNamed:symbol withConfiguration:
				 [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium]]];
	[c setContentInsets:NSDirectionalEdgeInsetsMake(10, 10, 10, 10)];
	[c setBaseForegroundColor:[UIColor labelColor]];
	UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
	if (action)
		[b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
	[b setAccessibilityLabel:label];
	[b setPointerInteractionEnabled:YES];
	[b setTranslatesAutoresizingMaskIntoConstraints:NO];
	[[b widthAnchor] constraintGreaterThanOrEqualToConstant:44].active = YES;
	[[b heightAnchor] constraintEqualToConstant:44].active = YES;
	return b;
}

- (UIView *)capsuleWithViews:(NSArray *)views
{
	UIVisualEffectView *glass = (UIVisualEffectView *)SWGlass();
	[[glass layer] setCornerRadius:24];
	UIStackView *stack = [[[UIStackView alloc] initWithArrangedSubviews:views] autorelease];
	[stack setAxis:UILayoutConstraintAxisHorizontal];
	[stack setAlignment:UIStackViewAlignmentCenter];
	[stack setSpacing:0];
	[stack setTranslatesAutoresizingMaskIntoConstraints:NO];
	[[glass contentView] addSubview:stack];
	[NSLayoutConstraint activateConstraints:@[
		[[stack leadingAnchor] constraintEqualToAnchor:[[glass contentView] leadingAnchor] constant:2],
		[[stack trailingAnchor] constraintEqualToAnchor:[[glass contentView] trailingAnchor] constant:-2],
		[[stack topAnchor] constraintEqualToAnchor:[[glass contentView] topAnchor] constant:2],
		[[stack bottomAnchor] constraintEqualToAnchor:[[glass contentView] bottomAnchor] constant:-2] ]];
	return glass;
}

- (id)initWithDocument:(SWDocument *)doc controller:(SWBoardViewController *)vc hostView:(UIView *)view
{
	if (!(self = [super init]))
		return nil;
	document = doc;
	controller = vc;
	host = view;
	pinned = YES;
	expanded = YES;
	toolButtons = [[NSMutableDictionary alloc] init];
	UILayoutGuide *safe = [host safeAreaLayoutGuide];

	// Top left: the way back, and where you are
	backButton = [self iconButton:@"chevron.left" action:@selector(back:) label:NSLocalizedString(@"Back", nil)];
	UIButtonConfiguration *pc = [UIButtonConfiguration plainButtonConfiguration];
	[pc setBaseForegroundColor:[UIColor labelColor]];
	[pc setContentInsets:NSDirectionalEdgeInsetsMake(10, 2, 10, 14)];
	[pc setTitleLineBreakMode:NSLineBreakByTruncatingHead];
	pathButton = [UIButton buttonWithConfiguration:pc primaryAction:nil];
	[pathButton setShowsMenuAsPrimaryAction:YES];
	[[pathButton heightAnchor] constraintEqualToConstant:44].active = YES;
	[[pathButton widthAnchor] constraintLessThanOrEqualToConstant:260].active = YES;
	topLeft = [self capsuleWithViews:@[backButton, pathButton]];
	[host addSubview:topLeft];

	// Top right: undo, redo, layers, objects, people, more
	undoButton = [self iconButton:@"arrow.uturn.backward" action:@selector(undo:) label:NSLocalizedString(@"Undo", nil)];
	redoButton = [self iconButton:@"arrow.uturn.forward" action:@selector(redo:) label:NSLocalizedString(@"Redo", nil)];
	layersButton = [self iconButton:@"square.3.layers.3d" action:@selector(toggleLayersPanel:) label:NSLocalizedString(@"Layers", nil)];
	objectsButton = [self iconButton:@"square.on.circle" action:@selector(toggleObjectsPanel:) label:NSLocalizedString(@"Objects", nil)];
	shareButton = [self iconButton:@"person.2" action:@selector(share:) label:NSLocalizedString(@"Share", nil)];
	moreButton = [self iconButton:@"ellipsis" action:nil label:NSLocalizedString(@"More", nil)];
	[moreButton setShowsMenuAsPrimaryAction:YES];
	topRight = [self capsuleWithViews:@[undoButton, redoButton, layersButton, objectsButton, shareButton, moreButton]];
	[host addSubview:topRight];

	// Bottom: the tools, then the colour, the width and the shape style
	toolScroll = [[[UIScrollView alloc] init] autorelease];
	[toolScroll setShowsHorizontalScrollIndicator:NO];
	[toolScroll setTranslatesAutoresizingMaskIntoConstraints:NO];
	UIStackView *tools = [[[UIStackView alloc] init] autorelease];
	[tools setAxis:UILayoutConstraintAxisHorizontal];
	[tools setTranslatesAutoresizingMaskIntoConstraints:NO];
	for (NSArray *item in SWToolBarItems())
	{
		UIButton *b = [self iconButton:[item objectAtIndex:1] action:@selector(toolTapped:) label:SWToolTitle([item objectAtIndex:0])];
		[toolButtons setObject:b forKey:[item objectAtIndex:0]];
		[tools addArrangedSubview:b];
	}
	[toolScroll addSubview:tools];
	[NSLayoutConstraint activateConstraints:@[
		[[tools leadingAnchor] constraintEqualToAnchor:[[toolScroll contentLayoutGuide] leadingAnchor]],
		[[tools trailingAnchor] constraintEqualToAnchor:[[toolScroll contentLayoutGuide] trailingAnchor]],
		[[tools topAnchor] constraintEqualToAnchor:[[toolScroll contentLayoutGuide] topAnchor]],
		[[tools bottomAnchor] constraintEqualToAnchor:[[toolScroll contentLayoutGuide] bottomAnchor]],
		[[tools heightAnchor] constraintEqualToAnchor:[[toolScroll frameLayoutGuide] heightAnchor]],
		[[toolScroll heightAnchor] constraintEqualToConstant:44] ]];
	NSLayoutConstraint *fit = [[toolScroll widthAnchor] constraintEqualToAnchor:[tools widthAnchor]];
	[fit setPriority:UILayoutPriorityDefaultHigh];
	[fit setActive:YES];

	colorWell = [[[UIColorWell alloc] init] autorelease];
	[colorWell setSupportsAlpha:NO];
	[colorWell setTitle:NSLocalizedString(@"Ink", nil)];
	[colorWell addTarget:self action:@selector(colorChanged:) forControlEvents:UIControlEventValueChanged];
	[colorWell setTranslatesAutoresizingMaskIntoConstraints:NO];
	[[colorWell widthAnchor] constraintEqualToConstant:44].active = YES;
	[[colorWell heightAnchor] constraintEqualToConstant:44].active = YES;
	widthButton = [self iconButton:@"circle.fill" action:nil label:NSLocalizedString(@"Stroke width", nil)];
	[widthButton setShowsMenuAsPrimaryAction:YES];
	styleButton = [self iconButton:@"square" action:nil label:NSLocalizedString(@"Shape style", nil)];
	[styleButton setShowsMenuAsPrimaryAction:YES];
	UIView *divider = [[[UIView alloc] init] autorelease];
	[divider setBackgroundColor:[UIColor separatorColor]];
	[divider setTranslatesAutoresizingMaskIntoConstraints:NO];
	[[divider widthAnchor] constraintEqualToConstant:1].active = YES;
	[[divider heightAnchor] constraintEqualToConstant:24].active = YES;
	toolBar = [self capsuleWithViews:@[toolScroll, divider, styleButton, widthButton, colorWell]];
	[host addSubview:toolBar];

	// Over the tools: what to do with a selection or a picked object
	actionStack = [[[UIStackView alloc] init] autorelease];
	[actionStack setAxis:UILayoutConstraintAxisHorizontal];
	actionBar = [[self capsuleWithViews:@[actionStack]] retain];
	[actionBar setAlpha:0];
	[host addSubview:actionBar];

	// Messages
	toastView = SWGlass();
	[[toastView layer] setCornerRadius:16];
	[toastView setAlpha:0];
	[toastView setUserInteractionEnabled:NO];
	toastLabel = [[[UILabel alloc] init] autorelease];
	[toastLabel setFont:[UIFont systemFontOfSize:14 weight:UIFontWeightMedium]];
	[toastLabel setTextColor:[UIColor labelColor]];
	[toastLabel setNumberOfLines:2];
	[toastLabel setTextAlignment:NSTextAlignmentCenter];
	[toastLabel setTranslatesAutoresizingMaskIntoConstraints:NO];
	[[(UIVisualEffectView *)toastView contentView] addSubview:toastLabel];
	[host addSubview:toastView];

	zoomLabel = [[[UILabel alloc] init] autorelease];
	[zoomLabel setFont:[UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium]];
	[zoomLabel setTextColor:[UIColor secondaryLabelColor]];
	[zoomLabel setAlpha:0];
	[zoomLabel setTranslatesAutoresizingMaskIntoConstraints:NO];
	[host addSubview:zoomLabel];

	[NSLayoutConstraint activateConstraints:@[
		[[topLeft leadingAnchor] constraintEqualToAnchor:[safe leadingAnchor] constant:12],
		[[topLeft topAnchor] constraintEqualToAnchor:[safe topAnchor] constant:8],
		[[topRight trailingAnchor] constraintEqualToAnchor:[safe trailingAnchor] constant:-12],
		[[topRight topAnchor] constraintEqualToAnchor:[safe topAnchor] constant:8],
		[[topLeft trailingAnchor] constraintLessThanOrEqualToAnchor:[topRight leadingAnchor] constant:-8],
		[[toolBar centerXAnchor] constraintEqualToAnchor:[safe centerXAnchor]],
		[[toolBar bottomAnchor] constraintEqualToAnchor:[safe bottomAnchor] constant:-10],
		[[toolBar leadingAnchor] constraintGreaterThanOrEqualToAnchor:[safe leadingAnchor] constant:10],
		[[actionBar centerXAnchor] constraintEqualToAnchor:[safe centerXAnchor]],
		[[actionBar widthAnchor] constraintLessThanOrEqualToAnchor:[safe widthAnchor] constant:-20],
		[[actionBar bottomAnchor] constraintEqualToAnchor:[toolBar topAnchor] constant:-10],
		[[toastView centerXAnchor] constraintEqualToAnchor:[safe centerXAnchor]],
		[[toastView bottomAnchor] constraintEqualToAnchor:[actionBar topAnchor] constant:-10],
		[[toastView widthAnchor] constraintLessThanOrEqualToAnchor:[safe widthAnchor] constant:-48],
		[[toastLabel leadingAnchor] constraintEqualToAnchor:[toastView leadingAnchor] constant:16],
		[[toastLabel trailingAnchor] constraintEqualToAnchor:[toastView trailingAnchor] constant:-16],
		[[toastLabel topAnchor] constraintEqualToAnchor:[toastView topAnchor] constant:9],
		[[toastLabel bottomAnchor] constraintEqualToAnchor:[toastView bottomAnchor] constant:-9],
		[[zoomLabel topAnchor] constraintEqualToAnchor:[topRight bottomAnchor] constant:8],
		[[zoomLabel trailingAnchor] constraintEqualToAnchor:[topRight trailingAnchor] constant:-16] ]];
	// iPhone in portrait: the top bar keeps to the essentials
	if (CGRectGetWidth([[UIScreen mainScreen] bounds]) < 500)
	{
		[redoButton setHidden:YES];
		[shareButton setHidden:YES];
	}

	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	for (NSString *key in @[@"currentTool", @"foregroundColor", @"lineWidth", @"fillStyle"])
		[tc addObserver:self forKeyPath:key options:0 context:NULL];
	observing = YES;
	NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
	for (NSString *name in @[NSUndoManagerDidCloseUndoGroupNotification, NSUndoManagerDidUndoChangeNotification,
							 NSUndoManagerDidRedoChangeNotification, SWCanvasGestureDidEndNotification])
		[nc addObserver:self selector:@selector(somethingChanged:) name:name object:nil];
	[self refreshTools];
	[self refreshMoreMenu];
	[self undoChanged];
	return self;
}

- (void)teardown
{
	if (observing)
	{
		SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
		for (NSString *key in @[@"currentTool", @"foregroundColor", @"lineWidth", @"fillStyle"])
			[tc removeObserver:self forKeyPath:key];
		observing = NO;
	}
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[toastTimer invalidate];
	toastTimer = nil;
	for (UIView *v in @[topLeft, topRight, toolBar, actionBar, toastView, zoomLabel])
		[v removeFromSuperview];
	document = nil;
	controller = nil;
}

- (void)dealloc
{
	[self teardown];
	[toolButtons release];
	[path release];
	[editingObject release];
	[actionBar release];
	[super dealloc];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
	[self refreshTools];
}

- (void)somethingChanged:(NSNotification *)n
{
	[self undoChanged];
	[self refreshSelectionActions];
}


#pragma mark Tools

- (void)refreshTools
{
	SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
	NSString *current = [tc currentTool];
	for (NSString *name in toolButtons)
	{
		UIButton *b = [toolButtons objectForKey:name];
		UIButtonConfiguration *c = [[[b configuration] copy] autorelease];
		BOOL on = [name isEqualToString:current];
		[c setBaseForegroundColor:on ? [UIColor systemBackgroundColor] : [UIColor labelColor]];
		UIBackgroundConfiguration *bg = [UIBackgroundConfiguration clearConfiguration];
		[bg setBackgroundColor:on ? [UIColor labelColor] : [UIColor clearColor]];
		[bg setCornerRadius:20];
		[c setBackground:bg];
		[b setConfiguration:c];
	}
	if ([tc foregroundColor] && ![[colorWell selectedColor] isEqual:[tc foregroundColor]])
		[colorWell setSelectedColor:[tc foregroundColor]];

	// The width: a dot as thick as the stroke (up to a point)
	NSInteger width = [tc lineWidthDisplay];
	UIButtonConfiguration *wc = [[[widthButton configuration] copy] autorelease];
	[wc setImage:[UIImage systemImageNamed:@"circle.fill" withConfiguration:
				  [UIImageSymbolConfiguration configurationWithPointSize:MIN(20, 4 + width * 1.2) weight:UIImageSymbolWeightRegular]]];
	[widthButton setConfiguration:wc];
	NSMutableArray *sizes = [NSMutableArray array];
	for (NSNumber *n in @[@1, @2, @3, @5, @8, @12, @18, @26, @36, @50])
	{
		UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"%@ px", n] image:nil identifier:nil handler:^(UIAction *x) {
			[tc setLineWidthDisplay:[n integerValue]];
		}];
		[a setState:[n integerValue] == width ? UIMenuElementStateOn : UIMenuElementStateOff];
		[sizes addObject:a];
	}
	[widthButton setMenu:[UIMenu menuWithTitle:NSLocalizedString(@"Stroke width", nil) children:sizes]];

	// Shapes: outline, filled, or both
	BOOL shape = [@[@"Rectangle", @"Ellipse", @"Rounded Rectangle"] containsObject:current];
	[styleButton setHidden:!shape];
	NSArray *styles = @[ @[@(STROKE_ONLY), NSLocalizedString(@"Outline", nil), @"square"],
						 @[@(FILL_ONLY), NSLocalizedString(@"Filled", nil), @"square.fill"],
						 @[@(FILL_AND_STROKE), NSLocalizedString(@"Filled with outline", nil), @"inset.filled.square"] ];
	NSMutableArray *styleActions = [NSMutableArray array];
	for (NSArray *s in styles)
	{
		UIAction *a = [UIAction actionWithTitle:[s objectAtIndex:1] image:[UIImage systemImageNamed:[s objectAtIndex:2]] identifier:nil
										handler:^(UIAction *x) { [tc setFillStyle:(SWFillStyle)[[s objectAtIndex:0] integerValue]]; }];
		BOOL on = [[s objectAtIndex:0] integerValue] == [tc fillStyle];
		[a setState:on ? UIMenuElementStateOn : UIMenuElementStateOff];
		if (on)
		{
			UIButtonConfiguration *sc = [[[styleButton configuration] copy] autorelease];
			[sc setImage:[UIImage systemImageNamed:[s objectAtIndex:2] withConfiguration:
						  [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium]]];
			[styleButton setConfiguration:sc];
		}
		[styleActions addObject:a];
	}
	[styleButton setMenu:[UIMenu menuWithTitle:@"" children:styleActions]];
}

- (void)toolTapped:(UIButton *)sender
{
	for (NSString *name in toolButtons)
	{
		if ([toolButtons objectForKey:name] != sender)
			continue;
		SWToolboxController *tc = [SWToolboxController sharedToolboxPanelController];
		[[document toolbox] returnBorrowedTool];
		if (![[tc currentTool] isEqualToString:name])
		{
			[tc selectToolNamed:name];
			[self showToast:SWToolTitle(name)];
		}
		[self refreshSelectionActions];
		return;
	}
}

- (void)colorChanged:(UIColorWell *)well
{
	UIColor *c = [[well selectedColor] colorUsingColorSpace:[NSColorSpace genericRGBColorSpace]];
	if (c)
		[[SWToolboxController sharedToolboxPanelController] setForegroundColor:[c colorWithAlphaComponent:1.0]];
}


#pragma mark The top bar

- (void)back:(id)sender
{
	if ([document editingObject])
		[document finishEditingObject:nil];
	else if ([[document currentLayer] parent])
		[document goUpOneLevel:nil];
	else
		[controller closeBoard];
}

- (void)setPath:(NSArray *)layersFromRoot
{
	[layersFromRoot retain];
	[path release];
	path = layersFromRoot;
	NSString *top = [[document displayName] stringByDeletingPathExtension];
	NSMutableArray *names = [NSMutableArray array];
	NSMutableArray *actions = [NSMutableArray array];
	for (SWLayer *l in path)
	{
		NSString *name = [l parent] ? [l displayName] : top;
		[names addObject:name];
		[actions addObject:[UIAction actionWithTitle:name image:[UIImage systemImageNamed:[l parent] ? @"square.dashed" : @"square"]
										 identifier:nil handler:^(UIAction *a) { [document jumpToLayer:l]; }]];
	}
	NSString *title = editingObject ? [NSString stringWithFormat:NSLocalizedString(@"Editing %@", nil), [editingObject name]]
		: ([names count] > 2 ? [NSString stringWithFormat:@"… › %@", [names lastObject]] : [names componentsJoinedByString:@" › "]);
	UIButtonConfiguration *c = [[[pathButton configuration] copy] autorelease];
	[c setAttributedTitle:[[[NSAttributedString alloc] initWithString:title ? title : @"" attributes:@{
		NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold] }] autorelease]];
	[pathButton setConfiguration:c];
	NSMutableArray *menu = [[[[actions reverseObjectEnumerator] allObjects] mutableCopy] autorelease];
	if ([[path lastObject] portal] && !editingObject)
	{
		__block SWCanvasChrome *me = self;
		UIAction *rename = [UIAction actionWithTitle:NSLocalizedString(@"Rename Box", nil) image:[UIImage systemImageNamed:@"pencil"]
										  identifier:nil handler:^(UIAction *a) { [me beginRenamingBox]; }];
		[menu insertObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[rename]] atIndex:0];
	}
	[pathButton setMenu:[actions count] > 1 && !editingObject ? [UIMenu menuWithTitle:@"" children:menu] : nil];
	[pathButton setShowsMenuAsPrimaryAction:[actions count] > 1 && !editingObject];
	UIButtonConfiguration *bc = [[[backButton configuration] copy] autorelease];
	[bc setImage:[UIImage systemImageNamed:editingObject ? @"checkmark" : ([path count] > 1 ? @"chevron.up" : @"chevron.left")
						 withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]]];
	[backButton setConfiguration:bc];
}

- (void)setZoom:(CGFloat)scale
{
	[zoomLabel setText:[NSString stringWithFormat:@"%ld%%", (long)lround(scale * 100)]];
	if (lround(scale * 100) == 100 && [zoomLabel alpha] == 0)
		return;
	[zoomLabel setAlpha:1];
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideZoom) object:nil];
	[self performSelector:@selector(hideZoom) withObject:nil afterDelay:1.2];
}

- (void)hideZoom
{
	[UIView animateWithDuration:0.3 animations:^{ [zoomLabel setAlpha:0]; }];
}

- (void)undoChanged
{
	NSUndoManager *u = [document undoManager];
	[undoButton setEnabled:[u canUndo]];
	[redoButton setEnabled:[u canRedo]];
}

- (void)undo:(id)sender
{
	[[document toolbox] tieUpLooseEndsForCurrentTool];
	if ([[document undoManager] canUndo])
		[[document undoManager] undo];
	[[document paintView] setNeedsDisplay:YES];
	[self undoChanged];
}

- (void)redo:(id)sender
{
	if ([[document undoManager] canRedo])
		[[document undoManager] redo];
	[[document paintView] setNeedsDisplay:YES];
	[self undoChanged];
}

- (void)refreshMoreMenu
{
	__block SWCanvasChrome *me = self;
	UIAction *export = [UIAction actionWithTitle:NSLocalizedString(@"Export Image", nil) image:[UIImage systemImageNamed:@"square.and.arrow.up"]
									  identifier:nil handler:^(UIAction *a) { [me exportImage]; }];
	UIAction *paste = [UIAction actionWithTitle:NSLocalizedString(@"Paste", nil) image:[UIImage systemImageNamed:@"doc.on.clipboard"]
									 identifier:nil handler:^(UIAction *a) { [me->document paste:nil]; }];
	UIAction *selectAll = [UIAction actionWithTitle:NSLocalizedString(@"Select All", nil) image:[UIImage systemImageNamed:@"selection.pin.in.out"]
										 identifier:nil handler:^(UIAction *a) {
		[(id)me->document selectAll:nil];
		[me refreshSelectionActions];
	}];
	UIAction *redo = [UIAction actionWithTitle:NSLocalizedString(@"Redo", nil) image:[UIImage systemImageNamed:@"arrow.uturn.forward"]
									identifier:nil handler:^(UIAction *a) { [me redo:nil]; }];
	UIAction *share = [UIAction actionWithTitle:NSLocalizedString(@"Share & Sync", nil) image:[UIImage systemImageNamed:@"person.2"]
									 identifier:nil handler:^(UIAction *a) { [me share:nil]; }];
	UIAction *grid = [UIAction actionWithTitle:NSLocalizedString(@"Pixel Grid", nil) image:[UIImage systemImageNamed:@"grid"]
									identifier:nil handler:^(UIAction *a) {
		SWPaintView *v = [me->document paintView];
		[v setShowsGrid:![v showsGrid]];
		[me refreshMoreMenu];
	}];
	[grid setState:[[document paintView] showsGrid] ? UIMenuElementStateOn : UIMenuElementStateOff];
	NSMutableArray *looks = [NSMutableArray array];
	NSArray *modes = @[ @[@(SWAppearanceSystem), NSLocalizedString(@"System", nil)], @[@(SWAppearanceLight), NSLocalizedString(@"Light", nil)],
						@[@(SWAppearanceDark), NSLocalizedString(@"Dark", nil)] ];
	for (NSArray *m in modes)
	{
		UIAction *a = [UIAction actionWithTitle:[m objectAtIndex:1] image:nil identifier:nil handler:^(UIAction *x) {
			SWSetAppearanceMode((SWAppearanceMode)[[m objectAtIndex:0] integerValue]);
			[me refreshMoreMenu];
		}];
		[a setState:SWCurrentAppearanceMode() == [[m objectAtIndex:0] integerValue] ? UIMenuElementStateOn : UIMenuElementStateOff];
		[looks addObject:a];
	}
	UIMenu *appearance = [UIMenu menuWithTitle:NSLocalizedString(@"Appearance", nil) image:[UIImage systemImageNamed:@"circle.lefthalf.filled"]
									identifier:nil options:0 children:looks];
	NSMutableArray *items = [NSMutableArray array];
	if ([redoButton isHidden])
		[items addObject:redo];
	if ([shareButton isHidden])
		[items addObject:share];
	[items addObjectsFromArray:@[paste, selectAll, export, grid, appearance]];
	[moreButton setMenu:[UIMenu menuWithTitle:@"" children:items]];
}

- (void)exportImage
{
	UIImage *image = [document imageOfCurrentCanvas];
	if (!image)
	{
		[self showToast:NSLocalizedString(@"Nothing drawn on this canvas yet", nil)];
		return;
	}
	UIActivityViewController *share = [[[UIActivityViewController alloc] initWithActivityItems:@[image] applicationActivities:nil] autorelease];
	[[share popoverPresentationController] setSourceView:moreButton];
	[controller presentViewController:share animated:YES completion:nil];
}


#pragma mark Panels

- (IBAction)toggleLayersPanel:(id)sender
{
	[controller presentPanel:[[[SWLayersPanel alloc] initWithDocument:document] autorelease] from:layersButton];
}

- (void)layersChanged
{
	[[NSNotificationCenter defaultCenter] postNotificationName:SWLayersPanelShouldReloadNotification object:document];
	[self undoChanged];
}

- (IBAction)toggleObjectsPanel:(id)sender
{
	[self showObjectsPanel];
}

- (void)showObjectsPanel
{
	[controller presentPanel:[[[SWObjectsPanel alloc] initWithDocument:document] autorelease] from:objectsButton];
}

- (void)share:(id)sender
{
	[self showSharePanel];
}

- (void)showSharePanel
{
	UIView *from = [shareButton isHidden] ? moreButton : shareButton;
	[controller presentPanel:[[[SWSharePanel alloc] initWithDocument:document] autorelease] from:from];
}

- (void)showJoinField
{
	[self showSharePanel];
}

- (void)shareChanged
{
	SWShareSession *s = [document shareSession];
	UIButtonConfiguration *c = [[[shareButton configuration] copy] autorelease];
	[c setImage:[UIImage systemImageNamed:[s isCloud] ? ([s isOffline] ? @"icloud.slash" : @"icloud") : (s ? @"person.2.fill" : @"person.2")
						withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium]]];
	[shareButton setConfiguration:c];
	[[NSNotificationCenter defaultCenter] postNotificationName:SWSharePanelShouldReloadNotification object:document];
}

- (void)setEditingObject:(SWObject *)object
{
	[object retain];
	[editingObject release];
	editingObject = object;
	[self setPath:path];
	[self refreshSelectionActions];
}


#pragma mark Names

- (void)askForName:(NSString *)title current:(NSString *)current then:(void (^)(NSString *))done
{
	void (^handler)(NSString *) = [[done copy] autorelease];
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
		[field setText:current];
		[field setClearButtonMode:UITextFieldViewModeWhileEditing];
		[field setAutocapitalizationType:UITextAutocapitalizationTypeSentences];
		[field setReturnKeyType:UIReturnKeyDone];
	}];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Rename", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		handler([[[alert textFields] firstObject] text]);
	}]];
	UIViewController *top = controller;
	while ([top presentedViewController])
		top = [top presentedViewController];
	[top presentViewController:alert animated:YES completion:nil];
}

- (void)renameObject:(SWObject *)object
{
	if (!object)
		return;
	SWDocument *doc = document;
	[self askForName:NSLocalizedString(@"Rename Object", nil) current:[object name] then:^(NSString *name) {
		[doc renameObject:object to:name];
	}];
}

- (void)beginRenamingBox
{
	SWPortal *portal = [[path lastObject] portal];
	if (!portal || editingObject)
		return;
	SWDocument *doc = document;
	[self askForName:NSLocalizedString(@"Rename Box", nil) current:[portal name] then:^(NSString *name) {
		[doc renamePortal:portal to:name];
	}];
}


#pragma mark A selection, a picked object

- (UIButton *)actionButton:(NSString *)title symbol:(NSString *)symbol handler:(void (^)(void))handler
{
	return [self actionButton:title symbol:symbol iconOnly:NO handler:handler];
}

- (UIButton *)actionButton:(NSString *)title symbol:(NSString *)symbol iconOnly:(BOOL)iconOnly handler:(void (^)(void))handler
{
	UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
	if (!iconOnly)
		[c setTitle:title];
	[c setImage:[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightMedium]]];
	[c setImagePadding:6];
	[c setBaseForegroundColor:[UIColor labelColor]];
	[c setContentInsets:NSDirectionalEdgeInsetsMake(10, 12, 10, 12)];
	void (^h)(void) = [[handler copy] autorelease];
	UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:[UIAction actionWithHandler:^(UIAction *a) { h(); }]];
	[b setAccessibilityLabel:title];
	[[b heightAnchor] constraintEqualToConstant:44].active = YES;
	if (iconOnly)
		[[b widthAnchor] constraintGreaterThanOrEqualToConstant:44].active = YES;
	return b;
}

- (void)refreshSelectionActions
{
	if (!document)
		return;
	for (UIView *v in [[[actionStack arrangedSubviews] copy] autorelease])
		[v removeFromSuperview];
	SWPaintView *view = [document paintView];
	SWTool *tool = [[document toolbox] currentTool];
	BOOL selecting = [tool isKindOfClass:[SWSelectionTool class]] && [(SWSelectionTool *)tool isSelected];
	NSArray *pickedAll = selecting ? @[] : [view selectedInstances];
	SWObjectInstance *picked = [pickedAll count] == 1 ? [pickedAll objectAtIndex:0] : nil;
	__block SWCanvasChrome *me = self;
	if (picked)
	{
		SWObject *object = [[document objectLibrary] objectWithUID:[picked objectUID]];
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Uses", nil) symbol:@"square.grid.2x2" handler:^{
			[me->document showUsesOfInstance:picked]; }]];
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Copy", nil) symbol:@"doc.on.doc" handler:^{
			[me->document copy:nil]; [me showToast:NSLocalizedString(@"Copied", nil)]; }]];
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Delete", nil) symbol:@"trash" handler:^{
			[[me->document paintView] delete:nil]; }]];
		// The rest, in a menu: its name, its drawing, its own size
		NSMutableArray *more = [NSMutableArray array];
		[more addObject:[UIAction actionWithTitle:NSLocalizedString(@"Rename", nil) image:[UIImage systemImageNamed:@"pencil"] identifier:nil
										  handler:^(UIAction *a) { [me renameObject:object]; }]];
		[more addObject:[UIAction actionWithTitle:NSLocalizedString(@"Edit Drawing", nil) image:[UIImage systemImageNamed:@"paintbrush.pointed"] identifier:nil
										  handler:^(UIAction *a) { [me->document editObject:object]; }]];
		if ([picked scale] != 1.0)
			[more addObject:[UIAction actionWithTitle:NSLocalizedString(@"Actual Size", nil) image:[UIImage systemImageNamed:@"arrow.down.right.and.arrow.up.left"] identifier:nil
											  handler:^(UIAction *a) { [me->document resetObjectSize:nil]; [me refreshSelectionActions]; }]];
		if ([picked rotation] != 0)
			[more addObject:[UIAction actionWithTitle:NSLocalizedString(@"Straighten", nil) image:[UIImage systemImageNamed:@"rotate.left"] identifier:nil
											  handler:^(UIAction *a) { [me->document straightenObject:nil]; [me refreshSelectionActions]; }]];
		UIButton *menuButton = [self actionButton:NSLocalizedString(@"Object Options", nil) symbol:@"ellipsis" iconOnly:YES handler:^{}];
		[menuButton setMenu:[UIMenu menuWithTitle:object ? [object name] : @"" children:more]];
		[menuButton setShowsMenuAsPrimaryAction:YES];
		[actionStack addArrangedSubview:menuButton];
	}
	else if ([pickedAll count] > 1)
	{
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Copy", nil) symbol:@"doc.on.doc" handler:^{
			[me->document copy:nil]; [me showToast:NSLocalizedString(@"Copied", nil)]; }]];
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Delete", nil) symbol:@"trash" handler:^{
			[[me->document paintView] delete:nil]; }]];
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Done", nil) symbol:@"checkmark" handler:^{
			[[me->document paintView] selectInstance:nil]; [me refreshSelectionActions]; }]];
	}
	else if (selecting)
	{
		// A phone's width: Make Object keeps its words, the rest are icons
		BOOL narrow = CGRectGetWidth([host bounds]) < 500;
		if (![document editingObject] && [document canMakeObject])
			[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Make Object", nil) symbol:@"square.on.circle" handler:^{
				[me->document makeObject:nil]; [me refreshSelectionActions]; }]];
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Copy", nil) symbol:@"doc.on.doc" iconOnly:narrow handler:^{
			[me->document copy:nil]; [me showToast:NSLocalizedString(@"Copied", nil)]; }]];
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Delete", nil) symbol:@"trash" iconOnly:narrow handler:^{
			[[me->document paintView] delete:nil]; }]];
		[actionStack addArrangedSubview:[self actionButton:NSLocalizedString(@"Done", nil) symbol:@"checkmark" iconOnly:narrow handler:^{
			[[me->document toolbox] tieUpLooseEndsForCurrentTool]; [[me->document paintView] activeLayerDidChange];
			[[me->document paintView] selectInstance:nil];
			[me refreshSelectionActions]; }]];
	}
	BOOL show = [[actionStack arrangedSubviews] count] > 0;
	[UIView animateWithDuration:0.2 animations:^{ [actionBar setAlpha:show ? 1 : 0]; }];
	[actionBar setUserInteractionEnabled:show];
}


#pragma mark Messages

- (void)showToast:(NSString *)text
{
	if (![text length])
		return;
	[toastLabel setText:text];
	[UIView animateWithDuration:0.18 animations:^{ [toastView setAlpha:1]; }];
	[toastTimer invalidate];
	toastTimer = [NSTimer scheduledTimerWithTimeInterval:2.4 target:self selector:@selector(hideToast:) userInfo:nil repeats:NO];
}

- (void)hideToast:(NSTimer *)t
{
	toastTimer = nil;
	[UIView animateWithDuration:0.3 animations:^{ [toastView setAlpha:0]; }];
}

- (void)setHint:(NSString *)text						{ }
- (void)pointerMovedTo:(NSPoint)windowPoint			{ }
- (NSCursor *)cursorAtWindowPoint:(NSPoint)windowPoint	{ return nil; }

@end
