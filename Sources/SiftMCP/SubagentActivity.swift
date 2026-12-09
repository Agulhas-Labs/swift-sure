//
// Copyright © Agulhas Labs
//

import Foundation

/// When a session's subagents were working, read from their own transcripts beside the session's.
///
/// A file that changed in the checkout while a subagent was working may be the subagent's, so a session cannot tell its own `Bash` calls' changes from the subagent's over that time.
public struct SubagentActivity {
    /// The longest a call a subagent left without a result is taken to run on after its transcript was last written, in seconds: the `Bash` tool's longest timeout.
    ///
    /// A subagent stopped mid-call never writes the result, so without this bound it would count as working for the rest of the session.
    static let longestCallSeconds: Double = 600

    /// How much of a transcript one read takes, in bytes, walking from either end.
    static let chunkSize = 64 * 1024

    /// The interval each subagent of the session whose transcript is at `sessionTranscript` was working over, in seconds since 1970, in no particular order, leaving out any that ended before `earliest`.
    public static func intervals(ofSession sessionTranscript: URL, now: Date, from earliest: Double = -.infinity) -> [ClosedRange<Double>] {
        let directory = ServerPresence.subagentsDirectory(ofSession: sessionTranscript.path)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasPrefix("agent-") && $0.hasSuffix(".jsonl") }.compactMap {
            interval(ofTranscript: directory.appendingPathComponent($0), now: now, from: earliest)
        }
    }

    /// From the first to the last timestamp of the transcript at `url`, carried on where a call of its last turn has no result yet, or `nil` where it holds no timestamp or the interval ends before `earliest`.
    ///
    /// A subagent writes a call before the call changes anything and its result after, so a change made through a call it had answered lies inside this interval, and one made through a call still out lies inside it once it is carried on to `now`, but no further than ``longestCallSeconds`` past the file's last write.
    ///
    /// Only the transcript's first timestamped line and its last turn are read, so a long transcript costs no more than a short one.
    static func interval(ofTranscript url: URL, now: Date, from earliest: Double = -.infinity) -> ClosedRange<Double>? {
        let written = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? now.timeIntervalSince1970
        guard written + longestCallSeconds >= earliest, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let tail = lastTurn(of: handle)
        guard tail.working || written >= earliest, let start = firstInstant(of: handle) else { return nil }
        let carried = tail.working ? min(now.timeIntervalSince1970, written + longestCallSeconds) : start
        let interval = start ... max(start, tail.end ?? start, carried)
        return interval.upperBound >= earliest ? interval : nil
    }

    /// The last timestamp of the transcript `handle` reads, and whether a call of its last assistant turn has no result yet.
    ///
    /// A turn's parallel calls are written one per line under one message id, each result on a line of its own as it comes, so every call of that message counts, not only the last line's; walking back stops at an assistant line of another message or a user line that answers no call.
    private static func lastTurn(of handle: FileHandle) -> (end: Double?, working: Bool) {
        var end: Double?
        var answered: Set<String> = []
        var calls: [String] = []
        var turn: String?
        var lines = BackwardLines(handle: handle)
        while let line = lines.next() {
            if end == nil {
                end = instant(of: line[...])
            }
            guard line.range(of: assistantMarker) != nil || line.range(of: userMarker) != nil,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
            else { continue }
            let message = object["message"] as? [String: Any]
            let blocks = message?["content"] as? [[String: Any]] ?? []
            switch object["type"] as? String {
            case "user":
                let results = blocks.filter { $0["type"] as? String == "tool_result" }.compactMap { $0["tool_use_id"] as? String }
                guard !results.isEmpty else { return (end, calls.contains { !answered.contains($0) }) }
                answered.formUnion(results)
            case "assistant":
                let id = message?["id"] as? String
                let uses = blocks.filter { $0["type"] as? String == "tool_use" }.compactMap { $0["id"] as? String }
                if calls.isEmpty, turn == nil, !uses.isEmpty {
                    turn = id ?? ""
                } else if turn == nil || id == nil || id != turn {
                    return (end, calls.contains { !answered.contains($0) })
                }
                calls += uses
            default:
                continue
            }
        }
        return (end, calls.contains { !answered.contains($0) })
    }

    /// The first timestamp the transcript `handle` reads carries, read from its start in chunks until one is found.
    private static func firstInstant(of handle: FileHandle) -> Double? {
        guard (try? handle.seek(toOffset: 0)) != nil else { return nil }
        var pending = Data()
        while true {
            let chunk = (try? handle.read(upToCount: chunkSize)) ?? Data()
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 0x0A) {
                if let instant = instant(of: pending[pending.startIndex ..< newline]) {
                    return instant
                }
                pending = pending[(newline + 1)...]
            }
            if chunk.isEmpty {
                return instant(of: pending[...])
            }
        }
    }

    private static let assistantMarker = Data("\"assistant\"".utf8)
    private static let userMarker = Data("\"user\"".utf8)
    private static let timestampMarker = Data("\"timestamp\"".utf8)

    /// The timestamp `line` carries, in seconds since 1970, or `nil` where it carries none.
    private static func instant(of line: Data.SubSequence) -> Double? {
        guard line.range(of: timestampMarker) != nil, let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { return nil }
        return (object["timestamp"] as? String).flatMap(TranscriptScan.instant)?.timeIntervalSince1970
    }
}
