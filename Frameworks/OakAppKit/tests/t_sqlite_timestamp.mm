#import "../src/OakSQLiteTimestamp.h"

// Clipboard history pruning compares this with SQLite's CURRENT_TIMESTAMP as text.
void test_sqlite_timestamp_uses_the_calendar_year ()
{
	NSDateComponents* components = [[NSDateComponents alloc] init];
	components.year = 2025; components.month = 12; components.day = 29; components.hour = 12;
	NSCalendar* gregorian = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
	gregorian.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
	NSDate* date = [gregorian dateFromComponents:components];

	// 29 December 2025 is in week 1 of 2026: YYYY gave "2026-12-29".
	OAK_ASSERT([OakSQLiteTimestamp(date) isEqualToString:@"2025-12-29 12:00:00"]);
	OAK_ASSERT([OakSQLiteTimestamp([NSDate dateWithTimeIntervalSince1970:0]) isEqualToString:@"1970-01-01 00:00:00"]);
}
