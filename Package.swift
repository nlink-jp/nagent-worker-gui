// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "nagent-worker-gui",
    platforms: [.macOS(.v14)],
    targets: [
        // Every judgment lives here: no clock, file or process is touched.
        .target(name: "NagentWorkerCore"),
        // Starts nagent within limits of time and size. Apart from the app so
        // that the tests can start real processes through it.
        .target(name: "NagentClient", dependencies: ["NagentWorkerCore"]),
        .executableTarget(
            name: "nagent-worker-gui",
            dependencies: ["NagentWorkerCore", "NagentClient"]
        ),
        .testTarget(
            name: "NagentWorkerCoreTests",
            dependencies: ["NagentWorkerCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(name: "AppTests", dependencies: ["nagent-worker-gui"]),
        .testTarget(
            name: "NagentClientTests",
            dependencies: ["NagentClient", "NagentWorkerCore"]
        ),
    ]
)
