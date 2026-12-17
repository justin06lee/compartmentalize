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


#import "SWTool.h"
#import "SWToolboxController.h"
#import "SWDocument.h"
#import "SWImageDataSource.h"

// A stroke that reaches the canvas's end grows it this far past the
// pointer, so it doesn't have to grow again on every move
#define kSWStrokeGrowth 1024.0

@implementation SWTool

@synthesize flags;
@synthesize document;

- (id)initWithController:(SWToolboxController *)controller
{
	if(self = [super init]) 
	{
		[self resetRedrawRect];
		toolboxController = controller;
		[controller addObserver:self 
					 forKeyPath:@"lineWidth" 
						options:NSKeyValueObservingOptionNew 
						context:NULL];
		[controller addObserver:self 
					 forKeyPath:@"foregroundColor" 
						options:NSKeyValueObservingOptionNew 
						context:NULL];
		[controller addObserver:self 
					 forKeyPath:@"backgroundColor" 
						options:NSKeyValueObservingOptionNew 
						context:NULL];
		[controller addObserver:self 
					 forKeyPath:@"fillStyle" 
						options:NSKeyValueObservingOptionNew 
						context:NULL];
	}
	return self;
}

// The tools will observe several values set by the toolbox
- (void)observeValueForKeyPath:(NSString *)keyPath 
					  ofObject:(id)object 
						change:(NSDictionary *)change 
					   context:(void *)context
{
	id thing = [change objectForKey:NSKeyValueChangeNewKey];
	if (!thing || thing == [NSNull null]) {
		return;
	}
	
	if ([keyPath isEqualToString:@"lineWidth"]) {
		[self setLineWidth:[thing integerValue]];
	} else if ([keyPath isEqualToString:@"foregroundColor"]) {
		[self setFrontColor:thing];
	} else if ([keyPath isEqualToString:@"backgroundColor"]) {
		[self setBackColor:thing];
	} else if ([keyPath isEqualToString:@"fillStyle"]) {
		SWFillStyle fillStyle = [thing integerValue];
		[self setShouldFill:(fillStyle == FILL_ONLY || fillStyle == FILL_AND_STROKE) 
					 stroke:(fillStyle == STROKE_ONLY || fillStyle == FILL_AND_STROKE)];
	}
}

- (void)resetRedrawRect
{
	redrawRect = savedRect = NSMakeRect(CGFLOAT_MAX, CGFLOAT_MAX, 0.0, 0.0);
}

- (NSColor *)drawingColor
{
	return frontColor;
}


- (CGFloat)lineWidth
{
	return lineWidth;
}

- (void)setFrontColor:(NSColor *)front
{
	NSColor *newColor = [front copy];
	[frontColor release];
	frontColor = newColor;
}

- (void)setBackColor:(NSColor *)back
{
	NSColor *newColor = [back copy];
	[backColor release];
	backColor = newColor;
}

- (void)setLineWidth:(CGFloat)width
{
	lineWidth = width;
}

- (void)setShouldFill:(BOOL)fill stroke:(BOOL)stroke
{
	shouldFill = fill;
	shouldStroke = stroke;
}

- (NSPoint)savedPoint
{
	return savedPoint;
}

- (void)setSavedPoint:(NSPoint)aPoint
{
	savedPoint = aPoint;
}

- (void)deleteKey
{
	// ?
}

- (void)abandonStroke
{
	// Tools that keep a path across a stroke forget it here
}

- (BOOL)growsCanvasWhileDragging
{
	return NO;
}

- (CGFloat)strokeReach
{
	return ceil(lineWidth / 2.0) + 8.0;
}

