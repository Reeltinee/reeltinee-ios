import Combine
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Settings: which server the app is signed in to (and a switch to
/// another), the theme and app icon, the app's version, its privacy policy
/// and acknowledgments, and Sign Out. A tab on Apple TV; on iPhone and iPad
/// the header's account button opens it as a sheet (RootHeader).
struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var themes = ThemeStore.shared
    @State private var confirmSignOut = false
    @State private var showServers = false
    @Environment(\.dismiss) private var dismiss

    private var serverHost: String {
        URL(string: app.server)?.host() ?? app.server
    }

    /// The server's own account page: who you're signed in as, password,
    /// devices. Accounts live on the server, never in the app.
    private var accountURL: URL? {
        var parts = URLComponents(string: app.server)
        parts?.path = "/settings/account"
        return parts?.url
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return short }
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Address", value: serverHost)
                    Button("Change Server…") { showServers = true }
                } header: {
                    SettingsHeader("Server")
                } footer: {
                    Text("Changing servers signs you out of this one; sign in to the new one with a code.")
                }
                .settingsRow()
                Section {
                    #if os(tvOS)
                    // No browser on Apple TV: where to go instead.
                    LabeledContent("Account", value: "\(serverHost)/settings/account")
                    #else
                    if let accountURL {
                        Link("Manage Your Account", destination: accountURL)
                    }
                    // Signs an Apple TV in from this phone, nothing typed on the TV.
                    NavigationLink("Set Up Apple TV") { TVSetupView() }
                    #endif
                } header: {
                    SettingsHeader("Account")
                } footer: {
                    Text("Your account belongs to your Reeltinee server, not this app: its page there shows your devices and password, and its administrator can remove the account.")
                }
                .settingsRow()
                appearance
                #if os(iOS)
                AppIconSection()
                #endif
                Section {
                    LabeledContent("Version", value: version)
                    // The policy in the app as well as on the store page
                    // (guideline 5.1.1(i)); README.md, "App Store".
                    NavigationLink("Privacy Policy") {
                        LegalText(title: "Privacy Policy", file: "PrivacyPolicy", markdown: true)
                    }
                    NavigationLink("Acknowledgments") { Acknowledgements() }
                } header: {
                    SettingsHeader("Reeltinee")
                }
                .settingsRow()
                Section {
                    Button("Sign Out", role: .destructive) { confirmSignOut = true }
                } footer: {
                    Text("Signing out forgets this device's sign-in. Sign in again with a code from \(serverHost)/pair.")
                }
                .settingsRow()
            }
            #if os(iOS)
            .scrollContentBackground(.hidden)
            .background(Color.ink)
            .modifier(ReadableWidth())
            #endif
            .navigationTitle("Settings")
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #endif
        }
        .sheet(isPresented: $showServers) { ServerPicker().environmentObject(app) }
        .confirmationDialog("Sign out of Reeltinee?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { Task { await app.signOut() } }
        }
    }

    /// The theme: Mid-Century Modern (the default) or Sunset Matinee. Same
    /// layout and features in both. iPhone shows a card for each; Apple TV
    /// a picker row.
    @ViewBuilder
    private var appearance: some View {
        #if os(tvOS)
        Section {
            Picker("Theme", selection: $themes.theme) {
                ForEach(AppTheme.allCases) { theme in
                    Text(theme.title).tag(theme)
                }
            }
        } header: {
            SettingsHeader("Appearance")
        }
        #else
        Section {
            HStack(spacing: 12) {
                ForEach(AppTheme.allCases) { theme in
                    ThemeCard(theme: theme, selected: themes.theme == theme) { themes.theme = theme }
                }
            }
            // Inset from the row's edges: the grouped section's rounded
            // corners (larger than the cards' since iOS 26) otherwise clip
            // the outer cards' corners and the chosen one's outline
            // (the owner's first TestFlight build).
            .padding(.vertical, 4)
            .padding(.horizontal, 10)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            SettingsHeader("Appearance")
        }
        #endif
    }
}

/// A section's header: the display face, tracked, in the muted text color.
private struct SettingsHeader: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.display(.subheadline, .semibold))
            .tracking(2)
            .foregroundStyle(Color.creamMuted)
    }
}

private extension View {
    /// iPhone's grouped rows on the theme's surface.
    @ViewBuilder
    func settingsRow() -> some View {
        #if os(iOS)
        listRowBackground(Color.inkRaised)
        #else
        self
        #endif
    }
}

