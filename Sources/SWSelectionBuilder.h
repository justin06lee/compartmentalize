/**
 * Paintbrush
 * Copyright (C) 2007-2019  Michael Schreiber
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

@interface SWSelectionBuilder : NSObject {
	NSBitmapImageRep	*mImageRep;
	const unsigned char	*mBitmapData;
	size_t				mWidth;
	size_t				mHeight;
	size_t				mBytesPerRow;

	unsigned char		*mMaskData;
	size_t				mMaskRowBytes;

	NSInteger			mStartX;
	NSInteger			mStartY;
	uint8_t				mPickedPixel[4];
	unsigned int		mTolerance;
	BOOL				mTouchedBorder;
}

@property (readonly) BOOL touchedBorder;

- (id)initWithBitmapImageRep:(NSBitmapImageRep *)imageRep point:(NSPoint)point tolerance:(CGFloat)tolerance;

// Returns a newly created CGImageRef mask owned by the caller (must call CGImageRelease).
- (CGImageRef)createMask CF_RETURNS_RETAINED;

@end
