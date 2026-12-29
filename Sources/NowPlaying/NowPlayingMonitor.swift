import AppKit
import Shared

/// Reports the song playing in Spotify, Apple Music or YouTube Music, or the video on YouTube.
///
/// For Spotify and Music, track and play state come from the distributed notifications both players post,
/// which needs no permission. Everything that needs the Automation permission lives in
/// `PlayerScripting` and fails silently until the user has granted it.
/// YouTube and YouTube Music come from NeoBar's Chrome extension; see `YouTubeMusicLink`.
@MainActor public final class NowPlayingMonitor: NowPlayingProviding {
    public var onChange: ((NowPlayingInfo?) -> Void)?
    public var onArtwork: ((NSImage?) -> Void)?
    /// Chapters and the like of the current video; nil without any.
    public var onVideoDetails: ((VideoDetails?) -> Void)?
    /// The answer to `preview(at:)`: a picture and its place in the video.
    public var onPreview: ((CGImage, Double) -> Void)?
    /// A control was used without the Automation permission. Nothing was sent and no
    /// prompt was shown; the app can offer a button that calls `requestAutomationAccess`.
    public var onAutomationNeeded: ((AutomationStatus) -> Void)?

    private let players: [Player]
    private let youTubeMusic: YouTubeMusicLink
    private var store = PlayerStore()
    private var relay: NotificationRelay?
    private var lastEmitted: NowPlayingInfo?
    private var lastArtworkKey: String?
    private var lastDetails: VideoDetails?
    /// Under which name the browser's player is stored now: only one of its pages counts at a time.
    private var webID = YouTubeMusicLink.bundleID
    /// Counts what arrived per player, so late script replies can be recognised as stale.
    private var revisions: [String: Int] = [:]

    public convenience init() { self.init(players: Player.supported, youTubeMusic: YouTubeMusicLink()) }

    init(players: [Player], youTubeMusic: YouTubeMusicLink) {
        self.players = players
        self.youTubeMusic = youTubeMusic
        youTubeMusic.onUpdate = { [weak self] in self?.receivedYouTubeMusic($0) }
        youTubeMusic.onArtwork = { [weak self] image, trackKey in
            guard let self else { return }
            self.deliver(image, for: self.webID, trackKey: trackKey)
        }
        youTubeMusic.onDetails = { [weak self] details, trackKey in
            guard let self else { return }
            self.store.setDetails(details, for: self.webID, trackKey: trackKey)
            self.publish()
        }
        youTubeMusic.onPreview = { [weak self] image, position in
            guard let self, self.store.current?.info.video != nil else { return }
            self.onPreview?(image, position)
        }
    }

    public func start() {
        guard relay == nil else { return }
        let relay = NotificationRelay()
        relay.onPlayerNotification = { [weak self] in self?.received($0) }
        relay.onTermination = { [weak self] in self?.terminated($0) }
        relay.activate(names: players.map(\.notificationName))
        self.relay = relay
        youTubeMusic.start()
        fetchInitialState()
    }

    public func stop() {
        guard relay != nil else { return }
        relay?.invalidate()
        relay = nil
        youTubeMusic.stop()
        for player in players { revisions[player.bundleID, default: 0] += 1 }
        store = PlayerStore()
        publish()
    }

    public func togglePlayPause() { control(\.playPause, .playPause) }
    public func next() { control(\.next, .next) }
    public func previous() { control(\.previous, .previous) }

    /// Only for a video.
    public func toggleCaptions() { if isVideo { youTubeMusic.send(.captions) } }
    public func setRate(_ rate: Double) { if isVideo { youTubeMusic.setRate(rate) } }
    public func preview(at position: Double) { if isVideo { youTubeMusic.preview(at: position) } }
    private var isVideo: Bool { relay != nil && store.current?.info.video != nil }

