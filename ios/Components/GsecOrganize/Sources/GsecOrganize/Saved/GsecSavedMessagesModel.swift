// GSEC (L2-B): state of the pinned "Saved" row at the top of the room list.
import Combine
import Foundation

public struct GsecSavedRowState: Equatable, Sendable {
    public var roomID: String?
    public var lastMessage: String?
    public var lastMessageDate: Date?
    public var unreadCount: Int

    public init(roomID: String? = nil, lastMessage: String? = nil, lastMessageDate: Date? = nil, unreadCount: Int = 0) {
        self.roomID = roomID
        self.lastMessage = lastMessage
        self.lastMessageDate = lastMessageDate
        self.unreadCount = unreadCount
    }

    public var exists: Bool { roomID != nil }

    public var title: String { GsecOrganizeL10n.tr("org_saved_title") }

    public var subtitle: String {
        if !exists { return GsecOrganizeL10n.tr("org_saved_create_hint") }
        if let lastMessage, !lastMessage.isEmpty { return lastMessage }
        return GsecOrganizeL10n.tr("org_saved_empty_hint")
    }

    public func timeText(now: Date = .now, calendar: Calendar = .current) -> String? {
        guard let lastMessageDate else { return nil }
        if calendar.isDate(lastMessageDate, inSameDayAs: now) {
            return lastMessageDate.formatted(date: .omitted, time: .shortened)
        }
        return lastMessageDate.formatted(date: .numeric, time: .omitted)
    }
}

@MainActor
public final class GsecSavedMessagesModel: ObservableObject {
    @Published public private(set) var row = GsecSavedRowState()
    @Published public private(set) var isWorking = false
    @Published public var errorMessage: String?

    /// Finds (or, when `create` is true, creates) the saved room and returns its ID.
    public var resolveRoom: ((_ create: Bool) async -> String?)?
    /// Opens a room in the app.
    public var openRoom: ((String) -> Void)?

    public init(row: GsecSavedRowState = GsecSavedRowState()) {
        self.row = row
    }

    public var roomID: String? { row.roomID }

    public func update(_ newRow: GsecSavedRowState) {
        if newRow != row { row = newRow }
    }

    /// Tap on the pinned row: open the room, creating it first when there is none yet.
    public func open() {
        if let roomID = row.roomID {
            openRoom?(roomID)
            return
        }
        guard !isWorking, let resolveRoom else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            guard let roomID = await resolveRoom(true) else {
                errorMessage = GsecOrganizeL10n.tr("org_saved_create_failed")
                return
            }
            row.roomID = roomID
            openRoom?(roomID)
        }
    }
}
