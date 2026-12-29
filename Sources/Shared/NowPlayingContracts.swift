import AppKit

/// What a video has beyond a song.
public struct VideoState: Equatable, Sendable {
    public var isFullscreen: Bool
    /// nil when the video has no subtitles.
    public var captions: Bool?
    public var isLive: Bool
    public init(isFullscreen: Bool = false, captions: Bool? = nil, isLive: Bool = false) {
        self.isFullscreen = isFullscreen; self.captions = captions; self.isLive = isLive
    }
}

/// Belongs to a video as a whole and may arrive a little later.
public struct VideoDetails: Equatable, Sendable {
    public struct Chapter: Equatable, Sendable {
        /// Seconds.
        public var start: Double
        public var title: String
        public init(start: Double, title: String) { self.start = start; self.title = title }
    }
    /// In order, the first one starts at 0; empty without chapters.
    public var chapters: [Chapter]
    /// How often each part is watched, 0 to 1, evenly over the whole length; empty when unknown.
    public var heat: [Double]
    public init(chapters: [Chapter] = [], heat: [Double] = []) { self.chapters = chapters; self.heat = heat }
}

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
    /// Seconds of the song per second.
    public var rate = 1.0
    /// nil for music.
    public var video: VideoState?
    public init(title: String, artist: String, isPlaying: Bool, bundleID: String,
                duration: Double?, elapsed: Double?, timestamp: Date, rate: Double = 1, video: VideoState? = nil) {
        self.title = title; self.artist = artist; self.isPlaying = isPlaying
        self.bundleID = bundleID
        // Live streams report an endless length, some players not a number at all.
        self.duration = duration.flatMap { $0 > 0 && $0 < 1_000_000 ? $0 : nil }
        self.elapsed = elapsed.flatMap { $0.isFinite ? min(max(0, $0), 1_000_000) : nil }
        self.timestamp = timestamp
        self.rate = rate.isFinite ? min(max(rate, 0.1), 16) : 1
        self.video = video
    }

    public func position(at date: Date) -> Double? {
        guard let elapsed else { return nil }
        let position = isPlaying ? elapsed + max(0, date.timeIntervalSince(timestamp)) * rate : elapsed
        return duration.map { min(position, $0) } ?? position
    }
}

@MainActor public protocol NowPlayingProviding: AnyObject {
    /// nil when no supported music app is playing or paused. Browsers are never reported, except YouTube and YouTube Music through our own extension.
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
