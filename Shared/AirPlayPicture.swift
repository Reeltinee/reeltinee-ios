import Foundation

/// What a player does when an AirPlay receiver would get the sound without
/// the picture.
///
/// AetherEngine 7.68 says when that happens: `airPlayPictureStaysLocal` is
/// true while a wireless AirPlay receiver holds the sound and the engine's
/// software path draws the picture into a layer only this screen shows
/// (broadcast MPEG-2, deinterlaced H.264, VP9, AV1 without a hardware
/// decoder). Interlaced H.264 the engine moves by itself, because the app
/// tells it the receiver shows video (`setAirPlayReceiverShowsVideo`,
/// AE#1070); `airPlayPictureCanMoveToReceiver` is true while it will. For
/// anything else the player asks the server for a stream AVPlayer plays,
/// which hands the receiver the picture: a live channel's own HLS instead of
/// the raw ingest, a film or episode converted.
enum AirPlayPicture: Equatable {
    /// Nothing to do: the picture follows the sound, or the receiver is a
    /// Cast device, which plays a ticket of its own.
    case fine
    /// The engine reloads onto the route a receiver picks up by itself.
    case engineMoves
    /// Ask for a stream AVPlayer plays, from where the play is.
    case switchStream
    /// The play is on such a stream already and the picture still stays
    /// here: say so rather than ask again.
    case staysHere

    /// - Parameters:
    ///   - staysLocal: the engine's `airPlayPictureStaysLocal`.
    ///   - canMove: the engine's `airPlayPictureCanMoveToReceiver`.
    ///   - casting: the play is on a Cast receiver, not the engine.
    ///   - switchable: the play has a stream left to switch to.
    static func decide(staysLocal: Bool, canMove: Bool, casting: Bool, switchable: Bool) -> AirPlayPicture {
        guard staysLocal, !casting else { return .fine }
        if canMove { return .engineMoves }
        return switchable ? .switchStream : .staysHere
    }
}

/// The live player's memory of a switch: once a channel had to leave the raw
/// ingest for AirPlay, the channels after it ask for the server's stream
/// while AirPlay still holds the sound, so a zap starts once rather than
/// twice. AirPlay letting go ends it; the channel playing then keeps its
/// stream until the next tune.
struct AirPlayLiveStream: Equatable {
    private(set) var serverStream = false

    /// The ticket's raw ingest is wanted: live, and no switch for AirPlay.
    func wantsRaw(catchup: Bool) -> Bool { !catchup && !serverStream }

    mutating func switched() { serverStream = true }

    mutating func routeChanged(airPlay: Bool) {
        if !airPlay { serverStream = false }
    }
}
