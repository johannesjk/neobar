// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "NeoBar",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "Shared"),
        .target(name: "SuggestionEngine", dependencies: ["Shared"]),
        .target(name: "TextMonitor", dependencies: ["Shared"]),
        .target(name: "NowPlaying", dependencies: ["Shared"]),
        .target(name: "ClaudeStatus", dependencies: ["Shared"]),
        .target(name: "ClaudeActions", dependencies: ["Shared"]),
        .target(name: "Weather", dependencies: ["Shared"]),
        .target(name: "Buds", dependencies: ["Shared"]),
        .target(name: "Agenda", dependencies: ["Shared"], linkerSettings: [.linkedFramework("EventKit")]),
        .target(name: "ClaudeCompanion", dependencies: ["Shared"]),
        .target(name: "Haptics", linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "TouchBarBridge", linkerSettings: [.linkedFramework("AppKit")]),
        .target(name: "TouchBarUI", dependencies: ["Shared", "TouchBarBridge"]),
        .executableTarget(name: "NeoBar",
                          dependencies: ["Shared", "SuggestionEngine", "TextMonitor", "NowPlaying", "ClaudeStatus", "ClaudeCompanion", "ClaudeActions", "Haptics", "TouchBarUI", "Weather", "Agenda", "Buds"]),
        .testTarget(name: "SuggestionEngineTests", dependencies: ["SuggestionEngine"]),
        .testTarget(name: "TouchBarUITests", dependencies: ["TouchBarUI", "TouchBarBridge", "Agenda", "Weather", "NowPlaying", "Buds", "ClaudeCompanion", "Shared"]),
    ],
    swiftLanguageModes: [.v5]
)
