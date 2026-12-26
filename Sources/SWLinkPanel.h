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

// File ▸ Connect iPhone…: a small window with the code a phone scans to see
// this Mac's boards (SWLinkHost), who's connected, and a way to start over.
// Showing it is what turns the link on.
@interface SWLinkPanel : NSObject
{
	NSWindow *window;
	NSView *root;
	BOOL copied;
}

+ (SWLinkPanel *)shared;
- (void)show;
- (NSWindow *)window;

@end
