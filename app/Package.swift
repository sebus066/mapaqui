// swift-tools-version:5.9
import PackageDescription

let mtp = "/opt/homebrew/opt/libmtp"
let usb = "/opt/homebrew/opt/libusb"

let package = Package(
    name: "TopoMontre",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "TopoCore"),
        .executableTarget(name: "TopoMontre", dependencies: ["TopoCore"]),
        .executableTarget(name: "topo-cli", dependencies: ["TopoCore"]),
        // Programme séparé : si la liaison USB plante, l'application reste ouverte.
        .executableTarget(
            name: "montre-mtp",
            cSettings: [.unsafeFlags(["-I\(mtp)/include"])],
            linkerSettings: [
                .unsafeFlags(["\(mtp)/lib/libmtp.a", "\(usb)/lib/libusb-1.0.a"]),
                .linkedLibrary("iconv"), .linkedLibrary("objc"),
                .linkedFramework("IOKit"), .linkedFramework("CoreFoundation"), .linkedFramework("Security"),
            ]),
    ],
    swiftLanguageVersions: [.v5]
)
