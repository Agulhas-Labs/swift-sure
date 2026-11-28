//
// Copyright © Agulhas Labs
//

import Foundation
import SiftCore
@testable import SiftMCP
import SimulatorServices
import Testing

struct SimUsageTests {
    private static var udid: String {
        "AAAAAAAA-2222-3333-4444-555555555555"
    }

    /// The log lines a closure wrote, through a temporary file removed afterwards.
    private static func lines(sourceLocation: SourceLocation = #_sourceLocation, _ body: (UsageLog) -> Void) throws -> [[String: Any]] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sim-usage-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        body(UsageLog(fileURL: file))
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return try text.split(separator: "\n").map { try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any], sourceLocation: sourceLocation) }
    }

    /// A device's memory read from a fixed table: three processes, 1054 MB.
    private static func memory() -> DeviceMemory? {
        let table = """
        10 1 0:01.00 launchd_sim /Devices/\(udid)/data/launchd_bootstrap.plist
        11 10 0:00.50 /RT/usr/libexec/a
        12 11 0:00.25 /RT/usr/libexec/b
        """
        let report = """
        a [10]: 64-bit    Footprint: 10 MB (16384 bytes per page)
        b [11]: 64-bit    Footprint: 20 MB (16384 bytes per page)
        c [12]: 64-bit    Footprint: 1 GB (16384 bytes per page)
        """
        return DeviceMemory(udid: udid, processTable: table) { _ in report }
    }

    private static func outcome(_ code: Int32, _ verdict: SingleDeviceSlim.Outcome.Verdict, _ text: String = "text") -> SingleDeviceSlim.Outcome {
        SingleDeviceSlim.Outcome(exitCode: code, verdict: verdict, text: text)
    }

    /// Each command writes one line naming its tool, the udid, whether it succeeded and its verdict, and hands the outcome back unchanged.
    @Test
    func eachSimCommandWritesOneLineWithItsVerdict() throws {
        let cases: [(SimUsage.Command, SingleDeviceSlim.Outcome)] = [
            (.slim, Self.outcome(0, .slimAtNextBoot)),
            (.stock, Self.outcome(0, .stockAtNextBoot)),
            (.status, Self.outcome(0, .stock)),
        ]
        for (tool, expected) in cases {
            var returned: SingleDeviceSlim.Outcome?
            let lines = try Self.lines { usage in
                returned = SimUsage.record(tool: tool, udid: Self.udid, usage: usage, root: "/repo", memory: { _ in nil }, outcome: { expected })
            }
            #expect(returned == expected)
            #expect(lines.count == 1)
            let line = try #require(lines.first)
            #expect(line["tool"] as? String == tool.rawValue)
            #expect(line["target"] as? String == Self.udid)
            #expect(line["ok"] as? Bool == true)
            #expect(line["err"] == nil)
            #expect((line["slim"] as? [String: Any])?["verdict"] as? String == expected.verdict.rawValue)
        }
    }

    /// A failing command records `ok: false` and the first line of its text.
    @Test
    func aFailureRecordsItsFirstLine() throws {
        let lines = try Self.lines { usage in
            _ = SimUsage.record(tool: .slim, udid: Self.udid, usage: usage, root: "/repo") { Self.outcome(1, .refused, "refused: booted\nShut it down") }
        }
        let line = try #require(lines.first)

        #expect(line["ok"] as? Bool == false)
        #expect(line["err"] as? String == "refused: booted")
        #expect((line["slim"] as? [String: Any])?["verdict"] as? String == "refused")
    }

    /// A booted device's status carries the injected memory, rounded; it is absent where the measurement throws or finds nothing.
    @Test
    func statusOfABootedDeviceCarriesItsMemoryAndLacksItWhenMeasuringFails() throws {
        let booted = Self.outcome(0, .slim)
        let measured = try Self.lines { usage in
            _ = SimUsage.record(tool: .status, udid: Self.udid, usage: usage, root: "/repo", memory: { _ in Self.memory() }, outcome: { booted })
        }
        let slim = try #require(measured.first?["slim"] as? [String: Any])
        #expect(slim["processes"] as? Int == 3)
        #expect(slim["footprintMB"] as? Int == 1054)

        let failures: [SimUsage.Measure] = [{ _ in throw MeasureFailure() }, { _ in nil }]
        for failing in failures {
            let lines = try Self.lines { usage in
                _ = SimUsage.record(tool: .status, udid: Self.udid, usage: usage, root: "/repo", memory: failing) { booted }
            }
            let slim = try #require(lines.first?["slim"] as? [String: Any])
            #expect(slim["verdict"] as? String == "slim")
            #expect(slim["processes"] == nil)
            #expect(slim["footprintMB"] == nil)
        }
    }

    /// Slim and stock, and a status of a device that is not booted, never measure.
    @Test
    func onlyABootedStatusMeasures() throws {
        final class Calls: @unchecked Sendable { var made = 0 }
        let calls = Calls()
        let measure: SimUsage.Measure = { _ in
            calls.made += 1
            return Self.memory()
        }
        _ = try Self.lines { usage in
            _ = SimUsage.record(tool: .slim, udid: Self.udid, usage: usage, root: "/repo", memory: measure) { Self.outcome(0, .slim) }
            _ = SimUsage.record(tool: .stock, udid: Self.udid, usage: usage, root: "/repo", memory: measure) { Self.outcome(0, .bootedNoOverride) }
            _ = SimUsage.record(tool: .status, udid: Self.udid, usage: usage, root: "/repo", memory: measure) { Self.outcome(0, .slimAtNextBoot) }
            _ = SimUsage.record(tool: .status, udid: Self.udid, usage: usage, root: "/repo", memory: measure) { Self.outcome(1, .refused) }
        }

        #expect(calls.made == 0)
    }

    /// The `slim` field round-trips through the scan's entry, is left out when nil, and a line from before it still reads.
    @Test
    func theSlimFieldRoundTripsAndAnOldLineStillReads() throws {
        let with = try Self.lines { usage in
            usage.record(tool: "sim status", target: Self.udid, root: "/repo", milliseconds: 5, succeeded: true, slim: SimSlim(verdict: "slim", processes: 3, footprintMB: 900))
        }
        let line = try JSONSerialization.data(withJSONObject: #require(with.first))
        #expect(UsageScan.Entry(line: line)?.slim == SimSlim(verdict: "slim", processes: 3, footprintMB: 900))

        let without = try Self.lines { usage in
            usage.record(tool: "where", target: "Depot", root: "/repo", milliseconds: 5, succeeded: true)
        }
        #expect(without.first?["slim"] == nil)
        let old = Data(#"{"ts":"2026-10-01T00:00:00Z","tool":"where","root":"/repo","ms":1,"ok":true,"target":"Depot"}"#.utf8)
        let entry = try #require(UsageScan.Entry(line: old))
        #expect(entry.slim == nil)
        #expect(entry.target == "Depot")
    }

    /// A scan over lookup lines and `sim` lines reports what a scan over the lookup lines alone does: no udid is a top target and a refusal is not a failed lookup.
    @Test
    func simLinesAreNotCountedAsLookups() throws {
        let lookups = try Self.lines { usage in
            usage.record(tool: "where", target: "Depot", root: "/repo", milliseconds: 5, succeeded: true)
            usage.record(tool: "digest", target: "Ledger", root: "/repo", milliseconds: 5, succeeded: false, error: "no such type")
        }
        let sims = try Self.lines { usage in
            _ = SimUsage.record(tool: .status, udid: Self.udid, usage: usage, root: "/repo", memory: { _ in nil }, outcome: { Self.outcome(1, .refused, "refused: not listed") })
            _ = SimUsage.record(tool: .slim, udid: Self.udid, usage: usage, root: "/repo") { Self.outcome(0, .slimAtNextBoot) }
        }
        func scan(_ lines: [[String: Any]]) throws -> UsageScan {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("sim-scan-\(UUID().uuidString).jsonl")
            defer { try? FileManager.default.removeItem(at: file) }
            let text = try lines.map { try String(bytes: JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), encoding: .utf8) ?? "" }.joined(separator: "\n")
            try text.write(to: file, atomically: true, encoding: .utf8)
            return try UsageScan.load(fileURL: file).get()
        }

        let alone = try scan(lookups)
        let mixed = try scan(lookups + sims)

        #expect(mixed.entries.count == alone.entries.count)
        #expect(mixed.logged == alone.logged)
        #expect(mixed.malformed == 0)
        #expect(mixed.topTargets().map(\.label) == alone.topTargets().map(\.label))
        #expect(mixed.failureGroups.map(\.reason) == alone.failureGroups.map(\.reason))
        #expect(mixed.savings?.calls == alone.savings?.calls)
        #expect(mixed.cliLoggedSince == alone.cliLoggedSince)
    }
}

private extension SimUsageTests {
    struct MeasureFailure: Error {}
}
