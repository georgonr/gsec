// GSEC (LORA-PHASE2): a LoRa conversation (mockup 04, §12.6): header with the route, the “LoRa only” banner, bubbles
// with the send state, “Retry”, and the composer with the byte counter (§3.6). Text only.
import GSecCoreKit
import SwiftUI

public struct LoRaConversationActions {
    public var onSend: (String) -> Void = { _ in }
    public var onRetry: (String) -> Void = { _ in }
    public var onDelete: (String) -> Void = { _ in }
    public var onInfo: () -> Void = {}
    public var onAcknowledgePublic: () -> Void = {}

    public init(onSend: @escaping (String) -> Void = { _ in }, onRetry: @escaping (String) -> Void = { _ in },
                onDelete: @escaping (String) -> Void = { _ in }, onInfo: @escaping () -> Void = {},
                onAcknowledgePublic: @escaping () -> Void = {}) {
        self.onSend = onSend
        self.onRetry = onRetry
        self.onDelete = onDelete
        self.onInfo = onInfo
        self.onAcknowledgePublic = onAcknowledgePublic
    }
}

public struct LoRaConversationContent: View {
    let state: LoRaConversationScreenState
    @Binding var text: String
    let actions: LoRaConversationActions

    public init(state: LoRaConversationScreenState, text: Binding<String>, actions: LoRaConversationActions = LoRaConversationActions()) {
        self.state = state
        _text = text
        self.actions = actions
    }

    public var body: some View {
        VStack(spacing: 0) {
            Text(GSecCoreL10n.tr("conv_banner"))
                .font(.subheadline)
                .foregroundStyle(Color(red: 0.55, green: 0.25, blue: 0.05))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(LoRaTheme.accentSoft)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(state.bubbles) { bubble in
                            if let day = bubble.dayHeader {
                                Text(day).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.vertical, 8)
                            }
                            LoRaBubble(bubble: bubble, onRetry: { actions.onRetry(bubble.id) }, onDelete: { actions.onDelete(bubble.id) })
                                .id(bubble.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .onAppear { if let last = state.bubbles.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                .onChange(of: state.bubbles.count) { _, _ in
                    if let last = state.bubbles.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            if state.isWritable {
                LoRaComposer(text: $text, limit: state.limit, onSend: actions.onSend)
            } else {
                Text(GSecCoreL10n.tr("conv_read_only"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 10) {
                    LoRaAvatar(title: state.title, kind: state.avatar, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.title).font(.headline).lineLimit(1)
                        Text(state.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: actions.onInfo) { Image(systemName: "info.circle") }
                    .tint(LoRaTheme.accent)
            }
        }
        .alert(GSecCoreL10n.tr("group_public_warning_title"),
               isPresented: Binding(get: { state.needsPublicWarning }, set: { _ in })) {
            Button(GSecCoreL10n.tr("got_it"), action: actions.onAcknowledgePublic)
        } message: {
            Text(GSecCoreL10n.tr("group_public_warning_body"))
        }
    }
}

struct LoRaBubble: View {
    let bubble: LoRaBubbleState
    let onRetry: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: bubble.isOutgoing ? .trailing : .leading, spacing: 4) {
            if let sender = bubble.senderName, !bubble.isOutgoing {
                Text(sender).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
            Text(bubble.text)
                .font(.body)
                .foregroundStyle(foreground)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 20).fill(background))
                .frame(maxWidth: 300, alignment: bubble.isOutgoing ? .trailing : .leading)
                .contextMenu {
                    Button(GSecCoreL10n.tr("copy")) { LoRaPasteboard.copy(bubble.text) }
                    if bubble.isError { Button(GSecCoreL10n.tr("retry"), action: onRetry) }
                    Button(GSecCoreL10n.tr("delete"), role: .destructive, action: onDelete)
                }
            HStack(spacing: 8) {
                if bubble.isError {
                    Text(bubble.status ?? "").foregroundStyle(.red)
                    Button(GSecCoreL10n.tr("retry"), action: onRetry)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(LoRaTheme.accent)
                        .buttonStyle(.plain)
                } else {
                    Text([bubble.time, bubble.status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
            .padding(.horizontal, 8)
        }
        .frame(maxWidth: .infinity, alignment: bubble.isOutgoing ? .trailing : .leading)
    }

    private var background: Color {
        if bubble.isOutgoing { return bubble.isError ? LoRaTheme.accent.opacity(0.22) : LoRaTheme.accent }
        return Color.secondary.opacity(0.15)
    }

    private var foreground: Color {
        if bubble.isOutgoing { return bubble.isError ? Color(red: 0.45, green: 0.18, blue: 0.02) : .white }
        return .primary
    }
}

/// The composer: text, the orange send button and “N characters left” / “Shorten the message by N characters”.
struct LoRaComposer: View {
    @Binding var text: String
    let limit: Int
    let onSend: (String) -> Void

    var body: some View {
        let counter = LoRaRules.counter(text: text, limit: limit)
        VStack(alignment: .trailing, spacing: 4) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField(GSecCoreL10n.tr("composer_placeholder"), text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 22).stroke(Color.secondary.opacity(0.4)))
                Button {
                    let message = text
                    text = ""
                    onSend(message)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(canSend(counter) ? LoRaTheme.accent : Color.secondary.opacity(0.4)))
                }
                .buttonStyle(.plain)
                .disabled(!canSend(counter))
                .accessibilityLabel(GSecCoreL10n.tr("send"))
            }
            if counter.isVisible, !text.isEmpty {
                Text(counter.text)
                    .font(.footnote)
                    .foregroundStyle(counter.isOver ? Color.red : Color.secondary)
                    .padding(.trailing, 56)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func canSend(_ counter: LoRaRules.Counter) -> Bool {
        !counter.isOver && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
