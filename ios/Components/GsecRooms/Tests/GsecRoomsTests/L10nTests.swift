// GSEC (L2-A): only English channel / topic texts are shipped, every key used in the code (package and app glue) is
// defined, and no user-facing text is hard-coded.
import Foundation
@testable import GsecRooms
import Testing

@Suite struct RoomsL10nTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// App-target files that use `roomsTr` (GSEC L2-A glue).
    static let appFiles = ["../../ElementX/Sources/Other/GsecRooms/GsecRoomsGlue.swift",
                           "../../ElementX/Sources/Screens/HomeScreen/View/HomeScreen.swift"]

    func table(_ lang: String) throws -> [String: String] {
        let url = Self.root.appendingPathComponent("Sources/GsecRooms/Resources/\(lang).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    static func swiftFiles(_ path: String) -> [URL] {
        let url = root.appendingPathComponent(path)
        if url.pathExtension == "swift" { return FileManager.default.fileExists(atPath: url.path) ? [url] : [] }
        return (FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "swift" }
    }

    @Test func onlyEnglishIsShipped() throws {
        // gSec is English only: the package carries no other localization.
        let resources = Self.root.appendingPathComponent("Sources/GsecRooms/Resources")
        let languages = try FileManager.default.contentsOfDirectory(atPath: resources.path).filter { $0.hasSuffix(".lproj") }
        #expect(languages == ["en.lproj"])
        #expect(!(try table("en")).isEmpty)
    }

    @Test func allKeysUsedInCodeExistAndAllKeysAreUsed() throws {
        let en = try table("en")
        let re = try NSRegularExpression(pattern: #"roomsTr\("([a-z0-9_]+)""#)
        let plural = try NSRegularExpression(pattern: #"roomsPlural\("([a-z0-9_]+)""#)
        var used = Set<String>()
        for file in Self.swiftFiles("Sources") + Self.appFiles.flatMap(Self.swiftFiles) {
            let s = try String(contentsOf: file, encoding: .utf8)
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) { used.insert(String(s[Range(m.range(at: 1), in: s)!])) }
            // GSEC (R-2701): roomsPlural("base", n) uses base_one / base_other.
            for m in plural.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                let base = String(s[Range(m.range(at: 1), in: s)!])
                used.formUnion(["\(base)_one", "\(base)_other"])
            }
        }
        // GSEC (R-2701-UX C/H): the help topic titles are looked up by slug.
        used.formUnion(GsecHelp.topics.map { GsecHelp.titleKey(topic: $0) })
        #expect(used.count > 60)
        #expect(used.subtracting(en.keys).isEmpty, "missing: \(used.subtracting(en.keys).sorted())")
        #expect(Set(en.keys).subtracting(used).isEmpty, "unused: \(Set(en.keys).subtracting(used).sorted())")
        #expect(roomsPlural("channel_comments", 3).contains("3"))
    }

    /// The app recognises anchors in the discussion timeline by this prefix before parsing their JSON.
    @Test func anchorBodyStartsWithTheSpeechBalloon() throws {
        #expect(try table("en")["channel_anchor_body"]?.hasPrefix("💬") == true)
    }
}

@Suite struct RoomsNoHardcodedTextTests {
    /// Gallery.swift holds mock chat CONTENT (what users would type), not UI texts, so it is exempt.
    static let exempt: Set<String> = ["Gallery.swift"]

    static func files() -> [URL] {
        // Only gsec lab L2-A code: the existing app files (e.g. HomeScreen.swift with its "LoRa" label) are not ours.
        (RoomsL10nTests.swiftFiles("Sources") + RoomsL10nTests.swiftFiles("../../ElementX/Sources/Other/GsecRooms"))
            .filter { !exempt.contains($0.lastPathComponent) }
    }

    @Test func noSlovakLiteralsOutsideTheStringsFiles() throws {
        let literal = try NSRegularExpression(pattern: #""(?:[^"\\\n]|\\.)*""#)
        let slovak = try NSRegularExpression(pattern: "[áäčďéíĺľňóôŕšťúýžÁČĎÉÍĽŇÓŠŤÚÝŽ]")
        var hits: [String] = []
        for f in Self.files() {
            for (i, line) in try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                for m in literal.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let lit = String(line[Range(m.range, in: line)!])
                    if slovak.firstMatch(in: lit, range: NSRange(lit.startIndex..., in: lit)) != nil { hits.append("\(f.lastPathComponent):\(i + 1) \(lit)") }
                }
            }
        }
        #expect(hits.isEmpty, "hardcoded Slovak: \(hits)")
    }

    /// A word-bearing literal passed straight to a SwiftUI text API must go through roomsTr.
    @Test func viewTextsAreLocalized() throws {
        let call = try NSRegularExpression(pattern: #"(?:Text|Label|Button|navigationTitle|LabeledContent|Section|TextField|Toggle|accessibilityLabel)\(\s*"((?:[^"\\\n]|\\.)*)""#)
        var hits: [String] = []
        for f in Self.files() {
            for (i, line) in try String(contentsOf: f, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                for m in call.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    var lit = String(line[Range(m.range(at: 1), in: line)!])
                    lit = lit.replacingOccurrences(of: #"\\\([^)]*\)+"#, with: "", options: .regularExpression)
                    if lit.range(of: "[A-Za-z]{2,}", options: .regularExpression) != nil { hits.append("\(f.lastPathComponent):\(i + 1) \(lit)") }
                }
            }
        }
        #expect(hits.isEmpty, "unlocalized view texts: \(hits)")
    }

    // MARK: GSEC (R-2701): plural forms (B2 subscribers, B4 comments)

    @Test func englishPluralCategories() {
        #expect(GsecPlural.category(1) == .one)
        #expect(GsecPlural.category(-1) == .one)
        #expect(GsecPlural.category(2) == .other)
        #expect(GsecPlural.category(0) == .other)
    }

    @Test func englishPluralTexts() throws {
        let en = try RoomsL10nTests().table("en")
        func fill(_ s: String?, _ n: Int) -> String { (s ?? "").replacingOccurrences(of: "%1$@", with: "\(n)") }
        #expect(fill(en["channel_comments_one"], 1) == "1 comment")
        #expect(fill(en["channel_comments_other"], 7) == "7 comments")
        #expect(en["channel_comments_none"] == "Comment")
        #expect(fill(en["channel_subscribers_one"], 1) == "1 subscriber")
        #expect(fill(en["channel_subscribers_other"], 12) == "12 subscribers")
    }

    @Test func commentsLabelUsesPluralForms() {
        #expect(GsecChannelPostSummary.empty.commentsLabel == roomsTr("channel_comments_none"))
        let one = GsecChannelPostSummary(anchorEventID: "$a", commentCount: 1, reactions: [])
        #expect(one.commentsLabel == roomsPlural("channel_comments", 1))
        #expect(one.commentsLabel.contains("1"))
        #expect(roomsPlural("channel_comments", 3) == roomsTr("channel_comments_other", 3))
    }
}
