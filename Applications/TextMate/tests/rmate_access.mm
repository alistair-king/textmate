#include "../src/RMateAccess.h"
#include <cstdio>

static int failures = 0;
#define CHECK(expr) do { if(!(expr)) { fprintf(stderr, "%s:%d: Assertion failed: %s\n", __FILE__, __LINE__, #expr); ++failures; } } while(false)

int main ()
{
	// A "data:" length that is negative or malformed is no data.
	CHECK(rmate::data_length("12") == 12);
	CHECK(rmate::data_length("0") == 0);
	CHECK(rmate::data_length("-5") == 0);
	CHECK(rmate::data_length("bogus") == 0);
	CHECK(rmate::data_length("") == 0);

	// A TCP client opens what it sends, not local files or documents.
	std::map<std::string, std::string> arguments = {
		{ "path", "/Users/x/.ssh/id_rsa" }, { "uuid", "9F0E…" }, { "authorization", "0123" },
		{ "data-on-close", "yes" }, { "display-name", "remote.txt" }, { "real-path", "/srv/remote.txt" }, { "selection", "3:1" },
	};
	rmate::restrict_to_sent_data(arguments);
	CHECK(arguments.find("path") == arguments.end());
	CHECK(arguments.find("uuid") == arguments.end());
	CHECK(arguments.find("authorization") == arguments.end());
	CHECK(arguments.size() == 4 && arguments["display-name"] == "remote.txt" && arguments["data-on-close"] == "yes");

	if(!failures)
		puts("rmate access rules passed.");
	return failures ? 1 : 0;
}
