import AppKit

public struct NowPlayingInfo: Equatable, Sendable {
    public var title: String
    public var artist: String
    public var isPlaying: Bool
    public var bundleID: String
    /// Seconds; nil when the player does not report it.
    public var duration: Double?
    /// Position at `timestamp`; extrapolate instead of polling.
    public var elapsed: Double?
    public var timestamp: Date
    public init(title: String, artist: String, isPlaying: Bool, bundleID: String,
                duration: Double?, elapsed: Double?, timestamp: Date) {
        self.title = title; self.artist = artist; self.isPlaying = isPlaying
        self.bundleID = bundleID
        // Live streams report an endless length, some players not a number at all.
        self.duration = duration.flatMap { $0 > 0 && $0 < 1_000_000 ? $0 : nil }
        self.elapsed = elapsed.flatMap { $0.isFinite ? min(max(0, $0), 1_000_000) : nil }
        self.timestamp = timestamp
    }
}

@MainActor public protocol NowPlayingProviding: AnyObject {
    /// nil when no supported music app is playing or paused. Browsers are never reported, except YouTube Music through its own extension.
    var onChange: ((NowPlayingInfo?) -> Void)? { get set }
    /// Artwork for the current track, delivered separately because it can arrive later.
    var onArtwork: ((NSImage?) -> Void)? { get set }
    func start()
    func stop()
    func togglePlayPause()
    func next()
    func previous()
    /// Jumps to a place in the current song, in seconds.
    func seek(to position: Double)
}

@MainActor public protocol NowPlayingPresenting: AnyObject {
    var onPlayPause: (() -> Void)? { get set }
    var onNext: (() -> Void)? { get set }
    var onPrevious: (() -> Void)? { get set }
    var onSeek: ((Double) -> Void)? { get set }
    /// nil removes the display.
    func showNowPlaying(_ info: NowPlayingInfo?)
    func setArtwork(_ image: NSImage?)
}
