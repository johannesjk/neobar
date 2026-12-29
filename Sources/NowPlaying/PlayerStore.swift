import CoreGraphics
import Foundation
import Shared

enum PlayState: Sendable { case playing, paused, stopped }

struct PlayerUpdate: Sendable {
    var state: PlayState
    var title: String
    var artist: String
    var duration: Double?
    var elapsed: Double?
    var timestamp: Date
    var rate = 1.0
    var video: VideoState?

    /// Not the player's own ID, because notifications and scripting spell it differently.
    var trackKey: String { "\(title)|\(artist)" }
}

extension PlayerUpdate {
    /// Reads the notification of either player; the keys they share have the same names.
    init?(userInfo: [AnyHashable: Any], now: Date) {
        switch (userInfo["Player State"] as? String)?.lowercased() {
        case "playing": state = .playing
        case "paused": state = .paused
        case "stopped": state = .stopped
        default: return nil
        }
        // Any process can post these notifications, so do not trust their size.
        title = String((userInfo["Name"] as? String ?? "").prefix(300))
        artist = String((userInfo["Artist"] as? String ?? "").prefix(300))
        if title.isEmpty, state != .stopped { return nil }
        let milliseconds = (userInfo["Duration"] ?? userInfo["Total Time"]) as? NSNumber
        duration = milliseconds.map { $0.doubleValue / 1000 }.flatMap { $0 > 0 ? $0 : nil }
        elapsed = (userInfo["Playback Position"] as? NSNumber)?.doubleValue
        timestamp = now
    }
}

/// Keeps the last state of each player and decides which one is shown.
struct PlayerStore {
    struct Entry {
        var info: NowPlayingInfo
        var trackKey: String
        var artwork: CGImage?
        var details: VideoDetails?
        /// Order in which the players last started playing.
        var playOrder: Int
    }

    private var entries: [String: Entry] = [:]
    private var playCounter = 0

    /// A playing player beats a paused one; otherwise the last one started wins.
    var current: Entry? {
        entries.values.max {
            ($0.info.isPlaying ? 1 : 0, $0.playOrder) < ($1.info.isPlaying ? 1 : 0, $1.playOrder)
        }
    }

    mutating func apply(_ update: PlayerUpdate, from bundleID: String) {
        guard update.state != .stopped else {
            entries[bundleID] = nil
            return
        }
        let old = entries[bundleID]
        let playing = update.state == .playing
        let sameTrack = old?.trackKey == update.trackKey
        var order = old?.playOrder ?? 0
        if playing, old?.info.isPlaying != true {
            playCounter += 1
            order = playCounter
        }
        var elapsed = update.elapsed
        if elapsed == nil, let old {
            if !sameTrack {
                // The track changed while we were watching, so it has just begun.
                elapsed = 0
            } else if let position = old.info.position(at: update.timestamp) {
                // A repeated track announces itself again when it starts over.
                let finished = old.info.isPlaying && playing
                    && (old.info.duration.map { position >= $0 - 0.5 } ?? false)
                elapsed = finished ? 0 : position
            }
        }
        entries[bundleID] = Entry(
            info: NowPlayingInfo(title: update.title, artist: update.artist, isPlaying: playing,
                                 bundleID: bundleID, duration: update.duration,
                                 elapsed: elapsed, timestamp: update.timestamp,
                                 rate: update.rate, video: update.video),
            trackKey: update.trackKey,
            artwork: sameTrack ? old?.artwork : nil,
            details: sameTrack ? old?.details : nil,
            playOrder: order)
    }

    mutating func setElapsed(_ elapsed: Double?, at date: Date, for bundleID: String) {
        guard let elapsed, elapsed.isFinite, elapsed >= 0 else { return }
        entries[bundleID]?.info.elapsed = elapsed
        entries[bundleID]?.info.timestamp = date
    }

    /// False if the player has moved on to another track.
    mutating func setArtwork(_ artwork: CGImage, for bundleID: String, trackKey: String) -> Bool {
        guard entries[bundleID]?.trackKey == trackKey else { return false }
        entries[bundleID]?.artwork = artwork
        return true
    }

    mutating func setDetails(_ details: VideoDetails, for bundleID: String, trackKey: String) {
        if entries[bundleID]?.trackKey == trackKey { entries[bundleID]?.details = details }
    }

    mutating func remove(_ bundleID: String) { entries[bundleID] = nil }
}

extension NowPlayingInfo {
    /// True if `new` says nothing the display could not extrapolate from `old`.
    static func isContinuation(_ new: NowPlayingInfo?, of old: NowPlayingInfo?) -> Bool {
        guard let new, let old else { return new == nil && old == nil }
        guard new.title == old.title, new.artist == old.artist, new.bundleID == old.bundleID,
              new.isPlaying == old.isPlaying, new.duration == old.duration,
              new.rate == old.rate, new.video == old.video else { return false }
        switch (new.elapsed, old.position(at: new.timestamp)) {
        case (nil, nil): return true
        case let (a?, b?): return abs(a - b) < 0.75
        default: return false
        }
    }
}
