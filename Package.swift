// swift-tools-version:5.9
// JLP Teacher Overlay for Mac — builds with Xcode or with the Command Line Tools alone (`swift build`).
// `scripts/build-app.sh` wraps the executable into "JLP Teacher Overlay.app".
import PackageDescription

let package = Package(
    name: "JLPTeacherOverlay",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "JLPTeacherOverlay", targets: ["JLPTeacherOverlay"]),
    ],
    targets: [
        // Pure logic (settings, URL commands, geometry): no camera, testable anywhere.
        .target(name: "OverlayCore"),
        .executableTarget(
            name: "JLPTeacherOverlay",
            dependencies: ["OverlayCore"],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("Vision"),
                .linkedFramework("CoreImage"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
            ]
        ),
        // Logic checks as a plain executable (`swift run OverlayCoreChecks`): the Command Line Tools have no
        // XCTest and no Swift Testing macros, so the checks must not depend on either.
        .executableTarget(name: "OverlayCoreChecks", dependencies: ["OverlayCore"]),
    ]
)
