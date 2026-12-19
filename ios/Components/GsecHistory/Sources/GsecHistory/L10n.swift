// GSEC (L2-E): localization of the clear-history texts (Resources/en.lproj/Localizable.strings in this package; English only).
import Foundation

/// App name shown in texts: "gsec" in gsec, "gsec lab" in the test app.
public var gsecHistoryAppName: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "gsec"
}

/// Localized text; `{app}` is replaced by the app name, `%1$@`… by the arguments (any value, via String(describing:)).
public func historyTr(_ key: String, _ args: Any...) -> String {
    let format = Bundle.module.localizedString(forKey: key, value: nil, table: nil)
        .replacingOccurrences(of: "{app}", with: gsecHistoryAppName)
    guard !args.isEmpty else { return format }
    return String(format: format, arguments: args.map { String(describing: $0) as NSString as CVarArg })
}
