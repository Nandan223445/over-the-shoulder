// Privacy rules that never depend on the GUI (Section 3, review fixes):
//   Redactor      — key-shaped text is redacted in text and blacked out in screenshots, including
//                   OCR misreads (dash variants), secrets wrapped onto a second line, and values that
//                   sit next to a "password"/"API key" label.
//   PrivateSites  — browser windows whose title names a password vault, webmail, chat or bank are
//                   treated like private apps (never captured, never read).
import CoreGraphics
import Foundation

public enum Redactor {
    static let patterns: [NSRegularExpression] = [
        #"sk[-–—_](ant[-–—_]|proj[-–—_])?[A-Za-z0-9_\-–—]{20,}"#,  // Anthropic / OpenAI, OCR dash variants
        #"gh[pousr]_[A-Za-z0-9]{30,}"#, #"github_pat_[A-Za-z0-9_]{30,}"#,
        #"AKIA[0-9A-Z]{16}"#,                                       // AWS access key id
        #"xox[abprs][-–—][A-Za-z0-9\-]{10,}"#,                      // Slack
        #"AIza[0-9A-Za-z_\-]{35}"#,                                 // Google API key
        #"eyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#,  // JWT
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"(?i)\b(bearer|token|secret|password|passcode|api[_ -]?key)\b\s*[:=]\s*\S{6,}"#,
        #"\b[0-9a-fA-F]{32,}\b"#,                                   // long hex (tokens, hashes of secrets)
    ].map { try! NSRegularExpression(pattern: $0) }

    /// A generated-looking run: ≥20 chars of [A-Za-z0-9_-+/=] with at least 2 letters and 2 digits.
    static let generic = try! NSRegularExpression(pattern: #"[A-Za-z0-9_\-+/=]{20,}"#)

    /// A box that is only a label for a secret value next to it ("API key", "Password:").
    static let label = try! NSRegularExpression(
        pattern: #"(?i)^\s*(api[_ -]?key|secret( key)?|access token|token|password|passcode|private key|recovery (code|key|phrase)|seed phrase)\s*:?\s*$"#)

    public static func isSecretLike(_ s: String) -> Bool { redact(s) != s }

    public static func redact(_ s: String) -> String {
        var out = s
        for re in patterns { out = replace(re, in: out) }
        let ns = out as NSString
        var result = out
        for m in generic.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
            let run = ns.substring(with: m.range)
            guard run.filter(\.isLetter).count >= 2, run.filter(\.isNumber).count >= 2,
                  !run.contains("/") || run.count >= 40 else { continue }
            result = (result as NSString).replacingCharacters(in: m.range, with: "[redacted]")
        }
        return result
    }

    /// Which OCR boxes must be blacked out / redacted, looking at neighbours too:
    ///   - the box itself is secret-like;
    ///   - a secret wrapped onto the next line (A's last word + B's first word is secret-like, B just below A);
    ///   - a value box right of (or just below) a box that is only a secret label.
    public static func secretBoxes(_ boxes: [TextBox]) -> [Bool] {
        var hit = boxes.map { isSecretLike($0.text) }
        for (i, a) in boxes.enumerated() {
            for (j, b) in boxes.enumerated() where i != j {
                let lineH = max(a.rect.height, b.rect.height, 1)
                let below = b.rect.minY > a.rect.minY && b.rect.minY - a.rect.maxY < lineH * 0.8 && abs(b.rect.minX - a.rect.minX) < lineH * 2
                let rightOf = abs(b.rect.midY - a.rect.midY) < lineH * 0.6 && b.rect.minX >= a.rect.maxX - 2 && b.rect.minX - a.rect.maxX < lineH * 8
                if below, let tail = a.text.split(separator: " ").last, let head = b.text.split(separator: " ").first,
                   tail.count >= 8, isSecretLike(String(tail) + String(head)) {
                    hit[i] = true
                    hit[j] = true
                }
                if rightOf || below, isLabel(a.text), b.text.count >= 6, !isLabel(b.text) { hit[j] = true }
            }
        }
        return hit
    }

    static func isLabel(_ s: String) -> Bool {
        label.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    static func replace(_ re: NSRegularExpression, in s: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "[redacted]")
    }
}

public enum PrivateSites {
    /// Browsers whose window titles are checked. Other apps are judged by bundle id alone.
    public static let browsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "org.mozilla.firefox", "company.thebrowser.Browser",
        "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "ai.perplexity.comet",
    ]

    /// Title fragments of sites that show passwords, mail, chats or money.
    public static let titleWords = [
        "1password", "bitwarden", "lastpass", "dashlane", "keeper", "proton pass", "passwords",
        "gmail", "inbox", "outlook", "proton mail", "yahoo mail", "icloud mail",
        "whatsapp", "messenger", "signal", "telegram", "discord", "slack", "messages",
        "bank", "paypal", "venmo", "chase", "wells fargo", "bank of america", "capital one", "coinbase", "robinhood",
    ]

    public static func isPrivate(bundleID: String?, windowTitle: String?) -> Bool {
        guard let b = bundleID, browsers.contains(b), let t = windowTitle?.lowercased(), !t.isEmpty else { return false }
        return titleWords.contains { w in
            t.range(of: "\\b\(NSRegularExpression.escapedPattern(for: w))\\b", options: .regularExpression) != nil
        }
    }
}
