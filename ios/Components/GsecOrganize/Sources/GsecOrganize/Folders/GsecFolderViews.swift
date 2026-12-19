// GSEC (L2-B): folder tabs above the room list, the folder list (create / reorder / delete) and the folder editor.
import SwiftUI

// MARK: - Tabs

/// "All" + one tab per folder, with the number of unread chats; the trailing button opens the folder list.
public struct GsecFolderTabsView: View {
    @ObservedObject var model: GsecFoldersModel

    public init(model: GsecFoldersModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                tab(title: GsecOrganizeL10n.tr("org_folder_all"), badge: 0, isSelected: model.selectedFolderID == nil) {
                    model.selectedFolderID = nil
                }
                ForEach(model.folders) { folder in
                    tab(title: folder.title, badge: model.unreadCount(in: folder), isSelected: model.selectedFolderID == folder.id) {
                        model.selectedFolderID = folder.id
                    }
                    .contextMenu {
                        Button(GsecOrganizeL10n.tr("org_folders_edit")) { model.isManaging = true }
                    }
                }
                Button {
                    model.isManaging = true
                } label: {
                    Image(systemName: model.folders.isEmpty ? "folder.badge.plus" : "slider.horizontal.3")
                        .font(.subheadline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(GsecOrganizeL10n.tr("org_folders_title"))
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.top, 8)
        .sheet(isPresented: $model.isManaging) {
            GsecFoldersManagerView(model: model)
        }
    }

    private func tab(title: String, badge: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                if badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(isSelected ? Color.white.opacity(0.25) : Color.accentColor.opacity(0.18), in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Folder list

public struct GsecFoldersManagerView: View {
    @ObservedObject var model: GsecFoldersModel
    @Environment(\.dismiss) private var dismiss
    @State private var editor: GsecFolderEditorModel?

    public init(model: GsecFoldersModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.folders) { folder in
                        Button {
                            editor = model.makeEditor(for: folder)
                        } label: {
                            HStack {
                                Image(systemName: "folder")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(folder.title)
                                        .foregroundStyle(.primary)
                                    Text(GsecOrganizeL10n.tr("org_folder_chat_count", model.chatCount(in: folder)))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onMove { model.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { offsets in
                        for index in offsets.sorted(by: >) where model.folders.indices.contains(index) {
                            model.delete(id: model.folders[index].id)
                        }
                    }
                    .moveDisabled(model.isReadOnly)
                    .deleteDisabled(model.isReadOnly)

                    if !model.isReadOnly {
                        Button {
                            editor = model.makeEditor(for: nil)
                        } label: {
                            Label(GsecOrganizeL10n.tr("org_folders_create"), systemImage: "plus")
                        }
                    }
                } header: {
                    Text(GsecOrganizeL10n.tr("org_folders_my"))
                } footer: {
                    Text(model.isReadOnly ? GsecOrganizeL10n.tr("org_folders_read_only") : GsecOrganizeL10n.tr("org_folders_footer"))
                }

                if !model.isReadOnly, !model.suggestions.isEmpty {
                    Section {
                        ForEach(model.suggestions) { suggestion in
                            HStack {
                                Text(suggestion.title)
                                Spacer()
                                Button(GsecOrganizeL10n.tr("org_folders_add")) { model.addSuggestion(suggestion) }
                                    .buttonStyle(.borderless)
                            }
                        }
                    } header: {
                        Text(GsecOrganizeL10n.tr("org_folders_suggested"))
                    }
                }
            }
            .navigationTitle(GsecOrganizeL10n.tr("org_folders_title"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(GsecOrganizeL10n.tr("org_done")) { dismiss() }
                }
                #if os(iOS)
                if !model.folders.isEmpty, !model.isReadOnly {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                }
                #endif
            }
            .sheet(item: $editor) { editor in
                GsecFolderEditorView(model: editor)
            }
            .alert(GsecOrganizeL10n.tr("org_folders_title"),
                   isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }),
                   actions: { Button(GsecOrganizeL10n.tr("org_ok")) { model.errorMessage = nil } },
                   message: { Text(model.errorMessage ?? "") })
        }
    }
}

// MARK: - Editor

public struct GsecFolderEditorView: View {
    @ObservedObject var model: GsecFolderEditorModel
    @Environment(\.dismiss) private var dismiss

    public init(model: GsecFolderEditorModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(GsecOrganizeL10n.tr("org_editor_emoji"),
                                  text: Binding(get: { model.draft.emoji ?? "" }, set: { model.draft.emoji = $0 }))
                            .frame(width: 44)
                            .multilineTextAlignment(.center)
                        TextField(GsecOrganizeL10n.tr("org_editor_name"), text: $model.draft.name)
                    }
                } header: {
                    Text(GsecOrganizeL10n.tr("org_editor_name_header"))
                }

                Section {
                    Toggle(GsecOrganizeL10n.tr("org_rule_direct"), isOn: $model.draft.includeDirect)
                    Toggle(GsecOrganizeL10n.tr("org_rule_groups"), isOn: $model.draft.includeGroups)
                    Toggle(GsecOrganizeL10n.tr("org_rule_channels"), isOn: $model.draft.includeChannels)
                    NavigationLink {
                        GsecChatPickerView(model: model, mode: .include)
                    } label: {
                        LabeledContent(GsecOrganizeL10n.tr("org_rule_include_chats"), value: "\(model.draft.includedRoomIDs.count)")
                    }
                } header: {
                    Text(GsecOrganizeL10n.tr("org_editor_include"))
                }

                Section {
                    Toggle(GsecOrganizeL10n.tr("org_rule_exclude_read"), isOn: $model.draft.excludeRead)
                    Toggle(GsecOrganizeL10n.tr("org_rule_exclude_muted"), isOn: $model.draft.excludeMuted)
                    NavigationLink {
                        GsecChatPickerView(model: model, mode: .exclude)
                    } label: {
                        LabeledContent(GsecOrganizeL10n.tr("org_rule_exclude_chats"), value: "\(model.draft.excludedRoomIDs.count)")
                    }
                } header: {
                    Text(GsecOrganizeL10n.tr("org_editor_exclude"))
                } footer: {
                    Text(model.validationMessage ?? GsecOrganizeL10n.tr("org_editor_preview", model.matchingChats.count))
                }
            }
            .navigationTitle(model.isNew ? GsecOrganizeL10n.tr("org_editor_new") : GsecOrganizeL10n.tr("org_editor_edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(GsecOrganizeL10n.tr("org_cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(GsecOrganizeL10n.tr("org_save")) {
                        if model.save() { dismiss() }
                    }
                    .disabled(!model.canSave)
                }
            }
        }
    }
}

