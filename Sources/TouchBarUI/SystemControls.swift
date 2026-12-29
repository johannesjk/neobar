import AppKit

@MainActor enum SystemControls {
    /// Opens Apple's screenshot toolbar, as Apple's own key does.
    static func screenshot() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
