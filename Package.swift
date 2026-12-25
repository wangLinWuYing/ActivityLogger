// swift-tools-version: 5.9
// ActivityLogger —— 本地自用的 macOS 操作记录器（鼠标双击 / 复制 / 键盘打字）
import PackageDescription

let package = Package(
    name: "ActivityLogger",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "ActivityLogger",
            path: "Sources/ActivityLogger"
        ),
        .testTarget(name: "ActivityLoggerTests", dependencies: ["ActivityLogger"])
    ]
)
