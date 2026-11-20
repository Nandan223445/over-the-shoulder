// The MCP bearer token lives in a 0600 file, not the Keychain.
// Without an Apple Team ID, a Keychain item's partition is the build's cdhash, so every
// rebuild loses access (verified in T1). Claude Code stores the same token in plain text in
// ~/.claude.json, so a user-only file is no weaker in practice.
import Foundation
import Security

public struct TokenStore {
    public let file: URL

    public init(file: URL) { self.file = file }

    public static var standard: TokenStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return TokenStore(file: support.appendingPathComponent("OverTheShoulder/token"))
    }

    /// Returns the saved token, or creates one. Rejects a file others can read and replaces it.
    public func load() throws -> String {
        if let t = try? read() { return t }
        return try rotate()
    }

    /// Like load(), but also says whether the old token was missing or unusable and got replaced
    /// (the menu then shows "token reset — copy the new setup line").
    public func loadReportingReset() throws -> (token: String, reset: Bool) {
        if let t = try? read() { return (t, false) }
        let existed = FileManager.default.fileExists(atPath: file.path)
        return (try rotate(), existed)
    }

    /// Writes a fresh random token (32 bytes, hex) and returns it.
    @discardableResult
    public func rotate() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw TokenError.random
        }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        let fm = FileManager.default
        let dir = file.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        // Write a 0600 temp file, then rename over the old one: never world-readable, and a crash
        // mid-way leaves either the old token or the new one, never no file.
        let tmp = dir.appendingPathComponent(".token-\(UUID().uuidString)")
        guard fm.createFile(atPath: tmp.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw TokenError.write
        }
        guard rename(tmp.path, file.path) == 0 else {
            try? fm.removeItem(at: tmp)
            throw TokenError.write
        }
        return token
    }

    /// The saved token if it is present and safe, without ever creating or replacing one.
    public func peek() -> String? { try? read() }

    func read() throws -> String {
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o777
        guard mode & 0o077 == 0 else { throw TokenError.permissions }
        let t = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count == 64, t.allSatisfy(\.isHexDigit) else { throw TokenError.malformed }
        return t
    }
}

public enum TokenError: Error { case random, write, permissions, malformed }