#if os(iOS)
/// A theme to choose: a swatch of its colors with the marquee R, and its
/// name. The chosen one has the `focus` outline and a check.
private struct ThemeCard: View {
    let theme: AppTheme
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        let p = theme.palette
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom) {
                    Capsule().fill(Color(hex: p.action)).frame(width: 46, height: 16)
                    Spacer(minLength: 0)
                    Image("MarqueeR").resizable().scaledToFit().frame(height: 34)
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(Color(hex: p.surface), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(theme.title)
                    .font(.ui(.subheadline, .medium))
                    .foregroundStyle(Color(hex: p.text))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: p.background), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? Color.focusRing : Color(hex: p.surfaceRaised), lineWidth: selected ? 2.5 : 1)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(hex: p.background), Color.focusRing)
                        .padding(6)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityLabel("\(theme.title) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The app icon, a setting of its own: Mid-Century (the primary icon) or
/// Sunset (the alternate). iOS keeps the choice.
private struct AppIconSection: View {
    /// The alternate icon in use; nil for the primary one.
    @State private var current: String?

    private struct Choice: Identifiable {
        let id: String
        let iconName: String?
        let preview: String
    }

    private let choices = [
        Choice(id: "Mid-Century", iconName: nil, preview: "IconPreviewMidCentury"),
        Choice(id: "Sunset", iconName: "AppIconSunset", preview: "IconPreviewSunset"),
    ]

    var body: some View {
        if UIApplication.shared.supportsAlternateIcons {
            Section {
                HStack(spacing: 20) {
                    ForEach(choices) { choice in
                        let selected = current == choice.iconName
                        Button {
                            set(choice.iconName)
                        } label: {
                            VStack(spacing: 6) {
                                Image(choice.preview)
                                    .resizable()
                                    .frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .padding(4)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                                            .strokeBorder(selected ? Color.focusRing : .clear, lineWidth: 2.5)
                                    }
                                Text(choice.id)
                                    .font(.ui(.footnote))
                                    .foregroundStyle(selected ? Color.cream : Color.creamMuted)
                            }
                        }
                        .buttonStyle(PressableCardStyle())
                        .accessibilityLabel("\(choice.id) app icon")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
            } header: {
                SettingsHeader("App Icon")
            } footer: {
                Text("The app icon is separate from the theme.")
            }
            .onAppear { current = UIApplication.shared.alternateIconName }
        }
    }

    private func set(_ name: String?) {
        guard name != current else { return }
        Task { @MainActor in
            try? await UIApplication.shared.setAlternateIconName(name)
            current = UIApplication.shared.alternateIconName
        }
    }
}
#endif

/// The licenses of what the app is built with, as each asks to travel with
/// the app: the playback engine (LGPL, with the source of the exact
/// version), the libraries inside it, Google Cast on iPhone and iPad, and the
/// brand's fonts. Texts in Support/Shared/Legal and Support/Shared/Fonts;
/// README.md, "App Store" says when to refresh them.
struct Acknowledgements: View {
    private struct Entry: Identifiable {
        let id: String
        let licence: String
        let file: String
    }

    private var entries: [Entry] {
        var list = [
            Entry(id: "AetherEngine", licence: "LGPL 3.0 with an App Store exception", file: "AetherEngine"),
            Entry(id: "FFmpeg and libzvbi", licence: "LGPL 2.1 or later", file: "FFmpeg"),
            Entry(id: "dav1d", licence: "BSD 2-Clause", file: "dav1d"),
            Entry(id: "zimg", licence: "WTFPL", file: "zimg"),
            Entry(id: "libzvbi ure.c", licence: "MIT", file: "libzvbi-ure"),
            Entry(id: "libdovi", licence: "MIT", file: "libdovi"),
            Entry(id: "Anime4K", licence: "MIT", file: "Anime4K"),
        ]
        #if os(iOS)
        list.append(Entry(id: "Google Cast SDK", licence: "Apache 2.0", file: "GoogleCast"))
        #endif
        list += [
            Entry(id: "GNU General Public License", licence: "Version 3, which LGPL 3.0 builds on", file: "GPL-3.0"),
            Entry(id: "Barlow Condensed", licence: "SIL Open Font License 1.1", file: "BarlowCondensed-OFL"),
            Entry(id: "DM Sans", licence: "SIL Open Font License 1.1", file: "DMSans-OFL"),
        ]
        return list
    }

    var body: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    NavigationLink {
                        LegalText(title: entry.id, file: entry.file)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.id).font(.ui(.body))
                            Text(entry.licence).font(.ui(.footnote)).foregroundStyle(Color.creamMuted)
                        }
                    }
                    #if os(iOS)
                    .listRowBackground(Color.inkRaised)
                    #endif
                }
            } footer: {
                Text("Reeltinee is built with this software, used under these licenses.")
            }
        }
        #if os(iOS)
        .scrollContentBackground(.hidden)
        .background(Color.ink)
        #endif
        .navigationTitle("Acknowledgments")
    }
}

/// A bundled .txt, paragraph by paragraph: a license, or the privacy policy
/// (Markdown: its headings, bullets, bold and links are shown as such).
struct LegalText: View {
    let title: String
    let file: String
    var markdown = false

    private enum Block: Hashable {
        case heading(String)
        case paragraph(AttributedString)
    }

