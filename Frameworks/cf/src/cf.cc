#include "cf.h"

namespace cf
{
	std::string to_s (CFStringRef aString)
	{
		if(!aString)
			return NULL_STR;

		CFIndex byteCount;
		// A loss byte, as ns::to_s: an unpaired surrogate must not cut the text short.
		CFStringGetBytes(aString, CFRangeMake(0, CFStringGetLength(aString)), kCFStringEncodingUTF8, '?', false, nullptr, 0, &byteCount);
		std::string res(byteCount, '\0');
		CFStringGetBytes(aString, CFRangeMake(0, CFStringGetLength(aString)), kCFStringEncodingUTF8, '?', false, (UInt8*)&res[0], byteCount, nullptr);
		return res;
	}

	std::string to_s (CFErrorRef error)
	{
		CFStringRef error_str = CFErrorCopyDescription(error);
		std::string res(to_s(error_str));
		CFRelease(error_str);
		return res;
	}

	string_t::string_t (std::string const& str)
	{
		// Invalid UTF-8 gives NULL, and CFRelease(NULL) traps: fall back to a lossy reading.
		CFStringRef res = CFStringCreateWithBytes(kCFAllocatorDefault, (UInt8*)str.data(), str.size(), kCFStringEncodingUTF8, false);
		if(!res)
			res = CFStringCreateWithBytes(kCFAllocatorDefault, (UInt8*)str.data(), str.size(), kCFStringEncodingMacRoman, false);
		if(res)
			string.reset(res, CFRelease);
	}

} /* cf */
