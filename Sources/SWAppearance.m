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


#import "SWAppearance.h"

NSString * const kSWAppearanceKey = @"Appearance";
NSString * const kSWAppearanceDidChangeNotification = @"SWAppearanceDidChange";

SWAppearanceMode SWCurrentAppearanceMode(void)
{
	NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:kSWAppearanceKey];
	return n ? (SWAppearanceMode)[n integerValue] : SWAppearanceDark;
}


void SWApplyAppearance(void)
{
	switch (SWCurrentAppearanceMode())
	{
		case SWAppearanceLight:
			[NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
			break;
		case SWAppearanceDark:
			[NSApp setAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
			break;
		default:
			[NSApp setAppearance:nil];
			break;
	}
}


void SWSetAppearanceMode(SWAppearanceMode mode)
{
	[[NSUserDefaults standardUserDefaults] setInteger:mode forKey:kSWAppearanceKey];
	SWApplyAppearance();
	[[NSNotificationCenter defaultCenter] postNotificationName:kSWAppearanceDidChangeNotification object:nil];
}


BOOL SWAppearanceIsDark(void)
{
	NSAppearance *appearance = [NSApp effectiveAppearance];
	if (!appearance)
		return SWCurrentAppearanceMode() != SWAppearanceLight;
	return [[appearance bestMatchFromAppearancesWithNames:
			 [NSArray arrayWithObjects:NSAppearanceNameAqua, NSAppearanceNameDarkAqua, nil]]
			isEqualToString:NSAppearanceNameDarkAqua];
}


NSColor *SWDefaultCanvasColor(void)
{
	if (SWAppearanceIsDark())
		return [NSColor colorWithCalibratedRed:0.098 green:0.098 blue:0.110 alpha:1.0];
	return [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:1.0];
}


NSColor *SWDefaultInkColor(void)
{
	if (SWAppearanceIsDark())
		return [NSColor colorWithCalibratedRed:0.96 green:0.96 blue:0.97 alpha:1.0];
	return [NSColor colorWithCalibratedRed:0.0 green:0.0 blue:0.0 alpha:1.0];
}
