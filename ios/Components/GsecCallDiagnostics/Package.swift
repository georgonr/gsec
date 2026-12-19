// swift-tools-version: 6.0
// GSEC (R-2701-IOS F): “Call diagnostics” — what the notification service extension decided for an incoming call
// (ring through CallKit or a plain notification, and why), what the app's PushKit delegate received and what CallKit
// answered. The log lives in the shared app group container (JSON lines, appended without file locks so a suspended
// process never holds one); the analysis turns it into a short, copyable report. Pure Foundation, so it is tested with `swift test` and linked by both the app and the NSE.
import PackageDescription

let package = Package(
    name: "GsecCallDiagnostics",
    platforms: [.iOS("18.5"), .macOS(.v14)],
    products: [
        .library(name: "GsecCallDiagnostics", targets: ["GsecCallDiagnostics"])
    ],
    targets: [
        .target(name: "GsecCallDiagnostics"),
        .testTarget(name: "GsecCallDiagnosticsTests", dependencies: ["GsecCallDiagnostics"])
    ]
)
