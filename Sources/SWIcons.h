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

// The app's icons: outline drawings on a 24-unit grid, most of them from
// Lucide (lucide.dev, ISC licence: Resources/LICENSE-Lucide.txt), a few
// drawn here in the same style. Template images, so they take the tint of
// wherever they're shown.
BOOL SWIconExists(NSString *name);
NSImage *SWIcon(NSString *name, CGFloat size);
