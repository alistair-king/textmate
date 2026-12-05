#include <regexp/regexp.h>

void test_match ()
{
	std::string const subject = " foo bar fud"; // the match points into it: must outlive it
	regexp::match_t const match = regexp::search("(\\w+)\\s+(\\w+)", subject);
	OAK_ASSERT(match);
	OAK_ASSERT_EQ(match[0], "foo bar");
	OAK_ASSERT_EQ(match[1], "foo");
	OAK_ASSERT_EQ(match[2], "bar");
	OAK_ASSERT_EQ(match[3], NULL_STR);
}
