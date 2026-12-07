import Foundation
import Combine
import OverlayCore

/// The teacher's settings, saved automatically (UserDefaults, JSON) whenever they change.
final class SettingsStore: ObservableObject {
    @Published var settings: OverlaySettings {
        didSet {
            let clamped = settings.clamped()
            if clamped != settings { settings = clamped; return }
            settings.save(to: defaults)
        }
    }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = OverlaySettings.load(from: defaults)
    }
}
