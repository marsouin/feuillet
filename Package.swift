// swift-tools-version: 5.9
import PackageDescription

// FeuilletCore : modèle, stockage, versions, stats, rendu Markdown — Foundation pur, testable partout.
// Feuillet     : l'app SwiftUI/AppKit (macOS uniquement).
// FeuilletQuickLook : l'extension d'aperçu Quick Look (macOS uniquement).

var targets: [Target] = [
    .target(
        name: "FeuilletCore",
        dependencies: [
            .product(name: "cmark-gfm", package: "swift-cmark"),
            .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
        ]
    ),
    .testTarget(name: "FeuilletCoreTests", dependencies: ["FeuilletCore"]),
]

#if os(macOS)
targets.append(.executableTarget(name: "Feuillet", dependencies: ["FeuilletCore"]))
// Extension Quick Look : aperçu des .md dans le Finder, embarquée dans Feuillet.app/Contents/PlugIns.
targets.append(.executableTarget(name: "FeuilletQuickLook", dependencies: ["FeuilletCore"]))
#endif

let package = Package(
    name: "Feuillet",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-cmark.git", from: "0.6.0"),
    ],
    targets: targets
)
