// GSEC (LORA-PHASE2): the pure rules of phase 2 — the same numbers and texts as on Android (spec §3–§7, §12).
// Times are milliseconds of the phone clock unless the name says otherwise.
import CryptoKit
import Foundation

public enum LoRaRules {
    public static let minuteMs: Int64 = 60_000
    public static let hourMs: Int64 = 3_600_000
    public static let dayMs: Int64 = 86_400_000

    // MARK: §3.2 sending

    /// Step 1: `max(now_s, last radio_ts of the conversation + 1)`.
    public static func radioTimestamp(nowMs: Int64, lastRadioTimestamp: UInt32) -> UInt32 {
        let now = UInt32(clamping: max(0, nowMs / 1000))
        return lastRadioTimestamp == 0 ? now : max(now, lastRadioTimestamp &+ 1)
    }

    /// Step 4: `now + clamp(timeout_ms × 1.2; 5 000; 60 000)`.
    public static func ackDueMs(nowMs: Int64, timeoutMs: UInt32) -> Int64 {
        let wait = min(60_000, max(5_000, Int64((Double(timeoutMs) * 1.2).rounded())))
        return nowMs + wait
    }

    /// The last attempt index (0…3, four attempts).
    public static let maxAttempt = 3
    /// ERR 3 (pool full): wait 2 s and try the same attempt again, at most 3 times.
    public static let busyRetryDelay: TimeInterval = 2
    public static let busyRetries = 3

    // MARK: §3.4 dedup

    public static func dedupKeyDirect(prefix12: String, senderTimestamp: UInt32, text: String) -> String {
        "c|\(prefix12.lowercased())|\(senderTimestamp)|\(shortHash(text))"
    }

    /// `fullText` is the received text including "name: ".
    public static func dedupKeyGroup(secretHex: String, senderTimestamp: UInt32, fullText: String) -> String {
        "g|\(secretHex.lowercased())|\(senderTimestamp)|\(shortHash(fullText))"
    }

    static func shortHash(_ text: String) -> String {
        String(GSecCoreHex.encode(Data(SHA256.hash(data: Data(text.utf8)))).prefix(16))
    }

    // MARK: §3.5 display time

    /// `sender_ts × 1000` when within ⟨now − 7 days; now + 5 min⟩, else now; never after now.
    public static func displayMs(senderTimestamp: UInt32, nowMs: Int64) -> Int64 {
        let sent = Int64(senderTimestamp) * 1000
        guard sent <= nowMs + 5 * minuteMs, sent >= nowMs - 7 * dayMs else { return nowMs }
        return min(sent, nowMs)
    }

    // MARK: §3.6 length

    /// 1:1: 160 B; group: 160 − bytes(own node name) − 2.
    public static func textLimit(isGroup: Bool, ownNodeName: String) -> Int {
        isGroup ? max(0, GSecCoreLimits.maxTextBytes - ownNodeName.utf8.count - 2) : GSecCoreLimits.maxTextBytes
    }

    public struct Counter: Equatable, Sendable {
        public var remaining: Int
        public var isOver: Bool { remaining < 0 }
        /// Shown when 40 bytes or fewer remain.
        public var isVisible: Bool { remaining <= 40 }

        /// "24 characters left" / "Shorten the message by 3 characters".
        public var text: String {
            isOver ? GSecCoreL10n.plural("shorten_by", -remaining) : GSecCoreL10n.plural("chars_left", remaining)
        }
    }

    public static func counter(text: String, limit: Int) -> Counter {
        Counter(remaining: limit - text.utf8.count)
    }

    /// §3.3 a received group text is "<sender name>: <text>" (the name is not verified); without ": " no sender.
    public static func splitGroupText(_ text: String) -> (sender: String?, text: String) {
        guard let range = text.range(of: ": ") else { return (nil, text) }
        let sender = String(text[..<range.lowerBound])
        guard !sender.isEmpty, sender.utf8.count <= GSecCoreLimits.maxNameBytes else { return (nil, text) }
        return (sender, String(text[range.upperBound...]))
    }

    // MARK: §4.2 heard

    /// Records with a lastmod before 2020 are the app's own writes (lastmod = 1) or a board without a clock: no hearing.
    public static let plausibleBoardTime: UInt32 = 1_577_836_800

    /// After a reconnection: `max(heard, min((lastmod + skew) × 1000, now))` when lastmod grew, else unchanged.
    public static func heardAfterSync(current: Int64?, storedLastmod: UInt32?, newLastmod: UInt32, skewSeconds: Int64,
                                      nowMs: Int64) -> Int64? {
        guard newLastmod > (storedLastmod ?? 0), newLastmod >= plausibleBoardTime else { return current.map { min($0, nowMs) } }
        let candidate = min((Int64(newLastmod) + skewSeconds) * 1000, nowMs)
        return max(current ?? candidate, candidate)
    }

    /// §4.3 Mimo dosahu: never heard or more than 24 h ago.
    public static func isOutOfRange(heardAtMs: Int64?, nowMs: Int64) -> Bool {
        guard let heardAtMs else { return true }
        return nowMs - heardAtMs > dayMs
    }

