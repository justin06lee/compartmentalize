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
 *
 * The icon drawings marked as Lucide below are
 * Copyright (c) 2026 Lucide Icons and Contributors, used under the ISC
 * License; some derive from Feather, Copyright (c) 2013-present Cole Bemis,
 * MIT License. Both licences in full: Resources/LICENSE-Lucide.txt.
 */


#import "SWIcons.h"

// Each icon is a list of shapes on Lucide's 24-unit grid:
//   path:<SVG path data>   circle:cx cy r   ellipse:cx cy rx ry
//   rect:x y w h r   line:x1 y1 x2 y2   fillrect:x y w h r (filled, not stroked)
static NSDictionary *SWIconTable(void)
{
	static NSDictionary *table = nil;
	if (!table)
		table = [@{
			@"arrow-down": @[@"path:M12 5v14", @"path:m19 12-7 7-7-7"],
			@"arrow-up": @[@"path:m5 12 7-7 7 7", @"path:M12 19V5"],
			@"bomb": @[@"circle:11 13 9", @"path:M14.35 4.65 16.3 2.7a2.41 2.41 0 0 1 3.4 0l1.6 1.6a2.4 2.4 0 0 1 0 3.4l-1.95 1.95", @"path:m22 2-1.5 1.5"],
			@"box": @[@"path:M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16Z", @"path:m3.3 7 8.7 5 8.7-5", @"path:M12 22V12"],
			@"check": @[@"path:M20 6 9 17l-5-5"],
			@"shapes": @[@"path:M8.3 10a.7.7 0 0 1-.626-1.079L11.4 3a.7.7 0 0 1 1.198-.043L16.3 8.9a.7.7 0 0 1-.572 1.1Z", @"rect:3 14 7 7 1", @"circle:17.5 17.5 3.5"],
			@"pencil": @[@"path:M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z", @"path:m15 5 4 4"],
			@"copy": @[@"rect:8 8 14 14 2", @"path:M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"],
			@"ellipse": @[@"ellipse:12 12 10 7"],
			@"eraser": @[@"path:M21 21H8a2 2 0 0 1-1.42-.587l-3.994-3.999a2 2 0 0 1 0-2.828l10-10a2 2 0 0 1 2.829 0l5.999 6a2 2 0 0 1 0 2.828L12.834 21", @"path:m5.082 11.09 8.828 8.828"],
			@"eye": @[@"path:M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0", @"circle:12 12 3"],
			@"eye-off": @[@"path:M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49", @"path:M14.084 14.158a3 3 0 0 1-4.242-4.242", @"path:M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143", @"path:m2 2 20 20"],
			@"lasso": @[@"path:M3.704 14.467a10 8 0 1 1 3.115 2.375", @"path:M7 22a5 5 0 0 1-2-3.994", @"circle:5 16 2"],
			@"layers": @[@"path:M12.83 2.18a2 2 0 0 0-1.66 0L2.6 6.08a1 1 0 0 0 0 1.83l8.58 3.91a2 2 0 0 0 1.66 0l8.58-3.9a1 1 0 0 0 0-1.83z", @"path:M2 12a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 12", @"path:M2 17a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 17"],
			@"merge": @[@"path:m8 6 4-4 4 4", @"path:M12 2v10.3a4 4 0 0 1-1.172 2.872L4 22", @"path:m20 22-5-5"],
			@"paint-bucket": @[@"path:M11 7 6 2", @"path:M18.992 12H2.041", @"path:M21.145 18.38A3.34 3.34 0 0 1 20 16.5a3.3 3.3 0 0 1-1.145 1.88c-.575.46-.855 1.02-.855 1.595A2 2 0 0 0 20 22a2 2 0 0 0 2-2.025c0-.58-.285-1.13-.855-1.595", @"path:m8.5 4.5 2.148-2.148a1.205 1.205 0 0 1 1.704 0l7.296 7.296a1.205 1.205 0 0 1 0 1.704l-7.592 7.592a3.615 3.615 0 0 1-5.112 0l-3.888-3.888a3.615 3.615 0 0 1 0-5.112L5.67 7.33"],
			@"paintbrush": @[@"path:m14.622 17.897-10.68-2.913", @"path:M18.376 2.622a1 1 0 1 1 3.002 3.002L17.36 9.643a.5.5 0 0 0 0 .707l.944.944a2.41 2.41 0 0 1 0 3.408l-.944.944a.5.5 0 0 1-.707 0L8.354 7.348a.5.5 0 0 1 0-.707l.944-.944a2.41 2.41 0 0 1 3.408 0l.944.944a.5.5 0 0 0 .707 0z", @"path:M9 8c-1.804 2.71-3.97 3.46-6.583 3.948a.507.507 0 0 0-.302.819l7.32 8.883a1 1 0 0 0 1.185.204C12.735 20.405 16 16.792 16 15"],
			@"pin": @[@"path:M12 17v5", @"path:M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z"],
			@"pipette": @[@"path:m12 9-8.414 8.414A2 2 0 0 0 3 18.828v1.344a2 2 0 0 1-.586 1.414A2 2 0 0 1 3.828 21h1.344a2 2 0 0 0 1.414-.586L15 12", @"path:m18 9 .4.4a1 1 0 1 1-3 3l-3.8-3.8a1 1 0 1 1 3-3l.4.4 3.4-3.4a1 1 0 1 1 3 3z", @"path:m2 22 .414-.414"],
			@"plus": @[@"path:M5 12h14", @"path:M12 5v14"],
			@"rectangle": @[@"rect:3 5 18 14 0"],
			@"rounded-rectangle": @[@"rect:3 5 18 14 5.5"],
			@"slash": @[@"path:M22 2 2 22"],
			@"spline": @[@"circle:19 5 2", @"circle:5 19 2", @"path:M5 17A12 12 0 0 1 17 5"],
			@"spray-can": @[@"path:m12 19 8-3", @"path:M14 6h-2", @"path:M18 8.172V5a1 1 0 00-1-1h-2a1 1 0 00-1 1v3.172", @"path:m20 11-8 3", @"path:M20 20a2 2 0 01-2 2h-4a2 2 0 01-2-2v-9a3 3 0 013-3h2a3 3 0 013 3z", @"path:M4 10h.01", @"path:M4 2h.01", @"path:M4 6h.01", @"path:M8 4h.01", @"path:M8 8h.01"],
			@"square-dashed": @[@"path:M5 3a2 2 0 0 0-2 2", @"path:M19 3a2 2 0 0 1 2 2", @"path:M21 19a2 2 0 0 1-2 2", @"path:M5 21a2 2 0 0 1-2-2", @"path:M9 3h1", @"path:M9 21h1", @"path:M14 3h1", @"path:M14 21h1", @"path:M3 9v1", @"path:M21 9v1", @"path:M3 14v1", @"path:M21 14v1"],
			@"style-both": @[@"rect:3 3 18 18 3.5", @"fillrect:7.5 7.5 9 9 1"],
			@"style-filled": @[@"fillrect:3 3 18 18 3.5"],
			@"style-outline": @[@"rect:4 4 16 16 2.5"],
			@"transparent": @[@"rect:3 3 18 18 2.5", @"fillrect:3 3 6 6 0", @"fillrect:15 3 6 6 0", @"fillrect:9 9 6 6 0", @"fillrect:3 15 6 6 0", @"fillrect:15 15 6 6 0"],
			@"trash": @[@"path:M10 11v6", @"path:M14 11v6", @"path:M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6", @"path:M3 6h18", @"path:M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"],
			@"type": @[@"path:M12 4v16", @"path:M4 7V5a1 1 0 0 1 1-1h14a1 1 0 0 1 1 1v2", @"path:M9 20h6"],
			@"users": @[@"path:M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2", @"path:M16 3.128a4 4 0 0 1 0 7.744", @"path:M22 21v-2a4 4 0 0 0-3-3.87", @"circle:9 7 4"],
			@"zoom-in": @[@"circle:11 11 8", @"line:21 21 16.65 16.65", @"line:11 8 11 14", @"line:8 11 14 11"],
		} retain];
	return table;
}


