// swift-tools-version: 6.0
// GSEC (LORA-CORE): gsec LoRa over gSecCore radios — the MeshCore companion protocol over Bluetooth LE.
// Spec: lora-work/SPEC.md (shared with Android, formats byte for byte). Radio ground truth: the gSecCore firmware
// (fork of MeshCore v1.19.0), examples/companion_radio/MyMesh.cpp.
//
// Phase 2 (LORA-PHASE2): ~/Developer/gsec/docs/design/lora-faza2-spec.md — LoRa is its own world (contacts,
// conversations, groups, network), nothing of it in the Matrix chats.
//
// Modules
//   GSecCoreKit  Foundation (+ Combine, SQLite3, CryptoKit): frame codec, client (request queue, handshake, pushes),
//                the account's SQLite database (schema v1) and the migration of the phase-1 JSON, the send state
//                machine, contacts / heard / network, groups (MeshCore channels), QR links, the hidden gsec card,
//                Slovak preset, battery, texts. Everything is tested with `swift test` on the Mac.
//   GSecCoreUI   CoreBluetooth transport (Nordic UART service, state restoration) and the SwiftUI screens of the LoRa
//                tab (mockups 01–09). The app target only adapts the Matrix SDK to GSecCoreMatrixBridge.
import PackageDescription

let package = Package(
    name: "GSecCore",
    defaultLocalization: "en",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GSecCoreKit", targets: ["GSecCoreKit"]),
        .library(name: "GSecCoreUI", targets: ["GSecCoreUI"])
    ],
    dependencies: [
        // GSEC (LORA-UI): only for the GSecCoreUISnapshotTests target (renders the LoRa screens to PNG on the iOS
        // simulator). Same exact version as the app (project.yml), or the app's package graph cannot resolve.
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", exact: "1.19.7")
    ],
    targets: [
        .target(name: "GSecCoreKit", resources: [.process("Resources")]),
        .target(name: "GSecCoreUI", dependencies: ["GSecCoreKit"]),
        .testTarget(name: "GSecCoreKitTests", dependencies: ["GSecCoreKit", "GSecCoreUI"]),
        .testTarget(name: "GSecCoreUISnapshotTests", dependencies: [
            "GSecCoreKit",
            "GSecCoreUI",
            // iOS only: SnapshotTesting needs XCTest, which `swift test` with the Command Line Tools on the Mac lacks.
            .product(name: "SnapshotTesting", package: "swift-snapshot-testing", condition: .when(platforms: [.iOS]))
        ])
    ]
)
