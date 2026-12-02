import SwiftUI

/// Settings sheet: home location (as-you-type city picker), the push opt-in
/// Notifications toggle, the wind-speed unit, About (version, the two
/// feedback sheets, the privacy policy), and a location note. Ships only
/// live controls — no subscription/Pro row, no account (cut, ADR-0001).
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

    @MainActor
    init(preferences: PreferencesStore? = nil,
         geocoder: GeocodingProviding? = nil,
         registration: DeviceRegistration? = nil) {
        _preferences = ObservedObject(wrappedValue: preferences ?? PreferencesStore.shared)
        _registration = ObservedObject(wrappedValue: registration ?? DeviceRegistration.shared)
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
                        }
                        .accessibilityIdentifier("settings.feedback.\(kind.rawValue)")
                    }
                    Link(destination: SettingsCopy.privacyPolicyURL) {
                        Label("Privacy Policy", systemImage: SettingsCopy.privacyPolicySymbol)
                    }
                    .accessibilityIdentifier("settings.privacyPolicy")
                }
                Section("Location") {
                    Label {
                        Text("Time it uses your home location when set, otherwise your device location. Without either, it shows the last place it rated — or asks you to pick one.")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    } icon: {
                        Image(systemName: "location.fill")
                    }
                }
                }
                .appCardRows()
            }
            .appGroundedList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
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
    /// the row (ADR-0010).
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
            }
            .accessibilityIdentifier("settings.setHome")
            if preferences.homeLocation != nil {
                // Disabled while location is off: clearing the city then
                // would leave no location at all (note 8).
                Button {
                    preferences.homeLocation = nil
                } label: {
                    Label("Use current location", systemImage: SettingsCopy.useCurrentLocationSymbol)
                }
                .disabled(!HomeLocationStatus.canUseCurrentLocation(
                    authorization: registration.locationAuthorization))
                .accessibilityIdentifier("settings.useCurrentLocation")
            }
        } header: {
            // Footer pruned entirely — owner edit 2026-09-01.
            Text("Home location")
        }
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
