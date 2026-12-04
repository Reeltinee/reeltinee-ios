import Foundation

/// The JSON Reeltinee's server speaks (server/internal/api, server/internal/auth).
/// Only the fields the app uses; the server adds fields freely.

struct APIErrorBody: Decodable {
    struct Detail: Decodable {
        let code: String
        let message: String
    }
    let error: Detail
}

struct PairStart: Decodable {
    let code: String
    let deviceSecret: String
    let expiresIn: Int
    let interval: Int
}

/// /auth/pair/poll answers {"status":"pending"} until someone approves, then
/// the tokens with status "approved".
/// POST /api/v1/auth/pair/lookup: the TV waiting with a code.
struct PairDevice: Decodable {
    let deviceName: String
    let deviceKind: String
}

struct PairPoll: Decodable {
    let status: String?
    let interval: Int?
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Int?
    let user: Me?
}

struct Tokens: Decodable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int
    let user: Me?
}

struct Me: Codable, Hashable {
    let id: String
    let username: String
    let displayName: String?

    var shownName: String { displayName.flatMap { $0.isEmpty ? nil : $0 } ?? username }
}

struct Programme: Decodable, Hashable {
    let start: Date
    let stop: Date
    let title: String
    let subtitle: String?
    var description: String?
    var catchup: Bool?
    /// The caller's recording of this airing (servers with a DVR).
    var recording: ProgrammeRecording?
    /// Its poster or the guide's own picture, an image path like a channel's
    /// `image`; nil when the server has none (show the channel's logo).
    var image: String?
    /// Its wide art, an image path, when the server has one.
    var backdrop: String?

    /// Over, and in the channel's archive: it plays from its start.
    func replayable(at now: Date) -> Bool { catchup == true && stop <= now }
}

struct Channel: Decodable, Identifiable, Hashable {
    let ref: String
    let kind: String
    let title: String
    let number: Double?
    let image: String?
    let now: Programme?

    var id: String { ref }

    var numberText: String? { Format.number(number) }

    /// The same channel with what's on now, for the player's title.
    func airing(_ programme: Programme?) -> Channel {
        Channel(ref: ref, kind: kind, title: title, number: number, image: image, now: programme)
    }
}

/// GET /api/v1/guide: a page of channels, each with its programs in the
/// window by start. `incomplete` means a source's guide is still loading.
struct GuidePage: Decodable {
    let from: Date
    let to: Date
    let channels: [GuideRow]
    let next: String?
    let incomplete: Bool?
}

struct GuideRow: Decodable, Identifiable, Hashable {
    let channel: Channel
    let programmes: [Programme]
    /// The caller may record this channel's programs (absent when not).
    var recordable: Bool?

    var id: String { channel.ref }
}

/// GET /api/v1/categories?kind=channel. The id is opaque: it goes back as ?category=.
struct Category: Decodable, Identifiable, Hashable {
    struct Source: Decodable, Hashable {
        let id: String
        let name: String
    }
    let id: String
    let name: String
    let source: Source
}

struct CategoryList: Decodable {
    let categories: [Category]
}

/// GET /api/v1/home; the app reads only the "favorites" row (the newest 20).
struct Home: Decodable {
    struct Row: Decodable {
        let id: String
        let items: [Channel]
    }
    let rows: [Row]
}

/// GET /api/v1/channels/{ref}/now: the channel, and its program on now
/// and the next one (either may be absent). `incomplete` means the
/// channel's guide is still loading.
struct NowNext: Decodable {
    let channel: Channel
    var now: Programme?
    var next: Programme?
    var incomplete: Bool?
    /// The caller may record this channel's programs (servers with a DVR).
    var recordable: Bool?
}

/// GET /api/v1/me/preferences, the guide's part of it.
struct Preferences: Decodable {
    var favoritesFirst: Bool?
    var hiddenChannels: [String]?
    var guideCategory: String?
    /// The playback languages (Settings → Playback on the web): Reeltinee
    /// Preferred's audio language (ISO 639), whether subtitles are on
    /// ("on" or "off") and their language.
    var audioLanguage: String?
    var subtitles: String?
    var subtitleLanguage: String?
}

struct PlayRequest: Encodable {
    let item: String
    // Reeltinee decides from a browser profile; Safari's is the closest to what
    // AVFoundation plays, and the raw ingest is what the engine decodes.
    var profile = "safari"
    var raw = true
    var startMs: Int64?
    var catchup: CatchupRequest?
    /// A trailer file: Reeltinee keeps no watch state for it (left out when nil).
    var trailer: Bool?
    /// A Cast receiver's ticket for a film or episode carries these as
    /// ItemPlayRequest does (Library.swift); left out when nil.
    var startDurationMs: Int64?
    var version: String?
    var versionAuto: Bool?
    var streamedFallback: Bool?
    var owned: Bool?
}

/// A past program to play from the channel's archive, its times exactly
/// as the guide gave them (RFC 3339).
struct CatchupRequest: Encodable {
    let start: String
    let stop: String

    init(_ p: Programme) {
        start = p.start.formatted(.iso8601)
        stop = p.stop.formatted(.iso8601)
    }
}

