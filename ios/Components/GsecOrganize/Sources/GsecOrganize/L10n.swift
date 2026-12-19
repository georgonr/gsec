// GSEC (L2-B): localization of the organisation texts (Resources/en.lproj/Localizable.strings in this package; English only).
import Foundation

public enum GsecOrganizeL10n {
    /// App name shown in texts: "gsec" in gsec, "gsec lab" in the test app.
    public static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "gsec"
    }

    /// Localized text; `{app}` is replaced by the app name, `%1$@`… by the arguments (via String(describing:)).
    public static func tr(_ key: String, _ args: Any...) -> String {
        let format = Bundle.module.localizedString(forKey: key, value: nil, table: nil)
            .replacingOccurrences(of: "{app}", with: appName)
        guard !args.isEmpty else { return format }
        return String(format: format, arguments: args.map { String(describing: $0) as NSString as CVarArg })
    }
}
