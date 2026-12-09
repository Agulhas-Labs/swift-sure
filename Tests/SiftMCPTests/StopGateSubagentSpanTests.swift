//
// Copyright © Agulhas Labs
//

import Foundation
import SiftCore
@testable import SiftMCP
import Testing

/// A session's `Bash` call that ran while one of its subagents was working cannot tell its own changes from the subagent's, so the `Stop` gate counts none from it.
@Suite(.temporaryDirectories)
struct StopGateSubagentSpanTests {
    /// The moment just before `Depot.swift` changed, a little after the fixture was made.
    private static func settle(_ fixture: StopGateFixture) async throws -> Date {
        try await Task.sleep(for: .milliseconds(50))
        let mark = Date()
        try "struct Depot { var a = 1 }\n".write(toFile: fixture.depot, atomically: true, encoding: .utf8)
        return mark
    }

    /// Writes `lines` as the transcript of subagent `a1` of the fixture's session transcript.
    private static func subagent(_ fixture: StopGateFixture, _ lines: [[String: Any]]) throws {
        try FileManager.default.createDirectory(at: fixture.transcripts.appendingPathComponent("session/subagents"), withIntermediateDirectories: true)
        _ = try fixture.transcript(lines, named: "session/subagents/agent-a1")
    }

    /// A subagent's closing message, which carries no tool call.
    private static func reply(at time: Date) -> [String: Any] {
        let text: [String: Any] = ["type": "text", "text": "Done."]
        return ["type": "assistant", "isSidechain": true, "timestamp": StopGateFixture.stamp(time), "message": ["role": "assistant", "content": [text]]]
    }

    /// The session's own call: a `Bash` call from `now` to five seconds later, while `Depot.swift` changed.
    private static func session(_ fixture: StopGateFixture, at now: Date) throws -> String {
        try fixture.transcript([
            StopGateFixture.bash("t1", command: "ls", cwd: fixture.repo.path, at: now),
            StopGateFixture.result("t1", at: now.addingTimeInterval(5)),
        ])
    }

    @Test
    func aSpanWhileASubagentIsStillWorkingDoesNotBlock() async throws {
        let fixture = try StopGateFixture()
        let now = try await Self.settle(fixture)
        try Self.subagent(fixture, [StopGateFixture.bash("a1", command: "ls", cwd: fixture.repo.path, at: now.addingTimeInterval(-10))])

        let printed = try await fixture.hook(["transcript_path": Self.session(fixture, at: now)], now: now.addingTimeInterval(10))

        #expect(printed.isEmpty)
    }

    @Test
    func aSpanOverlappingAFinishedSubagentsWorkDoesNotBlock() async throws {
        let fixture = try StopGateFixture()
        let now = try await Self.settle(fixture)
        try Self.subagent(fixture, [
            StopGateFixture.bash("a1", command: "ls", cwd: fixture.repo.path, at: now.addingTimeInterval(1)),
            StopGateFixture.result("a1", at: now.addingTimeInterval(2)),
            Self.reply(at: now.addingTimeInterval(3)),
        ])

        let printed = try await fixture.hook(["transcript_path": Self.session(fixture, at: now)], now: now.addingTimeInterval(10))

        #expect(printed.isEmpty)
    }

    @Test
    func aSpanAfterTheSubagentFinishedStillBlocks() async throws {
        let fixture = try StopGateFixture()
        let now = try await Self.settle(fixture)
        try Self.subagent(fixture, [
            StopGateFixture.bash("a1", command: "ls", cwd: fixture.repo.path, at: now.addingTimeInterval(-20)),
            StopGateFixture.result("a1", at: now.addingTimeInterval(-15)),
            Self.reply(at: now.addingTimeInterval(-10)),
        ])

        let printed = try await fixture.hook(["transcript_path": Self.session(fixture, at: now)], now: now.addingTimeInterval(10))
        let reason = try #require(try StopGateFixture.blockReason(of: printed))

        #expect(reason.contains("1 Swift file (Depot.swift)"))
    }

