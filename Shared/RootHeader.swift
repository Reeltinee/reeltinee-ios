import SwiftUI

/// The one header every root tab shares, as the web's
/// shell bar: the wordmark, then on iPhone and iPad search and the account
/// button, which opens Settings. Apple TV shows the wordmark alone: its tab
/// bar runs along the top beside it, Settings included.
struct RootHeader: View {
    /// The screen's height above its safe area (the status bar), when the
    /// header sits over art that runs up under it.
    var topInset: CGFloat = 0
    /// Extra room at the sides: a phone on its side keeps clear of the notch.
    var side: CGFloat = 0
    /// On a phone on its side a hero's text reaches up here: the wordmark gives way.
    var wordmark = true

    var body: some View {
        #if os(iOS)
        HStack(spacing: 4) {
            if wordmark { Wordmark() }
            Spacer()
            SearchButton()
            AccountButton()
        }
        .padding(.horizontal, LibraryMetrics.gutter + side)
        // The 44 pt targets keep their circles where the 40 pt ones were.
        .padding(.top, topInset + 4)
        #else
        HStack {
            Wordmark()
            Spacer()
        }
        .padding(.horizontal, LibraryMetrics.gutter + side)
        .padding(.top, 40)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        #endif
    }
}

#if os(iOS)
/// The account button at the header's end: a 40 pt glass circle with the
/// person symbol, a 44 pt target. It opens Settings over the tab, as the
/// web's avatar opens its settings.
struct AccountButton: View {
    @EnvironmentObject private var app: AppModel
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.cream)
                .frame(width: 40, height: 40)
                .glassBackground(in: Circle())
                .frame(width: LibraryMetrics.minTarget, height: LibraryMetrics.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableCardStyle())
        .accessibilityLabel("Settings")
        .accessibilityIdentifier("Settings")
        .sheet(isPresented: $shown) {
            SettingsView()
                .environmentObject(app)
        }
    }
}
#endif
