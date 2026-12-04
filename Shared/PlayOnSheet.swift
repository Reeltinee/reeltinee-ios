#if os(iOS)
import AVFoundation
import AVKit
import SwiftUI

/// The players' one Play on button, in place of separate
/// Cast and AirPlay buttons: AirPlay's icon while the phone plays, a
/// filled circle with a TV while a Cast device does. GCKUICastButton can't
/// be restyled, so this is SwiftUI's; the SF Symbol stands in for the
/// SDK's Cast icon, which it doesn't offer as an image. Tinted while an
/// AirPlay route is on.
struct PlayOnButton: View {
    @ObservedObject private var cast = Cast.shared
    @ObservedObject private var airPlay = AirPlayRoute.shared
    /// In a round plate, as the iPhone player's top row.
    var round = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if cast.connected {
                    Image(systemName: "tv")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.cream)
                        .frame(width: 32, height: 32)
                        .background(Color(uiColor: .systemBlue), in: Circle())
                } else if round {
                    Image(systemName: "airplayvideo")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(airPlay.name != nil ? Color(uiColor: .systemBlue) : .white)
                        .frame(width: 40, height: 40)
                        .background(Color(white: 0.32).opacity(0.55), in: Circle())
                } else {
                    Image(systemName: "airplayvideo")
                        .font(.brand(.title3, .semibold))
                        .foregroundStyle(airPlay.name != nil ? Color(uiColor: .systemBlue) : .white)
                }
            }
            .frame(width: 44, height: 44)
        }
        .accessibilityLabel(cast.device.map { "Play on: \($0)" } ?? "Play on")
    }
}

/// Where the player plays: this iPhone, a Google Cast device on the Wi-Fi
/// (listed by the Cast SDK's discovery), or AirPlay, whose devices only
/// Apple's own picker lists. Picking a Cast device starts a session, and
/// Cast hands it the open player's film, episode or channel; picking this
/// iPhone ends it, and the player plays on here from the receiver's time.
struct PlayOnSheet: View {
    @ObservedObject private var cast = Cast.shared
    @ObservedObject private var airPlay = AirPlayRoute.shared
    @Environment(\.dismiss) private var dismiss
    @State private var detent = PresentationDetent.medium

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        if cast.connected { cast.end() }
                    } label: {
                        PlayOnRow(icon: "iphone", title: "This iPhone", checked: !cast.connected)
                    }
                    // Titles in the text color, as the AirPlay row's (no
                    // Button) is: List tints a Button's label.
                    .tint(.primary)
                }

                Section {
                    if cast.devices.isEmpty {
                        Text("No Cast devices found on this Wi\u{2011}Fi")
                            .foregroundStyle(Color.creamMuted)
                    }
                    ForEach(cast.devices) { device in
                        Button {
                            cast.play(on: device.device)
                        } label: {
                            PlayOnRow(icon: "tv", title: device.name, subtitle: device.model,
                                      checked: cast.deviceID == device.id,
                                      busy: cast.connecting == device.id)
                        }
                        .disabled(cast.connecting != nil)
                        .tint(.primary)
                    }
                } header: {
                    Text("Google Cast").textCase(.uppercase)
                }

                Section {
                    // Apple's picker opens only from a touch on its own
                    // button: a clear AVRoutePickerView over the row takes
                    // the tap (a tap sent from code didn't open it).
                    PlayOnRow(icon: "airplayvideo", title: "AirPlay & Bluetooth…",
                              subtitle: airPlay.name ?? "Apple TV, AirPlay TVs and speakers",
                              chevron: true)
                        .overlay(RoutePickerOverlay())
                        .accessibilityAddTraits(.isButton)
                } header: {
                    Text("AirPlay").textCase(.uppercase)
                } footer: {
                    Text("AirPlay opens Apple's own device list: iOS doesn't let apps list AirPlay devices themselves.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Play on")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        // Opened full height when there are more Cast devices than leave
        // the AirPlay row in sight at half height.
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear {
            cast.discover()
            fit(cast.devices.count)
        }
        .onChange(of: cast.devices.count) { _, n in fit(n) }
    }

    private func fit(_ devices: Int) {
        if devices > 2 { detent = .large }
    }
}

/// A row of the sheet: an icon, a title and maybe a subtitle, and on the
/// trailing edge a checkmark, a spinner while connecting, or a chevron.
private struct PlayOnRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var checked = false
    var busy = false
    var chevron = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.brand(.title3))
                .frame(width: 28)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle).font(.brand(.footnote)).foregroundStyle(Color.creamMuted)
                }
            }
            .lineLimit(1)
            Spacer()
            if busy {
                ProgressView()
            } else if checked {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
            } else if chevron {
                Image(systemName: "chevron.right").font(.brand(.footnote, .semibold)).foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

/// The AirPlay route the phone plays to, if any: its name for the sheet's
/// AirPlay row, and the Play on button's tint.
@MainActor
final class AirPlayRoute: ObservableObject {
    static let shared = AirPlayRoute()

    @Published private(set) var name: String?
    private var observer: NSObjectProtocol?

    private init() {
        read()
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    private func read() {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }
        if name != output?.portName { name = output?.portName }
    }
}

/// A clear AVRoutePickerView over the AirPlay row: a tap on the row is a
/// tap on Apple's own button, which opens its AirPlay picker.
private struct RoutePickerOverlay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.tintColor = .clear
        view.activeTintColor = .clear
        view.backgroundColor = .clear
        view.accessibilityLabel = "AirPlay & Bluetooth"
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
#endif