#pragma mark - SVG path data

typedef struct {
	const char *s;
	const char *end;
} SWScanner;

static void SWSkip(SWScanner *sc)
{
	while (sc->s < sc->end && (*sc->s == ' ' || *sc->s == ',' || *sc->s == '\n' || *sc->s == '\t'))
		sc->s++;
}

static BOOL SWAtNumber(SWScanner *sc)
{
	SWSkip(sc);
	if (sc->s >= sc->end)
		return NO;
	char c = *sc->s;
	return (c >= '0' && c <= '9') || c == '-' || c == '+' || c == '.';
}

// A number as SVG writes them: "-1.5", ".5", "1.2.3" is 1.2 then .3
static CGFloat SWNumber(SWScanner *sc)
{
	SWSkip(sc);
	const char *p = sc->s;
	char buf[64];
	int n = 0;
	if (p < sc->end && (*p == '-' || *p == '+'))
		buf[n++] = *p++;
	BOOL dot = NO, exp = NO;
	while (p < sc->end)
	{
		char c = *p;
		if (c >= '0' && c <= '9')
		{
			if (n < 62)
				buf[n++] = c;
		}
		else if (c == '.' && !dot && !exp)
		{
			dot = YES;
			if (n < 62)
				buf[n++] = c;
		}
		else if ((c == 'e' || c == 'E') && !exp)
		{
			exp = YES;
			if (n < 62)
				buf[n++] = c;
			if (p + 1 < sc->end && (p[1] == '-' || p[1] == '+'))
			{
				p++;
				if (n < 62)
					buf[n++] = *p;
			}
		}
		else
			break;
		p++;
	}
	buf[n] = 0;
	sc->s = p;
	return atof(buf);
}

