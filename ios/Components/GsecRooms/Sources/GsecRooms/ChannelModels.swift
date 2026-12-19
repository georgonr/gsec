// GSEC (L2-A): channel posts, anchors, comments and the per-post summary shown under each post.
import Foundation

/// A post in the channel room (any message-like event an admin sent).
public struct GsecChannelPost: Identifiable, Hashable, Sendable {
    public var id: String { eventID }
    public var eventID: String
    public var senderName: String
    public var body: String
    public var timestamp: Date

    public init(eventID: String, senderName: String, body: String, timestamp: Date) {
        self.eventID = eventID
        self.senderName = senderName
        self.body = body
        self.timestamp = timestamp
    }
}

public struct GsecReactionCount: Hashable, Sendable, Identifiable {
    public var id: String { key }
    public var key: String
    public var count: Int
    public var includesMe: Bool

    public init(key: String, count: Int, includesMe: Bool) {
        self.key = key
        self.count = count
        self.includesMe = includesMe
    }
}

/// An anchor message in the discussion room as seen in its timeline.
public struct GsecChannelAnchor: Hashable, Sendable {
    public var eventID: String
    public var post: GsecChannelPostRef
    public var timestamp: Date
    public var replyCount: Int
    public var reactions: [GsecReactionCount]
    public var latestCommentSender: String?
    public var latestCommentBody: String?

    public init(eventID: String, post: GsecChannelPostRef, timestamp: Date, replyCount: Int = 0,
                reactions: [GsecReactionCount] = [], latestCommentSender: String? = nil, latestCommentBody: String? = nil) {
        self.eventID = eventID
        self.post = post
        self.timestamp = timestamp
        self.replyCount = replyCount
        self.reactions = reactions
        self.latestCommentSender = latestCommentSender
        self.latestCommentBody = latestCommentBody
    }

    /// Reads an anchor from a discussion room message content (the timeline item's original JSON).
    public static func parse(eventID: String, eventJSON: String?, timestamp: Date, replyCount: Int = 0,
                             reactions: [GsecReactionCount] = []) -> GsecChannelAnchor? {
        guard let content = GsecJSON.content(ofEvent: eventJSON), let ref = GsecChannelPostRef(messageContent: content) else { return nil }
        return GsecChannelAnchor(eventID: eventID, post: ref, timestamp: timestamp, replyCount: replyCount, reactions: reactions)
    }
}

/// What gsec lab shows under a channel post.
public struct GsecChannelPostSummary: Equatable, Sendable {
    /// The anchor that comments go to (nil until someone comments or reacts).
    public var anchorEventID: String?
    public var commentCount: Int
    public var reactions: [GsecReactionCount]
    public var latestCommentSender: String?
    public var latestCommentBody: String?

    public static let empty = GsecChannelPostSummary(anchorEventID: nil, commentCount: 0, reactions: [])

    public init(anchorEventID: String?, commentCount: Int, reactions: [GsecReactionCount],
                latestCommentSender: String? = nil, latestCommentBody: String? = nil) {
        self.anchorEventID = anchorEventID
        self.commentCount = commentCount
        self.reactions = reactions
        self.latestCommentSender = latestCommentSender
        self.latestCommentBody = latestCommentBody
    }

    /// "Comment" for none, then "1 comment", "5 comments" (GSEC R-2701 B4).
    public var commentsLabel: String {
        commentCount == 0 ? roomsTr("channel_comments_none") : roomsPlural("channel_comments", commentCount)
    }
}

public enum GsecChannelMerge {
    /// One summary per channel post. When two people created an anchor for the same post at the same time, the
    /// earliest anchor (then the smaller event ID) wins: comments and reactions are read from it and new ones go to it.
    public static func summaries(anchors: [GsecChannelAnchor], channelRoomID: String) -> [String: GsecChannelPostSummary] {
        var canonical: [String: GsecChannelAnchor] = [:]
        for anchor in anchors where anchor.post.roomID == channelRoomID {
            if let existing = canonical[anchor.post.eventID] {
                if (anchor.timestamp, anchor.eventID) < (existing.timestamp, existing.eventID) {
                    canonical[anchor.post.eventID] = anchor
                }
            } else {
                canonical[anchor.post.eventID] = anchor
            }
        }
        return canonical.mapValues { anchor in
            GsecChannelPostSummary(anchorEventID: anchor.eventID,
                                   commentCount: anchor.replyCount,
                                   reactions: sortedReactions(anchor.reactions),
                                   latestCommentSender: anchor.latestCommentSender,
                                   latestCommentBody: anchor.latestCommentBody)
        }
    }

    public static func sortedReactions(_ reactions: [GsecReactionCount]) -> [GsecReactionCount] {
        reactions.filter { $0.count > 0 }.sorted { ($0.count, $1.key) > ($1.count, $0.key) }
    }
}

/// A comment (thread reply to the anchor) in the comments sheet.
public struct GsecChannelComment: Identifiable, Hashable, Sendable {
    public var id: String
    public var senderID: String
    public var senderName: String
    public var body: String
    public var timestamp: Date
    public var isOwn: Bool
    /// Still being sent (local echo).
    public var isPending: Bool

    public init(id: String, senderID: String, senderName: String, body: String, timestamp: Date, isOwn: Bool, isPending: Bool = false) {
        self.id = id
        self.senderID = senderID
        self.senderName = senderName
        self.body = body
        self.timestamp = timestamp
        self.isOwn = isOwn
        self.isPending = isPending
    }
}

/// The comment thread of one anchor, as delivered by the app (thread timeline of the discussion room).
public struct GsecChannelThread: Equatable, Sendable {
    public var comments: [GsecChannelComment]
    /// Reactions on the anchor (= on the post).
    public var reactions: [GsecReactionCount]

    public init(comments: [GsecChannelComment], reactions: [GsecReactionCount]) {
        self.comments = comments
        self.reactions = reactions
    }
}
