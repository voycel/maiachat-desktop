// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Support both full Xcode installations and Command Line Tools–only macOS setups.
let commandLineToolsTestingFramework = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let commandLineToolsTestingMacros = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let commandLineToolsTestingInterop = "/Library/Developer/CommandLineTools/usr/lib"
let hasXcodeInstalled = FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer")
let useCommandLineToolsTesting = !hasXcodeInstalled
    && FileManager.default.fileExists(atPath: commandLineToolsTestingMacros)

let testSwiftSettings: [SwiftSetting] = useCommandLineToolsTesting
    ? [.unsafeFlags(["-Xfrontend", "-load-plugin-library", "-Xfrontend", commandLineToolsTestingMacros])]
    : []

let testLinkerSettings: [LinkerSetting] = useCommandLineToolsTesting
    ? [
        .unsafeFlags([
            "-Xlinker", "-rpath", "-Xlinker", commandLineToolsTestingFramework,
            "-Xlinker", "-rpath", "-Xlinker", commandLineToolsTestingInterop,
        ]),
    ]
    : []

let package = Package(
    name: "MaiaChat",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "MaiaChat", targets: ["MaiaChat"])],
    targets: [
        .target(
            name: "MaiaCore",
            path: "Sources/MaiaCore",
            linkerSettings: [.linkedFramework("Metal"), .linkedFramework("LocalAuthentication")]
        ),
        .executableTarget(
            name: "MaiaChat",
            dependencies: ["MaiaCore"],
            path: "Sources/MaiaChat",
            resources: [.copy("Resources/Studio3DViewer"), .copy("Resources/MediaCatalog")]
        ),
        .testTarget(
            name: "MaiaCoreTests",
            dependencies: ["MaiaCore"],
            path: "Tests/MaiaCoreTests",
            swiftSettings: testSwiftSettings,
            linkerSettings: testLinkerSettings
        ),
        .testTarget(
            name: "MaiaChatTests",
            dependencies: ["MaiaChat", "MaiaCore"],
            path: "Tests/MaiaChatTests",
            swiftSettings: testSwiftSettings,
            linkerSettings: testLinkerSettings
        ),
    ]
)
