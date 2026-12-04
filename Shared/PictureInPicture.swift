#if os(iOS)
import AVKit
import AetherEngine
import Combine
import SwiftUI

/// Picture in Picture for the app's one engine, live and on demand.
///
/// AetherEngine leaves the controller to the host: on the hardware path it
/// is built on the engine's AVPlayerLayer, on the software path on the
/// sample-buffer source the engine publishes. Either one is rebuilt when a
/// new load replaces it. The engine must hear when the window opens and
/// closes (`pictureInPictureActive`), which keeps playback alive in the
/// background and draws subtitles into the window.
///
/// The player screen stays open behind the window, so tapping the window's
/// restore button lands back on it. Swiping home while a video plays opens
/// the window by itself.
@MainActor
final class PictureInPicture: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    static let shared = PictureInPicture()

    /// The system can open the window now (a picture is showing).
    @Published private(set) var possible = false
    @Published private(set) var active = false

    private var engine: AetherEngine { LivePlayer.shared.engine }
    private var controller: AVPictureInPictureController?
    /// What the controller was built on, so it is rebuilt only when that changes.
    private var builtOn: AnyObject?
    private var possibleWatch: NSKeyValueObservation?
    private var cancellables: Set<AnyCancellable> = []

    private override init() {
        super.init()
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        engine.$hasFirstFrameReadyForDisplay
            .combineLatest(engine.$softwarePiPSource)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.rebuild() }
            .store(in: &cancellables)
    }

    func toggle() {
        guard let controller else { return }
        controller.isPictureInPictureActive ? controller.stopPictureInPicture() : controller.startPictureInPicture()
    }

    /// Closes the window, for a player that is closing.
    func stop() {
        controller?.stopPictureInPicture()
    }

    private func rebuild() {
        // Never pull the controller out from under an open window; the
        // engine keeps the layer through an in-place item swap.
        if controller?.isPictureInPictureActive == true { return }
        let made: AVPictureInPictureController?
        let base: AnyObject?
        if let source = engine.softwarePiPSource {
            base = source
            made = builtOn === source ? controller : source.makePictureInPictureController()
        } else if let layer = engine.nativePlayerLayer {
            base = layer
            made = builtOn === layer ? controller : AVPictureInPictureController(playerLayer: layer)
        } else {
            base = nil
            made = nil
        }
        guard made !== controller else { return }
        controller?.delegate = nil
        controller = made
        builtOn = base
        possibleWatch = nil
        possible = false
        guard let made else { return }
        made.delegate = self
        made.canStartPictureInPictureAutomaticallyFromInline = true
        possibleWatch = made.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            let now = c.isPictureInPicturePossible
            Task { @MainActor in self?.possible = now }
        }
    }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in
            self.engine.pictureInPictureActive = true
            self.active = true
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        Task { @MainActor in
            self.engine.pictureInPictureActive = false
            self.active = false
            // A load during the window kept the old controller; catch up.
            self.rebuild()
        }
    }

    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        Task { @MainActor in
            self.engine.pictureInPictureActive = false
            self.active = false
        }
    }

    nonisolated func pictureInPictureController(
        _ c: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void
    ) {
        // The player screen never closed, so there is nothing to bring back.
        completion(true)
    }
}

/// The player's Picture in Picture button; hidden where the system can't
/// open the window (no picture yet, or a device without it).
struct PictureInPictureButton: View {
    @ObservedObject private var pip = PictureInPicture.shared
    /// In a round plate, as the iPhone player's top row.
    var round = false

    var body: some View {
        if pip.possible || pip.active {
            Button { pip.toggle() } label: {
                Image(systemName: pip.active ? "pip.exit" : "pip.enter")
                    .font(round ? .system(size: 17, weight: .semibold) : .brand(.title3, .semibold))
                    .frame(width: round ? 40 : 44, height: round ? 40 : 44)
                    .background(round ? Color(white: 0.32).opacity(0.55) : .clear, in: Circle())
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(pip.active ? "Exit Picture in Picture" : "Picture in Picture")
        }
    }
}
#endif
