// swift-tools-version: 6.0
// GSEC (L2-F): gsec lab — custom contact names (nicknames). Models, codecs, the merge rule,
// name resolution, the sync engine (behind a backend protocol), view models and SwiftUI views live here (compiled and
// tested on macOS with `swift test`); the app target only has thin glue to the Matrix Rust SDK.
//
// Matrix data
//   account data  eu.geopot.gsec.private_store   {"version":1,"room_id":"!…","created_ts":…} — the room ID only
//   private room  (E2EE, only the user)         m.room.message m.notice with a neutral body +
//                 eu.geopot.gsec.nicknames        {"version":1,"names":{"@u:geopot.eu":{"name":"Janko","ts":…}},"updated_ts":…}
//                                                (Megolm-encrypted: the server never sees the names)
import PackageDescription

let package = Package(
    name: "GsecContacts",
    defaultLocalization: "en",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GsecContacts", targets: ["GsecContacts"])
    ],
    targets: [
        .target(name: "GsecContacts", resources: [.process("Resources")]),
        .testTarget(name: "GsecContactsTests", dependencies: ["GsecContacts"])
    ]
)
