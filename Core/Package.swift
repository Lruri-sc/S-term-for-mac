// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "TerminalUI", targets: ["TerminalUI"]),
        .library(name: "AppShell", targets: ["AppShell"])
    ],
    targets: [
        .target(name: "CICU", linkerSettings: [.linkedLibrary("icucore")]),
        .target(name: "CPTY"),
        .target(name: "Basics"),
        .target(name: "TerminalEngine"),
        .target(name: "Raster", dependencies: ["Basics"]),
        .target(name: "TextStack", dependencies: ["Basics", "CICU"]),
        .target(name: "TerminalHost", dependencies: ["Basics", "CPTY"]),
        .target(name: "InputLogic", dependencies: ["CICU"]),
        .target(name: "RowLayout", dependencies: ["Basics", "TerminalEngine", "TextStack", "Raster", "TerminalHost", "CICU"]),
        .target(name: "TerminalSurface", dependencies: ["Basics", "TerminalEngine", "TextStack", "Raster", "TerminalHost", "InputLogic", "RowLayout", "CICU"]),
        .target(name: "AppShell", dependencies: ["InputLogic"]),
        .target(name: "TerminalUI", dependencies: ["Basics", "AppShell", "InputLogic", "TerminalSurface", "TerminalHost", "Raster"]),

        .testTarget(name: "BasicsTests", dependencies: ["Basics"]),
        .testTarget(name: "TerminalEngineTests", dependencies: ["TerminalEngine"]),
        .testTarget(name: "RasterTests", dependencies: ["Raster"]),
        .testTarget(name: "TextStackTests", dependencies: ["TextStack"]),
        .testTarget(name: "TerminalHostTests", dependencies: ["TerminalHost"]),
        .testTarget(name: "InputLogicTests", dependencies: ["InputLogic"]),
        .testTarget(name: "RowLayoutTests", dependencies: ["RowLayout", "TerminalEngine", "TextStack", "Raster", "TerminalHost"]),
        .testTarget(name: "TerminalSurfaceTests", dependencies: ["TerminalSurface", "InputLogic", "RowLayout", "Raster", "TerminalHost"]),
        .testTarget(name: "AppShellTests", dependencies: ["AppShell"]),
        .testTarget(name: "TerminalUITests", dependencies: ["TerminalUI", "InputLogic", "Raster"])
    ],
    swiftLanguageVersions: [.v5]
)
