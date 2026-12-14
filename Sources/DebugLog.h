/*
 *  DebugLog.h
 *  DebugLog
 *
 *  Created by Karl Kraft on 3/22/09.
 *  Copyright 2009 Karl Kraft. All rights reserved.
 *
 */

#ifdef DEBUG

#define DebugLog(args...) do { _DebugLog(__FILE__, __LINE__, __PRETTY_FUNCTION__, args); } while (0)

#else

#define DebugLog(x...) do {} while (0)

#endif

void _DebugLog(const char *file, int lineNumber, const char *funcName, NSString *format, ...) NS_FORMAT_FUNCTION(4, 5);
