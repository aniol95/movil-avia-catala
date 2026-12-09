import CryptoKit
import Foundation

/// Signs family orders for the grandparent's phone (docs/REMOTE_ORDERS.md).
/// Foundation + CryptoKit only, so a standalone swiftc check can compile this exact file
/// against the contract's test vectors.
enum RemoteSigner {
    /// Pairing-code alphabet shown by the phone: no I, O, 0 or 1.
    static let alphabet = Set("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    static let codeLength = 16

    /// Upper-cases and drops spaces and dashes; nil unless exactly 16 alphabet characters remain.
    static func normalizedCode(_ raw: String) -> String? {
        let cleaned = raw.uppercased().filter { $0 != " " && $0 != "-" }
        guard cleaned.count == codeLength, cleaned.allSatisfy({ alphabet.contains($0) }) else { return nil }
        return cleaned
    }

    /// "ABCDEFGHJKLMNPQR" -> "ABCD-EFGH-JKLM-NPQR" (how the phone shows it).
    static func formatted(_ normalized: String) -> String {
        stride(from: 0, to: normalized.count, by: 4).map { start -> String in
            let from = normalized.index(normalized.startIndex, offsetBy: start)
            let to = normalized.index(from, offsetBy: min(4, normalized.count - start))
            return String(normalized[from..<to])
        }.joined(separator: "-")
    }

    /// The signed text: v1, id, elder_id, kind, target, label, args, issued_at; "\n" between, none at the end.
    static func canonical(id: String, elderId: String, kind: String, target: String,
                          label: String, args: String, issuedAt: Int64) -> String {
        ["v1", id, elderId, kind, target, label, args, String(issuedAt)].joined(separator: "\n")
    }

    /// Standard Base64 (padded) of HMAC-SHA256 keyed with the UTF-8 bytes of the normalized code.
    static func sign(key normalizedCode: String, id: String, elderId: String, kind: String, target: String,
                     label: String, args: String, issuedAt: Int64) -> String {
        let key = SymmetricKey(data: Data(normalizedCode.utf8))
        let text = canonical(id: id, elderId: elderId, kind: kind, target: target,
                             label: label, args: args, issuedAt: issuedAt)
        let mac = HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)
        return Data(mac).base64EncodedString()
    }
}
