// GSEC (R-2701-UX C/H): help topics link to https://geopot.eu/docs/en/<slug> (gSec is English only).
import Foundation
@testable import GsecRooms
import Testing

@Suite struct HelpTests {
    @Test func topicURLs() {
        #expect(GsecHelp.topics.count == 19)
        #expect(GsecHelp.topics.first == "first-steps" && GsecHelp.topics.last == "changelog")
        #expect(GsecHelp.url(topic: "calls").absoluteString == "https://geopot.eu/docs/en/calls")
        #expect(GsecHelp.url(topic: "threads").absoluteString == "https://geopot.eu/docs/en/threads")
        #expect(GsecHelp.indexURL().absoluteString == "https://geopot.eu/docs/en/")
    }

    @Test func everyTopicHasATitle() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/GsecRooms/Resources/en.lproj/Localizable.strings")
        let table = try #require(NSDictionary(contentsOf: url) as? [String: String])
        for slug in GsecHelp.topics {
            #expect(table["help_topic_" + slug.replacingOccurrences(of: "-", with: "_")]?.isEmpty == false, "en \(slug)")
        }
        #expect(table["help_title"]?.isEmpty == false && table["help_documentation"]?.isEmpty == false)
    }
}
