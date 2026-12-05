#ifndef RMATE_ACCESS_H_K3V8QW2D
#define RMATE_ACCESS_H_K3V8QW2D

#include <algorithm>
#include <cstdlib>
#include <map>
#include <string>
#include <sys/types.h>

namespace rmate
{
	// A "data:" header's byte count. A negative or malformed one is no data: as a
	// size_t it read and erased far past the received line.
	inline ssize_t data_length (std::string const& value)
	{
		return std::max<ssize_t>(strtol(value.c_str(), nullptr, 10), 0);
	}

	// A client of the TCP port (a remote host, or any local process) may open only
	// the data it sends, not name local files or documents: with data-on-close
	// their contents would be sent back to it. mate's Unix socket keeps these.
	inline void restrict_to_sent_data (std::map<std::string, std::string>& arguments)
	{
		for(char const* key : { "path", "uuid", "authorization" })
			arguments.erase(key);
	}
}

#endif /* end of include guard: RMATE_ACCESS_H_K3V8QW2D */
