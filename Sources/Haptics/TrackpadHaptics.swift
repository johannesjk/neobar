import Foundation
import IOKit

/// Short taps from the built-in trackpad's motor, as feedback for Touch Bar presses.
///
/// AppKit's NSHapticFeedbackManager works only while a finger rests on the trackpad, so this uses
/// the private MultitouchSupport framework. Every symbol is looked up at run time: if a macOS
/// update removes one, `isSupported` turns false and nothing else happens.
@MainActor public final class TrackpadHaptics {
    public enum Strength: Int32, Sendable {
        case light = 3, medium = 4, strong = 6
    }

    public static let shared = TrackpadHaptics()

    private typealias Create = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias Open = @convention(c) (CFTypeRef) -> IOReturn
    private typealias Close = @convention(c) (CFTypeRef) -> IOReturn
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> IOReturn

    private struct Functions {
        let create: Create, open: Open, close: Close, actuate: Actuate
    }

    private let functions: Functions?
    private var actuator: CFTypeRef?

    public var isSupported: Bool { functions != nil && Self.trackpadID() != nil }

    private init() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let library = dlopen(path, RTLD_LAZY),
              let create = dlsym(library, "MTActuatorCreateFromDeviceID"),
              let open = dlsym(library, "MTActuatorOpen"),
              let close = dlsym(library, "MTActuatorClose"),
              let actuate = dlsym(library, "MTActuatorActuate") else {
            functions = nil
            return
        }
        functions = Functions(create: unsafeBitCast(create, to: Create.self),
                              open: unsafeBitCast(open, to: Open.self),
                              close: unsafeBitCast(close, to: Close.self),
                              actuate: unsafeBitCast(actuate, to: Actuate.self))
    }

    /// Returns false when the trackpad did not take the command.
    @discardableResult
    public func tap(_ strength: Strength = .medium) -> Bool {
        guard let functions else { return false }
        if let actuator, functions.actuate(actuator, strength.rawValue, 0, 0, 0) == kIOReturnSuccess {
            return true
        }
        // First use, or the connection was lost, for example after sleep.
        release()
        guard let id = Self.trackpadID(),
              let new = functions.create(id)?.takeRetainedValue(),
              functions.open(new) == kIOReturnSuccess else { return false }
        actuator = new
        return functions.actuate(new, strength.rawValue, 0, 0, 0) == kIOReturnSuccess
    }

    public func release() {
        if let actuator { _ = functions?.close(actuator) }
        actuator = nil
    }

    /// The built-in multitouch device that has a motor.
    private static func trackpadID() -> UInt64? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue()
            }
            if property("ActuationSupported") as? Bool == true, property("MT Built-In") as? Bool == true,
               let id = property("Multitouch ID") as? NSNumber { return id.uint64Value }
        }
        return nil
    }
}