struct Ticket: Decodable {
    let id: String
    let method: String
    let url: String
    let live: Bool
    let rawUrl: String?
    /// For a catch-up ticket: the player's time 0 is this far into the program.
    var startOffsetMs: Int64?
    var durationMs: Int64?
    /// The item position the ticket starts at: the request's start_ms, or
    /// that scaled to this copy's length (start_duration_ms).
    /// Absent for a channel, a start at 0, and from an older server.
    var startMs: Int64?
    /// Intros, recaps, previews and credits, in item ms (the server's
    /// media segments).
    var segments: [Segment]?
    /// A film's or episode's versions when it has more than one, or when
    /// a streaming source has copies of it: the owned versions first, then
    /// the streamed copies. The selected one is playing.
    var versions: [MediaVersion]?
    /// This ticket plays a streamed copy, not the owned file: one the
    /// request named, or the first streamed copy when every owned version
    /// failed on the server.
    var streamed: Bool?
    /// The server chose this streamed copy itself, rather than convert the
    /// owned one (its prefer_streamed setting): no fallback. A player that
    /// can't play it asks again with `owned` (absent: false).
    var streamedPreferred: Bool?
    /// The picture sizes below the source's the player may offer besides
    /// Auto, tallest first (1080p, 720p, 480p), each converted on the
    /// server; a play asks for one with `max_height`. Absent from an older
    /// server, or when there is none.
    var qualities: [Quality]?
    /// A live ticket's rewind window, REELTINEE_LIVE_WINDOW in seconds (180
    /// unless set). Absent for passthrough, catch-up and films, and from
    /// older servers.
    var liveWindowSeconds: Double?
}

/// A picture size a ticket offers (Ticket.qualities).
struct Quality: Decodable, Equatable, Identifiable {
    let height: Int
    let label: String

    var id: Int { height }
}

/// One of an item's versions (Ticket.versions). The ID is opaque: it goes
/// back as the play request's `version`; a streamed copy is told by
/// `streamed`, never by its ID. An ID kept from an earlier ticket may
/// open under a new one: the ticket's selected version says
/// which.
struct MediaVersion: Decodable, Identifiable, Equatable {
    let id: String
    let label: String
    var selected: Bool?
    /// A streaming source's copy of the owned item; its label begins
    /// "Streamed".
    var streamed: Bool?
}

struct Segment: Decodable, Equatable {
    /// "intro", "recap", "preview" or "credits".
    let type: String
    let startMs: Int64
    let endMs: Int64

    /// The skip button's words.
    var skipLabel: String {
        switch type {
        case "intro": "Skip Intro"
        case "recap": "Skip Recap"
        case "preview": "Skip Preview"
        default: "Skip"
        }
    }
}

/// POST /playback/{id}/seek: the player's time 0 is now `offsetMs` into
/// the program, and `restarted` means the playlist must be loaded again.
struct SeekResult: Decodable {
    let offsetMs: Int64
    let restarted: Bool
}

struct SeekRequest: Encodable {
    let positionMs: Int64
}

struct PositionRequest: Encodable {
    let positionMs: Int64
    let paused: Bool
}

// MARK: - DVR

/// A guide program's recording: state "scheduled", "recording",
/// "completed", "stopped", "interrupted", or "series" for an airing a
/// series rule will record (that one has no id yet).
struct ProgrammeRecording: Decodable, Hashable {
    var id: String?
    let state: String
    var series: String?

    /// What the guide says about it.
    var label: String {
        switch state {
        case "scheduled": "Recording scheduled"
        case "recording": "Recording now"
        case "completed": "Recorded"
        case "stopped": "Recorded (stopped early)"
        case "interrupted": "Recorded (interrupted)"
        case "series": "Series recording"
        default: "Recording"
        }
    }
}

/// GET /api/v1/dvr: the DVR as it concerns the caller. Record shows only
/// when canRecord; the series choices only when series. Older servers
/// have no such endpoint, and then nothing records.
struct DVRInfo: Decodable {
    var enabled: Bool?
    var canRecord: Bool?
    var series: Bool?
    var retentionDays: Int?
}

/// GET /api/v1/recordings (and /recordings/{id}): a recording the caller
/// sees. A finished one has `item`, which plays like a film.
struct Recording: Decodable, Identifiable {
    let id: String
    var item: String?
    var channel: String?
    var channelName: String?
    var title: String?
    var subtitle: String?
    var programmeStart: Date?
    /// "scheduled", "recording", "completed", "stopped", "interrupted" or "failed".
    var state: String?
    var canDelete: Bool?
    var series: String?
    /// When retention deletes it; nil while it keeps it.
    var expiresAt: Date?
    var positionMs: Int64?
    var durationMs: Int64?
}

struct RecordingList: Decodable {
    var recordings: [Recording]?
}

/// A series rule (GET /api/v1/recording-series).
struct RecordingSeries: Decodable, Identifiable {
    let id: String
    var title: String?
    var newOnly: Bool?
    var canDelete: Bool?
}

struct RecordingSeriesList: Decodable {
    var series: [RecordingSeries]?
}

/// POST /api/v1/recordings: the program by its channel and its start,
/// exactly as the guide gave it; with `series` ("all" or "new") every
/// airing of it on the channel instead.
struct ScheduleRequest: Encodable {
    let channel: String
    let start: String
    var series: String?
}

struct ScheduleResult: Decodable {
    var recording: Recording?
    var series: RecordingSeries?
    /// "overlap": other recordings on the source at the same time.
    var warnings: [DVRWarning]?
}

struct DVRWarning: Decodable {
    let code: String
    let message: String
}

extension Notification.Name {
    /// A recording was deleted: the library's Recordings row reloads.
    static let reeltineeRecordingsChanged = Notification.Name("reeltinee.recordingsChanged")
}
