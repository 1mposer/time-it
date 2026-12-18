import SwiftUI

/// Settings sheet: one root page of cards (see `SettingsRootLayout`) whose
/// rows open sub-pages — Home (today's home-location rows), Notifications
/// (the push opt-in toggle), Wind speed, Feedback (the two feedback sheets),
/// Location Policy, Credits — plus the Version, Privacy Policy and
/// Appearance rows and "Delete my data" at the bottom. The root carries no
/// descriptive sentence (owner, 2026-12-14). Ships only live controls — no
/// subscription/Pro row, no account (cut, ADR-0001).
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var preferences: PreferencesStore
    @ObservedObject private var registration: DeviceRegistration
    private let geocoder: GeocodingProviding?

    @State private var showCityPicker = false
    /// Set only by the Notifications switch's detour, so the picker says why
    /// it opened (row 2a); every other entry opens it without a reason.
    @State private var cityPickerReason: CityPickerReason?
    /// The open feedback sheet's kind (the Feedback page's row tapped); nil = closed.
    @State private var feedbackKind: FeedbackKind?
    /// The sub-pages pushed on the root, in order.
    @State private var pushedPages: [SettingsPage] = []
    @Environment(\.colorScheme) private var colorScheme
    /// "Delete my data" — confirm, erase on the server, then wipe the phone.
    @StateObject private var dataEraseFlow: DataEraseFlow

    @MainActor
    init(preferences: PreferencesStore? = nil,
         geocoder: GeocodingProviding? = nil,
         registration: DeviceRegistration? = nil) {
        let resolvedPreferences = preferences ?? PreferencesStore.shared
        let resolvedRegistration = registration ?? DeviceRegistration.shared
        _preferences = ObservedObject(wrappedValue: resolvedPreferences)
        _registration = ObservedObject(wrappedValue: resolvedRegistration)
        _dataEraseFlow = StateObject(wrappedValue: DataEraseFlow(registration: resolvedRegistration,
                                                                 preferences: resolvedPreferences))
        self.geocoder = geocoder
    }

    var body: some View {
        NavigationStack(path: $pushedPages) {
            rootPage
                .navigationDestination(for: SettingsPage.self) { page in
                    pageContent(for: page)
                }
        }
        .interactiveDismissDisabled(dataEraseFlow.isErasing)
        .alert(SettingsCopy.deleteFailureTitle, isPresented: $dataEraseFlow.isFailurePresented) {
            Button(SettingsCopy.deleteFailureButton, role: .cancel) {}
        } message: {
            Text(dataEraseFlow.failureMessage)
        }
        // Raised only after the confirmed erase and the finished wipe.
        // Settings stays open under it until OK, which closes Settings
        // onto the empty first-launch dashboard.
        .alert(SettingsCopy.deleteSuccessTitle, isPresented: $dataEraseFlow.isSuccessPresented) {
            Button(SettingsCopy.deleteSuccessButton, role: .cancel) { dismiss() }
        } message: {
            Text(SettingsCopy.deleteSuccessMessage)
        }
        // The sheets hang on the stack, not on one page, so the Notifications
        // page and the Home page can both open the picker.
        .sheet(isPresented: $showCityPicker, onDismiss: {
            // Backing out without a home abandons the pending opt-in —
            // the toggle must never lie ON.
            if preferences.homeLocation == nil {
                registration.cancelPendingEnable()
            }
            cityPickerReason = nil
        }) {
            CityPickerView(preferences: preferences, geocoder: geocoder,
                           reason: cityPickerReason)
        }
        .sheet(item: $feedbackKind) { kind in
            FeedbackView(kind: kind, deviceId: registration.installId)
        }
        .onDisappear {
            // Leaving Settings mid-detour (prompt ignored, no home yet)
            // drops the pending opt-in; re-flip to retry.
            registration.cancelPendingEnable()
        }
    }

    // MARK: the root page

    private var rootPage: some View {
        SettingsScrollPage {
            ForEach(Array(SettingsRootLayout.cards.enumerated()), id: \.offset) { _, rows in
                SettingsCard {
                    ForEach(Array(rows.enumerated()), id: \.element) { index, row in
                        if index > 0 { SettingsDivider() }
                        rootRow(row)
                    }
                }
            }
            deleteMyDataCard
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(LeadingCloseControl(controlOnSystemGlass: closeControlOnSystemGlass,
                                      controlWithOwnGlass: closeControlWithOwnGlass))
    }

    /// From iOS 26: a plain toolbar button, so the system draws the same
    /// 44-point round glass disc it draws for the sub-pages' back button, in
    /// the same place (16 from the edge, as the frames draw both). Its
    /// VoiceOver word stays today's "Done".
    private var closeControlOnSystemGlass: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .foregroundStyle(closeGlyphColor)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("settingsDone")
        // Mid-erase, closing would orphan the failure alert.
        .disabled(dataEraseFlow.isErasing)
    }

    /// The ✕ takes the app's disabled label colour while an erase runs: an
    /// explicit colour hides the system's own disabled dimming.
    private var closeGlyphColor: Color {
        dataEraseFlow.isErasing ? Theme.disabledLabel : Theme.primaryText
    }

    /// Below iOS 26 the bar draws no glass: the app's own round disc, the
    /// same as the editor's ✕.
    private var closeControlWithOwnGlass: some View {
        GlassControl(identifier: "settingsDone", accessibilityLabel: "Done",
                     action: { dismiss() }) {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(closeGlyphColor)
                .frame(width: SettingsSpacing.closeControlDiameter,
                       height: SettingsSpacing.closeControlDiameter)
                .roundGlassSurface()
        }
        // Mid-erase, closing would orphan the failure alert.
        .disabled(dataEraseFlow.isErasing)
    }

    @ViewBuilder
    private func rootRow(_ row: SettingsRootRow) -> some View {
        switch row {
        case .home:
            pageRow(row, value: HomeLocationStatus.label(homeName: preferences.homeLocation?.name,
                                                         authorization: registration.locationAuthorization))
        case .notifications:
            pageRow(row, value: SettingsCopy.notificationsValue(isOn: registration.isEnabled))
        case .windSpeed:
            pageRow(row, value: preferences.windSpeedUnit.displayName)
        case .feedback, .locationPolicy, .credits:
            pageRow(row, value: nil)
        case .appearance:
            appearanceRow(row)
        case .version:
            SettingsRowContent(symbol: row.symbol, title: row.title, value: appVersion,
                               accessory: row.accessory)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(row.accessibilityIdentifier ?? "")
        case .privacyPolicy:
            Link(destination: SettingsCopy.privacyPolicyURL) {
                SettingsRowContent(symbol: row.symbol, title: row.title, value: nil,
                                   accessory: row.accessory)
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier(row.accessibilityIdentifier ?? "")
        }
    }

    /// A root row that pushes a page.
    private func pageRow(_ row: SettingsRootRow, value: String?) -> some View {
        Button {
            if let page = row.page { pushedPages.append(page) }
        } label: {
            SettingsRowContent(symbol: row.symbol, title: row.title, value: value,
                               accessory: row.accessory)
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier(row.accessibilityIdentifier ?? "")
    }

    /// Light / Dark — no System. The same stored value the header's toggle
    /// flips; `AppearanceController` applies it to the window.
    private func appearanceRow(_ row: SettingsRootRow) -> some View {
        SettingsRowContent(symbol: row.symbol, title: row.title, value: nil,
                           accessory: row.accessory,
                           titleIsHiddenFromVoiceOver: true) {
            AppearanceSegment(selection: Binding(
                get: { preferences.appearance ?? (colorScheme == .dark ? .dark : .light) },
                set: { preferences.appearance = $0 }))
        }
    }

    // MARK: the sub-pages

    @ViewBuilder
    private func pageContent(for page: SettingsPage) -> some View {
        switch page {
        case .home: homePage
        case .notifications: notificationsPage
        case .windSpeed: windSpeedPage
        case .feedback: feedbackPage
        case .locationPolicy: locationPolicyPage
        case .credits: creditsPage
        }
    }

    /// A pushed page: cards on the app's ground under the page's title.
    private func subPage<Content: View>(_ page: SettingsPage,
                                        @ViewBuilder content: () -> Content) -> some View {
        SettingsScrollPage(content: content)
            .navigationTitle(page.title)
            .navigationBarTitleDisplayMode(.inline)
    }

    /// Today's home rows, unchanged, until the Location screen replaces this
    /// page: the status row, "Set home location", and — once a city is
    /// picked — "Use current location".
    private var homePage: some View {
        subPage(.home) {
            SettingsCard {
                HStack {
                    Text(SettingsRootRow.home.title)
                    Spacer()
                    Text(HomeLocationStatus.label(homeName: preferences.homeLocation?.name,
                                                  authorization: registration.locationAuthorization))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .settingsPlainRow()
                SettingsDivider()
                Button {
                    showCityPicker = true
                } label: {
                    Label("Set home location", systemImage: "mappin.and.ellipse")
                        .foregroundStyle(Theme.primaryText)
                        .settingsPlainRow()
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("settings.setHome")
                if preferences.homeLocation != nil {
                    SettingsDivider()
                    // Disabled while location is off: clearing the city then
                    // would leave no location at all (note 8).
                    Button {
                        preferences.homeLocation = nil
                    } label: {
                        Label("Use current location", systemImage: SettingsCopy.useCurrentLocationSymbol)
                            // An explicit colour would hide the system's disabled
                            // look, so the disabled row dims itself.
                            .foregroundStyle(canUseCurrentLocation ? Theme.primaryText : Theme.secondaryText)
                            .settingsPlainRow()
                    }
                    .buttonStyle(PressStyle())
                    .disabled(!canUseCurrentLocation)
                    .accessibilityIdentifier("settings.useCurrentLocation")
                }
            }
        }
    }

    /// The switch and its one explanation line (fresh-eyes row 2a, owner
    /// 2026-11-12: what arrives, and when).
    private var notificationsPage: some View {
        subPage(.notifications) {
            VStack(alignment: .leading, spacing: RethinkLayout.Grid.x2) {
                SettingsCard {
                    // Built like every other row; the switch carries the
                    // name for VoiceOver, so the row reads as one stop.
                    SettingsRowContent(symbol: SettingsRootRow.notifications.symbol,
                                       title: SettingsRootRow.notifications.title,
                                       value: nil, accessory: .noAccessory,
                                       titleIsHiddenFromVoiceOver: true) {
                        Toggle(isOn: notificationsBinding) {
                            Text(SettingsRootRow.notifications.title)
                        }
                        .labelsHidden()
                        // The iOS blue marks an on state; the system's green
                        // is kept for the weather ratings only.
                        .tint(Theme.accentBrand)
                        .accessibilityLabel(SettingsRootRow.notifications.title)
                        .accessibilityIdentifier("settings.notifications")
                    }
                    // The system's switch is shorter than the drawn one; the
                    // row keeps the drawn height.
                    .frame(minHeight: SettingsLayoutMetrics.switchRowHeight)
                }
                Text(SettingsCopy.notificationsFooter)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    /// Display-only: the wire and every stored threshold stay km/h; chips,
    /// the header and the threshold editor convert on the way in and out.
    private var windSpeedPage: some View {
        subPage(.windSpeed) {
            SettingsCard {
                ForEach(Array(WindSpeedUnit.allCases.enumerated()), id: \.element) { index, unit in
                    if index > 0 { SettingsDivider(startsAtInset: true) }
                    Button {
                        preferences.windSpeedUnit = unit
                    } label: {
                        HStack {
                            Text(unit.displayName)
                                .foregroundStyle(Theme.primaryText)
                            Spacer()
                            if preferences.windSpeedUnit == unit {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .settingsPlainRow()
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(preferences.windSpeedUnit == unit ? .isSelected : [])
                    .accessibilityIdentifier("settings.windSpeedUnit.\(unit.rawValue)")
                }
            }
        }
    }

    private var feedbackPage: some View {
        subPage(.feedback) {
            SettingsCard {
                ForEach(Array(FeedbackKind.allCases.enumerated()), id: \.element) { index, kind in
                    if index > 0 { SettingsDivider() }
                    Button {
                        feedbackKind = kind
                    } label: {
                        SettingsRowContent(symbol: kind.symbol, title: kind.title, value: nil,
                                           accessory: .chevron)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("settings.feedback.\(kind.rawValue)")
                }
            }
        }
    }

    private var locationPolicyPage: some View {
        subPage(.locationPolicy) {
            SettingsCard {
                Label {
                    Text(SettingsCopy.locationPolicy)
                        .font(.subheadline)
                        .foregroundStyle(Theme.primaryText)
                        .accessibilityIdentifier("settings.locationPolicy")
                } icon: {
                    // The frame draws this glyph small and grey.
                    Image(systemName: SettingsCopy.locationPolicySymbol)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                .settingsPlainRow()
            }
        }
    }

    /// Owner ruling 28: static text — no link, not a button.
    private var creditsPage: some View {
        subPage(.credits) {
            SettingsCard {
                Text(SettingsCopy.weatherCredit)
                    .settingsPlainRow()
                    .accessibilityIdentifier("settings.weatherCredit")
            }
        }
    }

    // MARK: notifications — the push opt-in toggle

    /// The real switch (on the Notifications page) — no inert controls,
    /// shipped only with the push client. ON runs location-first, then the
    /// permission prompt, then APNs registration; the switch lands ON only
    /// when that flow completes. OFF deactivates the device: the server
    /// blanks its push token and keeps the row (ADR-0010; only "Delete my
    /// data" erases it).
    private var notificationsBinding: Binding<Bool> {
        Binding(
            get: { registration.isEnabled },
            set: { wantsOn in
                if wantsOn {
                    Task { await enableNotifications() }
                } else {
                    Task { await registration.disable() }
                }
            }
        )
    }

    @MainActor
    private func enableNotifications() async {
        switch await registration.requestEnable() {
        case .enabled, .authorizationDenied:
            // Denied: switch stays off, matching iOS Settings convention;
            // re-flipping re-prompts (or no-ops once determined).
            break
        case .needsLocation:
            if registration.canPromptForLocationAccess {
                // Grant → fix → the pending opt-in auto-continues.
                registration.promptForLocationAccess()
            } else {
                // Authorized-but-fixless also warms a fix — whichever
                // resolves first, GPS or a picked city, continues.
                registration.warmLocationFixIfAuthorized()
                cityPickerReason = .notifications
                showCityPicker = true
            }
        }
    }

    // MARK: delete my data (owner ruling 29)

    /// The last card, on its own: one destructive row. The system alert
    /// asks first (title only, Delete / Cancel); while the call runs the
    /// row is disabled and a spinner takes its trailing side.
    private var deleteMyDataCard: some View {
        SettingsCard {
            Button(role: .destructive) {
                dataEraseFlow.askToErase()
            } label: {
                SettingsRowContent(symbol: SettingsCopy.deleteMyDataSymbol,
                                   title: SettingsCopy.deleteMyDataRow,
                                   value: nil, accessory: .noAccessory,
                                   showsProgress: dataEraseFlow.isErasing,
                                   isDestructive: true)
            }
            .buttonStyle(PressStyle())
            .disabled(dataEraseFlow.isErasing)
            .accessibilityIdentifier("settings.deleteMyData")
            .alert(SettingsCopy.deleteConfirmationTitle, isPresented: $dataEraseFlow.isConfirmationPresented) {
                Button(SettingsCopy.deleteConfirmationButton, role: .destructive) {
                    Task { await dataEraseFlow.confirmErase() }
                }
                Button(SettingsCopy.deleteCancelButton, role: .cancel) {
                    dataEraseFlow.cancelErase()
                }
            }
        }
    }

    private var canUseCurrentLocation: Bool {
        HomeLocationStatus.canUseCurrentLocation(authorization: registration.locationAuthorization)
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}

// MARK: spacing (rad-spacing: each outer level about 1.4x its inner level,
// on the app's 4-point grid)

/// Settings' spacing, one place. Levels, innermost first: icon to words (12),
/// a row's side inset and a card gap (16, the app's one padding and one gap,
/// which the approved frames also measure at 16).
private enum SettingsSpacing {
    /// Icon column to the row's words — the innermost gap.
    static let iconToTitleGap = RethinkLayout.Grid.x3
    /// The icon column's width, so every title starts at the same x.
    static let iconColumnWidth = RethinkLayout.Grid.x6
    /// Between the pieces of a row stacked at the largest text sizes.
    static let stackedPieceGap = RethinkLayout.Grid.x1
    /// A row's vertical padding at normal text sizes: 14, as every frame measures.
    static let inlineRowVerticalPadding = Theme.Spacing.lg
    /// A stacked row's vertical padding (the largest-text frame measures 16).
    static let stackedRowVerticalPadding = RethinkLayout.Grid.x4
    /// The round close control (44, the minimum target).
    static let closeControlDiameter = Theme.Detail.minHitTarget
    /// A row is never shorter than a 44-point target plus its own breathing room.
    static let rowMinimumHeight = Theme.Detail.minHitTarget + RethinkLayout.Grid.x2
        /// The list's side margin.
    static let pageSideMargin = RethinkLayout.margin
}

/// Puts the close control at the navigation bar's top left. From iOS 26 the
/// system wraps a toolbar item in its own glass, so the control there is a
/// plain button and the system's glass is its one disc (a control with its
/// own disc sat 4 points too far in, inside the system's slot). Below iOS 26
/// the bar draws no glass, so the control brings its own disc. The
/// availability check sits in a view modifier, not in the toolbar builder,
/// so the iOS 17 target compiles.
private struct LeadingCloseControl<ControlOnSystemGlass: View, ControlWithOwnGlass: View>: ViewModifier {
    let controlOnSystemGlass: ControlOnSystemGlass
    let controlWithOwnGlass: ControlWithOwnGlass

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
}

/// A scrolling page of cards on the app's ground (with the weak background
/// light), the first card 16 under the bar's controls as the frames draw it.
private struct SettingsScrollPage<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsLayoutMetrics.cardGap) {
                content
            }
            .padding(.horizontal, SettingsSpacing.pageSideMargin)
            .padding(.top, firstCardTopPadding)
            .padding(.bottom, SettingsSpacing.pageSideMargin)
        }
        .appGround()
    }

    /// From iOS 26 the bar reaches below its controls, so less of the page's
    /// own space is needed (see `SettingsLayoutMetrics`).
    private var firstCardTopPadding: CGFloat {
        if #available(iOS 26, *) {
            return SettingsLayoutMetrics.firstCardTopPadding(barReachesBelowItsControls: true)
        }
        return SettingsLayoutMetrics.firstCardTopPadding(barReachesBelowItsControls: false)
    }
}

/// One card: the app's one hand-built card (`rethinkCard`), rows inside
/// separated by dividers.
private struct SettingsCard<Content: View>: View {
    private let content: Content
    @Environment(\.colorScheme) private var colorScheme

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        // The rows sit inside the card's edge, as the frames draw them.
        .padding(.vertical, SettingsLayoutMetrics.cardVerticalInset(isDarkAppearance: colorScheme == .dark))
        .frame(maxWidth: .infinity)
        .rethinkCard()
    }
}

/// The hairline between two Settings rows (the shared `RethinkRowDivider`
/// with the inset the row layout calls for).
private struct SettingsDivider: View {
    /// True for rows with no glyph (the wind-speed choices).
    private let startsAtInset: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The same scaled column the rows draw, so the line starts under the words.
    @ScaledMetric(relativeTo: .title3) private var iconColumnWidth = SettingsSpacing.iconColumnWidth

    init(startsAtInset: Bool = false) {
        self.startsAtInset = startsAtInset
    }

    var body: some View {
        RethinkRowDivider(leadingInset: startsAtInset
                          ? RethinkLayout.inset
                          : SettingsLayoutMetrics.dividerLeadingInset(
                              rowIsStacked: dynamicTypeSize.isAccessibilitySize,
                              iconColumnWidth: iconColumnWidth))
    }
}

private extension View {
    /// A full-width row of the given minimum height with the row inset,
    /// for rows that are not a `SettingsRowContent`.
    func settingsPlainRow() -> some View {
        rethinkRowPadding(verticalPadding: SettingsSpacing.inlineRowVerticalPadding,
                          minHeight: SettingsSpacing.rowMinimumHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// One Settings row: glyph, name, optional value, optional control, trailing
/// glyph. At the largest text sizes the pieces stack (glyph, name, value),
/// as the approved largest-text frame shows, so no word breaks mid-way.
private struct SettingsRowContent<Control: View>: View {
    let symbol: String
    let title: String
    let value: String?
    let accessory: SettingsRowAccessory
    let showsProgress: Bool
    let isDestructive: Bool
    /// The Appearance row's name is read by its segment, not twice.
    let titleIsHiddenFromVoiceOver: Bool
    let control: Control

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isEnabled) private var isEnabled
    /// The glyph grows with the text, so its column must grow with it —
    /// a fixed column let the larger glyph spill into the row inset.
    @ScaledMetric(relativeTo: .title3) private var iconColumnWidth = SettingsSpacing.iconColumnWidth

    // Written out because the private environment property above would make
    // the automatic memberwise initialiser private.
    init(symbol: String, title: String, value: String?, accessory: SettingsRowAccessory,
         showsProgress: Bool = false, isDestructive: Bool = false,
         titleIsHiddenFromVoiceOver: Bool = false,
         @ViewBuilder control: () -> Control) {
        self.symbol = symbol
        self.title = title
        self.value = value
        self.accessory = accessory
        self.showsProgress = showsProgress
        self.isDestructive = isDestructive
        self.titleIsHiddenFromVoiceOver = titleIsHiddenFromVoiceOver
        self.control = control()
    }

    private var textColor: Color { isDestructive ? Theme.accentDestructive : Theme.primaryText }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                stackedLayout
            } else {
                inlineLayout
            }
        }
        .rethinkRowPadding(verticalPadding: dynamicTypeSize.isAccessibilitySize
                           ? SettingsSpacing.stackedRowVerticalPadding
                           : SettingsSpacing.inlineRowVerticalPadding,
                           minHeight: SettingsSpacing.rowMinimumHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        // An explicit colour hides the system's disabled look, so a
        // disabled row dims itself (the erase in progress).
        .opacity(isEnabled ? 1 : 0.4)
    }

    private var inlineLayout: some View {
        HStack(spacing: SettingsSpacing.iconToTitleGap) {
            glyph
            titleText
            Spacer(minLength: RethinkLayout.Grid.x2)
            valueText
            control
            progressAndAccessory
        }
    }

    private var stackedLayout: some View {
        VStack(alignment: .leading, spacing: SettingsSpacing.stackedPieceGap) {
            HStack {
                glyph
                Spacer(minLength: RethinkLayout.Grid.x2)
                progressAndAccessory
            }
            titleText
            valueText
            control
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var glyph: some View {
        Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(textColor)
            .frame(width: iconColumnWidth)
            .accessibilityHidden(true)
    }

    private var titleText: some View {
        Text(title)
            .foregroundStyle(textColor)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(titleIsHiddenFromVoiceOver)
    }

    @ViewBuilder private var valueText: some View {
        if let value {
            Text(value)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    @ViewBuilder private var progressAndAccessory: some View {
        if showsProgress {
            ProgressView()
        }
        if let accessorySymbol = accessory.symbol {
            Image(systemName: accessorySymbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
        }
    }
}

extension SettingsRowContent where Control == EmptyView {
    init(symbol: String, title: String, value: String?, accessory: SettingsRowAccessory,
         showsProgress: Bool = false, isDestructive: Bool = false) {
        self.init(symbol: symbol, title: title, value: value, accessory: accessory,
                  showsProgress: showsProgress, isDestructive: isDestructive,
                  titleIsHiddenFromVoiceOver: false, control: { EmptyView() })
    }
}

#if DEBUG
#Preview("Settings") {
    let preferences = PreviewFixtures.preferences()
    SettingsView(preferences: preferences,
                 geocoder: PreviewFixtures.CannedGeocoder(),
                 registration: PreviewFixtures.registration(preferences: preferences))
}
#endif
