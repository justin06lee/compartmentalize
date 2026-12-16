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

SWAppearanceMode SWCurrentAppearanceMode(void)
{
	NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:kSWAppearanceKey];
	if (!n)
		return SWAppearanceDark;
	NSInteger mode = [n integerValue];
	if (mode < SWAppearanceSystem)
		mode = SWAppearanceSystem;
	else if (mode > SWAppearanceDark)
		mode = SWAppearanceDark;
	return (SWAppearanceMode)mode;
}


#if TARGET_OS_IPHONE
void SWApplyAppearance(void)
{
	UIUserInterfaceStyle style = UIUserInterfaceStyleUnspecified;
	switch (SWCurrentAppearanceMode())
	{
		case SWAppearanceLight:	style = UIUserInterfaceStyleLight; break;
		case SWAppearanceDark:	style = UIUserInterfaceStyleDark; break;
		default:				break;
	}
	for (UIScene *scene in [[UIApplication sharedApplication] connectedScenes])
		if ([scene isKindOfClass:[UIWindowScene class]])
			for (UIWindow *w in [(UIWindowScene *)scene windows])
				[w setOverrideUserInterfaceStyle:style];
}
#else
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
#endif


void SWSetAppearanceMode(SWAppearanceMode mode)
{
	[[NSUserDefaults standardUserDefaults] setInteger:mode forKey:kSWAppearanceKey];
	SWApplyAppearance();
}


BOOL SWAppearanceIsDark(void)
{
#if TARGET_OS_IPHONE
	switch (SWCurrentAppearanceMode())
	{
		case SWAppearanceLight:	return NO;
		case SWAppearanceDark:	return YES;
		default:				return [[UITraitCollection currentTraitCollection] userInterfaceStyle] == UIUserInterfaceStyleDark;
	}
#else
	NSAppearance *appearance = [NSApp effectiveAppearance];
	if (!appearance)
		return SWCurrentAppearanceMode() != SWAppearanceLight;
	return [[appearance bestMatchFromAppearancesWithNames:
			 [NSArray arrayWithObjects:NSAppearanceNameAqua, NSAppearanceNameDarkAqua, nil]]
			isEqualToString:NSAppearanceNameDarkAqua];
#endif
}


NSColor *SWDefaultCanvasColor(void)
{
	if (SWAppearanceIsDark())
		return [NSColor colorWithCalibratedRed:0.0 green:0.0 blue:0.0 alpha:1.0];
	return [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:1.0];
}


NSColor *SWDefaultInkColor(void)
{
	if (SWAppearanceIsDark())
		return [NSColor colorWithCalibratedRed:1.0 green:1.0 blue:1.0 alpha:1.0];
	return [NSColor colorWithCalibratedRed:0.0 green:0.0 blue:0.0 alpha:1.0];
}
