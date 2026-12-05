import SwiftTerm

/// Prompts TextMate types for the agent in one terminal (A2A review requests),
/// held until typing one cannot disturb the user or the agent.
///
/// A prompt is typed only while the agent reports, through OSC 7501, that it is at
/// rest (idle, done, or failed): not working, and not blocked on an approval or a
/// question that a Return would answer. A program that reports nothing is never
/// typed into. Nor is a terminal whose input line may hold the user's unsent text:
/// typing or pasting starts a draft, and only the user's own plain Return ends it,
/// since that submits or queues the line (or runs the shell command that started
/// the agent). The agent resuming work is no sign: it also resumes after an
/// approval with the draft still unsent. Keys pressed while the agent is blocked go
/// to its approval or question, not the input line, so they neither start nor end a
/// draft. Deleting a draft by hand cannot be seen, so the prompt then waits for the
/// user's next Return.
struct TerminalAgentPrompts {
    private(set) var pending: [(key: String, text: String)] = []
    private(set) var atRest = false
    private(set) var blocked = false
    private(set) var userDraft = false
    /// The agent reports its state (OSC 7501 or hooks), so a prompt can ever be typed.
    private(set) var reportsStatus = false
    /// Counts status reports, so a caller can tell whether one arrived meanwhile.
    private(set) var statusReports = 0

    /// What a user keystroke does to the agent's input line.
    enum UserInput { case submit, edit, other }

    /// Replaces a pending prompt with the same key.
    mutating func queue(_ text: String, key: String) {
        if let index = pending.firstIndex(where: { $0.key == key }) { pending[index].text = text }
        else { pending.append((key, text)) }
    }

    mutating func withdraw(key: String) {
        pending.removeAll { $0.key == key }
    }

    mutating func statusChanged(_ states: [TerminalProgramStatusState]) {
        statusReports += 1
        reportsStatus = !states.isEmpty
        blocked = states.contains(.blocked)
        atRest = !states.isEmpty && states.allSatisfy { $0 == .idle || $0 == .done || $0 == .error }
    }

    /// `submit` is a plain Return, `edit` text typed or pasted, `other` a key such as
    /// Escape that leaves the input line alone.
    mutating func user(_ input: UserInput) {
        guard !blocked else { return } // answering the agent, not editing the input line
        switch input {
        case .submit: userDraft = false
        case .edit: userDraft = true
        case .other: break
        }
    }

    /// The next prompt to type now, removed from the queue; nil while it must wait.
    /// The agent is no longer counted at rest, so a second prompt waits for it to
    /// finish the first.
    mutating func takeDeliverable() -> String? {
        guard atRest, !userDraft, !pending.isEmpty else { return nil }
        atRest = false
        return pending.removeFirst().text
    }

    var hasPending: Bool { !pending.isEmpty }

    /// Why a pending prompt is not typed yet, for the log; nil when none waits or it can be typed.
    var holdReason: String? {
        guard hasPending else { return nil }
        if !reportsStatus { return "the agent reports no status" }
        if blocked { return "the agent is blocked on an approval or question" }
        if !atRest { return "the agent is not at rest" }
        if userDraft { return "the input line may hold the user's draft (a plain Return releases it)" }
        return nil
    }
}
