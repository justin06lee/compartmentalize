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

// Light, dark, or follow the system. Dark is the default.
typedef NS_ENUM(NSInteger, SWAppearanceMode) {
	SWAppearanceSystem = 0,
	SWAppearanceLight = 1,
	SWAppearanceDark = 2,
};

extern NSString * const kSWAppearanceKey;
extern NSString * const kSWAppearanceDidChangeNotification;

SWAppearanceMode SWCurrentAppearanceMode(void);
void SWSetAppearanceMode(SWAppearanceMode mode);	// saves, applies to NSApp, notifies
void SWApplyAppearance(void);
BOOL SWAppearanceIsDark(void);

// What a brand-new canvas looks like, and the ink you start with on it
NSColor *SWDefaultCanvasColor(void);
NSColor *SWDefaultInkColor(void);
