//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCLI
import SiftCore
@testable import SiftMCP
import Testing

/// A line the hook amended in place ran with a leg replaced by the index call, so the audit scores its lookup as answered by the hook, read from the suppression log's `amendedLegs` row, and the replay counts the verdict as a recovery.
@Suite(.temporaryDirectories)
struct AmendedLegScoringTests {
    private static var call: String {
        "t1"
    }

    private static func line(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    /// One multi-statement Bash call holding a cold Swift read, with an ordinary result.
    private static var transcript: String {
        [
            line([
                "type": "assistant",
                "timestamp": "2026-10-05T18:00:01.250Z",
                "message": ["content": [["type": "tool_use", "id": call, "name": "Bash", "input": ["command": "ls /repo; cat /repo/Sources/App/Other.swift"]]]],
            ]),
            line([
                "type": "user",
                "message": ["content": [["type": "tool_result", "tool_use_id": call, "content": [["type": "text", "text": "struct Other {}"]]]]],
            ]),
        ].joined(separator: "\n") + "\n"
    }

    /// The tally the audit scores the transcript at, with `rows` written to the suppression log first: each a rule and the symbol it names.
    private static func scored(rows: [(rule: String, symbol: String)]) throws -> TranscriptTally {
        let directory = try TemporaryDirectory.make("amended-leg-scoring")
        let file = directory.appendingPathComponent("session.jsonl")
        try transcript.write(to: file, atomically: true, encoding: .utf8)
        let suppressions = directory.appendingPathComponent("suppressions.jsonl")
        let log = SuppressionLog(fileURL: suppressions)
        for row in rows {
            log.note(symbol: row.symbol, directory: "/repo", rule: row.rule, call: call)
        }
        return TranscriptFixture.scored(transcript: file, suppressionLog: suppressions)
    }

    @Test
    func anAmendedLineIsIndexedAndAnsweredNeverColdOrBatched() throws {
        let tally = try Self.scored(rows: [("amendedLegs", "swift-sure digest 'Other'")])

        #expect(tally.indexed == 1)
        #expect(tally.answered == 1)
        #expect(tally.batched == 0)
        #expect(tally.cold == 0)
    }

    @Test
    func aLineRunWholeStaysBatched() throws {
        let tally = try Self.scored(rows: [("answerWithheld", "otherStatementsRun")])

        #expect(tally.batched == 1)
        #expect(tally.cold == 1)
        #expect(tally.answered == 0)
    }

    @Test
    func aLineWithNoRowStaysCold() throws {
        let tally = try Self.scored(rows: [])

        #expect(tally.cold == 1)
        #expect(tally.batched == 0)
        #expect(tally.indexed == 0)
    }

    @Test
    func theReplayCountsAnAmendedLegVerdictAsRecovered() {
        #expect(ReplayVerdict(token: "amended", rule: "amendedLegs").recovers)
        #expect(!ReplayVerdict(token: "amended", rule: "RunAdvice").recovers)
        #expect(!ReplayVerdict(token: "allowed", rule: "windowBeside").recovers)
        #expect(ReplayVerdict(token: "in-place", rule: "adviceTaken").recovers)
    }

    @Test
    func callsAmendedReadsOnlyAmendedLegRows() throws {
        let directory = try TemporaryDirectory.make("amended-leg-rows")
        let file = directory.appendingPathComponent("suppressions.jsonl")
        let log = SuppressionLog(fileURL: file)
        log.note(symbol: "swift-sure digest 'A'", directory: "/repo", rule: "amendedLegs", call: "a")
        log.note(symbol: "otherStatementsRun", directory: "/repo", rule: "answerWithheld", call: "b")
        log.note(symbol: "swift-sure digest 'C'", directory: "/repo", rule: "amendedLegs")

        #expect(SuppressionLog.callsAmended(in: file) == ["a"])
        #expect(SuppressionLog.callsAmended(in: directory.appendingPathComponent("missing.jsonl")).isEmpty)
    }

    /// A row of another rule whose text carries the amended-line rule's name, quoted as the rule's own field is, is not read as an amendment.
    @Test
    func callsAmendedReadsTheRuleNotTheText() throws {
        let directory = try TemporaryDirectory.make("amended-leg-text")
        let file = directory.appendingPathComponent("suppressions.jsonl")
        let log = SuppressionLog(fileURL: file)
        // Written with one quote in front, the value ends in the name followed by the field's closing quote.
        log.note(symbol: "\"\(ReplayVerdict.amendedLegs)", directory: "/repo", rule: "answerWithheld", call: "other")

        let text = try String(contentsOf: file, encoding: .utf8)
        try #require(text.contains("\"\(ReplayVerdict.amendedLegs)\""), "the row must pass the byte filter: \(text)")

        #expect(SuppressionLog.callsAmended(in: file).isEmpty)
    }
}