    public func seek(to position: Double) {
        guard relay != nil, position.isFinite, position >= 0, let id = store.current?.info.bundleID else { return }
        if id == webID {
            youTubeMusic.seek(to: position)
        } else if let player = players.first(where: { $0.bundleID == id }), let pid = player.runningPID {
            PlayerScripting.seek(to: position, pid: pid) { [weak self] status in
                guard let self else { return }
                if status == .granted { self.refresh(player, pid: pid, initial: false) } else { self.onAutomationNeeded?(status) }
            }
        }
        // The display has jumped ahead already. If the player did not follow, this puts it right.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.relay != nil, let info = self.store.current?.info else { return }
            self.onChange?(info)
        }
    }

    /// Shows the system's Automation prompt if the user has not decided yet.
    /// Call this only from a user click. macOS asks once per player, and the player must
    /// be running; the displayed player is asked for, otherwise the first running one.
    public func requestAutomationAccess(completion: ((AutomationStatus) -> Void)? = nil) {
        checkAutomation(prompt: true) { [weak self] status in
            if status == .granted { self?.fetchInitialState() }
            completion?(status)
        }
    }

    /// Current permission state. Never prompts.
    public func automationStatus(completion: @escaping (AutomationStatus) -> Void) {
        checkAutomation(prompt: false, completion: completion)
    }

    // MARK: - Incoming events

    private func received(_ note: Notification) {
        guard let player = players.first(where: { $0.notificationName == note.name }),
              let pid = player.runningPID,
              let update = PlayerUpdate(userInfo: note.userInfo ?? [:], now: Date()) else { return }
        revisions[player.bundleID, default: 0] += 1
        store.apply(update, from: player.bundleID)
        publish()
        // Music's notification carries neither position nor artwork.
        if !player.notifiesPosition, update.state != .stopped {
            refresh(player, pid: pid, initial: false)
        }
    }

    private func receivedYouTubeMusic(_ update: PlayerUpdate?) {
        let id = update.map { $0.video == nil ? YouTubeMusicLink.bundleID : YouTubeMusicLink.videoID } ?? webID
        if id != webID { store.remove(webID) }
        webID = id
        if let update { store.apply(update, from: id) } else { store.remove(id) }
        publish()
    }

    private func terminated(_ bundleID: String) {
        guard players.contains(where: { $0.bundleID == bundleID }) else { return }
        revisions[bundleID, default: 0] += 1
        store.remove(bundleID)
        publish()
    }

    private func publish() {
        let current = store.current
        if !NowPlayingInfo.isContinuation(current?.info, of: lastEmitted) {
            lastEmitted = current?.info
            onChange?(current?.info)
        }
        if current?.details != lastDetails {
            lastDetails = current?.details
            onVideoDetails?(lastDetails)
        }
        let key = current.map { "\($0.info.bundleID)|\($0.trackKey)" }
        if key != lastArtworkKey {
            lastArtworkKey = key
            onArtwork?(current?.artwork.map(Self.image))
        }
    }

    private func deliver(_ artwork: CGImage, for bundleID: String, trackKey: String) {
        guard store.setArtwork(artwork, for: bundleID, trackKey: trackKey),
              store.current?.info.bundleID == bundleID else { return }
        onArtwork?(Self.image(artwork))
    }

    private static func image(_ cg: CGImage) -> NSImage {
        NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    // MARK: - Optional details through Automation

    private func fetchInitialState() {
        for player in players {
            if let pid = player.runningPID { refresh(player, pid: pid, initial: true) }
        }
    }

    private func refresh(_ player: Player, pid: pid_t, initial: Bool) {
        let id = player.bundleID
        let revision = revisions[id, default: 0]
        PlayerScripting.snapshot(player, pid: pid) { [weak self] snapshot in
            guard let self, self.relay != nil, let snapshot,
                  self.revisions[id, default: 0] == revision else { return }
            if initial {
                self.store.apply(snapshot.update, from: id)
            } else {
                self.store.setElapsed(snapshot.update.elapsed, at: snapshot.update.timestamp, for: id)
            }
            self.publish()
            if let artwork = snapshot.artwork {
                self.deliver(artwork, for: id, trackKey: snapshot.update.trackKey)
            }
        }
    }

    private func control(_ command: KeyPath<Player, AECommand>, _ webCommand: YouTubeMusicLink.Command) {
        guard relay != nil, let id = store.current?.info.bundleID else { return }
        if id == webID {
            youTubeMusic.send(webCommand)
            return
        }
        guard let player = players.first(where: { $0.bundleID == id }),
              let pid = player.runningPID else { return }
        PlayerScripting.send(player[keyPath: command], pid: pid) { [weak self] status in
            if status != .granted { self?.onAutomationNeeded?(status) }
        }
    }

    private func checkAutomation(prompt: Bool, completion: @escaping (AutomationStatus) -> Void) {
        let shown = players.first { $0.bundleID == store.current?.info.bundleID }
        guard let pid = shown?.runningPID ?? players.lazy.compactMap(\.runningPID).first else {
            completion(.playerNotRunning)
            return
        }
        PlayerScripting.permission(pid: pid, prompt: prompt, completion: completion)
    }
}

/// Selector-based because only that API offers `.deliverImmediately`; without it macOS
/// holds distributed notifications back while the app is in the background, i.e. always.
@MainActor private final class NotificationRelay: NSObject {
    var onPlayerNotification: ((Notification) -> Void)?
    var onTermination: ((String) -> Void)?

    func activate(names: [Notification.Name]) {
        for name in names {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(playerChanged(_:)), name: name, object: nil,
                suspensionBehavior: .deliverImmediately)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    func invalidate() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func playerChanged(_ note: Notification) { onPlayerNotification?(note) }

    @objc private func appTerminated(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let id = app?.bundleIdentifier { onTermination?(id) }
    }
}
