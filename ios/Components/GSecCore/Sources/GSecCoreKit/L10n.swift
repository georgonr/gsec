// GSEC (LORA-CORE, LORA-PHASE2): texts of LoRa (Resources/en.lproj/Localizable.strings in this package; English only).
import Foundation

public enum GSecCoreL10n {
    /// Localized text; `%1$@`… are replaced by the arguments (any value, via String(describing:)).
    public static func tr(_ key: String, _ args: Any...) -> String {
        format(key, args)
    }

    /// Plural text (one = 1, other): the key `<key>_one` or `<key>_other`; `%1$@` is the number, `%2$@`… the other
    /// arguments.
    public static func plural(_ key: String, _ count: Int, _ args: Any...) -> String {
        format("\(key)_\(pluralCategory(count))", [count] + args)
    }

    /// "one" / "other" (English plural rule).
    public static func pluralCategory(_ count: Int) -> String {
        abs(count) == 1 ? "one" : "other"
    }

    /// The bundle with the texts (tests read the .strings files through it).
    public static var bundle: Bundle { Bundle.module }

    /// The decimal separator of radio parameters and SNR.
    public static let decimalSeparator = "."

    private static func format(_ key: String, _ args: [Any]) -> String {
        let format = Bundle.module.localizedString(forKey: key, value: nil, table: nil)
        guard !args.isEmpty else { return format }
        return String(format: format, arguments: args.map { String(describing: $0) as NSString as CVarArg })
    }
}
