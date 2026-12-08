// swift-tools-version: 6.0

import PackageDescription

/// This package's root directory, for linker flags that take a file path.
let manifestPath: String = #filePath
let packageRoot = String(manifestPath.dropLast("/Package.swift".count))

let package = Package(
    name: "LorvexApple",
    defaultLocalization: "en",
    platforms: [
        .macOS("26.0"),
        .iOS("27.0"),
        .watchOS("26.0")
    ],
    products: [
        .library(name: "LorvexCore", targets: ["LorvexCore"]),
        .library(name: "LorvexCloudSync", targets: ["LorvexCloudSync"]),
        .library(name: "LorvexMarkdownUI", targets: ["LorvexMarkdownUI"]),
        .library(name: "LorvexRichContent", targets: ["LorvexRichContent"]),
        .library(name: "LorvexMobile", targets: ["LorvexMobile"]),
        .library(name: "LorvexHanlinAgent", targets: ["LorvexHanlinAgent"]),
        .library(name: "LorvexSystemIntents", targets: ["LorvexSystemIntents"]),
        .library(name: "LorvexWidgetKitSupport", targets: ["LorvexWidgetKitSupport"]),
        .library(name: "LorvexWidgetIntents", targets: ["LorvexWidgetIntents"]),
        .library(name: "LorvexWidgetViews", targets: ["LorvexWidgetViews"]),
        .library(name: "LorvexWidgetExtension", targets: ["LorvexWidgetExtension"]),
        .library(name: "LorvexWatch", targets: ["LorvexWatch"]),
        .executable(name: "LorvexApple", targets: ["LorvexApple"]),
        .executable(name: "LorvexMobileApp", targets: ["LorvexMobileApp"]),
        .executable(name: "LorvexWidgetBundle", targets: ["LorvexWidgetBundle"]),
        .executable(name: "LorvexMCPHost", targets: ["LorvexMCPHost"]),
        .executable(name: "LorvexWatchApp", targets: ["LorvexWatchApp"]),
        .executable(name: "LorvexWatchComplication", targets: ["LorvexWatchComplication"])
    ],
    dependencies: [
        // The MCP host serves the protocol itself (`MCPServer`) and uses the
        // SDK for its data types, whose encoding is what clients receive. Pinned
        // to one release so an upgrade that changes that encoding lands only
        // after `script/mcp_stdio_smoke.py` and the host's protocol tests pass.
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.1"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.7.3"),
        // The pure-Swift core (LorvexDomain/Store/Workflow/Sync/Runtime). The app
        // talks to it through LorvexCoreServicing, implemented by
        // SwiftLorvexCoreService.
        .package(path: "core"),
        // Original shared components; app adapters keep task storage in Lorvex.
        .package(url: "https://github.com/davidpovarsky/task-visualization-kit.git",
                 revision: "3059eb394d5c24594a203bd8fd09d61d34796fcf"),
        .package(url: "https://github.com/davidpovarsky/Zmanim-iOS.git", revision: "ffcee4a1a916377ac2639afe03d17ee439d8870d"),
        .package(path: "../../Vendor/HanlinSDK"),
        // Public HanlinMarkdownView defaults reference this original iOS product.
        .package(url: "https://github.com/davidpovarsky/hanlin-streaming-markdown",
                 revision: "b34cbbffcb58a422f13292d93aa1414817882c37"),
        // Direct test dependency for the immutable canonical SDK integration suite.
        .package(url: "https://github.com/davidpovarsky/swift-ai-sdk.git",
                 revision: "abf0921c6e89e6521cc2b510ff11016b45a0ef08")
    ],
    targets: [
        .target(name: "LorvexTodayEnvironment", dependencies: [
            "LorvexCore", .product(name: "ZmanimTodayEnvironment", package: "Zmanim-iOS")
        ]),
        .target(
            name: "LorvexCore",
            dependencies: [
                .product(name: "LorvexDomain", package: "core"),
                .product(name: "LorvexStore", package: "core"),
                .product(name: "LorvexWorkflow", package: "core"),
                .product(name: "LorvexSync", package: "core"),
                .product(name: "LorvexRuntime", package: "core")
            ],
            // The authoritative DDL, the migration checksum lock, and the
            // Migrations/ ladder directory are bundled so the production Swift core
            // can apply the schema, stamp/verify the `schema_migrations`
            // bookkeeping, and run the versioned-migration ladder with no env var
            // or repo checkout. All are kept byte-identical to their Apple-owned
            // authorities (`schema/schema.sql`, `schema/migrations/`) by
            // `apps/apple/script/verify_schema_embed.sh`.
            //
            // ACKNOWLEDGMENTS.md is the aggregated third-party notices document
            // (script/generate_acknowledgments.py, gated by
            // script/verify_acknowledgments.py) bundled here because LorvexCore is
            // the one target every app surface (macOS, iOS/iPadOS) links.
            // PRIVACY_SUMMARY.md is the in-app privacy summary mirroring the
            // repository-root PRIVACY.md, bundled the same way for the same reason.
            // Localizable.xcstrings holds the words every surface shows alike
            // because they name shared data (the seeded Inbox's name), for the
            // same reason.
            resources: [
                .copy("Resources/schema.sql"),
                .copy("Resources/checksums.lock"),
                .copy("Resources/Migrations"),
                .copy("Resources/ACKNOWLEDGMENTS.md"),
                .copy("Resources/PRIVACY_SUMMARY.md"),
                .process("Resources/Localizable.xcstrings")
            ]
        ),
        .target(
            name: "LorvexMarkdownUI",
            dependencies: [
                "LorvexCore",
                .product(name: "Markdown", package: "swift-markdown")
            ]
        ),
        .target(
            name: "LorvexRichContent",
            dependencies: [
                "LorvexCore",
                .product(name: "HanlinPresentationKit", package: "HanlinSDK"),
                .product(name: "HanlinRichUI", package: "HanlinSDK"),
                .product(name: "HanlinChatUI", package: "HanlinSDK")
            ],
            resources: [.process("Resources")]
        ),
        .target(
            name: "LorvexCloudSync",
            dependencies: [
                "LorvexCore",
                .product(name: "LorvexSync", package: "core"),
                .product(name: "LorvexDomain", package: "core")
            ]
        ),
        .target(
            name: "LorvexWidgetKitSupport",
            dependencies: ["LorvexCore"],
            resources: [.process("Resources")]
        ),
        .target(
            name: "LorvexWidgetIntents",
            dependencies: ["LorvexCore", "LorvexWidgetKitSupport"]
        ),
        .target(
            name: "LorvexWidgetViews",
            dependencies: ["LorvexCore", "LorvexWidgetKitSupport", "LorvexWidgetIntents"],
            resources: [.process("Resources")]
        ),
        .target(
            name: "LorvexWidgetExtension",
            dependencies: ["LorvexCore", "LorvexWidgetKitSupport", "LorvexWidgetViews", "LorvexWidgetIntents"]
        ),
        .target(
            name: "LorvexMobile",
            dependencies: [
                "LorvexTodayEnvironment",
                .product(name: "TaskVisualizationKit", package: "task-visualization-kit"),
                "LorvexCore",
                "LorvexRichContent",
                // Keep the native framework graph explicit for the original
                // controller metadata in RichContentSection's SwiftUI layout.
                .product(name: "HanlinChatUI", package: "HanlinSDK"),
                .product(name: "HanlinChatPresentation", package: "HanlinSDK"),
                "LorvexCloudSync",
                "LorvexMarkdownUI",
                "LorvexWidgetKitSupport",
                // MobileSettingsSections handles CloudTraversalAccountBinding
                // values surfaced by LorvexCloudSync; the type is defined in
                // LorvexSync. SwiftPM links it transitively, but the XcodeGen
                // framework build needs it declared so the iOS archive links
                // LorvexSync's type metadata (Package.swift stays in sync).
                .product(name: "LorvexSync", package: "core"),
            ],
            resources: [.process("Resources")]
        ),
        .target(
            name: "LorvexSystemIntents",
            dependencies: ["LorvexCore", "LorvexWidgetKitSupport"],
            resources: [.process("Resources")]
        ),
        .target(
            name: "LorvexWatch",
            dependencies: ["LorvexCore", "LorvexWidgetKitSupport"],
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "LorvexApple",
            dependencies: [
                "LorvexTodayEnvironment",
                "LorvexCore",
                "LorvexRichContent",
                "LorvexCloudSync",
                "LorvexMarkdownUI",
                "LorvexSystemIntents",
                "LorvexWidgetExtension",
                "LorvexWidgetKitSupport",
            ],
            resources: [.process("Resources")],
            // A debug build runs unbundled (`swift run`, the `--ui-preview`
            // capture tour), and an executable without localizations of its own
            // pins every resource bundle to English. The embedded Info.plist
            // declares the shipped languages so those runs follow
            // -AppleLanguages like the packaged app. Inside a staged Lorvex.app
            // the bundle's own Info.plist takes precedence over the section.
            linkerSettings: [
                .unsafeFlags(
                    [
                        "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                        "-Xlinker", "__info_plist",
                        "-Xlinker", "\(packageRoot)/Config/LorvexAppleSwiftPM-Info.plist",
                    ],
                    .when(configuration: .debug))
            ]
        ),
        .target(
            name: "LorvexHanlinAgent",
            dependencies: [
                "LorvexCore",
                "LorvexRichContent",
                .product(name: "HanlinHostContracts", package: "HanlinSDK"),
                .product(name: "HanlinAgentCore", package: "HanlinSDK"),
                .product(name: "HanlinPersistenceAdapters", package: "HanlinSDK"),
                .product(name: "HanlinPlatformContracts", package: "HanlinSDK"),
                .product(name: "HanlinChatCore", package: "HanlinSDK")
            ]
        ),
        .executableTarget(
            name: "LorvexMobileApp",
            dependencies: [
                "LorvexCore",
                "LorvexMobile",
                "LorvexHanlinAgent",
                .product(name: "HanlinChatUI", package: "HanlinSDK"),
                .product(name: "HanlinChatPresentation", package: "HanlinSDK"),
                .product(name: "SwiftStreamingMarkdown", package: "hanlin-streaming-markdown",
                         condition: .when(platforms: [.iOS])),
                .product(name: "HanlinChatCore", package: "HanlinSDK"),
                .product(name: "HanlinPresentationKit", package: "HanlinSDK"),
                "LorvexCloudSync",
                "LorvexSystemIntents",
                .target(name: "LorvexWidgetExtension", condition: .when(platforms: [.iOS])),
                // Lets a DEBUG launch flag host the real WidgetKit views in-app for
                // visual QA (simctl can't screenshot live widgets; ImageRenderer
                // can't materialize their Link/Button(intent:) rows).
                "LorvexWidgetViews"
            ],
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "LorvexWidgetBundle",
            dependencies: [
                "LorvexWidgetExtension"
            ],
            // The macOS widget appex ships this product's binary (see
            // build_and_run.sh: it stages LorvexWidgetBundle as the appex
            // executable). An app extension's entry point must be
            // `_NSExtensionMain` (App Store reject ITMS-90898), which a plain
            // executable target does not link; request it explicitly.
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])
            ]
        ),
        .executableTarget(
            name: "LorvexMCPHost",
            dependencies: [
                "LorvexCore",
                "LorvexRichContent",
                .product(name: "MCP", package: "swift-sdk")
            ]
        ),
        .executableTarget(
            name: "LorvexWatchApp",
            dependencies: ["LorvexWatch"]
        ),
        .executableTarget(
            name: "LorvexWatchComplication",
            dependencies: ["LorvexWatch"]
        ),
        .testTarget(
            name: "LorvexAppleTests",
            dependencies: [
                "LorvexTodayEnvironment",
                .product(name: "ZmanimTodayEnvironment", package: "Zmanim-iOS"),
                .product(name: "TaskVisualizationKit", package: "task-visualization-kit"),
                "LorvexApple",
                "LorvexCloudSync",
                "LorvexCore",
                "LorvexMarkdownUI",
                "LorvexMobile",
                .product(name: "Markdown", package: "swift-markdown"),
                "LorvexSystemIntents",
                "LorvexMCPHost",
                "LorvexWidgetExtension",
                "LorvexWidgetIntents",
                "LorvexWidgetKitSupport",
                "LorvexWidgetViews",
                "LorvexWatch",
                "LorvexWatchComplication",
                .product(name: "LorvexSync", package: "core"),
                .product(name: "LorvexDomain", package: "core"),
                .product(name: "LorvexStore", package: "core"),
                .product(name: "LorvexWorkflow", package: "core"),
                .product(name: "MCP", package: "swift-sdk")
            ]
        ),
        .testTarget(
            name: "LorvexHanlinAgentTests",
            dependencies: [
                "LorvexHanlinAgent",
                "LorvexCore",
                .product(name: "HanlinHostContracts", package: "HanlinSDK"),
                .product(name: "HanlinAgentCore", package: "HanlinSDK"),
                .product(name: "HanlinPlatformContracts", package: "HanlinSDK"),
                .product(name: "HanlinChatCore", package: "HanlinSDK"),
                .product(name: "AISDKProviderUtils", package: "swift-ai-sdk")
            ]
        ),
        .testTarget(
            name: "LorvexRichContentTests",
            dependencies: [
                "LorvexRichContent",
                "LorvexCore",
                .product(name: "HanlinPresentationKit", package: "HanlinSDK"),
                .product(name: "HanlinRichUI", package: "HanlinSDK")
            ]
        ),
        .testTarget(
            name: "LorvexCoreServiceTests",
            dependencies: [
                "LorvexCore",
                .product(name: "LorvexDomain", package: "core"),
                .product(name: "LorvexStore", package: "core"),
                .product(name: "LorvexSync", package: "core"),
                .product(name: "LorvexWorkflow", package: "core"),
                .product(name: "LorvexRuntime", package: "core")
            ]
        )
    ]
)
