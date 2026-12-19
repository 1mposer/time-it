import Foundation

/// The words shown when the Activity list is full: the limit sentence (the
/// alert's title) and the alert an add attempt raises at the cap (also shown
/// if a save is refused because the list filled up while the editor was open). Kept here,
/// without a view, so a unit test can pin them.
enum ActivityCapCopy {
    /// The alert's title.
    static let limitSentence = "You can have up to \(ActivityStore.softCap) Activities."
    /// The alert's message line: what to do about it.
    static let alertMessage = "Delete one to add another."
    static let alertButton = "OK"
}

/// The add control's words below the cap — shown inside the main screen's
/// add capsule and the first-launch capsule, and read by VoiceOver. Title
/// case because "Activity" is the app's capitalised domain term (as in the
/// limit sentence above). Kept here, without a view, so a unit test can pin it.
enum AddActivityCopy {
    static let buttonTitle = "Add Activity"
}
