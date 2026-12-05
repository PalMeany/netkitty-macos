import Foundation
import Observation

/// The app's light or dark look: following the system by default, as the owner chose.
@MainActor
@Observable
final class AppearanceSetting {
    enum Mode: String, CaseIterable {
        case auto, dark, light

        var title: String {
            switch self {
            case .auto: "Auto"
            case .dark: "Dark"
            case .light: "Light"
            }
        }
    }

    var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: DefaultsKey.appearance) } }

    @ObservationIgnored private let defaults: PreferenceStore

    init(defaults: PreferenceStore) {
        self.defaults = defaults
        mode = defaults.string(forKey: DefaultsKey.appearance).flatMap(Mode.init(rawValue:)) ?? .auto
    }

    /// `nil` follows the system; otherwise dark or not.
    var forcesDark: Bool? {
        switch mode {
        case .auto: nil
        case .dark: true
        case .light: false
        }
    }
}
