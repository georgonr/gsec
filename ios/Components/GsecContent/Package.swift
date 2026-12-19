// swift-tools-version: 6.0
// GSEC (L2c): gsec lab — content features in the timeline and composer:
//   • round video messages (front camera, press and hold, ≤ 60 s, square 384×384 H.264/AAC MP4, sent as a standard
//     encrypted m.video with MSC4546 `circle` + `eu.geopot.gsec.round_video`),
//   • trimming a recorded voice message before sending,
//   • checklists (m.text with a readable body + `eu.geopot.gsec.checklist`, ticks and additions as reactions).
// Models, codecs, encoders and SwiftUI views live here so they compile and are tested on macOS with `swift test`;
// the app target only wires them in (see the L2c report).
import PackageDescription

let package = Package(
    name: "GsecContent",
    defaultLocalization: "en",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GsecContent", targets: ["GsecContent"])
    ],
    targets: [
        .target(name: "GsecContent", resources: [.process("Resources")]),
        .testTarget(name: "GsecContentTests", dependencies: ["GsecContent"])
    ],
    swiftLanguageModes: [.v5]
)
