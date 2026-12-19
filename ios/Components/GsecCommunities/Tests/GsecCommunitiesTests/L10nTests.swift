// GSEC (R-2701): only English community / welcome / forwarding texts are shipped, every key used in the code
// (package and app glue) is defined, and the plural forms are right.
import Foundation
@testable import GsecCommunities
import Testing

@Suite struct CommunitiesL10nTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let appDirs = ["../../ElementX/Sources/Other/GsecCommunities"]

    func table(_ lang: String) throws -> [String: String] {
        let url = Self.root.appendingPathComponent("Sources/GsecCommunities/Resources/\(lang).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    static func swiftFiles(_ path: String) -> [URL] {
        let url = root.appendingPathComponent(path)
        return (FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "swift" }
    }

    @Test func onlyEnglishIsShipped() throws {
        // gSec is English only: the package carries no other localization.
        let resources = Self.root.appendingPathComponent("Sources/GsecCommunities/Resources")
        let languages = try FileManager.default.contentsOfDirectory(atPath: resources.path).filter { $0.hasSuffix(".lproj") }
        #expect(languages == ["en.lproj"])
        #expect(!(try table("en")).isEmpty)
    }

    @Test func allKeysUsedInCodeExistAndAllKeysAreUsed() throws {
        let en = try table("en")
        let re = try NSRegularExpression(pattern: #"communitiesTr\("([a-z0-9_]+)""#)
        let plural = try NSRegularExpression(pattern: #"communitiesPlural\("([a-z0-9_]+)""#)
        var used = Set<String>()
        for file in Self.swiftFiles("Sources") + Self.appDirs.flatMap(Self.swiftFiles) {
            let s = try String(contentsOf: file, encoding: .utf8)
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) { used.insert(String(s[Range(m.range(at: 1), in: s)!])) }
            for m in plural.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                let base = String(s[Range(m.range(at: 1), in: s)!])
                used.formUnion(["\(base)_one", "\(base)_other"])
            }
        }
        #expect(used.subtracting(en.keys).isEmpty, "missing: \(used.subtracting(en.keys).sorted())")
        #expect(Set(en.keys).subtracting(used).isEmpty, "unused: \(Set(en.keys).subtracting(used).sorted())")
    }

    @Test func specNamesAndTexts() throws {
        let en = try table("en")
        #expect(en["community"] == "Community" && en["communities"] == "Communities")
        #expect(en["community_announcements_name"] == "Announcements")
        #expect(en["community_remove_reason"] == "Removed from the community")
        #expect(en["community_access_approval"] == "Join on approval")
        #expect(en["community_open_to_members"] == "Open to community members")
        #expect(en["welcome_title"] == "Welcome message")
        #expect(en["forwarded_from"] == "Forwarded from %1$@")
        #expect(communitiesPlural("community_members", 1) == "1 member")
        #expect(communitiesPlural("community_members", 5) == "5 members")
    }

    @MainActor @Test func galleryHasEveryScreenOnce() {
        let ids = GsecCommunitiesGallery.screens.map(\.id)
        #expect(ids.count == Set(ids).count)
        #expect(ids.count == 8)
    }
}
