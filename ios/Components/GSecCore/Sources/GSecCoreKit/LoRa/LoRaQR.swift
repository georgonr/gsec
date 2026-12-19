// GSEC (LORA-PHASE2): QR codes and links of the official MeshCore app (spec §5, docs/qr_codes.md):
//   meshcore://contact/add?name=<N>&public_key=<64hex>&type=<t>
//   meshcore://channel/add?name=<N>&secret=<32hex>            (region_scope is ignored)
//   meshcore://<hex of a signed advert packet>                (CMD_IMPORT_CONTACT; gsec never generates it)
// Hex is generated lowercase and read in any case; names are application/x-www-form-urlencoded UTF-8 (space = "+").
import Foundation

public enum LoRaQR: Equatable, Sendable {
    case contact(name: String, publicKeyHex: String, type: Int)
    case channel(name: String, secretHex: String)
    /// A signed advert packet (more than 98 bytes) for CMD_IMPORT_CONTACT.
    case signedAdvert(Data)

    public static let scheme = "meshcore"

    // MARK: Generating

    public static func contactLink(name: String, publicKeyHex: String, type: Int = LoRaNodeType.chat.rawValue) -> String {
        "meshcore://contact/add?name=\(formEncode(name))&public_key=\(publicKeyHex.lowercased())&type=\(type)"
    }

    public static func channelLink(name: String, secretHex: String) -> String {
        "meshcore://channel/add?name=\(formEncode(name))&secret=\(secretHex.lowercased())"
    }

    public var link: String {
        switch self {
        case .contact(let name, let key, let type): Self.contactLink(name: name, publicKeyHex: key, type: type)
        case .channel(let name, let secret): Self.channelLink(name: name, secretHex: secret)
        case .signedAdvert(let packet): "meshcore://" + GSecCoreHex.encode(packet)
        }
    }

    /// application/x-www-form-urlencoded: letters, digits and `*-._` stay, space is `+`, the rest `%XX` of UTF-8.
    public static func formEncode(_ value: String) -> String {
        var out = ""
        for byte in value.utf8 {
            switch byte {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2A, 0x2D, 0x2E, 0x5F:
                out.append(Character(UnicodeScalar(byte)))
            case 0x20:
                out.append("+")
            default:
                out.append(String(format: "%%%02X", byte))
            }
        }
        return out
    }

    /// `+` and `%20` are both a space; invalid escapes stay as they are.
    public static func formDecode(_ value: String) -> String {
        var bytes: [UInt8] = []
        let input = Array(value.utf8)
        var index = 0
        while index < input.count {
            let byte = input[index]
            if byte == 0x2B {
                bytes.append(0x20)
                index += 1
            } else if byte == 0x25, index + 2 < input.count,
                      let value = UInt8(String(decoding: input[(index + 1)...(index + 2)], as: UTF8.self), radix: 16) {
                bytes.append(value)
                index += 3
            } else {
                bytes.append(byte)
                index += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: Reading

    /// nil = “This QR code is not a LoRa contact or group.”
    public static func parse(_ string: String) -> LoRaQR? {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let separator = text.range(of: "://"), text[..<separator.lowerBound].lowercased() == scheme else { return nil }
        let rest = String(text[separator.upperBound...])
        let pathPart: String
        let queryPart: String
        if let question = rest.firstIndex(of: "?") {
            pathPart = String(rest[..<question])
            queryPart = String(rest[rest.index(after: question)...])
        } else {
            pathPart = rest
            queryPart = ""
        }
        let path = pathPart.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let query = parameters(queryPart)
        switch path {
        case "contact/add":
            guard let key = query["public_key"], key.utf8.count == 64, let data = GSecCoreHex.decode(key), data.count == 32 else { return nil }
            let type = query["type"].flatMap { Int($0) } ?? LoRaNodeType.chat.rawValue
            return .contact(name: query["name"] ?? "", publicKeyHex: key.lowercased(), type: type)
        case "channel/add":
            guard let secret = query["secret"], secret.utf8.count == 32, let data = GSecCoreHex.decode(secret), data.count == 16,
                  let name = query["name"], !name.isEmpty else { return nil }
            return .channel(name: name, secretHex: secret.lowercased())
        default:
            guard queryPart.isEmpty, let packet = GSecCoreHex.decode(pathPart), packet.count > 98 else { return nil }
            return .signedAdvert(packet)
        }
    }

    private static func parameters(_ query: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first else { continue }
            let name = formDecode(String(key)).lowercased()
            let value = parts.count > 1 ? formDecode(String(parts[1])) : ""
            if result[name] == nil { result[name] = value }
        }
        return result
    }
}
