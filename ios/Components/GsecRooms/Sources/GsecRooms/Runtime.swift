// GSEC (L2-A): the channel feeds and topic models of the rooms open right now, looked up by room ID from views that
// live inside the timeline's UIKit cells (where SwiftUI environment values from the room screen don't arrive).
import Combine
import Foundation

@MainActor
public final class GsecRoomsRuntime: ObservableObject {
    public static let shared = GsecRoomsRuntime()

    @Published public private(set) var channelFeeds: [String: GsecChannelFeed] = [:]
    @Published public private(set) var topicModels: [String: GsecTopicsViewModel] = [:]

    public init() { }

    public func register(_ feed: GsecChannelFeed) {
        channelFeeds[feed.channelRoomID] = feed
    }

    public func register(_ model: GsecTopicsViewModel) {
        topicModels[model.roomID] = model
    }

    /// Removes the feed / model of a room, but only if it is still the given instance (a room can be open twice,
    /// e.g. in a split view, and the second screen must keep its feed).
    public func unregister(feed: GsecChannelFeed) {
        if channelFeeds[feed.channelRoomID] === feed { channelFeeds[feed.channelRoomID] = nil }
    }

    public func unregister(topics model: GsecTopicsViewModel) {
        if topicModels[model.roomID] === model { topicModels[model.roomID] = nil }
    }

    public func feed(for roomID: String) -> GsecChannelFeed? { channelFeeds[roomID] }
}
