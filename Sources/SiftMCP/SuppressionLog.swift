//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
import SiftCore

/// The denials the gate held back, one JSON line each — so its fire rate is a number rather than a guess.
///
/// A gate that suppresses 90% of nudges and one that suppresses 2% look identical from the outside, and an invisible suppression rate is the same shape of problem as the adoption number this tool exists to make honest. Append-only beside the advice ledger, best-effort like the usage log: a failure to record must never decide whether a tool call happens, so every failure is swallowed.
///
/// The appending belongs to ``SiftCore/JSONLineLog``. Opening, seeking and writing here on its own is the pattern that appender documents losing lines under concurrent writers — and this log's writer is the `pre-tool-use` hook, one process per tool call, so concurrent appends are its ordinary traffic. A lost line is a withheld denial the rate never counts: the one number this log exists for, under-reported in silence.
public struct SuppressionLog: Sendable {
    private let log: JSONLineLog?
    /// Told the rule of every entry as it is noted, so a replay that writes the log nowhere still learns which gate withheld a call.
    private let noted: (@Sendable (_ rule: String) -> Void)?
    /// Where each entry is held instead of written, for a reading that may never be the one the call is decided by.
    private let deferred: Deferred?

    public init(fileURL: URL, noted: (@Sendable (_ rule: String) -> Void)? = nil) {
        log = JSONLineLog(fileURL: fileURL, subject: "suppression log")
        self.noted = noted
        deferred = nil
    }

    /// A log that writes nothing, holding each entry in `deferred` until ``replay(_:)`` notes it in the log of the reading taken.
    public init(deferringTo deferred: Deferred) {
        log = nil
        noted = nil
        self.deferred = deferred
    }

    /// The shared per-user record, beside the advice ledger it explains.
    public static func standard() -> SuppressionLog {
        SuppressionLog(fileURL: standardFileURL)
    }

    /// Where the shared per-user record lives.
    public static var standardFileURL: URL {
        AdviceLedger.standardDirectory().appendingPathComponent("suppressions.jsonl")
    }

    /// Records that a built suggestion was withheld for a lookup under `directory`, and which gate withheld it.
    ///
    /// `rule` because there is more than one gate, and a rate that cannot say *which* gate fired is the same shape of blindness as no rate at all — one over-firing rule inside a healthy total is invisible. `symbol` is optional for the same reason the gates differ: a search the index could not have served often names no symbol at all, which is precisely why it was withheld. `call` is the `tool_use_id` of the call judged, where the harness gave one, so the audit can find this verdict again for that call.
    ///
    /// `fields` are written beside those for a rule that has more to say, never over them: an `overTime` names the shapes that overran and the back-off they armed (``InPlaceOverrun/suppressionFields``).
    public func note(symbol: String?, directory: String?, rule: String, call: String? = nil, fields: [String: Any] = [:]) {
        if let deferred {
            deferred.hold(Deferred.Entry(symbol: symbol, directory: directory, rule: rule, call: call, fields: fields))
            return
        }
        var entry: [String: Any] = fields
        entry["ts"] = ISO8601DateFormatter().string(from: Date())
        entry["rule"] = rule
        if let symbol {
            entry["symbol"] = symbol
        }
        if let directory {
            entry["dir"] = directory
        }
        if let call {
            entry["call"] = call
        }
        log?.append(entry)
        noted?(rule)
    }

    /// Notes every entry `deferred` holds here, in the order it was held.
    public func replay(_ deferred: Deferred) {
        for entry in deferred.entries {
            note(symbol: entry.symbol, directory: entry.directory, rule: entry.rule, call: entry.call, fields: entry.fields)
        }
    }

