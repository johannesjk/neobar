import CoreGraphics
import Darwin
import Foundation
import Shared

/// Receives the YouTube Music song or the YouTube video from NeoBar's own Chrome extension.
///
/// The extension talks to a small helper started by Chrome, and the helper connects to
/// this Unix socket. Only processes of the same user running the installed helper are
/// accepted. The socket is the only thing on disk, and it holds no data.
@MainActor final class YouTubeMusicLink {
    /// Of the installed Chrome app. It is derived from the site, so it is the same everywhere.
    static let bundleID = "com.google.Chrome.app.cinhimbnkkaeohfgghhklpknlkffjgod"
    /// Videos on youtube.com have no app of their own.
    static let videoID = "com.google.Chrome"

    /// nil when the page or Chrome is gone.
    var onUpdate: ((PlayerUpdate?) -> Void)?
    /// Artwork with the `trackKey` it belongs to.
    var onArtwork: ((CGImage, String) -> Void)?
    /// Chapters and the like, with the `trackKey` they belong to.
    var onDetails: ((VideoDetails, String) -> Void)?
    /// The picture at a place in the video, in seconds.
    var onPreview: ((CGImage, Double) -> Void)?

    enum Command: String { case playPause, next, previous, captions }

    private let socketPath: String?
    private let helperPath: String
    private var server: SocketServer?
    /// Several Chrome profiles mean several helpers; the last one that started playing counts.
    private var active: Int?
    private var last: [Int: PlayerUpdate] = [:]