- (BOOL)growCanvasForStrokeAt:(NSPoint)p visible:(NSRect)visibleImageRect
{
	SWImageDataSource *ds = [document dataSource];
	if (!ds || ![self growsCanvasWhileDragging] || !isfinite(p.x) || !isfinite(p.y))
		return NO;
	CGFloat reach = [self strokeReach];
	NSRect must = NSMakeRect(floor(p.x - reach), floor(p.y - reach), ceil(2 * reach), ceil(2 * reach));
	NSSize size = [ds size];
	if (NSContainsRect(NSMakeRect(0, 0, size.width, size.height), must))
	{
		[self noteCanvasFull:NO];
		return NO;
	}

	// Well past the pointer, but no further than what's on screen
	NSRect want = NSIntersectionRect(NSInsetRect(must, -kSWStrokeGrowth, -kSWStrokeGrowth),
									 NSInsetRect(visibleImageRect, -64, -64));
	want = NSIsEmptyRect(want) ? must : NSUnionRect(want, must);
	NSPoint before = [ds origin];
	if (![ds ensureCoversWorldRect:NSOffsetRect(want, before.x, before.y)] &&
		![ds ensureCoversWorldRect:NSOffsetRect(must, before.x, before.y)])
	{
		[self noteCanvasFull:YES];
		return NO;
	}
	[self noteCanvasFull:NO];
	NSPoint after = [ds origin];
	[self canvasDidShiftBy:NSMakePoint(before.x - after.x, before.y - after.y) oldSize:size];
	return YES;
}

- (void)noteCanvasFull:(BOOL)full
{
	if (full && !canvasFull)
		canvasFullUnsaid = YES;
	canvasFull = full;
}

- (BOOL)takeCanvasFullWarning
{
	BOOL unsaid = canvasFullUnsaid;
	canvasFullUnsaid = NO;
	return unsaid;
}

- (void)canvasDidShiftBy:(NSPoint)d oldSize:(NSSize)oldSize
{
	savedPoint.x += d.x;
	savedPoint.y += d.y;
	if (path)
	{
		NSAffineTransform *t = [NSAffineTransform transform];
		[t translateXBy:d.x yBy:d.y];
		[path transformUsingAffineTransform:t];
	}
	if (redrawRect.origin.x < 1e12)
		redrawRect = NSOffsetRect(redrawRect, d.x, d.y);
	if (savedRect.origin.x < 1e12)
		savedRect = NSOffsetRect(savedRect, d.x, d.y);
}

- (void)tieUpLooseEnds
{
	// Must be overridden if you want something more interesting to happen
	DebugLog(@"%@ tool is tying up loose ends", [self class]);
}

- (void)mouseHasMoved:(NSPoint)aPoint
{
	// Does nothing! It's up to the subclasses to implement this one
}

// Used to make the drawing faster
- (NSRect)addRedrawRectFromPoint:(NSPoint)p1 toPoint:(NSPoint)p2
{
	NSRect tempRect;
	tempRect.origin = NSMakePoint(round(fmin(p1.x, p2.x) - (lineWidth/2) - 1), round(fmin(p1.y, p2.y) - (lineWidth/2) - 1));
	tempRect.size = NSMakeSize((fabs(p1.x - p2.x) + lineWidth + 2), (fabs(p1.y - p2.y) + lineWidth + 2));
	return [self addRectToRedrawRect:tempRect];
}

- (NSRect)addRectToRedrawRect:(NSRect)newRect
{
	// The redraw region should include both the current rectangle and
	// the last action's rectangle
	redrawRect = NSUnionRect(newRect, savedRect);
	
	// Save the current new rectangle for next time
	savedRect = newRect;
	
	// Just to be save, outsed the right of the rectangle by an extra pixel
	// Hack to fix bug with some fonts and the text tool
	redrawRect.size.width += 1.0;
	
	return redrawRect;
}

- (NSRect)invalidRect
{
	return redrawRect;
}

- (BOOL)shouldShowFillOptions
{
	return NO;
}

- (BOOL)shouldShowTransparencyOptions
{
	return NO;
}

- (void)dealloc
{
	[frontColor release];
	[backColor release];
	[customCursor release];
	[toolboxController removeObserver:self forKeyPath:@"lineWidth"];
	[toolboxController removeObserver:self forKeyPath:@"foregroundColor"];
	[toolboxController removeObserver:self forKeyPath:@"backgroundColor"];
	[toolboxController removeObserver:self forKeyPath:@"fillStyle"];
	[super dealloc];
}


@end
