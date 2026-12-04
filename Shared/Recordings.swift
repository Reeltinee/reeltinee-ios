import SwiftUI

/// Live TV's two halves: the guide, and the recordings,
/// which used to be a row in the Library, as the web's Live TV page.
enum LiveSection: String, CaseIterable, Identifiable, Hashable {
    case guide = "Guide"
    case recordings = "Recordings"

    var id: String { rawValue }
}

/// The finished recordings: GET /home's recordings row (servers with a DVR).
@MainActor
final class RecordingsModel: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []
    /// GET /home has answered, or failed.
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    let client: ReeltineeClient
    private let onSignedOut: () -> Void

    init(client: ReeltineeClient, onSignedOut: @escaping () -> Void) {
        self.client = client
        self.onSignedOut = onSignedOut
    }

    func load() async {
        defer { loaded = true }
        do {
            let home = try await client.libraryHome()
            items = home.rows.first { $0.id == "recordings" }?.items ?? []
            error = nil
        } catch ClientError.signedOut {
            onSignedOut()
        } catch {
            if Task.isCancelled { return }
            if items.isEmpty { self.error = ServerProblem.describe(error, server: client.base) }
        }
    }
}

/// Live TV's Recordings: the finished recordings as cards that play, or
/// what to do to get some.
struct RecordingsPage: View {
    @ObservedObject var model: RecordingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LibraryMetrics.rowGap) {
                if let error = model.error {
                    ErrorPanel(message: error) { Task { await model.load() } }
                } else if !model.loaded {
                    SkeletonShelf(title: "Recordings", wide: true)
                } else if model.items.isEmpty {
                    EmptyPanel(title: "No recordings yet",
                               message: "Record a program from the guide; it shows up here once it has finished.",
                               symbol: "record.circle", holdsFocus: true)
                } else {
                    ShelfView(shelf: Shelf(id: "recordings", title: "Finished", items: model.items),
                              client: model.client)
                }
            }
            .padding(.vertical, 16)
        }
        .libraryBottomMargin()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.ink)
        .task { await model.load() }
        // A recording deleted from its page leaves the list.
        .onReceive(NotificationCenter.default.publisher(for: .reeltineeRecordingsChanged)) { _ in
            Task { await model.load() }
        }
    }
}

/// Guide | Recordings, under the header on iPhone and iPad and above the
/// guide on Apple TV.
struct LiveSectionPicker: View {
    @Binding var section: LiveSection
    #if os(tvOS)
    @FocusState private var focus: LiveSection?
    #endif

    var body: some View {
        #if os(tvOS)
        HStack(spacing: 16) {
            ForEach(LiveSection.allCases) { s in
                Button(s.rawValue) { section = s }
                    .buttonStyle(ChipButtonStyle(on: section == s))
                    .focused($focus, equals: s)
            }
            Spacer()
        }
        // Coming down from the tab bar, the remote lands on the half shown,
        // whichever chip lay straight below.
        .defaultFocus($focus, section)
        .onChange(of: focus) { old, new in
            if old == nil, let new, new != section { focus = section }
        }
        .padding(.horizontal, LibraryMetrics.gutter)
        .padding(.bottom, 12)
        #else
        Picker("Live TV", selection: $section) {
            ForEach(LiveSection.allCases) { s in
                Text(s.rawValue).tag(s)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 320)
        #endif
    }
}
