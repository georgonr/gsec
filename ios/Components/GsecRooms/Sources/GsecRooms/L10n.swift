// GSEC (L2-A): localization of the channel / topic texts (Resources/en.lproj/Localizable.strings in this package; English only).
import Foundation

/// App name shown in texts: "gsec" in gsec, "gsec lab" in the test app.
var roomsAppName: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "gsec"
}

/// Localized channel / topic text; `{app}` is replaced by the app name, `%1$@`… by the arguments
/// (any value, via String(describing:)). Named `roomsTr` so it never clashes with other modules' helpers.
public func roomsTr(_ key: String, _ args: Any...) -> String {
    let format = Bundle.module.localizedString(forKey: key, value: nil, table: nil).replacingOccurrences(of: "{app}", with: roomsAppName)
    guard !args.isEmpty else { return format }
    return String(format: format, arguments: args.map { String(describing: $0) as NSString as CVarArg })
}

// MARK: - GSEC (R-2701): plural forms

/// Plural categories (English): one (1) and other (0, 2, …).
public enum GsecPlural {
    public enum Category: String, Sendable {
        case one, other
    }

    public static func category(_ count: Int) -> Category {
        abs(count) == 1 ? .one : .other
    }
}

/// Localized plural text: the key `<base>_one` or `<base>_other` for `count`, with `%1$@` = count.
public func roomsPlural(_ base: String, _ count: Int) -> String {
    roomsTr("\(base)_\(GsecPlural.category(count).rawValue)", count)
}
