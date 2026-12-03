import Foundation
import Testing
@testable import NotchHub

/// Runs the real NowPlayingBridge library under /usr/bin/perl, the way the app does. If a macOS
/// update stops perl from loading it or MediaRemote from answering, this fails instead of Now
/// Playing quietly falling back to Music and Spotify.
struct BridgeTests {
    /// `swift build` puts the library next to the test bundle's build products.
    static var library: URL? {
        let build = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: ".build")
        return ["debug", "release"].map { build.appending(path: "\($0)/libNowPlayingBridge.dylib") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    @Test func perlLoadsTheBridgeAndItReports() throws {
        let library = try #require(Self.library, "build the package first (swift build)")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", MediaRemoteStream.perlScript, library.path]
        let output = Pipe(), input = Pipe()
        process.standardOutput = output
        process.standardInput = input
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { process.terminate() }

        // The bridge reports the current state as soon as it starts, playing or not.
        let line = try #require(Self.firstLine(of: output.fileHandleForReading, within: 5), "no report within 5 seconds")
        let json = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        #expect(json["error"] == nil, "bridge said: \(json["error"] ?? "")")
        #expect(json["playing"] is NSNumber)

        // Closing stdin is how the app quitting looks to the bridge: it must exit.
        try input.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        #expect(!process.isRunning)
    }

    private static func firstLine(of handle: FileHandle, within seconds: TimeInterval) -> Data? {
        let reader = LineReader()
        let found = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var line: Data?
        handle.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; found.signal(); return }
            if line == nil, let first = reader.append(data).first { line = first; found.signal() }
        }
        _ = found.wait(timeout: .now() + seconds)
        handle.readabilityHandler = nil
        return line
    }
}
