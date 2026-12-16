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


// The one framework import for code shared by the Mac app and the iPhone
// and iPad app (ios/). On the Mac it's Cocoa. On iOS it's UIKit, plus small
// stand-ins for the few AppKit classes the canvas code uses (bitmaps,
// colours, paths, graphics contexts and geometry: ios/Compartmentalize/Shims).

#import <TargetConditionals.h>

#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#import "SWAppKitShims.h"
#else
#import <Cocoa/Cocoa.h>
#endif
