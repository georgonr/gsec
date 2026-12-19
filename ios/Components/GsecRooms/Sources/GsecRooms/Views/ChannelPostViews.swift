// GSEC (L2-A): what gsec lab shows in a channel — the bar above the timeline, the footer under each post and the
// comments sheet.
import SwiftUI

/// Under each post of a channel: comment count, latest comment and reactions (from the discussion room).
public struct GsecChannelPostFooterView: View {
    let summary: GsecChannelPostSummary
    let onTap: () -> Void

    public init(summary: GsecChannelPostSummary, onTap: @escaping () -> Void) {
        self.summary = summary
        self.onTap = onTap
    }

    public var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                if !summary.reactions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(summary.reactions.prefix(6)) { reaction in
                            GsecReactionChip(reaction: reaction)
                        }
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left")
                    Text(summary.commentsLabel)
                        .fontWeight(.medium)
                    if let sender = summary.latestCommentSender, let body = summary.latestCommentBody {
                        Text(verbatim: "· \(sender): \(body)")
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
                .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(roomsTr("channel_comments_a11y", summary.commentsLabel))
    }
}

/// Looks up the feed of the channel by room ID (used inside the timeline cells).
public struct GsecChannelPostFooterHost: View {
    @ObservedObject private var runtime = GsecRoomsRuntime.shared
    let roomID: String
    let post: GsecChannelPost

    public init(roomID: String, post: GsecChannelPost) {
        self.roomID = roomID
        self.post = post
    }

    public var body: some View {
        if let feed = runtime.feed(for: roomID), feed.hasDiscussion {
            FeedFooter(feed: feed, post: post)
        }
    }

    private struct FeedFooter: View {
        @ObservedObject var feed: GsecChannelFeed
        let post: GsecChannelPost

        var body: some View {
            GsecChannelPostFooterView(summary: feed.summary(for: post.eventID)) {
                feed.openComments(for: post)
            }
            .padding(5)
        }
    }
}

struct GsecReactionChip: View {
    let reaction: GsecReactionCount

    var body: some View {
        HStack(spacing: 3) {
            Text(verbatim: reaction.key)
            Text(verbatim: "\(reaction.count)")
                .font(.caption.monospacedDigit())
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(reaction.includesMe ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.15)))
        .overlay(Capsule().stroke(reaction.includesMe ? Color.accentColor : .clear, lineWidth: 1))
    }
}

/// Above the channel timeline: what this room is, member count, the discussion room.
public struct GsecChannelBanner: View {
    @ObservedObject var feed: GsecChannelFeed
    let canPost: Bool

