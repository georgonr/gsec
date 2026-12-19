// swift-tools-version: 6.0
// GSEC (L2-A): gsec lab — channels and topics as tabs.
//
// Pure Foundation + SwiftUI: event/state codecs, the channel ↔ discussion room linking, view models, views and the
// simulator gallery. The app target only adapts the Matrix SDK (rooms, timelines) to the small protocols declared
// here (GsecChannelBackend, GsecChannelCreator, GsecTopicsBackend), so all logic is tested with `swift test`.
import PackageDescription

let package = Package(
    name: "GsecRooms",
    defaultLocalization: "en",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GsecRooms", targets: ["GsecRooms"])
    ],
    dependencies: [
        .package(path: "../GsecLinks")
    ],
    targets: [
        .target(name: "GsecRooms",
                dependencies: [.product(name: "GsecLinks", package: "GsecLinks")],
                resources: [.process("Resources")]),
        .testTarget(name: "GsecRoomsTests", dependencies: ["GsecRooms"])
    ]
)
