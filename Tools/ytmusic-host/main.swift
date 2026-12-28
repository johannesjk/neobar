// Native messaging helper: Chrome starts it for the NeoBar extension and it passes
// messages between the extension (stdin/stdout) and NeoBar (a Unix socket).
// Both sides use the same format: a 32-bit length in native byte order, then JSON.
//
// It sleeps in kevent() without a timeout, and ends when Chrome closes stdin.
import Darwin

let extensionOrigin = "chrome-extension://lilghhnnkbmlemgmnlddphegmgejkcgb/"
let socketName = "io.github.johannesjk.neobar.ytmusic"
let maxFrame = 256 * 1024

guard CommandLine.arguments.dropFirst().first == extensionOrigin else { exit(1) }
signal(SIGPIPE, SIG_IGN)

/// Private to this user, and unlike the temporary folder not cleaned up while in use.
var directoryBuffer = [CChar](repeating: 0, count: Int(PATH_MAX))
guard confstr(_CS_DARWIN_USER_DIR, &directoryBuffer, directoryBuffer.count) > 0 else { exit(1) }
let directory = String(cString: directoryBuffer)

func writeAll(_ bytes: ArraySlice<UInt8>, to fd: Int32) -> Bool {
    bytes.withUnsafeBytes { buffer in
        var offset = 0
        while offset < buffer.count {
            let count = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
            if count < 0, errno == EINTR { continue }
            if count <= 0 { return false }
            offset += count
        }
        return true
    }
}

/// Collects bytes until frames are complete.
struct FrameReader {
    private var buffer: [UInt8] = []

    enum Result { case frames([ArraySlice<UInt8>]), closed }

    mutating func read(from fd: Int32) -> Result {
        var chunk = [UInt8](repeating: 0, count: 32 * 1024)
        let count = Darwin.read(fd, &chunk, chunk.count)
        if count < 0, errno == EINTR || errno == EAGAIN { return .frames([]) }
        guard count > 0 else { return .closed }
        buffer += chunk[..<count]
        var frames: [ArraySlice<UInt8>] = []
        var start = 0
        while buffer.count - start >= 4 {
            let length = Int(buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: start, as: UInt32.self) })
            guard length <= maxFrame else { return .closed }
            guard buffer.count - start >= 4 + length else { break }
            frames.append(buffer[start ..< start + 4 + length])
            start += 4 + length
        }
        buffer.removeFirst(start)
        return .frames(frames)
    }
}

func connectToNeoBar() -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = Array((directory + socketName).utf8)
    guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { close(fd); return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
        }
    }
    var user = uid_t(), group = gid_t()
    guard connected, getpeereid(fd, &user, &group) == 0, user == getuid() else { close(fd); return nil }
    // Never hang on an app that stopped reading.
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    return fd
}

let queue = kqueue()
func watch(_ fd: Int32, filter: Int32, flags: Int32, notes: UInt32 = 0) {
    var event = Darwin.kevent(ident: UInt(fd), filter: Int16(filter), flags: UInt16(flags),
                              fflags: notes, data: 0, udata: nil)
    kevent(queue, &event, 1, nil, 0, nil)
}

var neoBar: Int32?
var fromChrome = FrameReader()
var fromNeoBar = FrameReader()

func tryConnect() {
    guard neoBar == nil, let fd = connectToNeoBar() else { return }
    neoBar = fd
    fromNeoBar = FrameReader()
    watch(fd, filter: EVFILT_READ, flags: EV_ADD)
    // NeoBar knows nothing yet, so have the extension report the current song.
    let json = Array(#"{"type":"sync"}"#.utf8)
    let length = withUnsafeBytes(of: UInt32(json.count)) { Array($0) }
    if !writeAll((length + json)[...], to: STDOUT_FILENO) { exit(0) }
}

func disconnect() {
    if let fd = neoBar { close(fd) } // Also removes it from the queue.
    neoBar = nil
}

watch(STDIN_FILENO, filter: EVFILT_READ, flags: EV_ADD)
// NeoBar's socket appearing changes this folder; that is the signal to connect.
let directoryFD = open(directory, O_EVTONLY)
if directoryFD >= 0 {
    watch(directoryFD, filter: EVFILT_VNODE, flags: EV_ADD | EV_CLEAR, notes: UInt32(NOTE_WRITE))
}
tryConnect()

while true {
    var event = Darwin.kevent()
    let count = kevent(queue, nil, 0, &event, 1, nil)
    if count < 0, errno == EINTR { continue }
    guard count > 0 else { exit(1) }
    let source = Int32(event.ident)
    if source == STDIN_FILENO {
        guard case .frames(let frames) = fromChrome.read(from: STDIN_FILENO) else { exit(0) }
        for frame in frames {
            // Without NeoBar there is nobody to tell; a sync follows once it is there.
            if let fd = neoBar, !writeAll(frame, to: fd) { disconnect() }
        }
    } else if source == directoryFD {
        tryConnect()
    } else if source == neoBar {
        guard case .frames(let frames) = fromNeoBar.read(from: source) else { disconnect(); continue }
        for frame in frames where !writeAll(frame, to: STDOUT_FILENO) { exit(0) }
    }
}
