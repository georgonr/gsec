// swift-tools-version: 6.0
// GSEC (L2-B): gsec lab — chat organisation: folders, saved messages and the
// no-forwarding room setting. Models, rules, codecs, view models and SwiftUI views live here
// (compiled and tested on macOS with `swift test`); the app target only has thin glue to the Matrix Rust SDK.
//
// Matrix data
//   account data  eu.geopot.gsec.folders          {"version":1,"folders":[…]} — room IDs and rules only
//   account data  eu.geopot.gsec.saved_messages   {"version":1,"room_id":"!…","created_ts":…}
//   room state    eu.geopot.gsec.no_forward       {"enabled":true|false}
import PackageDescription

let package = Package(
    name: "GsecOrganize",
    defaultLocalization: "en",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GsecOrganize", targets: ["GsecOrganize"])
    ],
    targets: [
        .target(name: "GsecOrganize", resources: [.process("Resources")]),
        .testTarget(name: "GsecOrganizeTests", dependencies: ["GsecOrganize"])
    ]
)
