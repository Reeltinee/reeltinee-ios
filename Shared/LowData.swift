import Combine
import Foundation
import Network

/// The cap a low data play is held to: the tallest picture, and the
/// highest bitrate in bits a second (the server's lowDataHeight and
/// lowDataBitrate). Apart from LowData so the client's actor reads it.
enum LowDataCap {
    static let height = 720
    static let bitrate: Int64 = 4_000_000
}

/// Low data mode, as the web's lib/lowData.ts: this device's
/// own setting, Off, Auto or On, kept in UserDefaults (Auto when unset).
/// Auto is on while the network path is expensive (mobile data, a
/// hotspot) or constrained (Low Data Mode in Settings); on Apple TV that
/// is seldom. A ticket asked for while it is on carries `low_data`,
/// `max_height` held to the cap and the profile's `max_height` and
/// `max_bitrate` held to it too. One monitor for the app; a change of
/// path or setting applies to the next ticket (the next video, a version
/// picked, a retry), not the one playing.
@MainActor
final class LowData: ObservableObject {
    enum Setting: String, CaseIterable, Identifiable {
        case off, auto, on

        var id: String { rawValue }

        var label: String {
            switch self {
            case .off: "Off"
            case .auto: "Auto"
            case .on: "On"
            }
        }
    }

    static let shared = LowData()

    @Published var setting: Setting {
        didSet {
            // Auto is kept as no value, as the web keeps it.
            UserDefaults.standard.set(setting == .auto ? nil : setting.rawValue, forKey: Self.key)
        }
    }
    /// The network path is expensive or constrained: what Auto follows.
    @Published private(set) var auto = false

    private let monitor = NWPathMonitor()
    private static let key = "lowData"

    private init() {
        setting = UserDefaults.standard.string(forKey: Self.key).flatMap(Setting.init(rawValue:)) ?? .auto
        // The one instance lives as long as the app.
        monitor.pathUpdateHandler = { path in
            let saving = path.isExpensive || path.isConstrained
            Task { @MainActor in LowData.shared.auto = saving }
        }
        monitor.start(queue: DispatchQueue(label: "reeltinee.low-data"))
    }

    /// Whether the next ticket is asked for in low data mode.
    var on: Bool { setting == .on || (setting == .auto && auto) }

    /// The setting as the menu shows it: Auto says what it is now.
    var label: String { label(for: setting) }

    func label(for s: Setting) -> String {
        s == .auto ? (auto ? "Auto (on)" : "Auto (off)") : s.label
    }
}
