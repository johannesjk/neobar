import AppKit

/// Apple's own display for brightness and volume at the top of the screen, the one its keys show.
/// Reached through the private OSD framework, looked up at runtime. Needs no permission; where the
/// framework is missing nothing appears. Costs something only while a level changes.
@MainActor enum LevelDisplay {
    // Numbers of Apple's pictures, found by trying them on macOS 26.
    private static let brightnessPicture: Int64 = 1, volumePicture: Int64 = 23, mutePicture: Int64 = 4
    private static let interval: TimeInterval = 1.0 / 30
    private static let staysFor: UInt32 = 1200

    private typealias Show = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
    private static let selector = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
    private static let manager: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/OSD.framework/OSD", RTLD_LAZY) != nil,
              let type = NSClassFromString("OSDManager") as? NSObject.Type,
              type.responds(to: NSSelectorFromString("sharedManager")),
              let manager = type.perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject,
              manager.responds(to: selector) else { return nil }
        return manager
    }()

    private struct Picture: Equatable { var number: Int64; var percent: UInt32 }
    private static var last: Picture?
    private static var lastTime: TimeInterval = 0
    private static var waiting: Picture?

    static func show(_ level: SystemLevel, _ value: Double, muted: Bool) {
        let number = level == .brightness ? brightnessPicture : muted ? mutePicture : volumePicture
        let new = Picture(number: number, percent: UInt32((min(1, max(0, value)) * 100).rounded()))
        let pause = ProcessInfo.processInfo.systemUptime - lastTime
        guard new != last || pause > 0.5 else {
            waiting = nil
            return
        }
        // The last position of a fast slide must arrive, the ones between may be skipped.
        if waiting != nil {
            waiting = new
        } else if pause < interval {
            later(new, after: interval - pause)
        } else {
            send(new)
            // The system drops the first call after it had closed the connection.
            if pause > 10 { later(new, after: 0.08) }
        }
    }

    private static func later(_ picture: Picture, after delay: TimeInterval) {
        waiting = picture
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let picture = waiting else { return }
                waiting = nil
                send(picture)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func send(_ picture: Picture) {
        guard SystemLevel.pretend == nil, let manager else { return }
        last = picture
        lastTime = ProcessInfo.processInfo.systemUptime
        let show = unsafeBitCast(manager.method(for: selector), to: Show.self)
        show(manager, selector, picture.number, CGMainDisplayID(), 0x1f4, staysFor, picture.percent, 100, false)
    }
}
