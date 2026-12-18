import CoreLocation
import SwiftUI

/// Set Location: worldwide as-you-type city search over the geocoding seam,
/// drawn as the approved frames show (owner, 14 December 2026): a "Use
/// current location" card, then one card holding the search field and its
/// results, then the footer line. Picking a result saves it as the home
/// location. Reachable from the dashboard's no-location CTA and from
/// the Location screen (which pushes it, `isPushed`), and from the
/// Notifications switch's detour in Settings. The permission it shows comes
/// from the app's one `LocationStatus`, never from a manager of its own.
///
/// What each row says and does is decided by `CityPickerRules`; this view
/// draws it.
struct CityPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var preferences: PreferencesStore
    @ObservedObject private var locationStatus: LocationStatus
    private let geocoder: GeocodingProviding
    /// Why the picker opened — the Notifications switch's detour names it in
    /// a headline line (row 2a); nil shows none.
    private let reason: CityPickerReason?
    /// True when the Location screen pushed this one: the navigation bar's
    /// own back button leaves it, so it draws no Cancel.
    private let isPushed: Bool

    @State private var query = ""
    @State private var results: [SavedLocation] = []
    @State private var outcome: CityPickerRules.SearchOutcome = .idle
    /// The search field takes focus on open — no extra tap (note 4).
    @FocusState private var searchFocused: Bool

    @MainActor
    init(preferences: PreferencesStore? = nil, geocoder: GeocodingProviding? = nil,
         reason: CityPickerReason? = nil,
         locationStatus: LocationStatus? = nil,
         isPushed: Bool = false) {
        _preferences = ObservedObject(wrappedValue: preferences ?? PreferencesStore.shared)
        // Every real caller passes the app's one status (so the permission is
        // the one the rest of the app reads, and a UI test's stubbed
        // permission reaches the picker). The fallback is a one-time read of
        // the system's, for a caller with no status to hand.
        _locationStatus = ObservedObject(
            wrappedValue: locationStatus ?? LocationStatus(authorization: LocationManager.shared.authorizationStatus))
        self.geocoder = geocoder ?? GeocoderFactory.makeDefault()
        self.reason = reason
        self.isPushed = isPushed
    }

    private var authorization: CLAuthorizationStatus {
        locationStatus.authorization
    }

    private var useCurrentLocationRow: CityPickerRules.UseCurrentLocationRow {
        CityPickerRules.useCurrentLocationRow(homeName: preferences.homeLocation?.name,
                                              authorization: authorization)
    }

    var body: some View {
        if isPushed {
            screen
        } else {
            NavigationStack { screen }
        }
    }

    private var screen: some View {
        // Frame: the first card sits 10 under the bar's round controls.
        RethinkScrollPage(gapBelowBarControls: Self.firstCardGapBelowBarControls) {
            if let headline = CityPickerReason.headline(for: reason) {
                Text(headline)
                    .font(.subheadline)
                    .foregroundStyle(Theme.primaryText)
                    .padding(.horizontal, RethinkLayout.inset)
                    .accessibilityIdentifier("cityPicker.reason")
            }
            useCurrentLocationCard
            // The footer belongs to the search card: its own stack with the
            // frame's 10-point gap, inside the page's 16-point card gap.
            VStack(alignment: .leading, spacing: Self.cardToFooterGap) {
                searchCard
                Text(LocationScreenCopy.searchFooter)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    // Frame: the footer's text sits at the card text's inset.
                    .padding(.horizontal, RethinkLayout.inset)
                    .accessibilityIdentifier(LocationScreenCopy.Identifier.footer)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(LocationScreenCopy.setLocationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(CancelControlWhenPresentedAlone(isPushed: isPushed) { dismiss() })
        .task(id: query) { await search() }
        .onAppear { searchFocused = true }
    }

    // MARK: "Use current location"

    private var useCurrentLocationCard: some View {
        let row = useCurrentLocationRow
        let isUsable = row.isUsable
        return Button {
            useCurrentLocationTapped(row.tap)
        } label: {
            HStack(spacing: Self.rowContentGap) {
                Image(systemName: LocationScreenCopy.useCurrentLocationSymbol)
                    .font(.body)
                    .foregroundStyle(isUsable ? Theme.accentBrand : Theme.secondaryText)
                    .frame(minWidth: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Self.subtitleLineGap) {
                    Text(LocationScreenCopy.useCurrentLocationRow)
                        .font(.body)
                        .foregroundStyle(isUsable ? Theme.primaryText : Theme.secondaryText)
                    if row.subtitle != nil || row.linkText != nil {
                        subtitleLine(row)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if row.showsCheckmark {
                    Image(systemName: LocationScreenCopy.pickedCitySymbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accentBrand)
                        .accessibilityHidden(true)
                }
                if row.tap == .openSystemSettings {
                    Image(systemName: LocationScreenCopy.openSettingsArrowSymbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .rethinkRowPadding(
                verticalPadding: CityPickerLayoutMetrics.rowVerticalPadding(
                    hasSecondLine: row.subtitle != nil || row.linkText != nil),
                minHeight: Self.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rethinkCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(row.tap == .nothing)
        .accessibilityAddTraits(row.showsCheckmark ? .isSelected : [])
        .accessibilityIdentifier(LocationScreenCopy.Identifier.useCurrentLocation)
    }

    /// "Replaces Paris", "Off · Open Settings" (the link in the accent colour), "Restricted".
    private func subtitleLine(_ row: CityPickerRules.UseCurrentLocationRow) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            if let subtitle = row.subtitle {
                Text(subtitle)
                    .foregroundStyle(Theme.secondaryText)
            }
            if row.subtitle != nil, row.linkText != nil {
                Text("·")
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
            }
            if let linkText = row.linkText {
                Text(linkText)
                    .foregroundStyle(Theme.accentBrand)
                    .accessibilityIdentifier(LocationScreenCopy.Identifier.openSettings)
            }
        }
        .font(.footnote)
    }

    private func useCurrentLocationTapped(_ tap: CityPickerRules.UseCurrentLocationTap) {
        switch tap {
        case .clearPickedCity:
            preferences.homeLocation = nil
            dismiss()
        case .openSystemSettings:
            if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(settingsURL)
            }
        case .nothing:
            break
        }
    }

    // MARK: search field and results

    private var searchCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: Self.rowContentGap) {
                Image(systemName: LocationScreenCopy.searchFieldSymbol)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minWidth: 24)
                    .accessibilityHidden(true)
                TextField(LocationScreenCopy.searchPlaceholder, text: $query)
                    .font(.body)
                    .foregroundStyle(Theme.primaryText)
                    .autocorrectionDisabled()
                    .focused($searchFocused)
                    .accessibilityIdentifier("cityPicker.search")
            }
            .rethinkRowPadding(verticalPadding: CityPickerLayoutMetrics.oneLineRowVerticalPadding, minHeight: Self.searchFieldHeight)

            if let message = CityPickerRules.message(for: outcome) {
                RethinkRowDivider(leadingInset: Self.separatorInset)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .rethinkRowPadding(verticalPadding: CityPickerLayoutMetrics.oneLineRowVerticalPadding, minHeight: Self.searchFieldHeight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(LocationScreenCopy.Identifier.searchMessage)
            }

            ForEach(Array(results.enumerated()), id: \.offset) { index, place in
                RethinkRowDivider(leadingInset: Self.separatorInset)
                resultRow(index: index, place: place)
            }
        }
        .frame(maxWidth: .infinity)
        .rethinkCard()
    }

    private func resultRow(index: Int, place: SavedLocation) -> some View {
        let row = CityPickerRules.resultRow(for: place, pickedHome: preferences.homeLocation)
        return Button {
            preferences.homeLocation = place
            dismiss()
        } label: {
            HStack(spacing: Self.rowContentGap) {
                if row.isPickedHome {
                    oneLineCityText(row)
                    Image(systemName: LocationScreenCopy.pickedCitySymbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accentBrand)
                        .accessibilityHidden(true)
                } else if let trailingRegion = row.trailingRegion {
                    cityAndRegion(row, trailingRegion: trailingRegion)
                } else {
                    oneLineCityText(row)
                }
            }
            .rethinkRowPadding(verticalPadding: CityPickerLayoutMetrics.oneLineRowVerticalPadding, minHeight: Self.searchFieldHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(row.isPickedHome ? .isSelected : [])
        .accessibilityIdentifier("cityPicker.result.\(index)")
    }

    /// The city on one line, cut at its end when it is too long.
    private func oneLineCityText(_ row: CityPickerRules.CityResultRow) -> some View {
        cityText(row)
            .font(.body)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The frame's form when it fits: the city on the left and the region
    /// whole on the right. When both do not fit on the line, one line with
    /// the region after the city, cut at its end, so the region is never
    /// squeezed into a cut fragment at the right edge.
    private func cityAndRegion(_ row: CityPickerRules.CityResultRow, trailingRegion: String) -> some View {
        let region = Text(trailingRegion).foregroundStyle(Theme.secondaryText)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Self.rowContentGap) {
                cityText(row)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                region
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Text("\(cityText(row))  \(region)")
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.body)
    }

    /// "France, **Paris**": the country in grey, the city in the text colour.
    private func cityText(_ row: CityPickerRules.CityResultRow) -> Text {
        let city = Text(row.city).foregroundStyle(Theme.primaryText)
        guard let countryPrefix = row.countryPrefix else { return city }
        // Both parts are regular weight in the frame; only the colour differs.
        let country = Text("\(countryPrefix), ").foregroundStyle(Theme.secondaryText)
        return Text("\(country)\(city)")
    }

    // MARK: measurements (frame values, see the report's spacing table)

    /// Icon → text inside a row, and text → trailing mark: 12 in the frames.
    private static let rowContentGap: CGFloat = RethinkLayout.Grid.x3
    /// Label → its subtitle line: 2 in the frame (off the 4-point grid).
    private static let subtitleLineGap: CGFloat = 2
    /// The search card to its footer line: 10 in the frames.
    private static let cardToFooterGap: CGFloat = Theme.Spacing.md
    /// The first card under the bar's round controls: 10 in the frames.
    private static let firstCardGapBelowBarControls: CGFloat = Theme.Spacing.md
    /// Search field and result rows: 48 tall in the frames.
    private static let searchFieldHeight: CGFloat = RethinkLayout.Grid.x12
    /// The "Use current location" row: 52 tall without a subtitle line.
    private static let rowHeight: CGFloat = 52
    /// Separators start where the row text starts: 16 inset + 24 icon + 12 gap.
    private static let separatorInset: CGFloat = 52

    /// Debounced as-you-type: `.task(id: query)` cancels the previous run on
    /// every keystroke, so only a 300 ms pause reaches the geocoder.
    private func search() async {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            results = []
            outcome = .idle
            return
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled else { return }
        do {
            let found = try await geocoder.geocode(trimmed)
            guard !Task.isCancelled else { return }
            results = found
            outcome = found.isEmpty ? .empty : .found
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            outcome = .errored
        }
    }
}

/// The ✕ that cancels the search when it opened as its own sheet. Pushed
/// inside the Location screen, the navigation bar's back button leaves it
/// and no ✕ is drawn. Same ✕ as Settings and the Location screen.
private struct CancelControlWhenPresentedAlone: ViewModifier {
    let isPushed: Bool
    let cancel: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPushed {
            content
        } else {
            content.leadingCloseControl(identifier: "cityPicker.cancel",
                                        accessibilityLabel: LocationScreenCopy.cancelButton,
                                        action: cancel)
        }
    }
}

#if DEBUG
#Preview("City picker") {
    CityPickerView(preferences: PreviewFixtures.preferences(home: nil),
                   geocoder: PreviewFixtures.CannedGeocoder(),
                   locationStatus: LocationStatus(authorization: .authorizedWhenInUse))
}

#Preview("City picker — denied, dark") {
    CityPickerView(preferences: PreviewFixtures.preferences(home: PreviewFixtures.dubai),
                   geocoder: PreviewFixtures.CannedGeocoder(),
                   locationStatus: LocationStatus(authorization: .denied))
        .preferredColorScheme(.dark)
}
#endif
