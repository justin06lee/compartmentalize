/**
 * Paintbrush
 * Copyright (C) 2007-2019  Michael Schreiber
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


#import "SWToolboxController.h"
#import "SWToolbox.h"
#import "SWToolList.h"
#import "SWColorSelector.h"
#import "SWDocument.h"
#import "SWAppearance.h"

// Heights for the panel, based on what is shown
#define LARGE_HEIGHT (467 + extraHeight)
#define SMALL_HEIGHT (367 + extraHeight)

// Room added to the palette for the Dream tool's row
static CGFloat extraHeight = 0;

@implementation SWToolboxController

@synthesize lineWidth;
@synthesize selectionTransparency;
@synthesize currentTool;
@synthesize fillStyle;
@synthesize foregroundColor;
@synthesize backgroundColor;
@synthesize activeDocument;
//@synthesize toolListArray;


// Curiosity...!
- (void)windowDidBecomeKey:(NSNotification *)notification
{
	NSWindow *window = [notification object];

	NSDocumentController *controller = [NSDocumentController sharedDocumentController];
	id document = [controller documentForWindow:window];
	if (document && [document class] == [SWDocument class]) {
        activeDocument = document;
		DebugLog(@"Key window is %@", document);		
	}
}


+ (id)sharedToolboxPanelController
{
	// By calling it static, a second instance of the pointer will never be created
	static SWToolboxController *sharedController;
	
	if (!sharedController) {
		sharedController = [[SWToolboxController alloc] initWithWindowNibName:@"Toolbox"];
	}
	
	return sharedController;
}


// Override the initializer
- (id)initWithWindowNibName:(NSString *)windowNibName
{
	if (self = [super initWithWindowNibName:windowNibName]) {		
		// Curiosity...
		[[NSNotificationCenter defaultCenter] addObserver:self
			   selector:@selector(windowDidBecomeKey:)
				   name:NSWindowDidBecomeKeyNotification
				 object:nil];
		
	
		// Do some other initialization stuff
		[NSBezierPath setDefaultLineCapStyle:NSRoundLineCapStyle];
		[NSBezierPath setDefaultLineJoinStyle:NSRoundLineJoinStyle];
		[NSBezierPath setDefaultWindingRule:NSEvenOddWindingRule];
	}
	
	return self;
}


// Alert the observers that something's going on
- (void)awakeFromNib
{	
	// The palette was a "textured" panel, which modern macOS paints black
	// under Paintbrush's black line-art icons: make it a plain, light panel
	NSWindow *panel = [self window];
	[panel setStyleMask:[panel styleMask] & ~NSWindowStyleMaskTexturedBackground];
	[panel setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
	[panel setBackgroundColor:[NSColor windowBackgroundColor]];
	
	[self addDreamToolButton];
	
	// Mah toolbox!  MINE!
	toolbox = [[SWToolbox alloc] initWithDocument:nil];
	
	// Set the starting toolbox info
	[self setLineWidthDisplay:3];
	// Ink that shows up on a new canvas in the current appearance, and the
	// canvas's own colour as the eraser's
	[self setForegroundColor:SWDefaultInkColor()];
	[self setBackgroundColor:SWDefaultCanvasColor()];
	[self setFillStyle:STROKE_ONLY];
	// Selections carry just the ink: the canvas under them stays put
	[self setSelectionTransparency:YES];
	[self changeCurrentTool:toolMatrix];	
}


// Paintbrush's palette is a 2-column matrix laid out in Interface Builder; the
// Dream tool gets a new row at the bottom of it, and everything below the
// matrix moves down to make room.
- (void)addDreamToolButton
{
	NSView *content = [[self window] contentView];
	NSRect oldMatrixFrame = [toolMatrix frame];
	NSButtonCell *prototype = [toolMatrix cellAtRow:0 column:0];
	NSInteger row = [toolMatrix numberOfRows];
	
	[toolMatrix addRow];
	NSButtonCell *dream = [[prototype copy] autorelease];
	[dream setTitle:@"Dream"];
	[dream setImage:[SWDreamTool toolImage]];
	[dream setImagePosition:NSImageOnly];
	[dream setState:NSControlStateValueOff];
	[toolMatrix putCell:dream atRow:row column:0];
	[toolMatrix setToolTip:NSLocalizedString(@"Dream: click inside a closed shape to turn it into a box you can dive into", nil)
				   forCell:dream];
	
	NSButtonCell *blank = [[prototype copy] autorelease];
	[blank setTitle:@""];
	[blank setImage:nil];
	[blank setEnabled:NO];
	[blank setTransparent:YES];
	[toolMatrix putCell:blank atRow:row column:1];
	
	extraHeight = [toolMatrix cellSize].height + [toolMatrix intercellSpacing].height;
	
	// Grow the window downwards, keeping the top where it is
	BOOL autoresizes = [content autoresizesSubviews];
	[content setAutoresizesSubviews:NO];
	NSRect windowFrame = [[self window] frame];
	windowFrame.origin.y -= extraHeight;
	windowFrame.size.height += extraHeight;
	[[self window] setFrame:windowFrame display:NO];
	
	// Content is not flipped: views keep their distance from the top, the
	// matrix stretches down by one row, and views below it move down
	for (NSView *subview in [content subviews])
	{
		NSRect f = [subview frame];
		if (subview == toolMatrix)
		{
			f.origin.y = NSMinY(oldMatrixFrame);
			f.size.height = NSHeight(oldMatrixFrame) + extraHeight;
		}
		else if (NSMaxY(f) <= NSMinY(oldMatrixFrame) + 1)
			; // below the matrix: same distance from the bottom, i.e. pushed down
		else
			f.origin.y += extraHeight;
		[subview setFrame:f];
	}
	[toolMatrix sizeToCells];
	[content setAutoresizesSubviews:autoresizes];
	[toolMatrix setNeedsDisplay:YES];
}


// Called externally at times
- (void)updateInfo
{
	[self setLineWidthDisplay:[self lineWidthDisplay]];
	[self setForegroundColor:[self foregroundColor]];
	[self setBackgroundColor:[self backgroundColor]];
	[self setFillStyle:[self fillStyle]];
	[self setSelectionTransparency:[self selectionTransparency]];
	[self changeCurrentTool:toolMatrix];	
}


// The slider moved, meaning the line width should change
- (void)setLineWidth:(NSInteger)width
{
	// Allows for more line widths with less tick marks
	lineWidth = 2*width - 2;

	//[currentTool setLineWidth:lineWidth];
}


- (void)setLineWidthDisplay:(NSInteger)width
{
	[self setLineWidth:width];
}


- (NSInteger)lineWidthDisplay
{
	return (1+lineWidth) / 2 + 1;
}


- (void)setCurrentTool:(NSString *)tool
{
	// Don't tie up loose ends if there's no tool!
	currentTool = tool;
	
	SWTool *tempTool = [toolbox toolForLabel:currentTool];
		
	[fillMatrix setHidden:(![tempTool shouldShowFillOptions])];
	[transparencyMatrix setHidden:(![tempTool shouldShowTransparencyOptions])];
	
	// Handle resizing of tool palette, based on which tool is selected
	NSRect aRect = [[super window] frame];
	if ([tempTool shouldShowFillOptions] || [tempTool shouldShowTransparencyOptions]) {
		aRect.origin.y += (aRect.size.height - LARGE_HEIGHT);
		aRect.size.height = LARGE_HEIGHT;
	} else {
		aRect.origin.y += (aRect.size.height - SMALL_HEIGHT);
		aRect.size.height = SMALL_HEIGHT;
	}
	// The palette is normally hidden now; don't block on animating it
	[[super window] setFrame:aRect display:[[super window] isVisible] animate:[[super window] isVisible]];
}


- (void)keyDown:(NSEvent *)event
{
	// At the moment, most of the keyboard shortcuts are set in Interface Builder
	NSUInteger modifiers = [event modifierFlags];
	
	if (modifiers & NSAlternateKeyMask) {
		// They held option
		if ([event keyCode] == 125) {
			// They pressed down
			[self setLineWidthDisplay:fmax([self lineWidthDisplay]-1,1)];
		} else if ([event keyCode] == 126) {
			// They pressed up
			[self setLineWidthDisplay:[self lineWidthDisplay]+1];
		}
	} else {
		// Check the letter pressed
		NSString *string = [[event characters] lowercaseString];
		
		switch([string characterAtIndex:0]) {
			case 'a':
				DebugLog(@"AAA");
				break;
		}
	}
}

// The IBActions we'll need
// Replaces the front color with the back, and vice-versa
- (IBAction)flipColors:(id)sender 
{
	NSColor *tempColor = [foregroundColor copy];
	[self setForegroundColor:backgroundColor];
	[self setBackgroundColor:tempColor];
}


// We use the title of the cell to indicate which tool to use
//TODO: Make this localization-friendly
- (IBAction)changeCurrentTool:(id)sender
{
	NSString *string = [[sender selectedCell] title];
	if (string && ![string isEqualToString:@""])
		[self setCurrentTool:string];
}


- (IBAction)changeFillStyle:(id)sender
{
	[self setFillStyle:[sender selectedTag]];
}


- (IBAction)changeSelectionTransparency:(id)sender
{
	[self setSelectionTransparency:[sender selectedTag]];
}


// If "Paste" or "Select All" is chosen, we should switch to the scissors tool
- (void)switchToScissors:(id)sender
{
	[self selectToolNamed:@"Selection"];
}


- (void)selectToolNamed:(NSString *)name
{
	for (NSCell *cell in [toolMatrix cells])
	{
		if ([[cell title] isEqualToString:name])
		{
			[toolMatrix selectCell:cell];
			[self changeCurrentTool:toolMatrix];
			break;
		}
	}
}


- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[toolbox release];
	[super dealloc];
}

@end
