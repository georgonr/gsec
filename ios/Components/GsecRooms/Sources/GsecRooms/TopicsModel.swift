// GSEC (L2-A): the topic tabs of one group.
import Combine
import Foundation

/// What the topic tabs need from the Matrix SDK (implemented in the app).
@MainActor
public protocol GsecTopicsBackend: AnyObject {
    var ownUserID: String { get }
    /// Whether the user may change room state (enable topics, close others' topics).
    var canManageTopics: Bool { get }
    /// Sends an m.room.message content into the group, returns the event ID.
    func sendMessage(contentJSON: String) async -> String?
    func sendTopicsState(contentJSON: String) async -> Bool
    /// Shows the thread of a topic (Element's thread screen).
    func openThread(rootEventID: String)
}

@MainActor
public final class GsecTopicsViewModel: ObservableObject {
    public enum Editor: Identifiable, Equatable {
        case create
        case rename(GsecTopic)
        public var id: String {
            switch self {
            case .create: "create"
            case .rename(let topic): "rename-" + topic.rootEventID
            }
        }
    }

    public let roomID: String
    @Published public private(set) var state: GsecTopicsState
    @Published public private(set) var topics: [GsecTopic]
    @Published public var showClosed = false
    @Published public var editor: Editor?
    @Published public var editorTitle = ""
    @Published public private(set) var isWorking = false
    @Published public var errorMessage: String?

    public weak var backend: GsecTopicsBackend?
    private let registry: GsecRoomsRegistry
    private var lastObserved: [GsecTopicObservation] = []

    public init(roomID: String, state: GsecTopicsState, registry: GsecRoomsRegistry = .shared) {
        self.roomID = roomID
        self.state = state
        self.registry = registry
        topics = GsecTopicMerge.merge(known: registry.topics(in: roomID), observed: [], state: state)
    }

    /// Mock data for previews and the gallery.
    public init(roomID: String, state: GsecTopicsState, topics: [GsecTopic], registry: GsecRoomsRegistry) {
        self.roomID = roomID
        self.state = state
        self.registry = registry
        self.topics = topics.sorted(by: GsecTopicMerge.tabOrder)
    }

    public var isEnabled: Bool { state.enabled }

    public var visibleTopics: [GsecTopic] {
        showClosed ? topics : topics.filter { !$0.isClosed }
    }

    public var closedCount: Int { topics.filter(\.isClosed).count }

    public func update(state: GsecTopicsState) {
        guard state != self.state else { return }
        self.state = state
        registry.setTopicsEnabled(state.enabled, in: roomID)
        recompute()
    }

    public func update(observed: [GsecTopicObservation]) {
        guard observed != lastObserved else { return }
        lastObserved = observed
        recompute()
    }

    private func recompute() {
        let merged = GsecTopicMerge.merge(known: registry.topics(in: roomID), observed: lastObserved, state: state)
        registry.storeTopics(merged, in: roomID)
        if merged != topics { topics = merged }
    }

    // MARK: - Permissions

    public func canRename(_ topic: GsecTopic) -> Bool {
        topic.senderID == backend?.ownUserID
    }

    public func canToggleClosed(_ topic: GsecTopic) -> Bool {
        if topic.closedByAdmin { return backend?.canManageTopics ?? false }
        return canRename(topic) || (backend?.canManageTopics ?? false)
    }

    // MARK: - Actions

    public func select(_ topic: GsecTopic) {
        backend?.openThread(rootEventID: topic.rootEventID)
    }

    public func beginCreate() {
        editorTitle = ""
        editor = .create
    }

    public func beginRename(_ topic: GsecTopic) {
        editorTitle = topic.title
        editor = .rename(topic)
    }

    public var canSaveEditor: Bool {
        !isWorking && !GsecTopicCodec.normalizedTitle(editorTitle).isEmpty
    }

    public func saveEditor() async {
        guard let editor, canSaveEditor, let backend else { return }
        let title = GsecTopicCodec.normalizedTitle(editorTitle)
        isWorking = true
        defer { isWorking = false }
        switch editor {
        case .create:
            guard let eventID = await backend.sendMessage(contentJSON: GsecJSON.string(GsecTopicCodec.rootContent(title: title))) else {
                errorMessage = roomsTr("topics_failed")
                return
            }
            let topic = GsecTopic(rootEventID: eventID, title: title, senderID: backend.ownUserID, createdAt: .now)
            registry.storeTopics(registry.topics(in: roomID) + [topic], in: roomID)
            recompute()
            self.editor = nil
            backend.openThread(rootEventID: eventID)
        case .rename(let topic):
            let content = GsecTopicCodec.editContent(rootEventID: topic.rootEventID, title: title, closed: topic.closedByAuthor)
            if await backend.sendMessage(contentJSON: GsecJSON.string(content)) != nil {
                self.editor = nil
            } else {
                errorMessage = roomsTr("topics_failed")
            }
        }
    }

    public func setClosed(_ closed: Bool, topic: GsecTopic) async {
        guard let backend else { return }
        isWorking = true
        defer { isWorking = false }
        let ok: Bool
        if topic.senderID == backend.ownUserID, !topic.closedByAdmin {
            let content = GsecTopicCodec.editContent(rootEventID: topic.rootEventID, title: topic.title, closed: closed)
            ok = await backend.sendMessage(contentJSON: GsecJSON.string(content)) != nil
        } else if backend.canManageTopics {
            let newState = state.settingClosed(closed, rootEventID: topic.rootEventID)
            ok = await backend.sendTopicsState(contentJSON: newState.json)
            if ok { update(state: newState) }
        } else {
            ok = false
        }
        if !ok { errorMessage = roomsTr("topics_failed") }
    }

    /// Room details toggle (admins only).
    public func setEnabled(_ enabled: Bool) async {
        guard let backend, backend.canManageTopics else { return }
        var newState = state
        newState.enabled = enabled
        isWorking = true
        defer { isWorking = false }
        if await backend.sendTopicsState(contentJSON: newState.json) {
            update(state: newState)
        } else {
            errorMessage = roomsTr("topics_failed")
        }
    }
}
