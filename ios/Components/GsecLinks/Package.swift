// swift-tools-version: 6.0
// GSEC (D111): gsec links — builds the shareable https://geopot.eu/u/… and https://geopot.eu/r/… links and parses every
// link form gsec must keep opening (geopot.eu incl. the fragment form and www, old permalinks, matrix: URIs, element-style
// web client links). Pure Foundation, no Matrix SDK dependency, so it is tested locally with `swift test`.
import PackageDescription

let package = Package(
    name: "GsecLinks",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GsecLinks", targets: ["GsecLinks"])
    ],
    targets: [
        .target(name: "GsecLinks"),
        .testTarget(name: "GsecLinksTests", dependencies: ["GsecLinks"])
    ]
)
