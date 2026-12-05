#import "../src/CommonAncestor.h"

// The folder Find in Folder shows result paths relative to.
void test_common_ancestor ()
{
	OAK_ASSERT([CommonAncestor(@[ @"/a/b/x.txt", @"/a/b/y.txt" ]) isEqualToString:@"/a/b"]);
	OAK_ASSERT([CommonAncestor(@[ @"/a/b/x.txt", @"/a/c/y.txt" ]) isEqualToString:@"/a"]);
	OAK_ASSERT([CommonAncestor(@[ @"/a/bc/x.txt", @"/a/bd/y.txt" ]) isEqualToString:@"/a"]); // shared characters are not a shared folder
	OAK_ASSERT([CommonAncestor(@[ @"/x.txt", @"/y.txt" ]) isEqualToString:@"/"]);
}

// A folder holding the other paths is their ancestor, not its parent.
void test_common_ancestor_of_a_folder_and_its_contents ()
{
	OAK_ASSERT([CommonAncestor(@[ @"/a/b", @"/a/b/c.txt" ]) isEqualToString:@"/a/b"]);
	OAK_ASSERT([CommonAncestor(@[ @"/a/b/c.txt", @"/a/b" ]) isEqualToString:@"/a/b"]);
	OAK_ASSERT([CommonAncestor(@[ @"/a/b", @"/a/bc" ]) isEqualToString:@"/a"]); // a name, not a folder, continues
}