// Arc flags are single digits and may run straight into what follows ("00-1")
static BOOL SWFlag(SWScanner *sc)
{
	SWSkip(sc);
	if (sc->s >= sc->end)
		return NO;
	return *sc->s++ == '1';
}

// An elliptical arc, as cubic curves (the SVG spec's endpoint-to-centre recipe)
static void SWAppendArc(NSBezierPath *path, NSPoint p0, CGFloat rx, CGFloat ry, CGFloat angle,
						BOOL large, BOOL sweep, NSPoint p1)
{
	if (NSEqualPoints(p0, p1))
		return;
	rx = fabs(rx);
	ry = fabs(ry);
	if (rx == 0 || ry == 0)
	{
		[path lineToPoint:p1];
		return;
	}
	CGFloat phi = angle * M_PI / 180.0, cphi = cos(phi), sphi = sin(phi);
	CGFloat dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2;
	CGFloat x1 = cphi * dx + sphi * dy, y1 = -sphi * dx + cphi * dy;
	CGFloat lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry);
	if (lambda > 1)
	{
		rx *= sqrt(lambda);
		ry *= sqrt(lambda);
	}
	CGFloat num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
	CGFloat den = rx * rx * y1 * y1 + ry * ry * x1 * x1;
	CGFloat k = (den == 0) ? 0 : sqrt(MAX(0, num / den));
	if (large == sweep)
		k = -k;
	CGFloat cx1 = k * rx * y1 / ry, cy1 = -k * ry * x1 / rx;
	CGFloat cx = cphi * cx1 - sphi * cy1 + (p0.x + p1.x) / 2;
	CGFloat cy = sphi * cx1 + cphi * cy1 + (p0.y + p1.y) / 2;

	CGFloat theta1 = atan2((y1 - cy1) / ry, (x1 - cx1) / rx);
	CGFloat theta2 = atan2((-y1 - cy1) / ry, (-x1 - cx1) / rx);
	CGFloat delta = theta2 - theta1;
	if (sweep && delta < 0)
		delta += 2 * M_PI;
	else if (!sweep && delta > 0)
		delta -= 2 * M_PI;

	int segments = (int)ceil(fabs(delta) / (M_PI / 2) - 1e-9);
	segments = MAX(1, segments);
	CGFloat step = delta / segments;
	CGFloat t = 4.0 / 3.0 * tan(step / 4);
	CGFloat a = theta1;
	for (int i = 0; i < segments; i++)
	{
		CGFloat b = a + step;
		CGFloat ca = cos(a), sa = sin(a), cb = cos(b), sb = sin(b);
		// On the unit circle, then scaled, rotated and moved into place
		CGFloat ux[3] = { ca - t * sa, cb + t * sb, cb };
		CGFloat uy[3] = { sa + t * ca, sb - t * cb, sb };
		NSPoint q[3];
		for (int j = 0; j < 3; j++)
		{
			CGFloat ex = ux[j] * rx, ey = uy[j] * ry;
			q[j] = NSMakePoint(cphi * ex - sphi * ey + cx, sphi * ex + cphi * ey + cy);
		}
		[path curveToPoint:(i == segments - 1 ? p1 : q[2]) controlPoint1:q[0] controlPoint2:q[1]];
		a = b;
	}
}

