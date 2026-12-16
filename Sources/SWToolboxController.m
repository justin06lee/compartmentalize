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
#import "SWDocument.h"
#import "SWAppearance.h"

@implementation SWToolboxController

@synthesize lineWidth;
@synthesize selectionTransparency;
@synthesize currentTool;
@synthesize fillStyle;
@synthesize foregroundColor;
@synthesize backgroundColor;


+ (NSSet *)validToolNames
{
	static NSSet *names = nil;
	if (!names) {
		names = [[NSSet alloc] initWithObjects:
				 @"Selection", @"Brush", @"Eraser", @"Airbrush", @"Fill",
				 @"Eyedropper", @"Line", @"Curve", @"Rectangle",
				 @"Rounded Rectangle", @"Ellipse", @"Text", @"Bomb",
				 @"Zoom", @"Dream", nil];
	}
	return names;
}


#if TARGET_OS_IPHONE
// The board on screen says when it's in front (SWBoardViewController)
- (SWDocument *)activeDocument
{
	return activeDocument;
}

- (void)setActiveDocument:(SWDocument *)doc
{
	activeDocument = doc;
}

#else
- (void)windowDidBecomeKey:(NSNotification *)notification
{
	NSWindow *window = [notification object];
	NSDocumentController *controller = [NSDocumentController sharedDocumentController];
	id document = [controller documentForWindow:window];
	if (document && [document isKindOfClass:[SWDocument class]]) {
		activeDocument = document;
		DebugLog(@"Key window is %@", document);
	}
}


- (void)windowWillClose:(NSNotification *)notification
{
	NSWindow *window = [notification object];
	NSDocumentController *controller = [NSDocumentController sharedDocumentController];
	id document = [controller documentForWindow:window];
	if (activeDocument && (document == activeDocument || window == [activeDocument windowForSheet])) {
		activeDocument = nil;
	}
}


- (SWDocument *)activeDocument
{
	if (activeDocument)
		return activeDocument;
	id current = [[NSDocumentController sharedDocumentController] currentDocument];
	if ([current isKindOfClass:[SWDocument class]])
		return current;
	return nil;
}
#endif


+ (id)sharedToolboxPanelController
{
	static SWToolboxController *sharedController = nil;
	if (!sharedController) {
		sharedController = [[SWToolboxController alloc] init];
	}
	return sharedController;
}


- (id)init
{
	self = [super init];
	if (self) {
#if !TARGET_OS_IPHONE
		NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
		[nc addObserver:self
			   selector:@selector(windowDidBecomeKey:)
				   name:NSWindowDidBecomeKeyNotification
				 object:nil];
		[nc addObserver:self
			   selector:@selector(windowWillClose:)
				   name:NSWindowWillCloseNotification
				 object:nil];
#endif

		[NSBezierPath setDefaultLineCapStyle:NSLineCapStyleRound];
		[NSBezierPath setDefaultLineJoinStyle:NSLineJoinStyleRound];
		[NSBezierPath setDefaultWindingRule:NSWindingRuleEvenOdd];

		// Set the starting toolbox info
		[self setLineWidthDisplay:3];
		[self setForegroundColor:SWDefaultInkColor()];
		[self setBackgroundColor:SWDefaultCanvasColor()];
		[self setFillStyle:STROKE_ONLY];
		// Selections carry just the ink: the canvas under them stays put
		[self setSelectionTransparency:YES];
		[self setCurrentTool:@"Brush"];
	}
	return self;
}


// Re-broadcast current state to newly registered KVO observers (e.g. a new SWToolbox)
- (void)updateInfo
{
	[self setLineWidthDisplay:[self lineWidthDisplay]];
	[self setForegroundColor:[self foregroundColor]];
	[self setBackgroundColor:[self backgroundColor]];
	[self setFillStyle:[self fillStyle]];
	[self setSelectionTransparency:[self selectionTransparency]];
	[self setCurrentTool:[self currentTool]];
}


- (void)setLineWidth:(NSInteger)width
{
	if (width < 1)
		width = 1;
	else if (width > 50)
		width = 50;
	// Allows for more line widths with less tick marks
	lineWidth = 2 * width - 2;
}


- (void)setLineWidthDisplay:(NSInteger)width
{
	if (width < 1)
		width = 1;
	else if (width > 50)
		width = 50;
	[self setLineWidth:width];
}


- (NSInteger)lineWidthDisplay
{
	return (1 + lineWidth) / 2 + 1;
}


#if !TARGET_OS_IPHONE
- (void)handleKeyEvent:(NSEvent *)event
{
	NSUInteger modifiers = [event modifierFlags];
	if (modifiers & NSEventModifierFlagOption) {
		if ([event keyCode] == 125) {
			// Option+Down
			[self setLineWidthDisplay:[self lineWidthDisplay] - 1];
		} else if ([event keyCode] == 126) {
			// Option+Up
			[self setLineWidthDisplay:[self lineWidthDisplay] + 1];
		}
		return;
	}

	NSString *string = [[event characters] lowercaseString];
	if ([string length] == 0)
		return;
}
#endif


// Replaces the front color with the back, and vice-versa
- (IBAction)flipColors:(id)sender
{
	NSColor *tempColor = [foregroundColor copy];
	[self setForegroundColor:backgroundColor];
	[self setBackgroundColor:tempColor];
	[tempColor release];
}


// If "Paste" or "Select All" is chosen, we should switch to the scissors tool
- (void)switchToScissors:(id)sender
{
	[self selectToolNamed:@"Selection"];
}


- (void)selectToolNamed:(NSString *)name
{
	if (name && [[SWToolboxController validToolNames] containsObject:name]) {
		[self setCurrentTool:name];
	}
}


- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[currentTool release];
	[foregroundColor release];
	[backgroundColor release];
	[super dealloc];
}

@end
