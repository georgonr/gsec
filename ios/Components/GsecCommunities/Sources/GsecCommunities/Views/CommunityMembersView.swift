// GSEC (R-2701): "Members and admins" of a community — the admins (PL 100 in the space), make / remove admin, and
// "Remove from community" (kick from every child room where possible, then from the space), with the rooms that failed.
import SwiftUI

public struct GsecCommunityMember: Identifiable, Hashable, Sendable {
    public var id: String { userID }
    public var userID: String
    public var displayName: String?
    public var powerLevel: Int
    public var isSelf: Bool

    public init(userID: String, displayName: String?, powerLevel: Int, isSelf: Bool) {
        self.userID = userID
        self.displayName = displayName
        self.powerLevel = powerLevel
        self.isSelf = isSelf
    }

    public var isAdmin: Bool { powerLevel >= GsecCommunitySpecs.adminLevel }
    public var name: String { displayName.flatMap { $0.isEmpty ? nil : $0 } ?? userID }
}

@MainActor
public final class GsecCommunityMembersModel: ObservableObject {
    @Published public var members: [GsecCommunityMember]
    /// The own user is an admin of the space (PL 100).
    @Published public var canManage: Bool
    @Published public private(set) var workingUserID: String?
    @Published public var resultMessage: String?
    @Published public var confirmRemoval: GsecCommunityMember?

    public let space: GsecCommunityRoomRef
    public weak var backend: GsecCommunityModerationBackend?
    /// The community's rooms the own user is in (children + discussion rooms of channels), loaded on demand.
    public var children: () async -> [GsecCommunityRoomRef] = { [] }
    /// Reloads `members` after a change.
    public var reload: (() async -> Void)?

    public init(space: GsecCommunityRoomRef, members: [GsecCommunityMember], canManage: Bool) {
        self.space = space
        self.members = members
        self.canManage = canManage
    }

    public var admins: [GsecCommunityMember] { sorted(members.filter(\.isAdmin)) }
    public var others: [GsecCommunityMember] { sorted(members.filter { !$0.isAdmin }) }

    public func setAdmin(_ member: GsecCommunityMember, isAdmin: Bool) async {
        guard let backend, workingUserID == nil else { return }
        workingUserID = member.userID
        defer { workingUserID = nil }
        let result = await GsecCommunityModeration.setAdmin(member.userID, isAdmin: isAdmin, space: space,
                                                            children: await children(), backend: backend)
        report(result)
        await reload?()
    }

    public func remove(_ member: GsecCommunityMember) async {
        guard let backend, workingUserID == nil else { return }
        workingUserID = member.userID
        defer { workingUserID = nil }
        let result = await GsecCommunityModeration.removeFromCommunity(member.userID, space: space, children: await children(), backend: backend)
        report(result)
        await reload?()
    }

    func report(_ result: GsecModerationResult) {
        resultMessage = Self.message(for: result)
    }

    static func message(for result: GsecModerationResult) -> String {
        guard !result.isComplete else { return communitiesTr("community_result_done") }
        return communitiesTr("community_result_failed", result.failed.map(\.name).joined(separator: ", "))
    }

    private func sorted(_ members: [GsecCommunityMember]) -> [GsecCommunityMember] {
        members.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

public struct GsecCommunityMembersView: View {
    @ObservedObject var model: GsecCommunityMembersModel
    let onDone: () -> Void

    public init(model: GsecCommunityMembersModel, onDone: @escaping () -> Void) {
        self.model = model
        self.onDone = onDone
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.admins) { row($0) }
                } header: {
                    Text(communitiesTr("community_admins"))
                } footer: {
                    Text(communitiesTr("community_admins_footer"))
                }
                if !model.others.isEmpty {
                    Section(communitiesTr("community_members")) {
                        ForEach(model.others) { row($0) }
                    }
                }
            }
            .navigationTitle(communitiesTr("community_members_manage"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(communitiesTr("action_done"), action: onDone)
                }
            }
            .confirmationDialog(model.confirmRemoval.map { communitiesTr("community_remove_confirm_title", $0.name) } ?? "",
                                isPresented: Binding(get: { model.confirmRemoval != nil }, set: { if !$0 { model.confirmRemoval = nil } }),
                                titleVisibility: .visible,
                                presenting: model.confirmRemoval) { member in
                Button(communitiesTr("community_remove_member"), role: .destructive) {
                    Task { await model.remove(member) }
                }
                Button(communitiesTr("action_cancel"), role: .cancel) { }
            } message: { _ in
                Text(communitiesTr("community_remove_confirm_message"))
            }
            .alert(communitiesTr("community_members_manage"),
                   isPresented: Binding(get: { model.resultMessage != nil }, set: { if !$0 { model.resultMessage = nil } }),
                   actions: { Button(communitiesTr("action_ok")) { model.resultMessage = nil } },
                   message: { Text(model.resultMessage ?? "") })
        }
    }

    private func row(_ member: GsecCommunityMember) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(member.isSelf ? "\(member.name) (\(communitiesTr("community_you")))" : member.name)
                    .lineLimit(1)
                Text(member.userID).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if model.workingUserID == member.userID {
                ProgressView()
            } else if member.isAdmin {
                Text(communitiesTr("community_admin_badge")).font(.footnote).foregroundStyle(.secondary)
            }
            if model.canManage, !member.isSelf {
                Menu {
                    if member.isAdmin {
                        Button { Task { await model.setAdmin(member, isAdmin: false) } } label: {
                            Label(communitiesTr("community_remove_admin"), systemImage: "person.badge.minus")
                        }
                    } else {
                        Button { Task { await model.setAdmin(member, isAdmin: true) } } label: {
                            Label(communitiesTr("community_make_admin"), systemImage: "person.badge.shield.checkmark")
                        }
                    }
                    Button(role: .destructive) { model.confirmRemoval = member } label: {
                        Label(communitiesTr("community_remove_member"), systemImage: "person.fill.xmark")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .disabled(model.workingUserID != nil)
            }
        }
    }
}
