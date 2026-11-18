// A tiny test runner: the Command Line Tools ship neither XCTest nor Swift Testing's macros.
// `swift run CoreChecks` exits non-zero on the first failing group.
import Core
import Foundation

var failures = 0
@MainActor func check(_ ok: Bool, _ what: String, file: String = #fileID, line: Int = #line) {
    if !ok { failures += 1; print("FAIL \(file):\(line) \(what)") }
}

check(OTS.version.split(separator: ".").count == 3, "version is semver")

// TokenStore: creates once, survives reload, file is 0600, rejects loose perms and junk.
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ots-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = TokenStore(file: dir.appendingPathComponent("sub/token"))
    let a = try store.load()
    check(a.count == 64 && a.allSatisfy(\.isHexDigit), "token is 64 hex chars")
    check(try store.load() == a, "token survives reload")
    let mode = (try FileManager.default.attributesOfItem(atPath: store.file.path)[.posixPermissions] as! NSNumber).intValue
    check(mode == 0o600, "token file is 0600 (got \(String(mode, radix: 8)))")
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.file.path)
    let b = try store.load()
    check(b != a, "world-readable token is replaced")
    try "junk".write(to: store.file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.file.path)
    check(try store.load() != "junk", "malformed token is replaced")
    let c = try store.load(); let d = try store.rotate()
    let e = try store.load()
    check(c != d && e == d, "rotate replaces the token")
} catch {
    check(false, "TokenStore threw \(error)")
}

print(failures == 0 ? "CoreChecks: all passed" : "CoreChecks: \(failures) failed")
if failures > 0 { fatalError("CoreChecks failed") }
