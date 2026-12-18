import SwiftUI

/// Settings sheet: home location (as-you-type city picker), the push opt-in
/// Notifications toggle, the wind-speed unit, About (version, the two
/// feedback sheets, the privacy policy, the weather credit), a location
/// note, and "Delete my data" at the bottom. Ships only live controls — no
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
    /// The open feedback sheet's kind (the About row tapped); nil = closed.
    @State private var feedbackKind: FeedbackKind?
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
        NavigationStack {
            List {
                Group {
                homeLocationSection
                notificationsSection
                unitsSection
                appearanceSection
                // Blurb pruned entirely — owner edit 2026-09-01.
                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(appVersion)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(FeedbackKind.allCases) { kind in
                        Button {
                            feedbackKind = kind
                        } label: {
                            Label(kind.title, systemImage: kind.symbol)
                                .foregroundStyle(Theme.primaryText)
                        }
                        .accessibilityIdentifier("settings.feedback.\(kind.rawValue)")
                    }
                    Link(destination: SettingsCopy.privacyPolicyURL) {
                        Label("Privacy Policy", systemImage: SettingsCopy.privacyPolicySymbol)
                            .foregroundStyle(Theme.primaryText)
                    }
                    .accessibilityIdentifier("settings.privacyPolicy")
                    // Owner ruling 28: static text — no link, not a button.
                    Text(SettingsCopy.weatherCredit)
                        .accessibilityIdentifier("settings.weatherCredit")
                }
                Section("Location") {
                    Label {
                        Text("Time it uses your home location when set, otherwise your device location. Without either, it shows the last place it rated — or asks you to pick one.")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "location.fill")
                            .foregroundStyle(Theme.primaryText)
                    }
                }
                deleteMyDataSection
                }
                .appCardRows()
            }
            .appGroundedList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        // Mid-erase, closing would orphan the failure alert.
                        .disabled(dataEraseFlow.isErasing)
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
    }

    // MARK: notifications — the push opt-in toggle

    /// The real switch — no inert controls, shipped only with the push
    /// client. ON runs location-first, then the permission prompt, then APNs
    /// registration; the switch lands ON only when that flow completes. OFF
    /// deactivates the device: the server blanks its push token and keeps
    /// the row (ADR-0010; only "Delete my data" erases it).
    private var notificationsSection: some View {
        Section {
            Toggle(isOn: notificationsBinding) {
                Text("Notifications")
            }
            .accessibilityIdentifier("settings.notifications")
        } header: {
            Text("Notifications")
        } footer: {
            // Fresh-eyes row 2a (owner 2026-11-12): what arrives, and when.
            Text(SettingsCopy.notificationsFooter)
        }
    }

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

    /// The last section, on its own: one destructive row. The system alert
    /// asks first (title only, Delete / Cancel); while the call runs the
    /// row is disabled and a spinner takes its trailing side.
    private var deleteMyDataSection: some View {
        Section {
            Button(role: .destructive) {
                dataEraseFlow.askToErase()
            } label: {
                HStack {
                    Text(SettingsCopy.deleteMyDataRow)
                    if dataEraseFlow.isErasing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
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

    // MARK: units — the wind-speed display unit (#26)

    /// Display-only: the wire and every stored threshold stay km/h; chips,
    /// the header and the threshold editor convert on the way in and out.
    private var unitsSection: some View {
        Section {
            Picker("Wind speed", selection: $preferences.windSpeedUnit) {
                ForEach(WindSpeedUnit.allCases) { unit in
                    Text(unit.displayName).tag(unit)
                }
            }
            .accessibilityIdentifier("settings.windSpeedUnit")
        } header: {
            Text("Units")
        }
    }

    // MARK: appearance — two modes (owner ruling 2026-11-11)

    /// Light / Dark only — no System. The same stored value the header's
    /// toggle flips; `AppearanceController` applies it to the window.
    private var appearanceSection: some View {
        Section {
            HStack {
                Text("Appearance")
                    .accessibilityHidden(true)
                Spacer()
                AppearanceSegment(selection: Binding(
                    get: { preferences.appearance ?? (colorScheme == .dark ? .dark : .light) },
                    set: { preferences.appearance = $0 }))
            }
        } header: {
            Text("Appearance")
        }
    }

    // MARK: home location

    private var homeLocationSection: some View {
        Section {
            HStack {
                Text("Home")
                Spacer()
                Text(HomeLocationStatus.label(homeName: preferences.homeLocation?.name,
                                              authorization: registration.locationAuthorization))
                    .foregroundStyle(.secondary)
            }
            Button {
                showCityPicker = true
            } label: {
                Label("Set home location", systemImage: "mappin.and.ellipse")
                    .foregroundStyle(Theme.primaryText)
            }
            .accessibilityIdentifier("settings.setHome")
            if preferences.homeLocation != nil {
                // Disabled while location is off: clearing the city then
                // would leave no location at all (note 8).
                Button {
                    preferences.homeLocation = nil
                } label: {
                    Label("Use current location", systemImage: SettingsCopy.useCurrentLocationSymbol)
                        // An explicit colour would hide the system's disabled
                        // look, so the disabled row dims itself.
                        .foregroundStyle(canUseCurrentLocation ? Theme.primaryText : Theme.secondaryText)
                }
                .disabled(!canUseCurrentLocation)
                .accessibilityIdentifier("settings.useCurrentLocation")
            }
        } header: {
            // Footer pruned entirely — owner edit 2026-09-01.
            Text("Home location")
        }
    }

    private var canUseCurrentLocation: Bool {
        HomeLocationStatus.canUseCurrentLocation(authorization: registration.locationAuthorization)
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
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
