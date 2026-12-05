#ifndef LSPWORKSPACEEDIT_H_Q7RM2XK4
#define LSPWORKSPACEEDIT_H_Q7RM2XK4

#import <Foundation/Foundation.h>
#include <map>
#include <string>

// The TextEdits of a WorkspaceEdit by document URI ("documentChanges" or "changes").
NSDictionary<NSString*, NSArray<NSDictionary*>*>* LSPEditsByURI (NSDictionary* workspaceEdit);

// TextEdits as byte replacements in text: LSP positions count UTF-16 code
// units within a line, TextMate counts bytes.
std::multimap<std::pair<size_t, size_t>, std::string> LSPReplacementsForEdits (std::string const& text, NSArray<NSDictionary*>* edits);

// Applies a WorkspaceEdit once: to the buffer of an open document (undoable,
// keeping its unsaved changes), else to the file on disk. Returns NO, with a
// reason, if any file could not be edited.
BOOL LSPApplyWorkspaceEdit (NSDictionary* workspaceEdit, NSString** failureReason);

#endif /* end of include guard: LSPWORKSPACEEDIT_H_Q7RM2XK4 */
