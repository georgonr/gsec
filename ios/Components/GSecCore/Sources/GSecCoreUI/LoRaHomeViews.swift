// GSEC (LORA-PHASE2): the LoRa tab (mockups 01, 02, 03, 06, 08): the title, the device chip, “Conversations | Contacts |
// Groups | Network” and the lists; the empty state without a board.
import GSecCoreKit
import SwiftUI

/// What the home screen can do (wired by LoRaTabView).
public struct LoRaHomeActions {
    public var onChip: () -> Void = {}
    public var onConnect: () -> Void = {}
    public var onOpenConversation: (String) -> Void = { _ in }
    public var onOpenContact: (String) -> Void = { _ in }
    public var onOutOfRange: () -> Void = {}
    public var onNetworkOlder: () -> Void = {}

    public init(onChip: @escaping () -> Void = {}, onConnect: @escaping () -> Void = {},
                onOpenConversation: @escaping (String) -> Void = { _ in }, onOpenContact: @escaping (String) -> Void = { _ in },
                onOutOfRange: @escaping () -> Void = {}, onNetworkOlder: @escaping () -> Void = {}) {
        self.onChip = onChip
        self.onConnect = onConnect
        self.onOpenConversation = onOpenConversation
        self.onOpenContact = onOpenContact
        self.onOutOfRange = onOutOfRange
        self.onNetworkOlder = onNetworkOlder
    }
}

public struct LoRaHomeContent: View {
    let state: LoRaHomeState
    @Binding var segment: LoRaSegment
    @Binding var search: String
    let actions: LoRaHomeActions

    public init(state: LoRaHomeState, segment: Binding<LoRaSegment>, search: Binding<String> = .constant(""),
                actions: LoRaHomeActions = LoRaHomeActions()) {
        self.state = state
        _segment = segment
        _search = search
        self.actions = actions
    }

    public var body: some View {
        if state.isEmpty {
            LoRaEmptyState(onConnect: actions.onConnect)
        } else {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        if let chip = state.chip {
                            LoRaChip(state: chip, action: actions.onChip)
                        } else {
                            Button(GSecCoreL10n.tr("empty_connect"), action: actions.onConnect)
                                .foregroundStyle(LoRaTheme.accent)
                        }
                        if state.isBoardFull { boardFullBanner }
                        Picker("", selection: $segment) {
                            ForEach(LoRaSegment.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 8, trailing: 20))
                }
                switch segment {
                case .conversations: conversations
                case .contacts: contacts
                case .groups: groups
                case .network: network
                }
            }
            .listStyle(.plain)
        }
    }

    private var boardFullBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(GSecCoreL10n.tr("board_full_banner")).font(.subheadline.weight(.semibold))
            Button(GSecCoreL10n.tr("board_full_action"), action: actions.onOutOfRange)
                .font(.subheadline)
                .foregroundStyle(LoRaTheme.accent)
                .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.red.opacity(0.1)))
    }

    @ViewBuilder private var conversations: some View {
        if state.conversations.isEmpty {
            hint(GSecCoreL10n.tr("conversations_empty"))
        } else {
            ForEach(state.conversations) { row in
                Button { actions.onOpenConversation(row.id) } label: { LoRaConversationRow(row: row) }
                    .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var contacts: some View {
        Section {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(GSecCoreL10n.tr("contacts_search"), text: $search).loRaPlainInput()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.12)))
            .listRowSeparator(.hidden)
        }
        let rows = filtered(state.contactsInRange)
        if rows.isEmpty, state.outOfRangeCount == 0 {
            hint(GSecCoreL10n.tr("contacts_empty"))
        } else {
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { row in
                        Button { actions.onOpenContact(row.id) } label: { LoRaContactRow(row: row) }
                            .buttonStyle(.plain)
                    }
                } header: {
                    sectionHeader(GSecCoreL10n.tr("contacts_in_range"))
                }
            }
            if state.outOfRangeCount > 0 {
                LoRaDisclosureRow(title: GSecCoreL10n.tr("contacts_out_of_range_row", state.outOfRangeCount), action: actions.onOutOfRange)
            }
        }
    }

    @ViewBuilder private var groups: some View {
        if state.privateGroups.isEmpty, state.publicGroups.isEmpty {
            hint(GSecCoreL10n.tr("groups_empty"))
        } else {
            if !state.privateGroups.isEmpty {
                Section {
                    ForEach(state.privateGroups) { row in
                        Button { actions.onOpenConversation(row.id) } label: { LoRaConversationRow(row: row) }.buttonStyle(.plain)
                    }
                } header: {
                    sectionHeader(GSecCoreL10n.tr("groups_private"))
                }
            }
            if !state.publicGroups.isEmpty {
                Section {
                    ForEach(state.publicGroups) { row in
                        Button { actions.onOpenConversation(row.id) } label: { LoRaConversationRow(row: row) }.buttonStyle(.plain)
                    }
                } header: {
                    sectionHeader(GSecCoreL10n.tr("groups_public"))
                }
            }
        }
    }

    @ViewBuilder private var network: some View {
        Section {
            Text(GSecCoreL10n.tr("network_intro")).font(.subheadline).foregroundStyle(.secondary).listRowSeparator(.hidden)
        }
        if state.networkLastHour.isEmpty, state.networkLastDay.isEmpty, state.networkOlderCount == 0 {
            hint(GSecCoreL10n.tr("network_empty"))
        } else {
            if !state.networkLastHour.isEmpty {
                Section {
                    ForEach(state.networkLastHour) { LoRaNetworkRow(row: $0) }
                } header: {
                    sectionHeader(GSecCoreL10n.tr("network_last_hour", state.networkLastHour.count))
                }
            }
            if !state.networkLastDay.isEmpty {
                Section {
                    ForEach(state.networkLastDay) { LoRaNetworkRow(row: $0) }
                } header: {
                    sectionHeader(GSecCoreL10n.tr("network_last_day", state.networkLastDay.count))
                }
            }
            if state.networkOlderCount > 0 {
                LoRaDisclosureRow(title: GSecCoreL10n.tr("network_older", state.networkOlderCount), action: actions.onNetworkOlder)
            }
        }
    }

    private func filtered(_ rows: [LoRaContactRowState]) -> [LoRaContactRowState] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return rows }
        return rows.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text).font(.title3.weight(.semibold)).foregroundStyle(.primary).textCase(nil)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
            .listRowSeparator(.hidden)
    }
}

/// §12.2 no board (mockup 06).
public struct LoRaEmptyState: View {
    let onConnect: () -> Void

    public init(onConnect: @escaping () -> Void) { self.onConnect = onConnect }

    public var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    Circle().fill(LoRaTheme.accentSoft).frame(width: 112, height: 112)
                    Text("📡").font(.system(size: 52))
                }
                .padding(.top, 60)
                Text(GSecCoreL10n.tr("empty_title")).font(.title.weight(.bold)).multilineTextAlignment(.center)
                Text(GSecCoreL10n.tr("empty_body"))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(action: onConnect) {
                    Text(GSecCoreL10n.tr("empty_connect"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(LoRaTheme.accent))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                Text(GSecCoreL10n.tr("empty_hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
        }
    }
}
