import SwiftUI

/// The ✕ at the navigation bar's top left, one pattern for Settings, the
/// Location screen and the city search (lifted from Settings, where it was
/// measured on iOS 26.5).
///
/// From iOS 26 the system wraps a toolbar item in its own glass, so the
/// control there is a plain button and the system's glass is its one disc (a
/// control with its own disc sat 4 points too far in, inside the system's
/// slot). Below iOS 26 the bar draws no glass, so the control brings its own
/// round disc, the same as the editor's ✕. The availability check sits in a
/// view modifier, not in the toolbar builder, so the iOS 17 target compiles.
private struct LeadingCloseControl: ViewModifier {
    let identifier: String
    let accessibilityLabel: String
    let isDisabled: Bool
    let action: () -> Void

    /// The ✕ takes the app's disabled label colour while disabled: an
    /// explicit colour hides the system's own disabled dimming.
    private var glyphColor: Color {
        isDisabled ? Theme.disabledLabel : Theme.primaryText
    }

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.toolbar {
                ToolbarItem(placement: .topBarLeading) { controlOnSystemGlass }
            }
        } else {
            content.toolbar {
                ToolbarItem(placement: .topBarLeading) { controlWithOwnGlass }
            }
        }
    }

    private var controlOnSystemGlass: some View {
        Button(action: action) {
            Image(systemName: LocationScreenCopy.closeSymbol)
                .foregroundStyle(glyphColor)
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(identifier)
        .disabled(isDisabled)
    }

    private var controlWithOwnGlass: some View {
        GlassControl(identifier: identifier, accessibilityLabel: accessibilityLabel, action: action) {
            Image(systemName: LocationScreenCopy.closeSymbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(glyphColor)
                .frame(width: Theme.Detail.minHitTarget, height: Theme.Detail.minHitTarget)
                .roundGlassSurface()
        }
        .disabled(isDisabled)
    }
}

extension View {
    /// Puts the ✕ at the navigation bar's top left (see `LeadingCloseControl`).
    func leadingCloseControl(identifier: String,
                             accessibilityLabel: String,
                             isDisabled: Bool = false,
                             action: @escaping () -> Void) -> some View {
        modifier(LeadingCloseControl(identifier: identifier,
                                     accessibilityLabel: accessibilityLabel,
                                     isDisabled: isDisabled,
                                     action: action))
    }
}
