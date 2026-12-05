#ifndef UTF16_H_VKRVH0HR
#define UTF16_H_VKRVH0HR

#include "utf8.h"
#include <oak/oak.h>

namespace utf16
{
	template <typename _Iter>
	_Iter advance (_Iter const& first, size_t distance)
	{
		utf8::iterator_t<_Iter> it(first);
		for(; distance; ++it)
			distance -= (*it > 0xFFFF) ? 2 : 1;
		return &it;
	}

	template <typename _Iter>
	_Iter advance (_Iter const& first, size_t distance, _Iter const& last)
	{
		ASSERT(last == utf8::find_safe_end(first, last));
		utf8::iterator_t<_Iter> it(first);
		for(; distance && &it != last; ++it)
			distance -= (*it > 0xFFFF) ? 2 : 1;
		return &it;
	}

	template <typename _Iter>
	size_t distance (_Iter const& first, _Iter const& last)
	{
		ASSERT(last == utf8::find_safe_end(first, last));
		size_t res = 0;
		foreach(it, utf8::make(first), utf8::make(utf8::find_safe_end(first, last)))
			res += (*it > 0xFFFF) ? 2 : 1;
		return res;
	}

	// Columns within one line of UTF-8 text counted in UTF-16 code units, as
	// the Language Server Protocol counts them. An invalid byte counts as one.
	namespace detail
	{
		inline size_t utf8_length (std::string const& str, size_t i)
		{
			unsigned char const ch = str[i];
			size_t const len = (ch & 0xE0) == 0xC0 ? 2 : (ch & 0xF0) == 0xE0 ? 3 : (ch & 0xF8) == 0xF0 ? 4 : 1;
			return std::min(len, str.size() - i);
		}
	}

	inline size_t column_for_offset (std::string const& line, size_t offset)
	{
		size_t res = 0;
		for(size_t i = 0; i < std::min(offset, line.size()); )
		{
			size_t const len = detail::utf8_length(line, i);
			res += len == 4 ? 2 : 1;
			i += len;
		}
		return res;
	}

	// The byte offset of a column, at most the line's length; a column inside
	// a surrogate pair gives the start of that character.
	inline size_t offset_for_column (std::string const& line, size_t column)
	{
		size_t i = 0;
		while(i < line.size())
		{
			size_t const len = detail::utf8_length(line, i), units = len == 4 ? 2 : 1;
			if(column < units)
				break;
			column -= units;
			i += len;
		}
		return i;
	}

} /* utf16 */

#endif /* end of include guard: UTF16_H_VKRVH0HR */
