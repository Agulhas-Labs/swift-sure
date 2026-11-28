//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCore
import Testing

/// Every proof-form answer that ran a leg closes its verdict with one `totals:` line, which says `proved` or `not proved` and never the words a plain run's own verdict reads.
@Suite(.temporaryDirectories)
struct RunWithoutTotalsTests {
    private static func totalsLines(_ answer: RunWithoutAnswer, sourceLocation: SourceLocation = #_sourceLocation) -> [String] {
        let text = answer.render().text
        let lines = text.split(separator: "\n").map(String.init)
        let totals = lines.filter { $0.hasPrefix("totals: ") }
        #expect(totals.count == 1, "\(text)", sourceLocation: sourceLocation)
        #expect(!lines.contains { $0.hasPrefix("totals: ✔ passed") || $0.hasPrefix("totals: ✘ failed") }, "\(text)", sourceLocation: sourceLocation)
        return totals
    }

    /// One pinning test: the proof says so in the singular.
    @Test
    func aProofWithOnePinSaysSo() {
        let answer = RunWithoutAnswerTests.judged(without: RunWithoutAnswerTests.run(["a()": false]), with: RunWithoutAnswerTests.run(["a()": true]))

        #expect(Self.totalsLines(answer) == ["totals: ✔ proved · 1 of 1 fails without the change and passes with it"])
    }

    /// Pins and a named guard: the guard is counted apart.
    @Test
    func aProofWithAGuardCountsItApart() {
        let answer = RunWithoutAnswerTests.judged(
            without: RunWithoutAnswerTests.run(["a()": false, "b()": false, "c()": true]),
            with: RunWithoutAnswerTests.run(["a()": true, "b()": true, "c()": true]),
            guards: ["c()"]
        )

        #expect(Self.totalsLines(answer) == ["totals: ✔ proved · 2 of 2 fail without the change and pass with it · 1 named guard passes both ways"])
    }

    /// Tests that did not compile without the change carry the headline's own glyph.
    @Test
    func aSuiteThatDidNotCompileWithoutTheChangeIsMarked() throws {
        let directory = try RunWithoutAnswerTests.directory(holding: ["Tests/WidgetTests/WidgetTests.swift": "import Testing\n@testable import Widgets\n"])
        let without = RunWithoutAnswerTests.failedBeforeTests("Tests/WidgetTests/WidgetTests.swift:3:5: error: cannot find 'Gadget' in scope\n")
        let answer = RunWithoutAnswerTests.judged(without: without, with: RunWithoutAnswerTests.run(["a()": true]), workingDirectory: directory)

        #expect(Self.totalsLines(answer) == ["totals: ◇ not proved · without the change: did not build (no test ran) · with it: 1 passed, 0 failed"])
    }

    /// A pin that passes both ways: both legs' counts are given.
    @Test
    func aTestThatPassesBothWaysSaysBothCounts() {
        let answer = RunWithoutAnswerTests.judged(
            without: RunWithoutAnswerTests.run(["a()": true, "b()": false]),
            with: RunWithoutAnswerTests.run(["a()": true, "b()": true])
        )

        #expect(Self.totalsLines(answer) == ["totals: ✘ not proved · without the change: 1 passed, 1 failed · with it: 2 passed, 0 failed"])
    }

    /// The build failing with the change is a not-proved ✘ whose with-leg did not build.
    @Test
    func aBuildThatFailsWithTheChangeIsMarked() {
        let answer = RunWithoutAnswerTests.judged(
            without: RunWithoutAnswerTests.run(["a()": false]),
            with: RunWithoutAnswerTests.failedBeforeTests("Sources/Widgets/Widget.swift:5:13: error: cannot find 'x' in scope\n")
        )

        #expect(Self.totalsLines(answer) == ["totals: ✘ not proved · without the change: 0 passed, 1 failed · with it: did not build (no test ran)"])
    }

    /// Neither leg reporting a test is a ⚠ with both legs said to have reported none.
    @Test
    func neitherLegReportingATestIsMarked() {
        let answer = RunWithoutAnswerTests.judged(without: RunWithoutAnswerTests.run([:]), with: RunWithoutAnswerTests.run([:]))

        #expect(Self.totalsLines(answer) == ["totals: ⚠ not proved · without the change: no test reported · with it: no test reported"])
    }

    /// The answer that stopped before the run with the change says that leg did not run.
    @Test
    func anAnswerThatStoppedBeforeTheSecondLegSaysSo() {
        let without = RunWithoutAnswerTests.failedBeforeTests("error: Failed to clone repository https://example.com/Gizmo.git\n")

        #expect(RunWithoutTotals.unrun(glyph: "✘", without: without).line == "totals: ✘ not proved · without the change: did not build (no test ran) · with it: not run")
    }
}