    /// The rule the log at `fileURL` records for each of `calls`, as written, for the calls it names.
    ///
    /// Where a call has more than one entry the last wins. A line naming none of `calls` is skipped before it is parsed, because the log is never trimmed and a caller asks for a few ids.
    public static func rules(ofCalls calls: Set<String>, in fileURL: URL) -> [String: String] {
        guard !calls.isEmpty, let data = try? Data(contentsOf: fileURL) else { return [:] }
        let needles = calls.map { Data($0.utf8) }
        var rules: [String: String] = [:]
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) where needles.contains(where: { line.range(of: $0) != nil }) {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let call = entry["call"] as? String, calls.contains(call),
                  let rule = entry["rule"] as? String
            else { continue }
            rules[call] = rule
        }
        return rules
    }

    /// The `tool_use_id`s of the calls the log at `fileURL` records letting run with an in-place answer withheld — on worth, or for a line run whole for its other statements — each with the withholding it logged, or none where it cannot be read.
    ///
    /// Only an entry naming its call counts: one written before calls were named cannot be tied to a transcript's call, and a guess by time and directory could pin one call's verdict on another. Only the first `prefix` bytes are read where it is given, so two scans of one snapshot read the log as it stood when the snapshot was taken.
    public static func callsLetThrough(in fileURL: URL, prefix: Int? = nil) -> [String: InPlaceAnswerer.Withholding] {
        guard let whole = try? Data(contentsOf: fileURL) else { return [:] }
        let data = prefix.map { whole.prefix($0) } ?? whole
        let markers = [InPlaceAnswerer.Withholding.notSmaller, .otherStatementsRun, .windowBeside, .linesNotShown, .notWorthTheTurn].map { Data("\"\($0.rawValue)\"".utf8) }
        var calls: [String: InPlaceAnswerer.Withholding] = [:]
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) where markers.contains(where: { line.range(of: $0) != nil }) {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  entry["rule"] as? String == "answerWithheld",
                  let why = (entry["symbol"] as? String).flatMap(InPlaceAnswerer.Withholding.init(rawValue:)),
                  why == .otherStatementsRun || why == .windowBeside || TextSearch.Rule(loggedAs: why) != nil,
                  let call = entry["call"] as? String
            else { continue }
            calls[call] = why
        }
        return calls
    }

    /// The `tool_use_id`s of the calls the log at `fileURL` records amending in place (the amended-line rule): the line ran with a leg replaced by the index call, so the audit scores the lookup answered by the hook.
    ///
    /// Only an entry naming its call counts, and only the first `prefix` bytes are read where it is given.
    public static func callsAmended(in fileURL: URL, prefix: Int? = nil) -> Set<String> {
        guard let whole = try? Data(contentsOf: fileURL) else { return [] }
        let data = prefix.map { whole.prefix($0) } ?? whole
        let marker = Data("\"\(ReplayVerdict.amendedLegs)\"".utf8)
        var calls: Set<String> = []
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) where line.range(of: marker) != nil {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  entry["rule"] as? String == ReplayVerdict.amendedLegs,
                  let call = entry["call"] as? String
            else { continue }
            calls.insert(call)
        }
        return calls
    }

    /// The `tool_use_id`s of the calls the log at `fileURL` records the hook standing aside from — backing off, or an answer that ran out of time — each with the cause it logged.
    ///
    /// Apart from ``callsLetThrough(in:prefix:)`` because the two mean different things: every entry that reads back is a lookup scored out of `cold`, and these stay misses and only gain a name. Same rules otherwise: only an entry naming its call counts, the last wins, and only the first `prefix` bytes are read where it is given.
    public static func callsStoodAside(in fileURL: URL, prefix: Int? = nil) -> [String: StoodAside] {
        callsStoodAside(from: withheldEntries(in: fileURL, prefix: prefix))
    }

    /// ``callsStoodAside(in:prefix:)`` over entries already read, so an audit parses the log once for this and ``overruns(from:since:until:root:)``.
    static func callsStoodAside(from entries: [[String: Any]]) -> [String: StoodAside] {
        var calls: [String: StoodAside] = [:]
        for entry in entries {
            guard let why = (entry["symbol"] as? String).flatMap(InPlaceAnswerer.Withholding.init(rawValue:)).flatMap(StoodAside.init(logged:)),
                  let call = entry["call"] as? String
            else { continue }
            calls[call] = why
        }
        return calls
    }

    /// How many `overTime` entries in the log at `fileURL` record a real overrun — an answer that ran past its budget and armed a back-off, so naming shapes — stamped within `since` up to `until` (exclusive), or all of them where an edge is `nil`, and logged from `root` or a directory beneath it where one is given.
    ///
    /// An `overTime` with no shapes is a line whose budget was spent before its Swift leg was asked: nothing overran, so it is no cause of a back-off and is not counted. Entries written before shapes were logged carry none and so count in no total.
    public static func overruns(in fileURL: URL, prefix: Int? = nil, since: Date? = nil, until: Date? = nil, root: String? = nil) -> Int {
        overruns(from: withheldEntries(in: fileURL, prefix: prefix), since: since, until: until, root: root)
    }

    /// ``overruns(in:prefix:since:until:root:)`` over entries already read.
    ///
    /// The `root` test is the one `report --root` applies to a logged call's root: canonically compared, the directory itself or beneath it.
    static func overruns(from entries: [[String: Any]], since: Date? = nil, until: Date? = nil, root: String? = nil) -> Int {
        let stamp = ISO8601DateFormatter()
        return entries.filter { entry in
            guard entry["symbol"] as? String == InPlaceAnswerer.Withholding.overTime.rawValue,
                  let shapes = entry["shapes"] as? [String], !shapes.isEmpty
            else { return false }
            if let root, (entry["dir"] as? String).map({ CanonicalPath.of($0).isWithin(root) }) != true {
                return false
            }
            guard since != nil || until != nil else { return true }
            guard let moment = (entry["ts"] as? String).flatMap(stamp.date(from:)) else { return false }
            return since.map { moment >= $0 } ?? true && until.map { moment < $0 } ?? true
        }.count
    }

    /// The parsed `answerWithheld` entries of the log whose withholding is one the hook stood aside for, so a log of thousands of other lines is not parsed.
    static func withheldEntries(in fileURL: URL, prefix: Int?) -> [[String: Any]] {
        guard let whole = try? Data(contentsOf: fileURL) else { return [] }
        let data = prefix.map { whole.prefix($0) } ?? whole
        let markers = StoodAside.allCases.map { Data("\"\($0.rawValue)\"".utf8) }
        return data.split(separator: 0x0A, omittingEmptySubsequences: true).compactMap { line in
            guard markers.contains(where: { line.range(of: $0) != nil }),
                  let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  entry["rule"] as? String == "answerWithheld"
            else { return nil }
            return entry
        }
    }
}

public extension SuppressionLog {
    /// The entries noted for a reading that may never be the one a call is decided by, held until it is (``SuppressionLog/replay(_:)``) and dropped where it is not.
    final class Deferred: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [Entry] = []

        public init() {}

        /// The entries held, in order.
        var entries: [Entry] {
            lock.lock()
            defer { lock.unlock() }
            return held
        }

        /// Holds `entry` after those already held.
        func hold(_ entry: Entry) {
            lock.lock()
            defer { lock.unlock() }
            held.append(entry)
        }
    }
}

extension SuppressionLog.Deferred {
    /// One entry as ``SuppressionLog/note(symbol:directory:rule:call:fields:)`` was handed it.
    struct Entry {
        let symbol: String?
        let directory: String?
        let rule: String
        let call: String?
        let fields: [String: Any]
    }
}
