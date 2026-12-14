/*
 *  DebugLog.m
 *  DebugLog
 *
 *  Created by Karl Kraft on 3/22/09.
 *  Copyright 2009 Karl Kraft. All rights reserved.
 *
 */

#include "DebugLog.h"

void _DebugLog(const char *file, int lineNumber, const char *funcName, NSString *format, ...) {
	if (!format)
		return;
	va_list ap;

	va_start(ap, format);
	if (![format hasSuffix:@"\n"]) {
		format = [format stringByAppendingString:@"\n"];
	}
	NSString *body = [[NSString alloc] initWithFormat:format arguments:ap];
	va_end(ap);
	const char *threadName = [[[NSThread currentThread] name] UTF8String];
	NSString *fileName = file ? [[NSString stringWithUTF8String:file] lastPathComponent] : @"";
	const char *fn = funcName ? funcName : "";
	if (threadName && threadName[0]) {
		fprintf(stderr, "%s/%s (%s:%d) %s", threadName, fn, [fileName UTF8String], lineNumber, [body UTF8String]);
	} else {
		fprintf(stderr, "%p/%s (%s:%d) %s", (void *)[NSThread currentThread], fn, [fileName UTF8String], lineNumber, [body UTF8String]);
	}
	[body release];
}

