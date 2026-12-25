// swift-tools-version:5.9
import PackageDescription

// Logika aplikasi tanpa ketergantungan ke UIKit, supaya bisa dites dengan
// `swift test` di Mac maupun Linux tanpa simulator.
let package = Package(
    name: "BingkaiCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "BingkaiCore", targets: ["BingkaiCore"])],
    targets: [
        .target(name: "BingkaiCore"),
        .testTarget(name: "BingkaiCoreTests", dependencies: ["BingkaiCore"]),
    ]
)
