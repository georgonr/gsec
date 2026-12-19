// GSEC (L2c): localization of the gsec lab content texts (Resources/en.lproj/Localizable.strings in this package; English only).
import Foundation

/// App name shown in texts: "gsec" in gsec, "gsec lab" in the test app.
public var gsecContentAppName: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "gsec"
}

/// Localized text; `{app}` is replaced by the app name, `%1$@`… by the arguments (any value, via String(describing:)).
/// Named `gsecContentTr` (not a generic `gsecTr`) so the app can import several gsec modules without clashes.
public func gsecContentTr(_ key: String, _ args: Any...) -> String {
    let format = Bundle.module.localizedString(forKey: key, value: nil, table: nil)
        .replacingOccurrences(of: "{app}", with: gsecContentAppName)
    guard !args.isEmpty else { return format }
    return String(format: format, arguments: args.map { String(describing: $0) as NSString as CVarArg })
}
