import Foundation
import Testing

/// `scripts/signing-identity.sh`, run against a fake `security` that lists canned identities.
struct SigningScriptTests {
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "scripts/signing-identity.sh")

    func pick(listing: String, override: String? = nil) throws -> String {
        let bin = FileManager.default.temporaryDirectory.appending(path: "fakebin-\(UUID())")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bin) }
        let fake = bin.appending(path: "security")
        try "#!/bin/sh\ncat <<'LIST'\n\(listing)\nLIST\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
        var env = ["PATH": "\(bin.path):/usr/bin:/bin"]
        if let override { env["SIGN_IDENTITY"] = override }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test func prefersDeveloperIDThenDevelopmentThenLocal() throws {
        let all = """
          1) AAAA "NotchHub Local Signing"
          2) BBBB "Apple Development: Someone (TEAM1)"
          3) CCCC "Developer ID Application: Someone (TEAM1)"
             3 valid identities found
        """
        #expect(try pick(listing: all) == "Developer ID Application: Someone (TEAM1)")
        #expect(try pick(listing: "  1) AAAA \"NotchHub Local Signing\"\n  2) BBBB \"Apple Development: Someone (TEAM1)\"")
                == "Apple Development: Someone (TEAM1)")
        #expect(try pick(listing: "  1) AAAA \"NotchHub Local Signing\"") == "NotchHub Local Signing")
    }

    @Test func emptyMeansAdHocAndOverrideWins() throws {
        #expect(try pick(listing: "     0 valid identities found") == "")
        #expect(try pick(listing: "  1) AAAA \"NotchHub Local Signing\"", override: "Mine") == "Mine")
    }
}
