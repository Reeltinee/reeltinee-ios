import SwiftUI
import UIKit
#if os(iOS)
import WebKit
#endif

// A title's trailer, as the web's Trailer button: the source's own
// trailer file plays in ItemPlayer (Reeltinee keeps no watch state for it);
// else the YouTube trailer, never downloaded. On a phone it plays in
// YouTube's privacy-enhanced embed in a sheet; Apple TV has no WebKit, so
// it opens in the YouTube app, and the button is left out without it.

enum TrailerLink {
    private static let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    /// The video ID of a YouTube watch URL, as Reeltinee gives trailers.
    static func youtubeID(_ url: String?) -> String? {
        guard let url, let c = URLComponents(string: url), c.scheme == "https",
              let host = c.host?.lowercased(), host == "youtube.com" || host.hasSuffix(".youtube.com"),
              let id = c.queryItems?.first(where: { $0.name == "v" })?.value,
              id.count == 11,
              id.allSatisfy({ allowed.contains($0) })
        else { return nil }
        return id
    }

    #if os(tvOS)
    /// The YouTube app's link to the video, if the app is installed (the
    /// scheme is declared in LSApplicationQueriesSchemes).
    @MainActor static func appURL(_ id: String) -> URL? {
        guard let url = URL(string: "youtube://watch?v=\(id)"), UIApplication.shared.canOpenURL(url) else { return nil }
        return url
    }
    #endif
}

/// Trailer, beside Favorite and Mark played, styled as they are. Nothing
/// when there is no trailer it can play.
struct TrailerButton: View {
    let title: String
    let youtube: String?
    let local: LocalTrailer?
    let client: ReeltineeClient
    @State private var showEmbed = false
    #if os(tvOS)
    @Environment(\.openURL) private var openURL
    #endif

    var body: some View {
        if let local {
            button {
                ItemPlayer.shared.play(PlayItem(ref: local.ref, kind: "trailer", title: title,
                                                subtitle: local.title ?? "Trailer",
                                                runtimeMs: local.durationSeconds.map { $0 * 1000 }, trailer: true),
                                       client: client)
            }
        } else if let id = TrailerLink.youtubeID(youtube) {
            #if os(iOS)
            button { showEmbed = true }
                .sheet(isPresented: $showEmbed) {
                    TrailerSheet(id: id, title: title)
                }
            #else
            if let url = TrailerLink.appURL(id) {
                button { openURL(url) }
            }
            #endif
        }
    }

    private func button(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: "play.rectangle")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(height: 24)
                Text("Trailer").font(.brand(.caption, .medium))
            }
            .foregroundStyle(Color.white.opacity(0.75))
            #if os(tvOS)
            .frame(minWidth: 76)
            #else
            .frame(maxWidth: .infinity)
            #endif
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle(corner: 12))
    }
}

#if os(iOS)
/// The YouTube trailer in a sheet. It plays only when pressed.
private struct TrailerSheet: View {
    let id: String
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            YouTubeEmbed(id: id)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.ignoresSafeArea())
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .preferredColorScheme(.dark)
    }
}

/// YouTube's privacy-enhanced embed (youtube-nocookie.com). YouTube's
/// player refuses to play without a referrer that names the app, so the
/// page is loaded as https://<bundle id> and its frame sends that origin.
/// Links out of the player open in Safari, not here; nothing is kept
/// between plays.
private struct YouTubeEmbed: UIViewRepresentable {
    let id: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        let origin = URL(string: "https://" + (Bundle.main.bundleIdentifier ?? "io.github.reeltinee.app").lowercased())
        web.loadHTMLString(Self.page(id), baseURL: origin)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)
    }

    static func page(_ id: String) -> String {
        """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000}iframe{position:fixed;inset:0;width:100%;height:100%;border:0}</style>
        </head><body>
        <iframe src="https://www.youtube-nocookie.com/embed/\(id)?rel=0&playsinline=1"
          title="Trailer" allow="encrypted-media; picture-in-picture; fullscreen" allowfullscreen
          referrerpolicy="strict-origin-when-cross-origin"></iframe>
        </body></html>
        """
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// The player's own frame navigates as it likes; a link that would
        /// replace the page goes to Safari instead.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard navigationAction.targetFrame?.isMainFrame == true, navigationAction.navigationType == .linkActivated else {
                return .allow
            }
            if let url = navigationAction.request.url { _ = await UIApplication.shared.open(url) }
            return .cancel
        }

        /// A link that opens a new window (YouTube's title and logo) goes to Safari.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { UIApplication.shared.open(url) }
            return nil
        }
    }
}
#endif
