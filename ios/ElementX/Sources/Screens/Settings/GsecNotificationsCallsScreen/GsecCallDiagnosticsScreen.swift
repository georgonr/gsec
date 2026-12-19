//
// GSEC (R-2701-IOS F): Settings → “Notifications and calls” → “Call diagnostics”.
//
// What happened to the recent incoming calls end to end — the notification service extension's verdict (ring through
// CallKit or a plain notification, and why), the PushKit push in the app and CallKit's answer. The findings and the raw
// log come from the shared log (GsecCallDiag, Components/GsecCallDiagnostics); everything is copyable as text for a bug
// report.
//

import GsecCallDiagnostics
import SwiftUI
import UIKit

struct GsecCallDiagnosticsScreen: View {
    @State private var entries: [CallDiagnosticsEntry] = []
    @State private var findings: [CallDiagnosisFinding] = []
    @State private var copied = false
    @State private var confirmsClear = false

    private static let entryLimit = 150

    var body: some View {
        Form {
            Section {
                Text(GsecL10n.tr("gsec_calldiag_intro"))
                    .font(.compound.bodySM)
                    .foregroundColor(.compound.textSecondary)
            }

            Section {
                if findings.isEmpty {
                    Text(GsecL10n.tr("gsec_calldiag_no_calls"))
                        .font(.compound.bodyMD)
                        .foregroundColor(.compound.textSecondary)
                }
                ForEach(Array(findings.enumerated()), id: \.offset) { _, finding in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(Self.timeText(finding.date), systemImage: Self.symbol(finding.severity))
                            .font(.compound.bodySMSemibold)
                            .foregroundColor(Self.color(finding.severity))
                        Text(finding.text)
                            .font(.compound.bodySM)
                            .foregroundColor(.compound.textPrimary)
                        if let roomID = finding.roomID {
                            Text(roomID)
                                .font(.caption2.monospaced())
                                .foregroundColor(.compound.textSecondary)
                        }
                    }
                    .textSelection(.enabled)
                }
            } header: {
                Text(GsecL10n.tr("gsec_calldiag_findings"))
            }

            Section {
                ForEach(Array(entries.suffix(Self.entryLimit).reversed().enumerated()), id: \.offset) { _, entry in
                    Text(CallDiagnosticsReport.line(entry, formatter: Self.formatter))
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            } header: {
                Text(GsecL10n.tr("gsec_calldiag_log"))
            }

            Section {
                Button(copied ? GsecL10n.tr("gsec_calldiag_copied") : GsecL10n.tr("gsec_calldiag_copy")) {
                    UIPasteboard.general.string = reportText()
                    copied = true
                }
                .accessibilityIdentifier("gsec_calldiag-copy")
                Button(GsecL10n.tr("gsec_calldiag_clear"), role: .destructive) {
                    confirmsClear = true
                }
                .accessibilityIdentifier("gsec_calldiag-clear")
            }
        }
        .compoundList()
        .navigationTitle(GsecL10n.tr("gsec_calldiag_title"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { reload() }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            reload()
        }
        .confirmationDialog(GsecL10n.tr("gsec_calldiag_clear"), isPresented: $confirmsClear, titleVisibility: .visible) {
            Button(GsecL10n.tr("gsec_calldiag_clear"), role: .destructive) {
                GsecCallDiag.log.clear()
                reload()
            }
        }
    }

    // MARK: - Private

    private func reload() {
        GsecCallDiag.log.flush()
        entries = GsecCallDiag.log.entries()
        findings = CallDiagnosis.findings(entries)
        copied = false
    }

    private func reportText() -> String {
        let header = ["gsec \(InfoPlistReader.main.bundleShortVersionString) (\(InfoPlistReader.main.bundleVersion)) · iOS \(UIDevice.current.systemVersion) · \(Self.formatter.string(from: Date()))",
                      GsecL10n.tr("gsec_calldiag_title")]
        return CallDiagnosticsReport.text(entries: entries, header: header)
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private static func timeText(_ date: Date) -> String {
        formatter.string(from: date)
    }

    private static func symbol(_ severity: CallDiagnosisFinding.Severity) -> String {
        switch severity {
        case .ok: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        }
    }

    private static func color(_ severity: CallDiagnosisFinding.Severity) -> Color {
        switch severity {
        case .ok: .green
        case .warning: .orange
        case .problem: .red
        }
    }
}
