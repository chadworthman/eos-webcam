// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "EOSWebcam",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "EOSWebcamKit"),
        .executableTarget(name: "EOSWebcam", dependencies: ["EOSWebcamKit"]),
        .testTarget(name: "EOSWebcamKitTests", dependencies: ["EOSWebcamKit"]),
    ],
    swiftLanguageModes: [.v5]
)
