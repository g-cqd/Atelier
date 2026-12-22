// swift-tools-version: 6.4

import PackageDescription

// The same strict tier aemi applies to its kernel targets: Swift 6 language mode, warnings as errors, and the
// upcoming features that tighten existentials, isolation inference and import visibility.
let strict: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility")
]

let package = Package(
    name: "GitDiffViewer",
    platforms: [
        .macOS("26.1")
    ],
    products: [
        .executable(name: "GitDiffViewer", targets: ["GitDiffViewer"]),
        .library(name: "GitDiffViewerUI", targets: ["GitDiffViewerUI"]),
        .library(name: "DiffCore", targets: ["DiffCore"])
    ],
    dependencies: [
        .package(path: "../../Packages/AtelierCore"),
        .package(url: "https://github.com/g-cqd/Aemi.git", from: "0.1.14"),
        .package(url: "https://github.com/g-cqd/AemiLegacy.git", from: "0.1.3"),
        // AtelierCore's own pin, URL and revision alike: SwiftPM rejects one package identity at two locations or
        // versions in the same graph.
        .package(url: "https://github.com/g-cqd/AemiJSON.git", from: "0.2.12"),
        // The CoreText renderer and its canvas, extracted from AtelierCore and hardened (AemiTextUI docs/design).
        .package(url: "https://github.com/g-cqd/AemiTextUI.git", from: "0.1.1")
    ],
    targets: [
        // Re-exports the core diff, lexers and language vocabulary under the app's own module name.
        .target(
            name: "DiffCore",
            dependencies: [
                .product(name: "AemiDiff", package: "aemi"),
                .product(name: "AtelierLexers", package: "AtelierCore"),
                .product(name: "AtelierSwiftSyntax", package: "AtelierCore"),
                .product(name: "AtelierSyntaxModel", package: "AtelierCore")
            ],
            swiftSettings: strict
        ),
        // Git runs through aemi's blocking-work pool and reads blobs through its POSIX file map.
        .target(
            name: "DiffGit",
            dependencies: [
                "DiffCore", .product(name: "AtelierGit", package: "AtelierCore"),
                .product(name: "AtelierSources", package: "AtelierCore"),
                .product(name: "AtelierProcess", package: "AtelierCore"),
                .product(name: "AemiIO", package: "aemi"), .product(name: "AemiRuntime", package: "aemi")
            ],
            swiftSettings: strict
        ),
        // The one target that links swift-syntax, for the syntax tier of the intraline emphasis.
        .target(
            name: "DiffRendering",
            dependencies: [
                "DiffCore", "DiffGit", .product(name: "AtelierHighlighting", package: "AtelierCore"),
                .product(name: "AtelierSwiftSyntax", package: "AtelierCore"),
                .product(name: "AtelierTheme", package: "AtelierCore")
            ],
            swiftSettings: strict
        ),
        .target(
            name: "DiffTextKit",
            dependencies: [
                "DiffCore", "DiffRendering", .product(name: "AtelierDiagnostics", package: "AtelierCore"),
                .product(name: "AtelierSyntaxModel", package: "AtelierCore"),
                .product(name: "AemiTextRendering", package: "AemiTextUI"),
                .product(name: "AemiTextCanvas", package: "AemiTextUI"),
                .product(name: "AemiCore", package: "AemiLegacy")
            ],
            swiftSettings: strict
        ),
        // App-tier models spawn through AemiCore's task provider; fan-out and the clock seam come from AemiRuntime.
        // Settings and recents persist as JSON through AemiJSON. Grammar colour runs the core's grammar tier.
        .target(
            name: "DiffComparison",
            dependencies: [
                .product(name: "AemiIO", package: "aemi"),
                "DiffCore", "DiffGit", "DiffRendering", .product(name: "AtelierFileTree", package: "AtelierCore"),
                .product(name: "AtelierHighlighting", package: "AtelierCore"),
                .product(name: "AtelierGrammarCorpus", package: "AtelierCore"),
                .product(name: "AtelierDiagnostics", package: "AtelierCore"),
                .product(name: "AtelierLSP", package: "AtelierCore"),
                .product(name: "AtelierDocIndex", package: "AtelierCore"),
                .product(name: "AemiCore", package: "AemiLegacy"), .product(name: "AemiRuntime", package: "aemi"),
                .product(name: "AemiJSON", package: "AemiJSON")
            ],
            swiftSettings: strict
        ),
        .target(
            name: "GitDiffViewerUI",
            dependencies: [
                "DiffCore", "DiffComparison", "DiffGit", "DiffRendering", "DiffTextKit",
                .product(name: "AtelierDiagnostics", package: "AtelierCore"),
                .product(name: "AtelierLSP", package: "AtelierCore"),
                .product(name: "AtelierProcess", package: "AtelierCore"),
                .product(name: "AemiRuntime", package: "aemi"),
                .product(name: "AemiJSON", package: "AemiJSON")
            ],
            // Views, coordinators and panels all live on the main actor.
            swiftSettings: strict + [.defaultIsolation(MainActor.self)]
        ),
        .executableTarget(
            name: "GitDiffViewer",
            dependencies: [
                "GitDiffViewerUI", "DiffComparison",
                .product(name: "AtelierProcess", package: "AtelierCore")
            ],
            swiftSettings: strict + [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "GitDiffViewerTests",
            dependencies: [
                .product(name: "AemiIO", package: "aemi"),
                "DiffComparison", "DiffGit", "DiffRendering", "DiffTextKit", "GitDiffViewerUI",
                .product(name: "AtelierDiagnostics", package: "AtelierCore"),
                .product(name: "AtelierGrammar", package: "AtelierCore"),
                .product(name: "AtelierGrammarCorpus", package: "AtelierCore"),
                .product(name: "AtelierHighlighting", package: "AtelierCore"),
                .product(name: "AtelierSources", package: "AtelierCore"),
                .product(name: "AtelierSwiftSyntax", package: "AtelierCore"),
                .product(name: "AtelierTestSupport", package: "AtelierCore"),
                .product(name: "AtelierTheme", package: "AtelierCore"),
                .product(name: "AemiCore", package: "AemiLegacy"), .product(name: "AemiTesting", package: "AemiLegacy"),
                .product(name: "AemiTestKit", package: "aemi")
            ],
            swiftSettings: strict
        )
    ]
)