    nonisolated static var defaultSocketPath: String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_DIR, &buffer, buffer.count) > 0 else { return nil }
        return String(cString: buffer) + "io.github.johannesjk.neobar.ytmusic"
    }

    /// Where Tools/ytmusic-host/install.sh puts the helper.
    nonisolated static var installedHelperPath: String {
        NSHomeDirectory() + "/Library/Application Support/NeoBar/neobar-ytmusic-host"
    }

    init(socketPath: String? = defaultSocketPath, helperPath: String = installedHelperPath) {
        self.socketPath = socketPath
        self.helperPath = helperPath
    }

    func start() {
        guard server == nil, let socketPath else { return }
        let server = SocketServer(path: socketPath, helperPath: helperPath)
        server?.start { [weak self, weak server] id, event in
            DispatchQueue.main.async {
                guard let self, let server, self.server === server else { return }
                self.received(event, from: id)
            }
        }
        self.server = server
    }

    func stop() {
        server?.stop()
        server = nil
        active = nil
        last = [:]
    }

    func send(_ command: Command) {
        if let active { server?.send(#"{"type":"command","command":"\#(command.rawValue)"}"#, to: active) }
    }

    /// Needs version 0.2 of the extension; an older one ignores it.
    func seek(to position: Double) {
        if let active { server?.send(#"{"type":"command","command":"seek","position":\#(position)}"#, to: active) }
    }

    func setRate(_ rate: Double) {
        if let active { server?.send(#"{"type":"command","command":"rate","rate":\#(rate)}"#, to: active) }
    }

    /// Asks for the picture at a place. Of several requests in a row only the last one may be answered.
    func preview(at position: Double) {
        if let active { server?.send(#"{"type":"command","command":"preview","position":\#(position)}"#, to: active) }
    }

    func received(_ event: SocketServer.Event, from id: Int) {
        switch event {
        case .state(let update):
            let starts = update.state == .playing && last[id]?.state != .playing
            last[id] = update
            if active == nil || starts { active = id }
            if active == id { onUpdate?(update) }
        case .artwork(let image, let trackKey):
            if active == id { onArtwork?(image, trackKey) }
        case .details(let details, let trackKey):
            if active == id { onDetails?(details, trackKey) }
        case .preview(let image, let position):
            if active == id { onPreview?(image, position) }
        case .closed:
            last[id] = nil
            if active == id {
                // Another profile may still be playing.
                active = last.first { $0.value.state == .playing }?.key
                onUpdate?(active.flatMap { last[$0] })
            }
        }
    }
}

/// Runs on its own queue and only wakes up when a helper connects or sends something.
final class SocketServer: @unchecked Sendable {
    enum Event: @unchecked Sendable {
        case state(PlayerUpdate)
        case artwork(CGImage, trackKey: String)
        case details(VideoDetails, trackKey: String)
        case preview(CGImage, position: Double)
        case closed
    }

    private struct Message: Decodable {
        var type: String
        var state: String?
        var title: String?
        var artist: String?
        var duration: Double?
        var position: Double?
        var jpeg: Data?
        var site: String?
        var rate: Double?
        var captions: Bool?
        var isLive: Bool?
        var isFullscreen: Bool?
        var chapters: [Chapter]?
        var heat: [Double]?
    }

    private struct Chapter: Decodable {
        var start: Double
        var title: String
        init(from decoder: Decoder) throws {
            var pair = try decoder.unkeyedContainer()
            start = try pair.decode(Double.self)
            title = try pair.decode(String.self)
        }
    }

    private struct Client {
        var source: DispatchSourceRead
        var buffer = Data()
    }

    private static let maxFrame = 256 * 1024

    private let queue = DispatchQueue(label: "NowPlaying.youtube-music", qos: .utility)
    private let path: String
    private let helperPath: String
    private let listener: Int32
    private let inode: ino_t
    private var acceptSource: DispatchSourceRead?
    private var clients: [Int: Client] = [:]
    private var nextID = 0
    private var handler: ((Int, Event) -> Void)?

    /// Listens under a temporary name first, so the final name appears only once it works.
    /// The helper takes its appearance as the signal to connect.
    init?(path: String, helperPath: String) {
        self.path = path
        self.helperPath = helperPath
        let temporary = path + ".new"
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard temporary.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(temporary.utf8)) }
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { return nil }
        unlink(temporary)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        var info = stat()
        guard bound, chmod(temporary, 0o600) == 0, listen(listener, 4) == 0,
              lstat(temporary, &info) == 0, rename(temporary, path) == 0 else {
            close(listener)
            return nil
        }
        self.listener = listener
        inode = info.st_ino
        _ = fcntl(listener, F_SETFL, O_NONBLOCK)
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
    }

    func start(handler: @escaping (Int, Event) -> Void) {
        queue.sync {
            self.handler = handler
            let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptClient() }
            source.setCancelHandler { [listener] in close(listener) }
            source.activate()
            acceptSource = source
        }
    }

    func stop() {
        queue.sync {
            handler = nil
            acceptSource?.cancel()
            clients.values.forEach { $0.source.cancel() }
            clients = [:]
            // Leave the socket alone if another copy of the app has replaced it.
            var info = stat()
            if lstat(path, &info) == 0, info.st_ino == inode { unlink(path) }
        }
    }

    func send(_ json: String, to id: Int) {
        queue.async { [self] in
            guard let client = clients[id] else { return }
            var frame = withUnsafeBytes(of: UInt32(json.utf8.count)) { Data($0) }
            frame.append(contentsOf: json.utf8)
            let count = frame.withUnsafeBytes { write(Int32(client.source.handle), $0.baseAddress, $0.count) }
            // Commands are tiny; if one does not fit, the helper is stuck.
            if count != frame.count { drop(id) }
        }
    }

    private func acceptClient() {
        let fd = accept(listener, nil, nil)
        guard fd >= 0 else { return }
        guard isHelper(fd) else {
            close(fd)
            return
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        nextID += 1
        let id = nextID
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.readClient(id, fd) }
        source.setCancelHandler { close(fd) }
        clients[id] = Client(source: source)
        source.activate()
    }

    private func isHelper(_ fd: Int32) -> Bool {
        var user = uid_t(), group = gid_t()
        guard getpeereid(fd, &user, &group) == 0, user == getuid() else { return false }
        var pid = pid_t()
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { return false }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return String(cString: buffer) == helperPath
    }

    private func drop(_ id: Int) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.source.cancel()
        handler?(id, .closed)
    }

    private func readClient(_ id: Int, _ fd: Int32) {
        var chunk = [UInt8](repeating: 0, count: 32 * 1024)
        let count = read(fd, &chunk, chunk.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        guard count > 0, var buffer = clients[id]?.buffer else { return drop(id) }
        buffer.append(contentsOf: chunk[..<count])
        while buffer.count >= 4 {
            let length = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            guard length <= Self.maxFrame else { return drop(id) }
            guard buffer.count >= 4 + length else { break }
            if let event = Self.decode(Data(buffer[4 ..< 4 + length])) { handler?(id, event) }
            buffer = Data(buffer.dropFirst(4 + length))
        }
        clients[id]?.buffer = buffer
    }

    static func decode(_ json: Data) -> Event? {
        guard let message = try? JSONDecoder().decode(Message.self, from: json) else { return nil }
        let title = String((message.title ?? "").prefix(300))
        let artist = String((message.artist ?? "").prefix(300))
        var update = PlayerUpdate(state: .stopped, title: title, artist: artist,
                                  duration: message.duration.flatMap { $0 > 0 ? $0 : nil },
                                  elapsed: message.position.map { max(0, $0) }, timestamp: Date(), rate: message.rate ?? 1)
        if message.site == "youtube" {
            update.video = VideoState(isFullscreen: message.isFullscreen ?? false, captions: message.captions, isLive: message.isLive ?? false)
        }
        if message.type == "preview" {
            guard let data = message.jpeg, let image = Thumbnail.make(from: data), let position = message.position else { return nil }
            return .preview(image, position: position)
        }
        if message.type == "details" {
            let chapters = (message.chapters ?? []).prefix(100).filter { $0.start >= 0 }.sorted { $0.start < $1.start }
                .map { VideoDetails.Chapter(start: $0.start, title: String($0.title.prefix(120))) }
            let heat = (message.heat ?? []).prefix(200).map { min(1, max(0, $0)) }
            return .details(VideoDetails(chapters: chapters.count > 1 ? chapters : [], heat: heat.count > 9 ? heat : []), trackKey: update.trackKey)
        }
        if message.type == "artwork" {
            guard let data = message.jpeg, let image = Thumbnail.make(from: data) else { return nil }
            return .artwork(image, trackKey: update.trackKey)
        }
        guard message.type == "state" else { return nil }
        if message.state == "stopped" { return .state(update) }
        guard !title.isEmpty, message.state == "playing" || message.state == "paused" else { return nil }
        update.state = message.state == "playing" ? .playing : .paused
        return .state(update)
    }
}