static NSBezierPath *SWPathFromSVG(NSString *d)
{
	NSBezierPath *path = [NSBezierPath bezierPath];
	const char *str = [d UTF8String];
	if (!str)
		return path;
	SWScanner sc = { str, str + strlen(str) };
	NSPoint cur = NSZeroPoint, start = NSZeroPoint, lastControl = NSZeroPoint;
	char cmd = 0, prev = 0;
	BOOL open = NO;

	while (YES)
	{
		SWSkip(&sc);
		if (sc.s >= sc.end)
			break;
		const char *before = sc.s;
		char c = *sc.s;
		if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))
		{
			cmd = c;
			sc.s++;
		}
		else if (!SWAtNumber(&sc) || !cmd)
			break;	// not something we can read

		BOOL rel = (cmd >= 'a' && cmd <= 'z');
		char C = (char)(rel ? cmd - 32 : cmd);
		NSPoint o = rel ? cur : NSZeroPoint;
		switch (C)
		{
			case 'M':
			{
				CGFloat x = SWNumber(&sc), y = SWNumber(&sc);
				cur = NSMakePoint(o.x + x, o.y + y);
				[path moveToPoint:cur];
				start = cur;
				open = YES;
				// More pairs after a move are lines
				cmd = rel ? 'l' : 'L';
				break;
			}
			case 'L':
			{
				if (!open) { [path moveToPoint:cur]; open = YES; }
				CGFloat x = SWNumber(&sc), y = SWNumber(&sc);
				cur = NSMakePoint(o.x + x, o.y + y);
				[path lineToPoint:cur];
				break;
			}
			case 'H':
				if (!open) { [path moveToPoint:cur]; open = YES; }
				cur.x = (rel ? cur.x : 0) + SWNumber(&sc);
				[path lineToPoint:cur];
				break;
			case 'V':
				if (!open) { [path moveToPoint:cur]; open = YES; }
				cur.y = (rel ? cur.y : 0) + SWNumber(&sc);
				[path lineToPoint:cur];
				break;
			case 'C':
			{
				if (!open) { [path moveToPoint:cur]; open = YES; }
				CGFloat v[6];
				for (int i = 0; i < 6; i++) v[i] = SWNumber(&sc);
				NSPoint c1 = NSMakePoint(o.x + v[0], o.y + v[1]);
				NSPoint c2 = NSMakePoint(o.x + v[2], o.y + v[3]);
				cur = NSMakePoint(o.x + v[4], o.y + v[5]);
				[path curveToPoint:cur controlPoint1:c1 controlPoint2:c2];
				lastControl = c2;
				break;
			}
			case 'S':
			{
				if (!open) { [path moveToPoint:cur]; open = YES; }
				CGFloat v[4];
				for (int i = 0; i < 4; i++) v[i] = SWNumber(&sc);
				char P = (char)((prev >= 'a') ? prev - 32 : prev);
				NSPoint c1 = (P == 'C' || P == 'S') ? NSMakePoint(2 * cur.x - lastControl.x, 2 * cur.y - lastControl.y) : cur;
				NSPoint c2 = NSMakePoint(o.x + v[0], o.y + v[1]);
				cur = NSMakePoint(o.x + v[2], o.y + v[3]);
				[path curveToPoint:cur controlPoint1:c1 controlPoint2:c2];
				lastControl = c2;
				break;
			}
			case 'Q':
			{
				if (!open) { [path moveToPoint:cur]; open = YES; }
				CGFloat v[4];
				for (int i = 0; i < 4; i++) v[i] = SWNumber(&sc);
				NSPoint qc = NSMakePoint(o.x + v[0], o.y + v[1]);
				NSPoint end = NSMakePoint(o.x + v[2], o.y + v[3]);
				[path curveToPoint:end
					 controlPoint1:NSMakePoint(cur.x + 2.0 / 3 * (qc.x - cur.x), cur.y + 2.0 / 3 * (qc.y - cur.y))
					 controlPoint2:NSMakePoint(end.x + 2.0 / 3 * (qc.x - end.x), end.y + 2.0 / 3 * (qc.y - end.y))];
				cur = end;
				break;
			}
			case 'A':
			{
				if (!open) { [path moveToPoint:cur]; open = YES; }
				CGFloat rx = SWNumber(&sc), ry = SWNumber(&sc), angle = SWNumber(&sc);
				BOOL large = SWFlag(&sc), sweep = SWFlag(&sc);
				CGFloat x = SWNumber(&sc), y = SWNumber(&sc);
				NSPoint end = NSMakePoint(o.x + x, o.y + y);
				SWAppendArc(path, cur, rx, ry, angle, large, sweep, end);
				cur = end;
				break;
			}
			case 'Z':
				if (open)
					[path closePath];
				cur = start;
				cmd = 0;
				break;
			default:
				return path;	// a command we don't use
		}
		if (sc.s == before)
			break;
		prev = cmd;
	}
	return path;
}


#pragma mark - Shapes

static NSArray *SWNumbers(NSString *s)
{
	NSMutableArray *a = [NSMutableArray array];
	for (NSString *part in [s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]])
		if ([part length])
			[a addObject:[NSNumber numberWithDouble:[part doubleValue]]];
	return a;
}

