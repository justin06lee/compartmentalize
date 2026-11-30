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


#import <Cocoa/Cocoa.h>

// A floating piece of chrome: Liquid Glass on macOS 26 and later, a
// vibrant blur with rounded corners before that. Put controls in
// -contentView; it fills the glass and clips to it.
@interface SWGlassView : NSView
{
	NSView *effectView;
	NSView *contentView;
	CGFloat cornerRadius;
}

- (id)initWithFrame:(NSRect)frame cornerRadius:(CGFloat)radius interactive:(BOOL)interactive;

@property (readonly) NSView *contentView;
@property (nonatomic) CGFloat cornerRadius;

@end