    /// §4.3 cleanup proposal: a person not heard for more than 30 days, without a conversation, on the board.
    public static func isCleanupCandidate(type: Int, heardAtMs: Int64?, hasConversation: Bool, isOnBoard: Bool, nowMs: Int64) -> Bool {
        guard type == LoRaNodeType.chat.rawValue, !hasConversation, isOnBoard else { return false }
        guard let heardAtMs else { return true }
        return nowMs - heardAtMs > 30 * dayMs
    }

    /// §1.4 step 12: the automatic zero-hop advert when the last one is at least 60 min old.
    public static func needsAutoAdvert(lastAdvertMs: Int64?, nowMs: Int64) -> Bool {
        guard let lastAdvertMs else { return true }
        return nowMs - lastAdvertMs >= hourMs
    }

    /// §7: the manual flood advert at most once per 5 min.
    public static func allowsManualAdvert(lastManualMs: Int64?, nowMs: Int64) -> Bool {
        guard let lastManualMs else { return true }
        return nowMs - lastManualMs >= 5 * minuteMs
    }

    // MARK: §4.5 PUSH 0x88

    public struct HeardAdvert: Equatable, Sendable {
        public var publicKeyHex: String
        public var hops: Int
    }

    /// The pubkey and hop count of an ADVERT packet in a raw `LOG_RX_DATA` packet; nil for other packets.
    public static func advert(fromRawPacket raw: Data) -> HeardAdvert? {
        let bytes = [UInt8](raw)
        guard let header = bytes.first, (header >> 2) & 0x0F == 4 else { return nil }
        var index = 1
        if header & 3 == 0 || header & 3 == 3 { index += 4 }
        guard index < bytes.count else { return nil }
        let pathLength = bytes[index]
        let hops = Int(pathLength & 63)
        index += 1 + hops * (Int(pathLength >> 6) + 1)
        guard index + 32 <= bytes.count else { return nil }
        return HeardAdvert(publicKeyHex: GSecCoreHex.encode(Data(bytes[index..<(index + 32)])), hops: hops)
    }

    /// Copies of one advert within 30 s: the smallest hop count wins.
    public static let advertWindowMs: Int64 = 30_000

    // MARK: §4.4 path discovery

    /// Wait for PUSH 0x8D: `timeout_ms / 800` s, at least 10 s.
    public static func pathDiscoveryWait(timeoutMs: UInt32) -> TimeInterval {
        max(10, Double(timeoutMs) / 800)
    }

    /// Bytes of a path field: `(len & 63) × ((len >> 6) + 1)`.
    public static func pathBytes(_ length: UInt8) -> Int {
        Int(length & 63) * (Int(length >> 6) + 1)
    }
}

// MARK: - Texts (§12)

public enum LoRaText {
    /// §12.4 — "just now", "3 min ago", "5 h ago", "2 days ago (10 Dec)", "6 Dec", "no signal yet".
    public static func heard(_ heardAtMs: Int64?, nowMs: Int64, calendar: Calendar = .current) -> String {
        guard let heardAtMs else { return GSecCoreL10n.tr("heard_never") }
        let elapsed = max(0, nowMs - heardAtMs)
        if elapsed < LoRaRules.minuteMs { return GSecCoreL10n.tr("heard_now") }
        if elapsed < LoRaRules.hourMs { return GSecCoreL10n.tr("heard_min", elapsed / LoRaRules.minuteMs) }
        if elapsed < LoRaRules.dayMs { return GSecCoreL10n.tr("heard_hours", elapsed / LoRaRules.hourMs) }
        let days = Int(elapsed / LoRaRules.dayMs)
        let date = shortDate(heardAtMs, nowMs: nowMs, calendar: calendar)
        if days < 7 { return GSecCoreL10n.plural("heard_days", days, date) }
        return GSecCoreL10n.tr("heard_date", date)
    }

    /// §12.4 — "direct", "via 2 repeaters", "route found with the first message".
    public static func route(_ route: LoRaRoute) -> String {
        switch route {
        case .direct: GSecCoreL10n.tr("route_direct")
        case .hops(let hops): GSecCoreL10n.plural("route_hops", hops)
        case .unknown: GSecCoreL10n.tr("route_unknown")
        }
    }

    /// §12.7 — the explanation under “Route”.
    public static func routeExplanation(_ route: LoRaRoute) -> String {
        switch route {
        case .direct: GSecCoreL10n.tr("profile_route_direct_expl")
        case .hops(let hops): GSecCoreL10n.plural("profile_route_hops_expl", hops)
        case .unknown: GSecCoreL10n.tr("profile_route_unknown_expl")
        }
    }

