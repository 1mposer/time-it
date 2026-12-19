import CoreLocation
import SwiftUI

/// The Location screen: one card that says where the app's location is set,
/// and the one action that changes it (approved frames, owner 14 December
/// 2026). It draws what `HomeLocationStatus.Summary` says and holds no
/// location logic of its own.
///
/// Self-contained: the presenter gives it the summary, a close callback and
/// the screen "Change location" / "Choose location" push (Set Location).
/// `LocationSheet` shows it (a sheet from the main screen's top line, a page
/// pushed inside Settings from its Home row) and keeps the summary live.
struct LocationView<ChangeLocationDestination: View>: View {
    let summary: HomeLocationStatus.Summary
    /// Pushed inside another navigation stack (Settings): no stack of its
    /// own and no ✕; the system back arrow leaves it.
    var isPushed: Bool = false
    let onClose: () -> Void
    @ViewBuilder let changeLocationDestination: () -> ChangeLocationDestination

    var body: some View {
        if isPushed {
            page
        } else {
            NavigationStack {
                page
                    .leadingCloseControl(identifier: LocationScreenCopy.Identifier.close,
                                         accessibilityLabel: LocationScreenCopy.closeButtonLabel,
                                         action: onClose)
            }
        }
    }

    /// The same page in both forms. The first group sits 20 under the bar's
    /// round controls (the Location frame), through the shared page frame
    /// that also places the Settings pages.
    private var page: some View {
        RethinkScrollPage(gapBelowBarControls: LocationScreenMetrics.firstGroupGapBelowBarControls) {
            statusGroup
            actionControl
        }
        .navigationTitle(LocationScreenCopy.screenTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: status card

    /// The small grey title above the card, then the card (icon, value).
    private var statusGroup: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(summary.title)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
                // Lines up with the text inside the card below.
                .padding(.leading, RethinkLayout.inset)
            HStack(spacing: Theme.Spacing.lg) {
                Image(systemName: summary.symbolName)
                    .font(.title3)
                    .foregroundStyle(iconColor)
                    .frame(minWidth: LocationScreenMetrics.iconColumnWidth)
                    .accessibilityHidden(true)
                Text(summary.value)
                    .font(.body)
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .rethinkRowPadding(verticalPadding: Theme.Spacing.lg, minHeight: LocationScreenMetrics.rowMinHeight)
            .rethinkCard()
        }
        // One VoiceOver stop: "Location: Dubai". The UI test reads this label.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.spokenDescription)
        .accessibilityIdentifier(LocationScreenCopy.Identifier.statusCard)
    }

    /// The phone's position in use is the only blue icon in the frames; the
    /// slash states are the grey one; the rest take the text colour.
    private var iconColor: Color {
        switch summary.state {
        case .usingCurrentLocation: return Theme.accentBrand
        case .finding, .homeSet: return Theme.primaryText
        case .notAsked, .denied, .restricted: return Theme.secondaryText
        }
    }

    // MARK: action

    @ViewBuilder private var actionControl: some View {
        switch summary.action {
        case .changeLocation:
            NavigationLink(destination: changeLocationDestination) {
                HStack(spacing: Theme.Spacing.lg) {
                    Image(systemName: LocationScreenCopy.changeLocationSymbol)
                        .font(.title3)
                        .foregroundStyle(Theme.primaryText)
                        .frame(minWidth: LocationScreenMetrics.iconColumnWidth)
                        .accessibilityHidden(true)
                    Text(LocationScreenCopy.changeLocationRow)
                        .font(.body)
                        .foregroundStyle(Theme.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: LocationScreenCopy.rowChevronSymbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityHidden(true)
                }
                .rethinkRowPadding(verticalPadding: Theme.Spacing.lg, minHeight: LocationScreenMetrics.rowMinHeight)
                .rethinkCard()
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier(LocationScreenCopy.Identifier.changeLocation)
        case .chooseLocation:
            NavigationLink(destination: changeLocationDestination) {
                Text(LocationScreenCopy.chooseLocationButton)
                    .font(.system(.subheadline, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: LocationScreenMetrics.primaryButtonHeight)
            }
            .buttonStyle(FlatPrimaryButtonStyle())
            .accessibilityIdentifier(LocationScreenCopy.Identifier.chooseLocation)
        }
    }
}

/// "Choose location" as the frames draw it: a flat iOS-blue capsule. The
/// wizard's tinted glass (`PrimaryGlassButtonStyle`) darkened it in dark mode
/// and drew a lighter rim at its edges, which the frames do not have.
private struct FlatPrimaryButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .foregroundStyle(Theme.onFill)
            .background(pressed ? Theme.accentBrandPressed : Theme.accentBrandFill, in: Capsule())
            .scaleEffect(pressed && !reduceMotion ? Theme.Motion.pressScale : 1)
            .animation(pressed ? nil : Theme.Motion.pressRelease, value: pressed)
    }
}

/// Frame measurements of the Location screen. A plain enum, because Swift
/// does not allow stored static properties inside the generic `LocationView`.
private enum LocationScreenMetrics {
    /// The icon's column: 28 wide in the frames, growing with the icon.
    static let iconColumnWidth: CGFloat = 28
    /// The filled button's height in the frame; larger text may push it taller.
    static let primaryButtonHeight: CGFloat = RethinkLayout.Grid.x12
    /// The first group's gap under the bar's round controls in the frame.
    static let firstGroupGapBelowBarControls: CGFloat = RethinkLayout.Grid.x5
    /// A row's least height in the frame.
    static let rowMinHeight: CGFloat = 52
}

#if DEBUG
private func previewSummary(_ summary: HomeLocationStatus.Summary) -> some View {
    LocationView(summary: summary, onClose: {}) { Text("Set Location") }
}

#Preview("Current location") {
    previewSummary(HomeLocationStatus.summary(homeName: nil, authorization: .authorizedWhenInUse,
                                              currentTownName: "Dubai", isFindingCurrentLocation: false))
}

#Preview("Finding") {
    previewSummary(HomeLocationStatus.summary(homeName: nil, authorization: .authorizedWhenInUse,
                                              currentTownName: nil, isFindingCurrentLocation: true))
}

#Preview("Home set") {
    previewSummary(HomeLocationStatus.summary(homeName: "Paris", authorization: .authorizedWhenInUse,
                                              currentTownName: nil, isFindingCurrentLocation: false))
}

#Preview("Not asked") {
    previewSummary(HomeLocationStatus.summary(homeName: nil, authorization: .notDetermined,
                                              currentTownName: nil, isFindingCurrentLocation: false))
}

#Preview("Denied, dark") {
    previewSummary(HomeLocationStatus.summary(homeName: nil, authorization: .denied,
                                              currentTownName: nil, isFindingCurrentLocation: false))
        .preferredColorScheme(.dark)
}

#Preview("Restricted, largest text") {
    previewSummary(HomeLocationStatus.summary(homeName: nil, authorization: .restricted,
                                              currentTownName: nil, isFindingCurrentLocation: false))
        .environment(\.dynamicTypeSize, .accessibility4)
}
#endif
