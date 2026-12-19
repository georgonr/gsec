// GSEC (R-2701-UX C/H): help in the app. The content lives on the web (https://geopot.eu/docs/en/<slug>); the app
// only lists the topics and opens the pages, so no text is duplicated.
import SwiftUI

public enum GsecHelp {
    public static let baseURL = "https://geopot.eu/docs/"

    /// The topics in the order of the spec table.
    public static let topics: [String] = [
        "first-steps", "account", "verification", "chats", "groups", "channels", "communities", "threads",
        "calls", "round-video", "screen-protection", "welcome", "lora", "notifications", "desktop-web",
        "install", "privacy", "faq", "changelog"
    ]

    /// The documentation index, `https://geopot.eu/docs/en/`.
    public static func indexURL() -> URL {
        URL(string: "\(baseURL)en/")!
    }

    /// A topic page, `https://geopot.eu/docs/en/<slug>`.
    public static func url(topic slug: String) -> URL {
        URL(string: "\(baseURL)en/\(slug)")!
    }

    /// The localized title of a topic (keys `help_topic_<slug with _>`).
    public static func title(topic slug: String) -> String {
        roomsTr(titleKey(topic: slug))
    }

    static func titleKey(topic slug: String) -> String {
        "help_topic_" + slug.replacingOccurrences(of: "-", with: "_")
    }
}

/// “Help”: the topic list; a tap opens the web page (through `openURL`, i.e. the system browser).
public struct GsecHelpTopicsView: View {
    @Environment(\.openURL) private var openURL

    public init() { }

    public var body: some View {
        List {
            Section {
                ForEach(GsecHelp.topics, id: \.self) { slug in
                    Button {
                        openURL(GsecHelp.url(topic: slug))
                    } label: {
                        HStack {
                            Text(GsecHelp.title(topic: slug))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            Section {
                Button {
                    openURL(GsecHelp.indexURL())
                } label: {
                    Label(roomsTr("help_documentation"), systemImage: "book")
                }
            }
        }
        .navigationTitle(roomsTr("help_title"))
    }
}

/// The small “More in Help” link of an empty state.
public struct GsecHelpLink: View {
    @Environment(\.openURL) private var openURL
    let slug: String
    let title: String

    public init(topic slug: String, title: String = roomsTr("help_more")) {
        self.slug = slug
        self.title = title
    }

    public var body: some View {
        Button(title) {
            openURL(GsecHelp.url(topic: slug))
        }
        .font(.footnote)
    }
}

/// GSEC (R-2701-UX B5): the empty state of the thread list, with the “More in Help” link.
public struct GsecThreadsEmptyState: View {
    public init() { }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(roomsTr("threads_empty"))
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            GsecHelpLink(topic: "threads")
        }
        .padding(24)
        .frame(maxWidth: 480)
    }
}