    /// "6. 12." (this year) or "6. 12. 2025".
    public static func shortDate(_ ms: Int64, nowMs: Int64, calendar: Calendar = .current) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let now = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000)
        let parts = calendar.dateComponents([.day, .month, .year], from: date)
        let day = parts.day ?? 1
        let month = parts.month ?? 1
        if calendar.component(.year, from: now) == parts.year { return "\(day). \(month)." }
        return "\(day). \(month). \(parts.year ?? 1970)"
    }

    /// "HH:mm".
    public static func clock(_ ms: Int64, calendar: Calendar = .current) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// §12.3 — the time of a conversation row: today "HH:mm", yesterday "Yesterday", else the day and month.
    public static func conversationTime(_ ms: Int64, nowMs: Int64, calendar: Calendar = .current) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let now = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000)
        if calendar.isDate(date, inSameDayAs: now) { return clock(ms, calendar: calendar) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return GSecCoreL10n.tr("yesterday")
        }
        return shortDate(ms, nowMs: nowMs, calendar: calendar)
    }

    /// §12.7 — “Last heard”: "today 14:29", "yesterday 9:05", else date and time.
    public static func lastHeard(_ ms: Int64?, nowMs: Int64, calendar: Calendar = .current) -> String {
        guard let ms else { return GSecCoreL10n.tr("heard_never") }
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let now = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000)
        let time = clock(ms, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return GSecCoreL10n.tr("today_at", time) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return GSecCoreL10n.tr("yesterday_at", time)
        }
        return "\(shortDate(ms, nowMs: nowMs, calendar: calendar)) \(time)"
    }

    /// §12.5 — the time of a network row: < 1 h "pred 12 min", today "o 10:14", else the date.
    public static func networkTime(_ ms: Int64?, nowMs: Int64, calendar: Calendar = .current) -> String? {
        guard let ms else { return nil }
        let elapsed = max(0, nowMs - ms)
        if elapsed < LoRaRules.minuteMs { return GSecCoreL10n.tr("heard_now") }
        if elapsed < LoRaRules.hourMs { return GSecCoreL10n.tr("heard_min", elapsed / LoRaRules.minuteMs) }
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let now = Date(timeIntervalSince1970: TimeInterval(nowMs) / 1000)
        if calendar.isDate(date, inSameDayAs: now) { return GSecCoreL10n.tr("time_at", clock(ms, calendar: calendar)) }
        return shortDate(ms, nowMs: nowMs, calendar: calendar)
    }

    public enum SignalLevel: Equatable, Sendable {
        case strong, good, weak

        /// §4.4 — ≥ 5 dB strong, 0 … < 5 dB good, < 0 dB weak.
        public init(snr: Double) {
            self = snr >= 5 ? .strong : (snr >= 0 ? .good : .weak)
        }

        /// “strong” / “good” / “weak”.
        public var word: String {
            switch self {
            case .strong: GSecCoreL10n.tr("snr_strong")
            case .good: GSecCoreL10n.tr("snr_good")
            case .weak: GSecCoreL10n.tr("snr_weak")
            }
        }

        /// “strong signal” … (network rows).
        public var signalText: String {
            switch self {
            case .strong: GSecCoreL10n.tr("signal_strong")
            case .good: GSecCoreL10n.tr("signal_good")
            case .weak: GSecCoreL10n.tr("signal_weak")
            }
        }

        /// Bars 1…3 of the signal icon.
        public var bars: Int {
            switch self {
            case .strong: 3
            case .good: 2
            case .weak: 1
            }
        }
    }

    public enum Reception: Equatable, Sendable {
        case good, weak, none

        /// §12.10 — from the last SNR of PUSH 0x88 within 60 s: ≥ 5 good, ≥ 0 weak, else none.
        public init(snr: Double?) {
            guard let snr else { self = .none; return }
            self = snr >= 5 ? .good : (snr >= 0 ? .weak : .none)
        }

        public var word: String {
            switch self {
            case .good: GSecCoreL10n.tr("reception_good")
            case .weak: GSecCoreL10n.tr("reception_weak")
            case .none: GSecCoreL10n.tr("reception_none")
            }
        }
    }

    /// "6,5" / "6.5".
    public static func decimal(_ value: Double, separator: String = GSecCoreL10n.decimalSeparator) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value).replacingOccurrences(of: ".", with: separator)
    }

    /// §3.1 — the text under a bubble (nil for received messages).
    public static func state(_ message: LoRaMessageRecord, isReady: Bool) -> String? {
        switch message.state {
        case .queued: return isReady ? GSecCoreL10n.tr("state_sending") : GSecCoreL10n.tr("state_queued")
        case .sending: return GSecCoreL10n.tr("state_sending")
        case .awaitingAck: return GSecCoreL10n.tr("state_awaiting", message.attempt + 1)
        case .delivered:
            if let rtt = message.rttMs, rtt >= 3000 { return GSecCoreL10n.tr("state_delivered_in", Int((Double(rtt) / 1000).rounded())) }
            return GSecCoreL10n.tr("state_delivered")
        case .unconfirmed: return GSecCoreL10n.tr("state_unconfirmed")
        case .failed: return GSecCoreL10n.tr("state_failed_full")
        case .received: return nil
        case .sentGroup: return GSecCoreL10n.tr("state_group_sent")
        }
    }
}
