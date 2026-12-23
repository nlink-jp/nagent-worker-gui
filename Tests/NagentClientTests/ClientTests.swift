import Foundation
import NagentClient
import NagentWorkerCore
import Testing

/// Real processes: small scripts that answer in a set way (detailed design §10.3).
struct ClientTests {
    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("nagent-client-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func script(_ body: String, name: String = "nagent") throws -> String {
        let url = directory.appendingPathComponent(name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func client(_ extra: [String: String] = [:]) -> NagentClient {
        NagentClient(environment: nagentEnvironment(from: ["HOME": directory.path, "USER": "someone", "NAGENT_MODEL": "x"],
                                                    home: "/nowhere", override: extra))
    }

    @Test func givesOutputErrorAndCode() async throws {
        let path = try script("echo out; echo err >&2; exit 3")
        let outcome = await client().run(path, [], CallLimits(seconds: 5, bytes: 100))
        #expect(outcome == .exited(code: 3, output: Data("out\n".utf8), errorOutput: Data("err\n".utf8)))
    }

    @Test func passesArgumentsWithoutAShell() async throws {
        let path = try script("for a in \"$@\"; do echo \"[$a]\"; done")
        let outcome = await client().run(path, ["a b", "$(id)", "'", ""], CallLimits(seconds: 5, bytes: 100))
        #expect(outcome == .exited(code: 0, output: Data("[a b]\n[$(id)]\n[']\n[]\n".utf8), errorOutput: Data()))
    }

    @Test func givesAnEnvironmentAndDirectoryOfItsOwn() async throws {
        let path = try script("pwd; /usr/bin/env | /usr/bin/sort; cat")
        guard case .exited(0, let output, _) = await client(["NAGENT_STATE_DIR": "/s"]).run(path, [], CallLimits(seconds: 5, bytes: 4000)) else {
            Issue.record("did not exit")
            return
        }
        let lines = String(decoding: output, as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(lines.first == "/")
        #expect(lines.contains("HOME=\(directory.path)"))
        #expect(lines.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"))
        #expect(lines.contains("NAGENT_STATE_DIR=/s"))
        #expect(!lines.contains { $0.hasPrefix("NAGENT_MODEL") })
    }

    @Test func readsBothPipesWhenBothFill() async throws {
        let path = try script("/usr/bin/head -c 3000000 /dev/zero >&2; /usr/bin/head -c 1000000 /dev/zero; echo end >&2")
        guard case .exited(0, let output, let error) = await client().run(path, [], CallLimits(seconds: 10, bytes: 1_000_000)) else {
            Issue.record("did not exit")
            return
        }
        #expect(output.count == 1_000_000)
        #expect(error.count == 64 << 10)
    }

    @Test func refusesOutputOverTheLimit() async throws {
        let path = try script("/usr/bin/head -c 101 /dev/zero; sleep 20")
        #expect(await client().run(path, [], CallLimits(seconds: 10, bytes: 100)) == .tooLarge)
    }

    @Test func endsACallThatTakesTooLong() async throws {
        let path = try script("exec sleep 20")
        let start = ContinuousClock.now
        #expect(await client().run(path, [], CallLimits(seconds: 0.3, bytes: 100)) == .timedOut)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func killsAChildThatIgnoresTERM() async throws {
        let path = try script("trap '' TERM; while :; do sleep 0.1; done")
        let start = ContinuousClock.now
        // Long enough for the script to have set its trap on a busy Mac.
        #expect(await client().run(path, [], CallLimits(seconds: 2, bytes: 100)) == .timedOut)
        let took = ContinuousClock.now - start
        #expect(took > .seconds(2.8) && took < .seconds(10))
    }

    @Test func doesNotWaitForAPipeHeldByAnother() async throws {
        let path = try script("echo done; sleep 20 & exit 0")
        let start = ContinuousClock.now
        let outcome = await client().run(path, [], CallLimits(seconds: 10, bytes: 100))
        #expect(outcome == .exited(code: 0, output: Data("done\n".utf8), errorOutput: Data()))
        #expect(ContinuousClock.now - start < .seconds(6))
    }

    @Test func tellsASignalAndAMissingFile() async throws {
        let path = try script("kill -KILL $$")
        #expect(await client().run(path, [], CallLimits(seconds: 5, bytes: 100)) == .signalled(9))
        guard case .notStarted = await client().run(directory.path + "/none", [], CallLimits(seconds: 5, bytes: 100)) else {
            Issue.record("started")
            return
        }
    }

    @Test func aChosenPlaceIsTheOnlyOne() async throws {
        #expect(NagentClient.locate(chosen: directory.path + "/none") == nil)
        #expect(NagentClient.locate(chosen: directory.path) == nil, "a directory is no executable")
        let path = try script("exit 0")
        #expect(NagentClient.locate(chosen: path) == path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        #expect(NagentClient.locate(chosen: path) == nil)
        #expect(await client().overview(chosen: path) == .failure(.notFound))
    }

    @Test func anOldNagentIsToldByItsVersion() async throws {
        let old = try script("[ \"$1\" = --version ] && { echo 'nagent version v0.19.2'; exit 0; }; echo 'unknown flag: --json' >&2; exit 1", name: "old")
        #expect(await client().overview(chosen: old) == .failure(.tooOld(found: NagentVersion(0, 19, 2))))
        let new = try script("[ \"$1\" = --version ] && { echo 'nagent version v0.20.0'; exit 0; }; echo 'unknown flag: --json' >&2; exit 1", name: "new")
        #expect(await client().overview(chosen: new)
            == .failure(.failed(code: 1, message: ForeignText(untrusted: "unknown flag: --json", from: "error"))))
    }

    @Test func stoppingEndsAReadUnderWay() async throws {
        let path = try script("exec sleep 20")
        let client = client()
        async let outcome = client.run(path, [], CallLimits(seconds: 15, bytes: 100))
        try await Task.sleep(for: .milliseconds(500))
        client.stopReads()
        #expect(await outcome == .signalled(9))
    }

    /// Quitting ends reads, never an operation that may be half done.
    @Test func stoppingLeavesAnOperation() async throws {
        let overview = #"{"schema":1,"nagent":"v0.20.0","at":"2026-12-23T12:00:00Z","worker":{"process":"running","responding":true,"desired":"running"},"conditions":{"known":true,"items":[]}}"#
        let pause = try #require(NagentOperation(.pause, on: decodeAnswer(Overview.self, from: Data(overview.utf8))))
        let path = try script("sleep 1; echo \"$@\"")
        let client = client()
        async let answer = client.send(pause, chosen: path)
        try await Task.sleep(for: .milliseconds(400))
        client.stopReads()
        #expect(await answer == .accepted(ForeignText(untrusted: "worker pause", from: "nagent")))
        #expect(await client.send(pause, chosen: directory.path + "/none") == .notSent)
    }
}
