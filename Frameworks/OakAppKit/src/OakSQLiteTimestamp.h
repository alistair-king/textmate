#import <Foundation/Foundation.h>

// A date as SQLite's CURRENT_TIMESTAMP writes it ("2025-12-29 12:00:00", UTC),
// for comparing as text. Gregorian calendar-year digits whatever the user's
// calendar or locale: with YYYY (the week-based year) late December days gave
// next year, so every clipboard history entry looked old and was pruned.
inline NSString* OakSQLiteTimestamp (NSDate* date)
{
	NSDateFormatter* formatter = [[NSDateFormatter alloc] init];
	formatter.locale     = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
	formatter.calendar   = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
	formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
	formatter.timeZone   = [NSTimeZone timeZoneForSecondsFromGMT:0];
	return [formatter stringFromDate:date];
}
