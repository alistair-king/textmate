#include <text/changed_span.h>

static std::string apply_span (std::string text, std::pair<std::pair<size_t, size_t>, std::string> const& span)
{
	return text.replace(span.first.first, span.first.second - span.first.first, span.second);
}

// Format-on-save replaces only this span, keeping the bookmarks around it.
void test_changed_span_keeps_unchanged_ends ()
{
	auto span = text::changed_span("let a=1\nfoo()\nlet b=2\n", "let a=1\nfoo();\nlet b=2\n");
	OAK_ASSERT_EQ(span.first.first, 13);
	OAK_ASSERT_EQ(span.first.second, 13);
	OAK_ASSERT_EQ(span.second, ";");
	OAK_ASSERT_EQ(apply_span("let a=1\nfoo()\nlet b=2\n", span), "let a=1\nfoo();\nlet b=2\n");
}

void test_changed_span_edges ()
{
	OAK_ASSERT(text::changed_span("same", "same").first.first == text::changed_span("same", "same").first.second); // nothing to replace
	OAK_ASSERT_EQ(apply_span("", text::changed_span("", "new")), "new");
	OAK_ASSERT_EQ(apply_span("gone", text::changed_span("gone", "")), "");
	OAK_ASSERT_EQ(apply_span("aXa", text::changed_span("aXa", "aa")), "aa"); // a repeated letter at both ends
}

// Never splits a UTF-8 character: é is C3 A9, è is C3 A8.
void test_changed_span_on_character_boundaries ()
{
	auto span = text::changed_span("xéy", "xèy");
	OAK_ASSERT_EQ(span.first.first, 1);
	OAK_ASSERT_EQ(span.first.second, 3);
	OAK_ASSERT_EQ(span.second, "è");
}