static NSBezierPath *SWConfigureStroke(NSBezierPath *p)
{
	[p setLineWidth:2.0];
	[p setLineCapStyle:NSLineCapStyleRound];
	[p setLineJoinStyle:NSLineJoinStyleRound];
	return p;
}

// Parse a list of shape specs once into @[ @[NSBezierPath, @(isFilled)], ... ]
static NSArray *SWParseShapes(NSArray *specs)
{
	NSMutableArray *parsed = [NSMutableArray arrayWithCapacity:[specs count]];
	for (NSString *spec in specs)
	{
		NSRange colon = [spec rangeOfString:@":"];
		if (colon.location == NSNotFound)
			continue;
		NSString *kind = [spec substringToIndex:colon.location];
		NSString *body = [spec substringFromIndex:colon.location + 1];
		NSBezierPath *p = nil;
		BOOL filled = NO;
		if ([kind isEqualToString:@"path"])
		{
			p = SWConfigureStroke(SWPathFromSVG(body));
		}
		else
		{
			NSArray *v = SWNumbers(body);
			#define V(i) ([v count] > (i) ? [[v objectAtIndex:(i)] doubleValue] : 0)
			if ([kind isEqualToString:@"circle"])
				p = SWConfigureStroke([NSBezierPath bezierPathWithOvalInRect:NSMakeRect(V(0) - V(2), V(1) - V(2), 2 * V(2), 2 * V(2))]);
			else if ([kind isEqualToString:@"ellipse"])
				p = SWConfigureStroke([NSBezierPath bezierPathWithOvalInRect:NSMakeRect(V(0) - V(2), V(1) - V(3), 2 * V(2), 2 * V(3))]);
			else if ([kind isEqualToString:@"rect"])
				p = SWConfigureStroke([NSBezierPath bezierPathWithRoundedRect:NSMakeRect(V(0), V(1), V(2), V(3)) xRadius:V(4) yRadius:V(4)]);
			else if ([kind isEqualToString:@"fillrect"])
			{
				p = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(V(0), V(1), V(2), V(3)) xRadius:V(4) yRadius:V(4)];
				filled = YES;
			}
			else if ([kind isEqualToString:@"line"])
			{
				p = [NSBezierPath bezierPath];
				[p moveToPoint:NSMakePoint(V(0), V(1))];
				[p lineToPoint:NSMakePoint(V(2), V(3))];
				SWConfigureStroke(p);
			}
			#undef V
		}
		if (p)
			[parsed addObject:[NSArray arrayWithObjects:p, [NSNumber numberWithBool:filled], nil]];
	}
	return parsed;
}

static NSArray *SWParsedShapesForIcon(NSString *name)
{
	static NSMutableDictionary *pathCache = nil;
	if (!pathCache)
		pathCache = [[NSMutableDictionary alloc] init];
	NSArray *parsed = [pathCache objectForKey:name];
	if (!parsed)
	{
		NSArray *specs = [SWIconTable() objectForKey:name];
		if (!specs)
			return nil;
		parsed = SWParseShapes(specs);
		[pathCache setObject:parsed forKey:name];
	}
	return parsed;
}


BOOL SWIconExists(NSString *name)
{
	return name && [SWIconTable() objectForKey:name] != nil;
}


NSImage *SWIcon(NSString *name, CGFloat size)
{
	if (!name)
		return nil;
	static NSMutableDictionary *imageCache = nil;
	if (!imageCache)
		imageCache = [[NSMutableDictionary alloc] init];
	NSString *cacheKey = [NSString stringWithFormat:@"%@:%.1f", name, (double)size];
	NSImage *cached = [imageCache objectForKey:cacheKey];
	if (cached)
		return cached;

	NSArray *parsed = SWParsedShapesForIcon(name);
	if (!parsed)
		return nil;
	NSImage *image = [NSImage imageWithSize:NSMakeSize(size, size) flipped:YES drawingHandler:^BOOL(NSRect r) {
		NSAffineTransform *t = [NSAffineTransform transform];
		[t scaleBy:size / 24.0];
		[t concat];
		[[NSColor blackColor] set];
		for (NSArray *entry in parsed)
		{
			NSBezierPath *p = [entry objectAtIndex:0];
			if ([[entry objectAtIndex:1] boolValue])
				[p fill];
			else
				[p stroke];
		}
		return YES;
	}];
	[image setTemplate:YES];
	[image setAccessibilityDescription:name];
	[imageCache setObject:image forKey:cacheKey];
	return image;
}
