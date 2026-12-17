// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TeamCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "TeamTunnel", path: "Installer/Tunnel", exclude: ["PacketTunnelProvider.swift"]),
        .testTarget(name: "TeamTunnelTests", dependencies: ["TeamTunnel"]),
        .target(name: "TeamCore", path: "Team/Core"),
        .testTarget(name: "TeamCoreTests", dependencies: ["TeamCore"]),
        .target(name: "TeamRevision", path: "Builder", exclude: ["Builder.swift", "LocalBuild.swift", "Preflight.swift", "MobileBundledSDK.swift"]),
        .testTarget(name: "TeamRevisionTests", dependencies: ["TeamRevision"])
    ]
)
