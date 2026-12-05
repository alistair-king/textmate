#ifndef TEXT_CHANGED_SPAN_H_P6Q3WZ8N
#define TEXT_CHANGED_SPAN_H_P6Q3WZ8N

#include <string>
#include <utility>

namespace text
{
	// The span of `before` that differs from `after`, on UTF-8 character
	// boundaries, with its replacement: what is unchanged at either end is kept
	// (e.g. so formatting replaces only what changed, not the marks around it).
	inline std::pair<std::pair<size_t, size_t>, std::string> changed_span (std::string const& before, std::string const& after)
	{
		size_t prefix = 0;
		while(prefix < before.size() && prefix < after.size() && before[prefix] == after[prefix])
			++prefix;
		while(prefix > 0 && prefix < before.size() && (before[prefix] & 0xC0) == 0x80) // inside a multibyte character
			--prefix;

		size_t suffix = 0;
		while(suffix < before.size() - prefix && suffix < after.size() - prefix && before[before.size() - 1 - suffix] == after[after.size() - 1 - suffix])
			++suffix;
		while(suffix > 0 && (before[before.size() - suffix] & 0xC0) == 0x80)
			--suffix;

		return { { prefix, before.size() - suffix }, after.substr(prefix, after.size() - prefix - suffix) };
	}
}

#endif /* end of include guard: TEXT_CHANGED_SPAN_H_P6Q3WZ8N */
