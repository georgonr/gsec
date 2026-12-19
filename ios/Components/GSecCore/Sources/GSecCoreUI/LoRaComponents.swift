// GSEC (LORA-PHASE2): the LoRa look (mockups 01–09): the orange accent #E8590C only inside the LoRa world, avatars with
// the 📡 badge, signal bars, the device chip, list rows.
import GSecCoreKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public enum LoRaTheme {
    /// #E8590C.
    public static let accent = Color(red: 0xE8 / 255, green: 0x59 / 255, blue: 0x0C / 255)
    public static let accentSoft = accent.opacity(0.12)
    /// The yellow caption of public groups.
    public static let warningSoft = Color.yellow.opacity(0.18)
    public static let direct = Color.green
    #if canImport(UIKit)
    static let background = Color(uiColor: .systemBackground)
    #else
    static let background = Color(nsColor: .windowBackgroundColor)
    #endif
}

extension View {
    /// An inline title on iOS (pushed screens).
    func loRaInlineTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// Hex / key input: no capitalization, no autocorrection.
    func loRaPlainInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
}

enum LoRaPasteboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
    }
}

/// A round avatar: initials (persons, with the 📡 badge), a lock (private group), # (public group) or a node symbol.
struct LoRaAvatar: View {
    let title: String
    let kind: LoRaAvatarKind
    var size: CGFloat = 52

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle().fill(color)
                content
            }
            .frame(width: size, height: size)
            if kind == .person {
                ZStack {
                    Circle().fill(LoRaTheme.background).frame(width: size * 0.42, height: size * 0.42)
                    Circle().fill(LoRaTheme.accent).frame(width: size * 0.36, height: size * 0.36)
                    Text("📡").font(.system(size: size * 0.2))
                }
                .offset(x: size * 0.06, y: size * 0.04)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .person:
            Text(initials).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(.white)
        case .privateGroup:
            Text("🔒").font(.system(size: size * 0.4))
        case .publicGroup:
            Text("#").font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(.white)
        case .repeater:
            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: size * 0.34, weight: .semibold)).foregroundStyle(.white)
        case .roomServer:
            Image(systemName: "square.grid.3x3.fill").font(.system(size: size * 0.32)).foregroundStyle(.white)
        case .sensor:
            Image(systemName: "sensor.fill").font(.system(size: size * 0.34)).foregroundStyle(.white)
        }
    }

    var initials: String {
        let words = title.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }

    private var color: Color {
        switch kind {
        case .publicGroup, .repeater: return .gray
        case .roomServer: return .purple
        case .sensor: return .orange
        case .person, .privateGroup:
            let palette: [Color] = [.teal, .brown, .indigo, .green, .cyan, .pink, .blue, .mint]
            let sum = title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
            return palette[sum % palette.count]
        }
    }
}

/// Signal bars 1…3 of 4 (green / orange / red like the mockups).
struct LoRaSignalBars: View {
    let bars: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(index < filled ? color : Color.secondary.opacity(0.3))
                    .frame(width: 4, height: CGFloat(6 + index * 3))
            }
        }
        .accessibilityHidden(true)
    }

    /// 3 bars → 4 filled, 2 → 3, 1 → 2 (a weak signal is still a signal).
    private var filled: Int { min(4, bars + 1) }

    private var color: Color {
        switch bars {
        case 3: .green
        case 2: .green
        default: .orange
        }
    }
}

/// §12.1 the device chip: dot, 📡, “Geo Blue · connected”, chevron.
struct LoRaChip: View {
    let state: LoRaChipState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill(dotColor).frame(width: 9, height: 9)
                Text("📡")
                Text(state.text)
                    .font(.body)
                    .lineLimit(1)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Capsule().fill(LoRaTheme.accentSoft))
        }
        .buttonStyle(.plain)
        .accessibilityHint(GSecCoreL10n.tr("device_title"))
    }

    private var dotColor: Color {
        switch state.phase {
        case .connected: .green
        case .connecting: .orange
        case .pairingFailed: .red
        case .disconnected, .bluetoothOff, .noDevice: .gray
        }
    }
}

/// §12.3 a conversation / group row.
struct LoRaConversationRow: View {
    let row: LoRaConversationRowState

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            LoRaAvatar(title: row.title, kind: row.avatar)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(row.title).font(.headline).lineLimit(1)
                    Spacer(minLength: 8)
                    if let time = row.time {
                        Text(time).font(.subheadline).foregroundStyle(row.unread > 0 ? LoRaTheme.accent : .secondary)
                    }
                }
                HStack(alignment: .top) {
                    preview.lineLimit(2)
                    Spacer(minLength: 8)
                    if row.unread > 0 {
                        Text("\(row.unread)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .frame(minWidth: 24, minHeight: 24)
                            .background(Capsule().fill(LoRaTheme.accent))
                    }
                }
                if let caption = row.caption {
                    Text(caption)
                        .font(.subheadline)
                        .foregroundStyle(Color(red: 0.45, green: 0.36, blue: 0.05))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(LoRaTheme.warningSoft))
                        .padding(.top, 4)
                }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var preview: Text {
        let base = Text(row.preview ?? "").foregroundColor(.secondary)
        switch row.status {
        case .none: return base
        case .delivered: return base + Text(" ✓✓").foregroundColor(.secondary)
        case .unconfirmed: return base + Text(" · ").foregroundColor(.secondary) + Text(GSecCoreL10n.tr("last_unconfirmed")).foregroundColor(.red)
        case .waiting: return base + Text(" · " + GSecCoreL10n.tr("last_waiting")).foregroundColor(.secondary)
        }
    }
}

/// §12.4 a person row: avatar, name, “3 min ago · direct”.
struct LoRaContactRow: View {
    let row: LoRaContactRowState
    var trailing: AnyView?

    var body: some View {
        HStack(spacing: 14) {
            LoRaAvatar(title: row.title, kind: .person)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).font(.headline).lineLimit(1)
                (Text(row.heard + " · ").foregroundColor(.secondary)
                    + Text(row.route).foregroundColor(row.isDirect ? LoRaTheme.direct : .secondary))
                    .font(.subheadline)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if let trailing { trailing }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// §12.5 a network row.
struct LoRaNetworkRow: View {
    let row: LoRaNetworkRowState

    var body: some View {
        HStack(spacing: 14) {
            LoRaAvatar(title: row.title, kind: row.avatar, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(row.title).font(.headline).lineLimit(1)
                    Spacer(minLength: 8)
                    if let time = row.time { Text(time).font(.subheadline).foregroundStyle(.secondary) }
                }
                HStack(spacing: 6) {
                    if let bars = row.bars { LoRaSignalBars(bars: bars) }
                    Text(row.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// A row that opens a list (“Out of range … · 4 ›”).
struct LoRaDisclosureRow: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

public extension View {
    /// The one-time notice after the switch from Meshtastic.
    func gSecCoreMigrationAlert(session: GSecCoreSession) -> some View {
        modifier(GSecCoreMigrationAlert(session: session))
    }
}

struct GSecCoreMigrationAlert: ViewModifier {
    @ObservedObject var session: GSecCoreSession

    func body(content: Content) -> some View {
        content.alert(GSecCoreL10n.tr("migration_title"),
                      isPresented: Binding(get: { session.isMigrationNoticePending },
                                           set: { if !$0 { session.dismissMigrationNotice() } })) {
            Button(GSecCoreL10n.tr("got_it")) { session.dismissMigrationNotice() }
        } message: {
            Text(GSecCoreL10n.tr("migration_body"))
        }
    }
}
