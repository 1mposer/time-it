import CoreLocation
import SwiftUI

/// Set Location: worldwide as-you-type city search over the geocoding seam,
/// drawn as the approved frames show (owner, 14 December 2026): a "Use
/// current location" card, then one card holding the search field and its
/// results, then the footer line. Picking a result saves it as the home
/// location. Reachable from the dashboard's no-location CTA and from
/// Settings; stage 2 pushes it from the Location screen (`isPushed`).
///
/// What each row says and does is decided by `CityPickerRules`; this view
/// draws it.
struct CityPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var preferences: PreferencesStore
    @ObservedObject private var locationManager: LocationManager
    private let geocoder: GeocodingProviding
    /// Why the picker opened — the Notifications switch's detour names it in
    /// a headline line (row 2a); nil shows none.
    private let reason: CityPickerReason?
    /// Fixes the permission shown, in place of the live one (tests, previews).
    private let authorizationOverride: CLAuthorizationStatus?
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
         locationManager: LocationManager? = nil,
         authorization: CLAuthorizationStatus? = nil,
         isPushed: Bool = false) {
        _preferences = ObservedObject(wrappedValue: preferences ?? PreferencesStore.shared)
        _locationManager = ObservedObject(wrappedValue: locationManager ?? LocationManager.shared)
        self.geocoder = geocoder ?? GeocoderFactory.makeDefault()
        self.reason = reason
        self.authorizationOverride = authorization
        self.isPushed = isPushed
    }

    private var authorization: CLAuthorizationStatus {
        authorizationOverride ?? locationManager.authorizationStatus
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
        ScrollView {
            VStack(alignment: .leading, spacing: RethinkLayout.gap) {
                if let headline = CityPickerReason.headline(for: reason) {
                    Text(headline)
                        .font(.subheadline)
                        .foregroundStyle(Theme.primaryText)
                        .padding(.horizontal, RethinkLayout.inset)
                        .accessibilityIdentifier("cityPicker.reason")
                }
                useCurrentLocationCard
                searchCard
                Text(LocationScreenCopy.searchFooter)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    // Frame: the footer's text sits at the card text's inset,
                    // 10 under the card (the 16 gap minus 6).
                    .padding(.horizontal, RethinkLayout.inset)
                    .padding(.top, -Self.cardToFooterTrim)
                    .accessibilityIdentifier(LocationScreenCopy.Identifier.footer)
            }
            .padding(.horizontal, RethinkLayout.margin)
            // Frame: the first card sits 10 under the bar's title row
            // (112 − 102); the sheet's own bar already leaves that gap.
            .padding(.top, Theme.Spacing.md)
            .padding(.bottom, RethinkLayout.margin)
        }
        .scrollDismissesKeyboard(.interactively)
        .appGround()
        .navigationTitle(LocationScreenCopy.setLocationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .topBarLeading) {
                    Button(LocationScreenCopy.cancelButton) { dismiss() }
                        .accessibilityIdentifier("cityPicker.cancel")
                }
            }
        }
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
            .padding(.horizontal, RethinkLayout.inset)
            .padding(.vertical, Self.rowVerticalPadding)
            .frame(minHeight: Self.rowHeight, alignment: .leading)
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
            .padding(.horizontal, RethinkLayout.inset)
            .padding(.vertical, Self.rowVerticalPadding)
            .frame(minHeight: Self.searchFieldHeight)

            if let message = CityPickerRules.message(for: outcome) {
                separator
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, RethinkLayout.inset)
                    .padding(.vertical, Self.rowVerticalPadding)
                    .frame(maxWidth: .infinity, minHeight: Self.searchFieldHeight, alignment: .leading)
                    .accessibilityIdentifier(LocationScreenCopy.Identifier.searchMessage)
            }

            ForEach(Array(results.enumerated()), id: \.offset) { index, place in
                separator
                resultRow(index: index, place: place)
            }
        }
        .frame(maxWidth: .infinity)
        .rethinkCard()
    }

    /// The hairline between rows, starting under the text (not the icon).
    private var separator: some View {
        Rectangle()
            .fill(Theme.divider)
            .frame(height: Theme.cardHairlineWidth)
            .padding(.leading, Self.separatorInset)
            .accessibilityHidden(true)
    }

    private func resultRow(index: Int, place: SavedLocation) -> some View {
        let row = CityPickerRules.resultRow(for: place, pickedHome: preferences.homeLocation)
        return Button {
            preferences.homeLocation = place
            dismiss()
        } label: {
            HStack(spacing: Self.rowContentGap) {
                cityText(row)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if row.isPickedHome {
                    Image(systemName: LocationScreenCopy.pickedCitySymbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accentBrand)
                        .accessibilityHidden(true)
                } else if let trailingRegion = row.trailingRegion {
                    Text(trailingRegion)
                        .font(.body)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(.horizontal, RethinkLayout.inset)
            .padding(.vertical, Self.rowVerticalPadding)
            .frame(minHeight: Self.searchFieldHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(row.isPickedHome ? .isSelected : [])
        .accessibilityIdentifier("cityPicker.result.\(index)")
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
    /// Above and below a row's text: 12 in the frames.
    private static let rowVerticalPadding: CGFloat = RethinkLayout.Grid.x3
    /// Label → its subtitle line: 2 in the frame (off the 4-point grid).
    private static let subtitleLineGap: CGFloat = 2
    /// The gap between containers is 16; the frame puts the footer 10 under
    /// the card, so it is pulled up by the difference.
    private static let cardToFooterTrim: CGFloat = RethinkLayout.gap - Theme.Spacing.md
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

#if DEBUG
#Preview("City picker") {
    CityPickerView(preferences: PreviewFixtures.preferences(home: nil),
                   geocoder: PreviewFixtures.CannedGeocoder(),
                   authorization: .authorizedWhenInUse)
}

#Preview("City picker — denied, dark") {
    CityPickerView(preferences: PreviewFixtures.preferences(home: PreviewFixtures.dubai),
                   geocoder: PreviewFixtures.CannedGeocoder(),
                   authorization: .denied)
        .preferredColorScheme(.dark)
}
#endif
