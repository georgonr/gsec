// GSEC (LORA-CORE, LORA-PHASE2): texts shown for the radio (the LoRa device screen).
import Foundation

public enum GSecCoreDisplay {
    /// "Connected" / "Connecting…" / "Disconnected" / "Bluetooth is off".
    public static func stateText(bluetooth: GSecCoreBluetoothState, link: GSecCoreLinkState, client: GSecCoreClientState) -> String {
        switch bluetooth {
        case .poweredOff: return GSecCoreL10n.tr("bt_off")
        case .unauthorized: return GSecCoreL10n.tr("bt_unauthorized")
        case .unsupported: return GSecCoreL10n.tr("bt_unsupported")
        case .poweredOn, .unknown: break
        }
        if client == .ready { return GSecCoreL10n.tr("connected") }
        if link == .connecting || client == .handshaking || link == .connected { return GSecCoreL10n.tr("connecting") }
        return GSecCoreL10n.tr("disconnected")
    }

    /// "82 % · 4050 mV".
    public static func battery(millivolts: Int) -> String {
        let percent = GSecCoreBattery.percent(millivolts: millivolts).map { "\($0) % · " } ?? ""
        return "\(percent)\(millivolts) mV"
    }

    /// "-87 dBm / 6,5 dB" (either part may be missing).
    public static func signal(rssi: Int?, snr: Double?, decimalSeparator: String = GSecCoreL10n.decimalSeparator) -> String? {
        var parts: [String] = []
        if let rssi { parts.append("\(rssi) dBm") }
        if let snr { parts.append("\(decimal(snr, separator: decimalSeparator)) dB") }
        return parts.isEmpty ? nil : parts.joined(separator: " / ")
    }

    public static func preset(_ info: GSecCoreSelfInfo, decimalSeparator: String = GSecCoreL10n.decimalSeparator) -> String {
        GSecCorePreset.describe(frequencyKHz: info.frequencyKHz, bandwidthHz: info.bandwidthHz, spreadingFactor: info.spreadingFactor,
                                codingRate: info.codingRate, decimalSeparator: decimalSeparator)
    }

    static func decimal(_ value: Double, separator: String) -> String {
        let text = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
        let trimmed = text.hasSuffix(".0") ? String(text.dropLast(2)) : text
        return trimmed.replacingOccurrences(of: ".", with: separator)
    }
}
