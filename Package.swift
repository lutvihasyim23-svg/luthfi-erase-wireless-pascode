// swift-tools-version: 5.9
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let guiInfo = root.appendingPathComponent("resources/GUI-Info.plist").path

let package = Package(
    name: "LuthfiEraseWireless",
    platforms: [.macOS(.v11)],
    targets: [
        .executableTarget(
            name: "LuthfiEraseWireless",
            path: "Sources/LuthfiEraseWireless",
            linkerSettings: [
                .unsafeFlags([
                    "-Wl,-sectcreate,__TEXT,__info_plist,\(guiInfo)"
                ])
            ]
        )
    ]
)
