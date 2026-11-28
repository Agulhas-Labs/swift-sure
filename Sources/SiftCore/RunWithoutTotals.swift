//
// Copyright © Agulhas Labs
//

import Foundation

/// The one `totals:` line a proof-form answer carries once at least one run was made, so a caller waiting on `^totals` finds an end to the verdict as it does on a plain run.
///
/// **Never `passed` or `failed` after the glyph**, because the plain run's own verdict reads those two prefixes as a run that passed or failed; this line says `proved` or `not proved`.
public struct RunWithoutTotals: Equatable {
    /// The whole line, starting `totals: ` at column zero.
    public let line: String

    /// The line for an answer that ran both legs and was rendered by ``RunWithoutAnswer``; `headline` is the answer's own first line, whose glyph the line repeats.
    init(answer: RunWithoutAnswer, headline: String) {
        guard answer.proven else {
            let glyph = headline.first.map(String.init) ?? "⚠"
            line = Self.notProved(glyph: glyph, without: Self.leg(answer.without, stop: answer.stopWithout), with: Self.leg(answer.with, stop: answer.stopWith))
            return
        }
        let pinned = answer.survivors(answer.testLines()).filter { !$0.isGuard }.count
        let guards = answer.guardSet.names.count
        let verbs = pinned == 1 ? "fails without the change and passes with it" : "fail without the change and pass with it"
        let named = guards == 0 ? "" : " · \(guards) named \(guards == 1 ? "guard passes" : "guards pass") both ways"
        line = "totals: ✔ proved · \(pinned) of \(pinned) \(verbs)\(named)"
    }

    /// The line for an answer that stopped after the run without the change, which never ran the one with it.
    public static func unrun(glyph: String, without: RunOutcome) -> RunWithoutTotals {
        RunWithoutTotals(line: notProved(glyph: glyph, without: leg(without, stop: nil), with: "not run"))
    }

    private init(line: String) {
        self.line = line
    }

    private static func notProved(glyph: String, without: String, with: String) -> String {
        "totals: \(glyph) not proved · without the change: \(without) · with it: \(with)"
    }

    /// How one run came out: that it did not build, or the tests it reported counted by how they ended.
    private static func leg(_ outcome: RunOutcome, stop: RunWithoutAnswer.Stop?) -> String {
        guard stop == nil else {
            return "did not build (no test ran)"
        }
        let tallies = outcome.report?.testOutcomes.tallies ?? [:]
        guard !tallies.isEmpty else {
            // The unresolved early exit has no stop to read: a run that failed with no test is one that did not build.
            return outcome.exitCode == 0 ? "no test reported" : "did not build (no test ran)"
        }
        let failed = tallies.values.count { $0.failed > 0 }
        let passed = tallies.values.count { $0.failed == 0 && $0.passed > 0 }
        return "\(passed) passed, \(failed) failed"
    }
}
