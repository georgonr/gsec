// GSEC (R-2701-IOS F): turns the call diagnostics log into findings for the "Call diagnostics" screen: for each
// recent incoming call the NSE saw, what happened end to end (NSE verdict → PushKit in the app → CallKit answer), and
// the most likely cause when it did not ring.

import Foundation

public struct CallDiagnosisFinding: Equatable, Sendable {
    public enum Severity: String, Sendable {
        case ok
        case warning
        case problem
    }

    public var date: Date
    public var roomID: String?
    public var severity: Severity
    public var text: String
}

public enum CallDiagnosis {
    /// How long after the NSE's hand-over the app's PushKit push must arrive to count as the same call.
    public static let pushMatchWindow: TimeInterval = 60

    /// Newest first, at most `limit` calls.
    public static func findings(_ entries: [CallDiagnosticsEntry], limit: Int = 10) -> [CallDiagnosisFinding] {
        let sorted = entries.sorted { $0.date < $1.date }
        let decisions = sorted.filter { $0.event == .nseCallDecision }
        var findings: [CallDiagnosisFinding] = []
        for decision in decisions.suffix(limit).reversed() {
            findings.append(finding(for: decision, in: sorted))
        }
        let undecrypted = sorted.filter { $0.event == .nseUndecrypted }
        if let last = undecrypted.last {
            findings.append(.init(date: last.date, roomID: last.roomID, severity: .warning,
                                  text: "NSE could not decrypt \(undecrypted.count) events (this is the latest). If a call invite was among them, iOS shows only a plain notification — this device has no keys (session verification, key sharing on the caller's side)."))
        }
        let expired = sorted.filter { $0.event == .nseTimeExpired }
        if let last = expired.last {
            findings.append(.init(date: last.date, roomID: last.roomID, severity: .warning,
                                  text: "NSE ran out of time processing a push \(expired.count)× — iOS showed the original notification."))
        }
        return findings
    }

    static func finding(for decision: CallDiagnosticsEntry, in sorted: [CallDiagnosticsEntry]) -> CallDiagnosisFinding {
        let details = decision.details
        let outcome = details[CallDiagnosticsKey.outcome].flatMap(CallDiagnosticsNSEOutcome.init(rawValue:))
        func make(_ severity: CallDiagnosisFinding.Severity, _ text: String) -> CallDiagnosisFinding {
            .init(date: decision.date, roomID: decision.roomID, severity: severity, text: text)
        }
        switch outcome {
        case .notRing:
            return make(.problem, "The caller sent notification_type=\(details[CallDiagnosticsKey.notificationType] ?? "?") (not ring) → notification only. The cause is on the caller's side: for them the room is not a direct chat (m.direct), or it is a group call.")
        case .noActiveCall:
            return make(.problem, "NSE saw no active call in the room even after \(details[CallDiagnosticsKey.waitedSeconds] ?? "?") s → notification only (the call state did not sync in time, or the call had already ended).")
        case .tooOld:
            return make(.problem, "NSE did not know the room and the invite was \(details[CallDiagnosticsKey.ageSeconds] ?? "?") s old → notification only.")
        case .reportFailed:
            return make(.problem, "iOS refused to hand the call to the app (reportNewIncomingVoIPPushPayload): \(details[CallDiagnosticsKey.error] ?? "?"). If iOS blocked the app after an earlier crash during a call, only reinstalling the app helps.")
        case .reported:
            return reportedFinding(decision, in: sorted, make: make)
        case nil:
            return make(.warning, "Unknown NSE outcome: \(details[CallDiagnosticsKey.outcome] ?? "—")")
        }
    }

    private static func reportedFinding(_ decision: CallDiagnosticsEntry,
                                        in sorted: [CallDiagnosticsEntry],
                                        make: (CallDiagnosisFinding.Severity, String) -> CallDiagnosisFinding) -> CallDiagnosisFinding {
        let rtcID = decision.details[CallDiagnosticsKey.rtcNotificationID]
        let window = decision.date.addingTimeInterval(-1)...decision.date.addingTimeInterval(pushMatchWindow)
        let push = sorted.first { entry in
            guard entry.event == .appPushReceived, window.contains(entry.date) else { return false }
            if let rtcID, let pushID = entry.details[CallDiagnosticsKey.rtcNotificationID] {
                return rtcID == pushID
            }
            return entry.roomID == decision.roomID
        }
        guard let push else {
            let launched = sorted.contains { $0.event == .appLaunch && window.contains($0.date) }
            if launched {
                return make(.problem, "NSE handed the call to CallKit and the app launched, but it did not log the PushKit push → the app probably crashed or froze while launching in the background (Settings → Privacy & Security → Analytics & Improvements → Analytics Data → gsec-*.ips).")
            }
            return make(.problem, "NSE handed the call to CallKit, but the app logged neither a launch nor a PushKit push → the app crashed before it could write anything, or iOS did not launch it.")
        }
        let branch = push.details[CallDiagnosticsKey.branch] ?? "?"
        guard branch == "ringing" else {
            return make(.problem, "The app got the push but ended the call right away (\(branch)) — no ringing. Another call was already ringing or in progress, or the invite expired.")
        }
        let report = sorted.first { entry in
            entry.event == .appReportResult && entry.date >= push.date && entry.date <= push.date.addingTimeInterval(pushMatchWindow)
                && (entry.details[CallDiagnosticsKey.rtcNotificationID] == nil || entry.details[CallDiagnosticsKey.rtcNotificationID] == push.details[CallDiagnosticsKey.rtcNotificationID])
        }
        guard let report else {
            return make(.problem, "The app got the push and called CallKit, but CallKit did not respond (the app may have been terminated).")
        }
        if let error = report.details[CallDiagnosticsKey.error] {
            return make(.problem, "CallKit refused the call: \(error)")
        }
        let elapsed = report.details[CallDiagnosticsKey.elapsedMs].map { " in \($0) ms" } ?? ""
        let state = push.details[CallDiagnosticsKey.appState].map { ", app: \($0)" } ?? ""
        return make(.ok, "Rang via CallKit (reported\(elapsed)\(state)).")
    }
}

/// The copyable text of the screen.
public enum CallDiagnosticsReport {
    public static func text(entries: [CallDiagnosticsEntry], header: [String], timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"

        var lines = header
        lines.append("")
        lines.append("Findings (newest first):")
        let findings = CallDiagnosis.findings(entries)
        if findings.isEmpty {
            lines.append("  — no incoming call yet")
        }
        for finding in findings {
            let mark = switch finding.severity {
            case .ok: "OK"
            case .warning: "WARNING"
            case .problem: "PROBLEM"
            }
            lines.append("  [\(mark)] \(formatter.string(from: finding.date)) \(finding.roomID ?? "")")
            lines.append("    \(finding.text)")
        }
        lines.append("")
        lines.append("Log (newest first):")
        for entry in entries.sorted(by: { $0.date > $1.date }) {
            lines.append("  " + line(entry, formatter: formatter))
        }
        return lines.joined(separator: "\n")
    }

    public static func line(_ entry: CallDiagnosticsEntry, formatter: DateFormatter) -> String {
        var parts = [formatter.string(from: entry.date), entry.event.rawValue]
        if let roomID = entry.roomID {
            parts.append("room=\(roomID)")
        }
        for key in entry.details.keys.sorted() {
            parts.append("\(key)=\(entry.details[key] ?? "")")
        }
        return parts.joined(separator: " ")
    }
}
