#if os(iOS)
import SwiftUI

/// One channel in Live TV's list on a phone (compact width, as the web's phone list): its logo tile, the
/// number and name, what's on with an airtime bar and when it ends, and
/// what's next. A tap watches live; the chevron, or a long press, opens the
/// channel's day in the guide.
struct PhoneChannelRow: View {
    let row: GuideRow
    let now: Date
    let favorite: Bool
    let client: ReeltineeClient
    var onPlay: () -> Void
    var onDay: () -> Void
    var onFavorite: () -> Void

    private var name: String {
        [row.channel.numberText, row.channel.title].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        let airing = row.nowNext(at: now)
        let on = airing.now
        let next = airing.next
        HStack(spacing: 4) {
            HStack(spacing: 12) {
                tile
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        if favorite { Text("★").foregroundStyle(Color.highlight) }
                        Text(name)
                    }
                    .font(.brand(.caption))
                    .foregroundStyle(Color.creamMuted)
                    Text(on?.title ?? "No information")
                        .font(.brand(.body, .bold))
                        .foregroundStyle(Color.cream)
                    if let on {
                        HStack(spacing: 8) {
                            ProgressView(value: Self.share(on, now))
                                .tint(Color.highlight)
                                .accessibilityHidden(true)
                            Text("ends " + Self.time(on.stop))
                                .font(.brand(.caption))
                                .monospacedDigit()
                                .foregroundStyle(Color.creamMuted)
                                .fixedSize()
                        }
                        .padding(.top, 2)
                    }
                    if let next {
                        Text("Next \(Self.time(next.start)) · \(next.title)")
                            .font(.brand(.caption))
                            .foregroundStyle(Color.creamMuted)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            // A tap watches live; a long press (half a second, as the web's)
            // opens the day guide, as the chevron does, and isn't a tap.
            .onTapGesture(perform: onPlay)
            .onLongPressGesture(minimumDuration: 0.5, perform: onDay)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(on, next))
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Watches live")
            .accessibilityAction(named: "Today's Guide", onDay)
            .accessibilityAction(named: favorite ? "Remove from Favorites" : "Add to Favorites", onFavorite)
            .accessibilityIdentifier("channel-row")
            Button(action: onDay) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.creamMuted)
                    .frame(width: LibraryMetrics.minTarget, height: LibraryMetrics.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(name): today's guide")
            .accessibilityIdentifier("channel-day")
        }
        .padding(.leading, LibraryMetrics.gutter)
        .padding(.trailing, LibraryMetrics.gutter - 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.cream.opacity(0.06)).frame(height: 1)
                .padding(.leading, LibraryMetrics.gutter)
        }
    }

    /// The logo on the channel's own tint, or its number when it has none.
    private var tile: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.tint(for: row.channel.title))
            .frame(width: 64, height: 64)
            .overlay {
                if row.channel.image != nil {
                    ChannelImage(path: row.channel.image, client: client)
                        .padding(8)
                } else {
                    Text(row.channel.numberText ?? String(row.channel.title.prefix(4)))
                        .font(.brand(.footnote, .bold))
                        .foregroundStyle(Color.cream.opacity(0.8))
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                }
            }
            .accessibilityHidden(true)
    }

    private func spoken(_ on: Programme?, _ next: Programme?) -> String {
        var parts = [name]
        if favorite { parts.append("Favorite") }
        if let on {
            parts.append(on.title)
            parts.append("ends " + Self.time(on.stop))
        } else {
            parts.append("No information")
        }
        if let next { parts.append("Next \(Self.time(next.start)), \(next.title)") }
        return parts.joined(separator: ", ")
    }

    /// How much of the program has aired, 0 to 1.
    static func share(_ p: Programme, _ now: Date) -> Double {
        let length = p.stop.timeIntervalSince(p.start)
        guard length > 0 else { return 0 }
        return min(max(now.timeIntervalSince(p.start) / length, 0), 1)
    }

    static func time(_ t: Date) -> String {
        t.formatted(date: .omitted, time: .shortened)
    }
}
#endif
