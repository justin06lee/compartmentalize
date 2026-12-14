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


#import "SWToolbox.h"
#import "SWToolList.h"
#import "SWToolboxController.h"
#import "SWPaintView.h"
#import "SWDocument.h"

@implementation SWToolbox


- (id)initWithDocument:(SWDocument *)doc
{
	self = [super init];
	if (self) {
		document = doc;
		sharedController = [SWToolboxController sharedToolboxPanelController];
		
		// Create the dictionary
		NSArray *classes = [SWToolbox toolClassList];
		toolList = [[NSMutableDictionary alloc] initWithCapacity:[classes count]];
		for (Class c in classes) 
		{
			SWTool *tool = [[c alloc] initWithController:sharedController];
			[tool setDocument:doc];
			[toolList setObject:tool forKey:[tool description]];
			[tool release];
		}
		
		[sharedController addObserver:self 
						   forKeyPath:@"currentTool" 
							  options:NSKeyValueObservingOptionNew 
							  context:NULL];
		
		// Set the initial tool info
		[sharedController updateInfo];
	}
	return self;
}


- (void)detachFromDocument
{
	[self tieUpLooseEndsForCurrentTool];
	for (SWTool *tool in [toolList allValues]) {
		[tool setDocument:nil];
	}
	document = nil;
}


// Don't forget to remove my registration to the toolbox controller!
- (void)dealloc
{
	[sharedController removeObserver:self forKeyPath:@"currentTool"];
	[toolList release];
	[currentTool release];
	[borrowedTool release];
	[super dealloc];
}


- (SWTool *)currentTool
{
	return borrowedTool ? borrowedTool : currentTool;
}


- (void)updateCursor
{
	[[document paintView] cursorUpdate:nil];
}


- (void)borrowTool:(SWTool *)tool
{
	if (borrowedTool)
		[self returnBorrowedTool];
	[currentTool tieUpLooseEnds];
	borrowedTool = [tool retain];
	[self updateCursor];
}


- (void)returnBorrowedTool
{
	if (!borrowedTool)
		return;
	SWTool *tool = borrowedTool;
	borrowedTool = nil;
	[tool tieUpLooseEnds];
	[tool release];
	[self updateCursor];
}


- (BOOL)isBorrowing
{
	return borrowedTool != nil;
}


// Here's the setter for the tool: make sure you wrap up loose ends for the previous tool!
- (void)setCurrentTool:(SWTool *)tool
{
	[self returnBorrowedTool];
	[currentTool tieUpLooseEnds];
	[tool retain];
	[currentTool release];
	currentTool = tool;
	
	[self updateCursor];
}


// Something happened!
- (void)observeValueForKeyPath:(NSString *)keyPath 
					  ofObject:(id)object 
						change:(NSDictionary *)change 
					   context:(void *)context
{
	id thing = [change objectForKey:NSKeyValueChangeNewKey];
	
	if ([keyPath isEqualToString:@"currentTool"]) {
		SWTool *tool = [self toolForLabel:thing];
		if (tool) {
			[self setCurrentTool:tool];
		}
	}
}


// Which tool comes from which label?
- (SWTool *)toolForLabel:(NSString *)label
{
	if (![label isKindOfClass:[NSString class]]) {
		return nil;
	}
	return [toolList objectForKey:label];
}


+ (NSArray *)toolClassList
{
	return [NSArray arrayWithObjects:[SWBrushTool class], [SWEraserTool class], [SWSelectionTool class], 
			[SWAirbrushTool class], [SWFillTool class], [SWBombTool class], [SWLineTool class], 
			[SWCurveTool class], [SWRectangleTool class], [SWEllipseTool class], [SWRoundedRectangleTool class], 
			[SWTextTool class], [SWEyeDropperTool class], [SWZoomTool class], [SWDreamTool class], nil];
}


- (void)tieUpLooseEndsForCurrentTool
{
	if (borrowedTool)
		[self returnBorrowedTool];
	else
		[currentTool tieUpLooseEnds];
}


@end
