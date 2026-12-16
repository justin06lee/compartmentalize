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


#import "SWDocument+iOS.h"
#import "SWPaintView.h"
#import "SWCanvasChrome.h"
#import "SWToolbox.h"
#import "SWToolboxController.h"
#import "SWImageDataSource.h"
#import "SWLayer.h"
#import "SWObject.h"
#import "SWAppearance.h"
#import <objc/runtime.h>

@interface SWDocument (PrivateShared)
- (void)showLayer:(SWLayer *)layer state:(SWViewState)state;
- (SWViewState)initialViewStateForLayer:(SWLayer *)layer;
@end

static char kSWTextHandlerKey;


@implementation SWDocument (iOS)

- (void)attachPaintView:(SWPaintView *)view chrome:(SWCanvasChrome *)aChrome
{
	toolboxController = [SWToolboxController sharedToolboxPanelController];
	paintView = view;
	[paintView setDocument:self];
	[aChrome retain];
	[chrome release];
	chrome = aChrome;

	// A new board: a fresh infinite canvas the size of the screen
	if (!rootLayer)
	{
		SWImageDataSource *ds = [[SWImageDataSource alloc] initWithWorldRect:NSMakeRect(0, 0, MAX(512, CGRectGetWidth([view bounds])),
																						  MAX(512, CGRectGetHeight([view bounds])))];
		rootLayer = [[SWLayer alloc] initWithDataSource:ds];
		[ds release];
	}
	[self showLayer:rootLayer state:[self initialViewStateForLayer:rootLayer]];
}

- (void)detachFromScreen
{
	[toolbox tieUpLooseEndsForCurrentTool];
	if (paintView)
	{
		[currentLayer setViewState:[paintView viewState]];
		[currentLayer setHasViewState:YES];
	}
	[chrome teardown];
	[chrome release];
	chrome = nil;
	[paintView setDocument:nil];
	paintView = nil;
}

- (SWCanvasChrome *)chrome
{
	return chrome;
}


#pragma mark Text

- (void)setTextEntryHandler:(void (^)(void (^)(NSString *)))handler
{
	objc_setAssociatedObject(self, &kSWTextHandlerKey, handler, OBJC_ASSOCIATION_COPY);
}

// The text tool asks for its words: the board's screen asks for them
- (void)showTextSheet:(NSNotification *)n
{
	void (^handler)(void (^)(NSString *)) = objc_getAssociatedObject(self, &kSWTextHandlerKey);
	if (!handler)
	{
		[toolbox tieUpLooseEndsForCurrentTool];
		return;
	}
	NSColor *color = [toolboxController foregroundColor];
	CGFloat size = MAX(14, [toolboxController lineWidth] * 4 + 14);
	handler(^(NSString *text) {
		if ([text length] == 0)
		{
			[toolbox tieUpLooseEndsForCurrentTool];
			return;
		}
		NSAttributedString *str = [[[NSAttributedString alloc] initWithString:text attributes:@{
			NSFontAttributeName: [UIFont systemFontOfSize:size weight:UIFontWeightMedium],
			NSForegroundColorAttributeName: color ? color : [UIColor labelColor] }] autorelease];
		[[NSNotificationCenter defaultCenter] postNotificationName:@"SWTextEntered" object:self userInfo:@{@"newText": str}];
	});
}


// The Mac's File ▸ Export; on iOS it's the share sheet in the board's menu
- (IBAction)exportLayerAsImage:(id)sender
{
}


#pragma mark Pictures of it

- (UIImage *)imageOfCanvas:(SWLayer *)canvas maxSide:(CGFloat)maxSide aspect:(CGFloat)aspect
{
	// What's drawn, and the objects placed on it, in the world
	SWImageDataSource *ds = [canvas dataSource];
	NSRect content = [ds contentBounds];
	NSPoint o = [ds origin];
	if (!NSIsEmptyRect(content))
		content = NSOffsetRect(content, o.x, o.y);
	for (SWObjectInstance *i in [canvas instances])
	{
		NSRect r = [canvas worldRectOfInstance:i];
		if (!NSIsEmptyRect(r))
			content = NSIsEmptyRect(content) ? r : NSUnionRect(content, r);
	}
	if (NSIsEmptyRect(content))
		return nil;
	content = NSIntegralRect(NSInsetRect(content, -16, -16));
	// Widened (or heightened) to the frame it goes in, the canvas round it filling the rest
	if (aspect > 0 && NSHeight(content) > 0)
	{
		if (NSWidth(content) / NSHeight(content) < aspect)
			content = NSInsetRect(content, -(NSHeight(content) * aspect - NSWidth(content)) / 2, 0);
		else
			content = NSInsetRect(content, 0, -(NSWidth(content) / aspect - NSHeight(content)) / 2);
		content = NSIntegralRect(content);
	}
	CGFloat k = maxSide > 0 ? MIN(1, maxSide / MAX(NSWidth(content), NSHeight(content))) : 1;
	CGSize size = CGSizeMake(MAX(1, round(NSWidth(content) * k)), MAX(1, round(NSHeight(content) * k)));
	UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
	[format setScale:1];
	[format setOpaque:YES];
	UIGraphicsImageRenderer *r = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] autorelease];
	return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
		CGContextRef ctx = [c CGContext];
		CGContextScaleCTM(ctx, size.width / NSWidth(content), size.height / NSHeight(content));
		CGContextTranslateCTM(ctx, -NSMinX(content), -NSMinY(content));
		CGContextSetInterpolationQuality(ctx, k >= 1 ? kCGInterpolationNone : kCGInterpolationMedium);
		[canvas drawInContext:ctx worldRect:content includeBuffer:NO highlighting:nil];
	}];
}

- (UIImage *)imageOfCurrentCanvas
{
	[toolbox tieUpLooseEndsForCurrentTool];
	return [self imageOfCanvas:currentLayer maxSide:0 aspect:0];
}

- (UIImage *)thumbnailOfSize:(CGFloat)side
{
	return rootLayer ? [self imageOfCanvas:rootLayer maxSide:side aspect:4.0 / 3.0] : nil;
}

@end