    /// A subagent's `Bash` call written as one of several in message `message`, as parallel calls are logged.
    private static func call(_ id: String, message: String, _ fixture: StopGateFixture, at time: Date) -> [String: Any] {
        var line = StopGateFixture.bash(id, command: "ls", cwd: fixture.repo.path, at: time)
        var body = line["message"] as? [String: Any] ?? [:]
        body["id"] = message
        line["message"] = body
        return line
    }

    @Test
    func aSubagentStoppedMidCallLongBeforeTheSpanStillBlocks() async throws {
        let fixture = try StopGateFixture()
        let now = try await Self.settle(fixture)
        try Self.subagent(fixture, [StopGateFixture.bash("a1", command: "ls", cwd: fixture.repo.path, at: now.addingTimeInterval(-710))])
        let path = fixture.transcripts.appendingPathComponent("session/subagents/agent-a1.jsonl").path
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-700)], ofItemAtPath: path)

        let printed = try await fixture.hook(["transcript_path": Self.session(fixture, at: now)], now: now.addingTimeInterval(10))
        let reason = try #require(try StopGateFixture.blockReason(of: printed))

        #expect(reason.contains("1 Swift file (Depot.swift)"))
    }

    @Test
    func aSpanWhileOneOfASubagentsParallelCallsIsStillOutDoesNotBlock() async throws {
        let fixture = try StopGateFixture()
        let now = try await Self.settle(fixture)
        try Self.subagent(fixture, [
            Self.call("a1", message: "m1", fixture, at: now.addingTimeInterval(-10)),
            Self.call("a2", message: "m1", fixture, at: now.addingTimeInterval(-10)),
            StopGateFixture.result("a2", at: now.addingTimeInterval(-9)),
        ])

        let printed = try await fixture.hook(["transcript_path": Self.session(fixture, at: now)], now: now.addingTimeInterval(10))

        #expect(printed.isEmpty)
    }

    @Test
    func aLongSubagentTranscriptIsReadFromBothEnds() async throws {
        let fixture = try StopGateFixture()
        let now = try await Self.settle(fixture)
        let lines = [
            Self.call("a1", message: "m1", fixture, at: now.addingTimeInterval(-10)),
            StopGateFixture.result("a1", at: now.addingTimeInterval(-9)),
            Self.call("a2", message: "m2", fixture, at: now.addingTimeInterval(20)),
            StopGateFixture.result("a2", at: now.addingTimeInterval(21)),
            Self.reply(at: now.addingTimeInterval(22)),
        ]
        let text = try lines.map { try String(bytes: JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), encoding: .utf8) ?? "" }
        let filler = #"{"type":"attachment","attachment":{"content":""# + String(repeating: "x", count: 1000) + #""}}"#
        let body = text[0 ..< 2] + Array(repeating: filler, count: 20000) + text[2...]
        let directory = fixture.transcripts.appendingPathComponent("session/subagents")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data((body.joined(separator: "\n") + "\n").utf8).write(to: directory.appendingPathComponent("agent-a1.jsonl"))

        let printed = try await fixture.hook(["transcript_path": Self.session(fixture, at: now)], now: now.addingTimeInterval(30))

        #expect(printed.isEmpty)
    }

    @Test
    func theSessionsOwnEditWhileASubagentWorksStillBlocks() async throws {
        let fixture = try StopGateFixture()
        let now = Date()
        try Self.subagent(fixture, [StopGateFixture.bash("a1", command: "ls", cwd: fixture.repo.path, at: now.addingTimeInterval(-10))])
        let session = try fixture.transcript([StopGateFixture.edit("t1", path: fixture.depot), StopGateFixture.result("t1", at: now)])

        let printed = await fixture.hook(["transcript_path": session], now: now.addingTimeInterval(10))
        let reason = try #require(try StopGateFixture.blockReason(of: printed))

        #expect(reason.contains("1 Swift file (Depot.swift)"))
    }
}
