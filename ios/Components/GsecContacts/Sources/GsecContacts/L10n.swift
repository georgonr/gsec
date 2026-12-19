// GSEC (L2-F): localization of the contact-name texts (Resources/en.lproj/Localizable.strings in this package; English only).
import Foundation

public enum GsecContactsL10n {
    /// App name shown in texts: "gsec" in gsec, "gsec lab" in the test app.
    public static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "gsec"
    }
}

/// Localized text; `{app}` is replaced by the app name, `%1$@`… by the arguments (via String(describing:)).
/// (Unique name: several gsec packages are linked into one app, each with its own helper.)
public func contactsTr(_ key: String, _ args: Any...) -> String {
    let format = Bundle.module.localizedString(forKey: key, value: nil, table: nil)
        .replacingOccurrences(of: "{app}", with: GsecContactsL10n.appName)
    guard !args.isEmpty else { return format }
    return String(format: format, arguments: args.map { String(describing: $0) as NSString as CVarArg })
}