    private var blocks: [Block] {
        guard let url = Bundle.main.url(forResource: file, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return [.paragraph(AttributedString("Text missing."))]
        }
        return text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { part -> Block in
                guard markdown else { return .paragraph(AttributedString(part)) }
                if part.hasPrefix("#") {
                    return .heading(part.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces))
                }
                let bullets = part.components(separatedBy: "\n")
                    .map { $0.hasPrefix("- ") ? "• " + String($0.dropFirst(2)) : $0 }
                    .joined(separator: "\n")
                let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                return .paragraph((try? AttributedString(markdown: bullets, options: options)) ?? AttributedString(bullets))
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .heading(let text):
                        Text(text)
                            .font(BrandType.sectionHeader)
                            .padding(.top, 12)
                            .accessibilityAddTraits(.isHeader)
                            #if os(tvOS)
                            .modifier(FocusedParagraph())
                            #endif
                    case .paragraph(let text):
                        Text(text)
                            .font(.ui(.footnote))
                            .foregroundStyle(Color.cream)
                            .tint(Color.focusRing)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            #if os(tvOS)
                            // Focus is how Apple TV scrolls through text; the
                            // focused paragraph shows where it is.
                            .modifier(FocusedParagraph())
                            #endif
                    }
                }
            }
            .padding()
        }
        .background(Color.ink)
        .navigationTitle(title)
    }
}

#if os(tvOS)
/// A paragraph that takes focus to scroll, with a soft panel behind it while focused.
private struct FocusedParagraph: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Color.cream.opacity(focused ? 0.12 : 0),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .focusable()
            .focused($focused)
            .animation(.easeOut(duration: 0.16), value: focused)
    }
}
#endif

#if os(iOS)
/// On a wide iPad window, Settings' rows and footers keep to a readable
/// width (about 720 pt) in the middle instead of running edge to edge.
/// The iPhone's margins are the system's.
private struct ReadableWidth: ViewModifier {
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, width > 800 ? (width - 720) / 2 : nil, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
#endif

#if os(iOS)
/// Settings › Set Up Apple TV: while it's open, this phone announces its
/// server on the local network. An Apple TV on its first screen lists it;
/// choosing it sends this phone the TV's code, and one tap here approves
/// it as this viewer.
struct TVSetupView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = HelperHolder()
    @State private var typed = ""

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    switch holder.helper?.state ?? .starting {
                    case .starting:
                        Label("Getting ready\u{2026}", systemImage: "antenna.radiowaves.left.and.right")
                    case .announcing:
                        Label("Ready", systemImage: "appletv")
                            .font(.brand(.headline))
                        Text("On your Apple TV, open Reeltinee and choose \u{201C}From \(UIDevice.current.name)\u{201D}. Keep this screen open; you\u{2019}ll be asked to approve it here.")
                    case .approved(let device):
                        Label("\(device) is signed in", systemImage: "checkmark.circle.fill")
                            .font(.brand(.headline))
                        Text("It signs in as you. Its session shows on your server\u{2019}s account page, where you can remove it.")
                    case .failed(let message):
                        Label("Couldn\u{2019}t set up the Apple TV", systemImage: "exclamationmark.triangle")
                            .font(.brand(.headline))
                        Text(message)
                    }
                }
                .padding(.vertical, 6)
            } footer: {
                Text("Both need to be on the same Wi-Fi network. On the Apple TV you can also scan its code with this phone\u{2019}s camera, or type the code on your server\u{2019}s /pair page.")
            }
            .settingsRow()
        }
        .scrollContentBackground(.hidden)
        .background(Color.ink)
        .navigationTitle("Set Up Apple TV")
        .onAppear {
            holder.start(client: app.client, server: app.server)
        }
        .onDisappear { holder.helper?.stop() }
        // The code came over the network, where anyone could have sent it: the viewer types its last characters
        // from their own TV's screen, and only a match is approved.
        .alert(holder.helper?.waiting.map { "Sign in \($0.device)?" } ?? "",
               isPresented: Binding(get: { holder.helper?.waiting != nil },
                                    set: { if !$0, holder.helper?.waiting != nil { holder.helper?.answer(approve: false) } }),
               presenting: holder.helper?.waiting) { _ in
            TextField("Last \(TVSetupHelper.confirmLength) characters", text: $typed)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("Sign In") { holder.helper?.answer(approve: true, typed: typed); typed = "" }
            Button("Not Now", role: .cancel) { holder.helper?.answer(approve: false); typed = "" }
        } message: { _ in
            Text("It will sign in as you. Type the last \(TVSetupHelper.confirmLength) characters of the code on your Apple TV\u{2019}s screen.")
        }
    }

    /// Owns the helper for the screen's life, and republishes its changes.
    @MainActor
    final class HelperHolder: ObservableObject {
        @Published private(set) var helper: TVSetupHelper?
        private var watch: AnyCancellable?

        func start(client: ReeltineeClient, server: String) {
            guard helper == nil else { return }
            let helper = TVSetupHelper(client: client, server: server, name: UIDevice.current.name)
            watch = helper.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            self.helper = helper
            helper.start()
        }
    }
}
#endif
