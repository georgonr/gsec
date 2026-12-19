// GSEC (R-2701): localization of the community / welcome / forwarding texts (Resources/en.lproj in this package; English only).
import Foundation
import GsecRooms

/// App name shown in texts.
var communitiesAppName: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "gsec"
}

/// Localized text; `{app}` is replaced by the app name, `%1$@`… by the arguments (any value, via String(describing:)).
public func communitiesTr(_ key: String, _ args: Any...) -> String {
    let format = Bundle.module.localizedString(forKey: key, value: nil, table: nil).replacingOccurrences(of: "{app}", with: communitiesAppName)
    guard !args.isEmpty else { return format }
    return String(format: format, arguments: args.map { String(describing: $0) as NSString as CVarArg })
}

/// Plural text: `<base>_one` or `<base>_other`.
public func communitiesPlural(_ base: String, _ count: Int) -> String {
    communitiesTr("\(base)_\(GsecPlural.category(count).rawValue)", count)
}
