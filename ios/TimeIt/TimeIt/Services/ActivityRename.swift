import Foundation

/// The rules for renaming an Activity from its page. The system alert's text
/// field is wired to these, so the rules live here (testable without a
/// screen) and the view only applies them.
enum ActivityRename {
    /// The most characters the name field accepts.
    static let maxLength = 40

    /// `rawName` cut to `maxLength` characters. Counts what a person sees as
    /// one character (an emoji or an accented letter is one), so a name is
    /// never cut through the middle of a character.
    static func limitedToMaxLength(_ rawName: String) -> String {
        String(rawName.prefix(maxLength))
    }

    /// Whether Save is allowed: the name is not empty once the spaces
    /// around it are removed.
    static func canSave(rawName: String) -> Bool {
        !rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The name as stored: the editor's own rule (trimmed, first letter
    /// capitalised), so both ways of naming an Activity agree.
    static func savedName(rawName: String) -> String {
        ActivityDraft.finalLabel(rawName)
    }
}