    public init(feed: GsecChannelFeed, canPost: Bool) {
        self.feed = feed
        self.canPost = canPost
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "megaphone.fill")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(roomsTr("channel_banner_title"))
                    .font(.footnote.weight(.semibold))
                Text(canPost ? roomsTr("channel_banner_admin", feed.subscribersLabel) : roomsTr("channel_banner_member", feed.subscribersLabel))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let discussion = feed.discussionRoomID, let open = feed.openDiscussionRoom {
                Button(roomsTr("channel_banner_discussion")) { open(discussion) }
                    .font(.footnote.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// The comments sheet of one post.
public struct GsecChannelCommentsView: View {
    @ObservedObject var model: GsecChannelCommentsViewModel
    let onClose: () -> Void

    public init(model: GsecChannelCommentsViewModel, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(model.post.senderName).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(model.post.timestamp, style: .time).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(model.post.body)
                                .font(.body)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                        reactionBar
                    }

                    Section {
                        if model.isLoading, model.comments.isEmpty {
                            HStack { Spacer(); ProgressView(); Spacer() }
                        } else if model.comments.isEmpty {
                            Text(roomsTr("channel_comments_empty"))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(model.comments) { comment in
                            CommentRow(comment: comment)
                        }
                    } header: {
                        Text(roomsTr("channel_comments_title"))
                    } footer: {
                        Text(roomsTr("channel_comments_footer"))
                    }
                }
                composer
            }
            .navigationTitle(roomsTr("channel_comments_title"))
            .gsecInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(roomsTr("action_done"), action: onClose)
                }
            }
            .alert(roomsTr("channel_comments_title"),
                   isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }),
                   actions: { Button(roomsTr("action_ok")) { model.errorMessage = nil } },
                   message: { Text(model.errorMessage ?? "") })
            .task { await model.start() }
            .onDisappear { model.stop() }
        }
    }

    private var reactionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.reactions) { reaction in
                    Button { Task { await model.toggleReaction(reaction.key) } } label: { GsecReactionChip(reaction: reaction) }
                        .buttonStyle(.plain)
                }
                ForEach(GsecChannelCommentsViewModel.quickReactions.filter { key in !model.reactions.contains { $0.key == key } }, id: \.self) { key in
                    Button { Task { await model.toggleReaction(key) } } label: {
                        Text(verbatim: key)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .opacity(0.6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(roomsTr("channel_react_a11y", key))
                }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(roomsTr("channel_comment_placeholder"), text: $model.draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
            Button {
                Task { await model.send() }
            } label: {
                if model.isSending {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
            }
            .disabled(!model.canSend)
            .accessibilityLabel(roomsTr("channel_comment_send"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private struct CommentRow: View {
        let comment: GsecChannelComment

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(comment.senderName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(comment.isOwn ? Color.accentColor : .primary)
                    Spacer()
                    if comment.isPending {
                        Image(systemName: "clock").font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(comment.timestamp, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
                Text(comment.body)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 2)
        }
    }
}

/// Presents the comments sheet of the feed's opened post. Put it in a `.background` of the room screen so that the
/// room screen's identity doesn't change when the feed appears.
public struct GsecChannelCommentsHost: View {
    @ObservedObject var feed: GsecChannelFeed

    public init(feed: GsecChannelFeed) {
        self.feed = feed
    }

    public var body: some View {
        Color.clear
            .sheet(item: $feed.openedPost) { post in
                GsecChannelCommentsSheet(post: post, feed: feed)
            }
    }
}

/// Keeps the comments view model alive while the sheet is shown.
struct GsecChannelCommentsSheet: View {
    @StateObject private var model: GsecChannelCommentsViewModel
    let feed: GsecChannelFeed

    init(post: GsecChannelPost, feed: GsecChannelFeed) {
        _model = StateObject(wrappedValue: GsecChannelCommentsViewModel(post: post, feed: feed))
        self.feed = feed
    }

    var body: some View {
        GsecChannelCommentsView(model: model) { feed.openedPost = nil }
    }
}

/// Above the timeline of a discussion room: which channel it belongs to.
public struct GsecDiscussionBanner: View {
    let channelRoomID: String
    let openChannel: ((String) -> Void)?

    public init(channelRoomID: String, openChannel: ((String) -> Void)?) {
        self.channelRoomID = channelRoomID
        self.openChannel = openChannel
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .foregroundStyle(Color.accentColor)
            Text(roomsTr("discussion_banner"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let openChannel {
                Button(roomsTr("discussion_banner_open")) { openChannel(channelRoomID) }
                    .font(.footnote.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// Everything gsec lab shows above a room timeline (channel banner, discussion banner, topic tabs).
public struct GsecRoomTopBar: View {
    let feed: GsecChannelFeed?
    let canPostInChannel: Bool
    let discussionOfChannel: String?
    let topics: GsecTopicsViewModel?
    let openRoom: ((String) -> Void)?

    public init(feed: GsecChannelFeed?, canPostInChannel: Bool, discussionOfChannel: String?, topics: GsecTopicsViewModel?,
                openRoom: ((String) -> Void)?) {
        self.feed = feed
        self.canPostInChannel = canPostInChannel
        self.discussionOfChannel = discussionOfChannel
        self.topics = topics
        self.openRoom = openRoom
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let feed {
                GsecChannelBanner(feed: feed, canPost: canPostInChannel)
            } else if let discussionOfChannel {
                GsecDiscussionBanner(channelRoomID: discussionOfChannel, openChannel: openRoom)
            }
            if let topics {
                TopicsIfEnabled(model: topics)
            }
        }
    }

    private struct TopicsIfEnabled: View {
        @ObservedObject var model: GsecTopicsViewModel

        var body: some View {
            if model.isEnabled {
                GsecTopicsBar(model: model)
            }
        }
    }
}
