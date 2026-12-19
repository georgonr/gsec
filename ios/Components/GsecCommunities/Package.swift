// swift-tools-version: 6.0
// GSEC (R-2701): gsec 27.01 — communities (Komunity = Matrix spaces with an announcements channel), the welcome message,
// forwarding a channel post with its source.
//
// Pure Foundation + SwiftUI: codecs, creation / membership / moderation flows over small protocols, view models, views
// and the simulator gallery. The app target adapts the Matrix SDK to the protocols declared here, so all logic is
// tested with `swift test`.
import PackageDescription

let package = Package(
    name: "GsecCommunities",
    defaultLocalization: "en",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GsecCommunities", targets: ["GsecCommunities"])
    ],
    dependencies: [
        .package(path: "../GsecLinks"),
        .package(path: "../GsecRooms")
    ],
    targets: [
        .target(name: "GsecCommunities",
                dependencies: [.product(name: "GsecLinks", package: "GsecLinks"),
                               .product(name: "GsecRooms", package: "GsecRooms")],
                resources: [.process("Resources")]),
        .testTarget(name: "GsecCommunitiesTests", dependencies: ["GsecCommunities"])
    ]
)
