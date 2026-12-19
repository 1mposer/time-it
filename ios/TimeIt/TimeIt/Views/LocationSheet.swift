import SwiftUI

/// The Location screen as presented: it watches the picked home city and the
/// app's `LocationStatus`, so the card changes while the screen is open (a
/// city picked in the search pushed from here, a permission turned on in
/// Settings, a town name arriving). It pushes the city search as its "Change
/// location" screen.
///
/// The main screen's top line (a sheet with the ✕) and Settings' Home row
/// (a page pushed inside Settings, `isPushed`) both show this one view, so
/// the two entrances can never answer differently.
struct LocationSheet: View {
    @ObservedObject var preferences: PreferencesStore
    @ObservedObject var locationStatus: LocationStatus
    let geocoder: GeocodingProviding?
    /// True inside Settings' navigation stack: no stack of its own, no ✕.
    var isPushed: Bool = false
    /// The ✕ of the sheet form; not called when pushed.
    let onClose: () -> Void

    var body: some View {
        LocationView(summary: locationStatus.summary(homeName: preferences.homeLocation?.name),
                     isPushed: isPushed,
                     onClose: onClose) {
            CityPickerView(preferences: preferences, geocoder: geocoder,
                           locationStatus: locationStatus, isPushed: true)
        }
    }
}
