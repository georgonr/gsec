// swift-tools-version: 6.0
// GSEC (L2-E): gsec lab — clear chat history without leaving the chat. "Only for me" = a cutoff marker in the room
// account data (`eu.geopot.gsec.history_cleared`, synced to all own devices, only a timestamp / event ID), "for
// everyone" = redactions of own (and in a 1:1 chat, if the power levels allow, the other person's) messages through
// the client-server API, in batches with progress and rate-limit handling, then the same marker.
// Pure Foundation / SwiftUI, no Matrix SDK dependency, so everything is tested with `swift test`.
import PackageDescription

let package = Package(
    name: "GsecHistory",
    defaultLocalization: "en",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GsecHistory", targets: ["GsecHistory"])
    ],
    targets: [
        .target(name: "GsecHistory", resources: [.process("Resources")]),
        .testTarget(name: "GsecHistoryTests", dependencies: ["GsecHistory"])
    ]
)
