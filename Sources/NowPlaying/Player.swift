import AppKit

struct AECommand: Sendable {
    let eventClass: String
    let eventID: String
}

/// A player that posts notifications and can be scripted. Browsers do not belong here.
struct Player: Sendable {
    let bundleID: String
    let notificationName: Notification.Name
    /// Whether the notification includes the playback position.
    let notifiesPosition: Bool
    /// What one unit of the scripted track duration is worth in seconds.
    let scriptedDurationUnit: Double
    /// Whether tracks have artwork that can be read locally.
    let hasLocalArtwork: Bool
    let playPause: AECommand
    let next: AECommand
    let previous: AECommand

    // Apple Podcasts is missing on purpose: it has no scripting dictionary, and no
    // notification of this kind is known for it.
    static let supported = [spotify, music]

    static let spotify = Player(
        bundleID: "com.spotify.client",
        notificationName: Notification.Name("com.spotify.client.PlaybackStateChanged"),
        notifiesPosition: true,
        scriptedDurationUnit: 0.001, // The dictionary says seconds; Spotify returns milliseconds.
        hasLocalArtwork: false,      // Only a web address, which this app does not fetch.
        playPause: AECommand(eventClass: "spfy", eventID: "PlPs"),
        next: AECommand(eventClass: "spfy", eventID: "Next"),
        previous: AECommand(eventClass: "spfy", eventID: "Prev"))

    static let music = Player(
        bundleID: "com.apple.Music",
        notificationName: Notification.Name("com.apple.Music.playerInfo"),
        notifiesPosition: false,
        scriptedDurationUnit: 1,
        hasLocalArtwork: true,
        playPause: AECommand(eventClass: "hook", eventID: "PlPs"),
        next: AECommand(eventClass: "hook", eventID: "Next"),
        // "back track": restarts the song first, like the usual previous button.
        previous: AECommand(eventClass: "hook", eventID: "Back"))

    var runningPID: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { !$0.isTerminated }?.processIdentifier
    }
}
