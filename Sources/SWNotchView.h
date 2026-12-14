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
#import <QuartzCore/QuartzCore.h>

// The window's controls are solid shapes in the opposite of the window's
// appearance: black on a light window, white on a dark one. Their contents
// use the opposite appearance too, so labels and icons contrast.
//
// A notch hangs from the top edge of the window: flat on top, with the
// shoulders curving in to meet the edge, and rounded at the bottom. A capsule
// is just a pill.
@interface SWNotchView : NSView
{
	CAShapeLayer *fill;
	CAShapeLayer *clip;
	NSView *contentView;
	CGFloat flare;
	CGFloat bottomRadius;
	BOOL capsule;
	BOOL deferShapeUpdate;
	id clickTarget;		// weak
	SEL clickAction;
}

- (id)initWithFrame:(NSRect)frame capsule:(BOOL)isCapsule;

// Notch geometry: the shoulders' curve, and the bottom corners. The body is
// the frame less a flare on either side.
- (void)setFlare:(CGFloat)f bottomRadius:(CGFloat)r;
- (void)setFrame:(NSRect)frameRect flare:(CGFloat)fl bottomRadius:(CGFloat)br;

@property (readonly) NSView *contentView;	// clipped to the shape, opposite appearance
@property (readonly) CGFloat flare;
@property (readonly) CGFloat bottomRadius;

// The notch works like a title bar: dragging it (or any empty part of it)
// moves the window, and a double-click does whatever the system does for a
// title bar's double-click. A plain click sends the action to the target;
// a double-click also sends -notchDoubleClicked: if the target has it.
@property (assign) id clickTarget;
@property (assign) SEL clickAction;

@end

// The shape's colour, resolved in the contents' (opposite) appearance
NSColor *SWNotchFillColor(void);
