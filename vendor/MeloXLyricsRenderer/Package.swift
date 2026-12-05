// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "MeloXLyricsRenderer",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "MeloXLyricsRenderer", targets: ["MeloXLyricsRenderer"])],
    dependencies: [
        .package(url: "https://github.com/kmgcc/melismakit.git", revision: "3ee153105c93666bd437caf7c8ce5dd6e1fda116")
    ],
    targets: [
        // iOS source: https://github.com/kmgcc/melismakit-ios @ 045a0a264cb26c2301bb587044d47a17d1e39a98.
        // Both upstream packages publish modules with the same names.
        .target(name: "MobileMelismaKit"),
        .target(name: "MeloXLyricsRenderer", dependencies: [
            .target(name: "MobileMelismaKit", condition: .when(platforms: [.iOS])),
            .product(name: "MelismaKit", package: "melismakit", condition: .when(platforms: [.macOS]))
        ])
    ],
    swiftLanguageModes: [.v5]
)
