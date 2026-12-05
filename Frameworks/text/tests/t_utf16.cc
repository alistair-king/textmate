#include <text/utf16.h>

// LSP columns count UTF-16 code units: é is one unit (two bytes), 😀 two (four bytes).
void test_column_for_offset ()
{
	std::string const line = "aéb\U0001F600c";
	OAK_ASSERT_EQ(utf16::column_for_offset(line, 0), 0);
	OAK_ASSERT_EQ(utf16::column_for_offset(line, 1), 1);  // after a
	OAK_ASSERT_EQ(utf16::column_for_offset(line, 3), 2);  // after é
	OAK_ASSERT_EQ(utf16::column_for_offset(line, 4), 3);  // after b
	OAK_ASSERT_EQ(utf16::column_for_offset(line, 8), 5);  // after 😀
	OAK_ASSERT_EQ(utf16::column_for_offset(line, 9), 6);  // end
	OAK_ASSERT_EQ(utf16::column_for_offset(line, 99), 6); // past the end
}

void test_offset_for_column ()
{
	std::string const line = "aéb\U0001F600c";
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 0), 0);
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 2), 3);
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 3), 4);
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 4), 4);  // inside the surrogate pair: start of 😀
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 5), 8);
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 6), 9);
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 99), 9); // clamped to the line
	OAK_ASSERT_EQ(utf16::offset_for_column("", 3), 0);
}

void test_invalid_and_truncated_utf8 ()
{
	std::string const line = "a\xFF" "b\xE2\x82"; // stray byte, then a truncated 3-byte sequence
	OAK_ASSERT_EQ(utf16::column_for_offset(line, line.size()), 4);
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 3), 3);
	OAK_ASSERT_EQ(utf16::offset_for_column(line, 4), line.size());
}