/// Multi-select list of the user's chats for the explicit include / exclude lists.
public struct GsecChatPickerView: View {
    public enum Mode: Sendable { case include, exclude }

    @ObservedObject var model: GsecFolderEditorModel
    let mode: Mode
    @State private var query = ""

    public init(model: GsecFolderEditorModel, mode: Mode) {
        self.model = model
        self.mode = mode
    }

    private var visibleChats: [GsecChatInfo] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return model.chats }
        return model.chats.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    public var body: some View {
        List(visibleChats) { chat in
            Button {
                mode == .include ? model.toggleIncluded(chat.id) : model.toggleExcluded(chat.id)
            } label: {
                HStack {
                    Image(systemName: Self.icon(for: chat.kind))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    Text(chat.name)
                        .foregroundStyle(.primary)
                    Spacer()
                    if mode == .include ? model.isIncluded(chat.id) : model.isExcluded(chat.id) {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .searchable(text: $query)
        .navigationTitle(mode == .include ? GsecOrganizeL10n.tr("org_rule_include_chats") : GsecOrganizeL10n.tr("org_rule_exclude_chats"))
    }

    static func icon(for kind: GsecChatInfo.Kind) -> String {
        switch kind {
        case .direct: "person"
        case .group: "person.3"
        case .channel: "megaphone"
        case .saved: "bookmark"
        }
    }
}
