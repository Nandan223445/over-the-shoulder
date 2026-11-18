// Key-shaped text is redacted before anything reaches the agent (Section 3): in text results,
// and as black boxes over the matching OCR boxes in screenshots (applied in Capture).
import Foundation

public enum Redactor {
    static let patterns: [NSRegularExpression] = [
        #"sk-(ant-|proj-)?[A-Za-z0-9_\-]{20,}"#,              // Anthropic / OpenAI
        #"gh[pousr]_[A-Za-z0-9]{30,}"#, #"github_pat_[A-Za-z0-9_]{30,}"#,
        #"AKIA[0-9A-Z]{16}"#,                                   // AWS access key id
        #"xox[abprs]-[A-Za-z0-9\-]{10,}"#,                      // Slack
        #"AIza[0-9A-Za-z_\-]{35}"#,                             // Google API key
        #"eyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#,  // JWT
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"(?i)\b(bearer|token|secret|password|api[_-]?key)\b\s*[:=]\s*\S{8,}"#,
        #"\b[0-9a-fA-F]{32,}\b"#,                               // long hex (tokens, hashes of secrets)
    ].map { try! NSRegularExpression(pattern: $0) }

    /// A long mixed-character run that looks generated: ≥32 chars of [A-Za-z0-9_-+/=] with letters and digits.
    static let generic = try! NSRegularExpression(pattern: #"[A-Za-z0-9_\-+/=]{32,}"#)

    public static func isSecretLike(_ s: String) -> Bool { redact(s) != s }

    public static func redact(_ s: String) -> String {
        var out = s
        for re in patterns { out = replace(re, in: out) }
        let ns = out as NSString
        var result = out
        for m in generic.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
            let run = ns.substring(with: m.range)
            guard run.contains(where: \.isLetter), run.contains(where: \.isNumber), !run.contains("/") || run.count >= 40 else { continue }
            result = (result as NSString).replacingCharacters(in: m.range, with: "[redacted]")
        }
        return result
    }

    static func replace(_ re: NSRegularExpression, in s: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "[redacted]")
    }
}
