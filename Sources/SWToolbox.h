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


#import <Cocoa/Cocoa.h>

@class SWToolboxController;
@class SWTool;
@class SWDocument;

@interface SWToolbox : NSObject 
{
	NSMutableDictionary *toolList;
	SWToolboxController *sharedController;
	SWDocument *document;	// unretained
	
	// The currently-selected tool
	SWTool *currentTool;
	
	// A tool lent out for a moment (a right-drag's freehand selection): it
	// gets the canvas until it's done, while the chosen tool stays chosen
	SWTool *borrowedTool;
}

@property (retain,nonatomic) SWTool *currentTool;

- (id)initWithDocument:(SWDocument *)doc;
- (void)detachFromDocument;
+ (NSArray *)toolClassList;
- (SWTool *)toolForLabel:(NSString *)label;
- (void)tieUpLooseEndsForCurrentTool;	// also gives a borrowed tool back

// -currentTool is the borrowed tool while there is one
- (void)borrowTool:(SWTool *)tool;
- (void)returnBorrowedTool;
- (BOOL)isBorrowing;

@end
