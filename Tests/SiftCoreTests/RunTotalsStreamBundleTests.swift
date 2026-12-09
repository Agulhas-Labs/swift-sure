//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCore
import Testing

/// Covers the `totals:` line of a `swift test` whose console printed fewer bundle tallies than the package declares, read beside the event stream the run wrote.
///
/// A tally the relay dropped is not a bundle that did not run: where the stream ended tests from every declared target, the line is a pass counted from the stream, and where it holds no ending from one, the shortfall stands and names that target.
struct RunTotalsStreamBundleTests {
    /// Four test targets, each with its own tests, in the manifest's order.
    private static let bundles: [(target: String, tests: [String])] = [
        ("AlphaTests", ["one()", "two()"]),
        ("BetaTests", ["three()"]),
        ("GizmoTests", ["four()", "five()", "six()"]),
        ("WidgetTests", ["seven()", "eight()"]),
    ]

    private static let declared = RunTestBundles.declaredByManifest(bundles.map(\.target))

    private static func streamID(_ target: String, _ test: String) -> String {
        "\(target).Checks/\(test)/Checks.swift:3:6".replacingOccurrences(of: "/", with: #"\/"#)
    }

    private static func record(_ target: String, _ test: String) -> [String] {
        let id = streamID(target, test)
        return [
            #"{"kind":"test","payload":{"id":"\#(id)","isParameterized":false,"kind":"function","name":"\#(test)"},"version":"6.4.0"}"#,
            #"{"kind":"event","payload":{"instant":{"absolute":1,"since1970":0},"iteration":1,"kind":"testStarted","messages":[],"testID":"\#(id)"},"version":"6.4.0"}"#,
            #"{"kind":"event","payload":{"instant":{"absolute":2,"since1970":0},"iteration":1,"kind":"testEnded","messages":[],"testID":"\#(id)"},"version":"6.4.0"}"#,
        ]
    }

    /// The stream of a run that ended every test of the targets named.
    private static func stream(of targets: [String]) -> ShardEventStream {
        ShardEventStream.read(bundles.filter { targets.contains($0.target) }.flatMap { bundle in bundle.tests.flatMap { record(bundle.target, $0) } }.joined(separator: "\n"))
    }

    /// The console of a passing run in which each of `ran` relayed its tests' endings, and only those in `tallied` their opening and closing tally.
    private static func console(ran: [String], tallied: [String]) -> [String] {
        bundles.filter { ran.contains($0.target) }.flatMap { bundle in
            let printed = tallied.contains(bundle.target)
            return (printed ? ["◇ Test run started."] : [])
                + bundle.tests.map { "✔ Test \($0) passed after 0.001 seconds." }
                + (printed ? ["✔ Test run with \(bundle.tests.count) \(bundle.tests.count == 1 ? "test" : "tests") in 1 suite passed after 0.010 seconds."] : [])
        }
    }

    private static func totals(_ lines: [String], stream: ShardEventStream?, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
        var filter = RunOutputFilter(invokedAs: ["swift", "test"])
        filter.consume(Data((lines.joined(separator: "\n") + "\n").utf8))
        if let stream {
            filter.read(eventStream: stream)
        }
        let report = filter.finish(exitCode: 0)
        let answer = RunReportRenderer(kind: .swiftTest, workingDirectory: URL(fileURLWithPath: "/Users/dev/Depot"), testBundles: declared)
            .render(report, exitCode: 0, logURL: nil)
        return try #require(answer.split(separator: "\n").first { $0.hasPrefix("totals:") }.map(String.init), sourceLocation: sourceLocation)
    }

    private static var allTargets: [String] {
        bundles.map(\.target)
    }

    /// Whether the run `lines` and `stream` describe may stand for its tree, the proof a gate skips on.
    private static func proved(_ lines: [String], stream: ShardEventStream) -> Bool {
        var filter = RunOutputFilter(invokedAs: ["swift", "test"])
        filter.consume(Data((lines.joined(separator: "\n") + "\n").utf8))
        filter.read(eventStream: stream)
        let outcome = RunOutcome(kind: .swiftTest, logKey: "swift test", exitCode: 0, report: filter.finish(exitCode: 0), log: nil, repositoryRoot: nil)
        return outcome.provedGreen(testBundles: declared)
    }

    /// The stream of a run that ended every test of AlphaTests, BetaTests and GizmoTests, then the WidgetTests records `widget`.
    private static func streamWithWidget(_ widget: [String]) -> ShardEventStream {
        let others = bundles.filter { $0.target != "WidgetTests" }.flatMap { bundle in bundle.tests.flatMap { record(bundle.target, $0) } }
        return ShardEventStream.read((others + widget).joined(separator: "\n"))
    }

    /// The console of a passing run in which every bundle relayed its endings and the relay dropped WidgetTests' tally.
    private static var widgetTallyDropped: [String] {
        console(ran: allTargets, tallied: ["AlphaTests", "BetaTests", "GizmoTests"])
    }

    private static var widgetShortfall: String {
        "totals: ⚠ incomplete — 3 of 4 test bundles the package declares printed a count (the event stream ended 1 of the 2 tests in WidgetTests); every count this answer read reports a pass, and none of them speaks for the bundle that printed none · Swift Testing 6 tests in 3 suites across 3 bundles, 0 skipped"
    }

    /// The relay dropped one bundle's tally, and the stream ended that bundle's tests: the run is a pass, counted from the stream across every bundle the package declares.
    @Test
    func aTallyTheRelayDroppedIsNotABundleThatDidNotRun() throws {
        let line = try Self.totals(Self.console(ran: Self.allTargets, tallied: ["AlphaTests", "BetaTests", "GizmoTests"]), stream: Self.stream(of: Self.allTargets))

        #expect(line == "totals: ✔ passed · Swift Testing 8 tests across 4 bundles, counted from the event stream (the console tallied 3 of them: 6 tests in 3 suites), 0 skipped")
    }

    /// A target the stream holds no ending from may not have run, so the shortfall stands, and the line names that target.
    @Test
    func aTargetTheStreamHoldsNoEndingFromIsNamed() throws {
        let ran = ["AlphaTests", "BetaTests", "GizmoTests"]
        let line = try Self.totals(Self.console(ran: ran, tallied: ran), stream: Self.stream(of: ran))

        #expect(line == "totals: ⚠ incomplete — 3 of 4 test bundles the package declares printed a count (the event stream holds no ending from WidgetTests); every count this answer read reports a pass, and none of them speaks for the bundle that printed none · Swift Testing 6 tests in 3 suites across 3 bundles, 0 skipped")
    }

    /// With no stream to read, nothing can say which bundle printed none, and the line is the one it always was.
    @Test
    func withoutAStreamTheShortfallIsUnnamed() throws {
        let line = try Self.totals(Self.console(ran: Self.allTargets, tallied: ["AlphaTests", "BetaTests", "GizmoTests"]), stream: nil)

        #expect(line == "totals: ⚠ incomplete — 3 of 4 test bundles the package declares printed a count; every count this answer read reports a pass, and none of them speaks for the bundle that printed none · Swift Testing 6 tests in 3 suites across 3 bundles, 0 skipped")
    }

    /// Every bundle printed its tally, so the stream changes nothing on the line.
    @Test
    func everyBundleTalliedReadsAsItAlwaysDid() throws {
        let line = try Self.totals(Self.console(ran: Self.allTargets, tallied: Self.allTargets), stream: Self.stream(of: Self.allTargets))

        #expect(line == "totals: ✔ passed · Swift Testing 8 tests in 4 suites across 4 bundles, 0 skipped")
    }

    /// A bundle that printed a tally of no tests ran and declares no Swift Testing test, so the stream holding no ending from it is no gap.
    @Test
    func aTallyOfNoTestsAccountsForATargetTheStreamNeverEnded() throws {
        let lines = Self.console(ran: ["AlphaTests", "BetaTests", "WidgetTests"], tallied: ["AlphaTests", "BetaTests"])
            + ["◇ Test run started.", "✔ Test run with 0 tests in 0 suites passed after 0.001 seconds."]
        let line = try Self.totals(lines, stream: Self.stream(of: ["AlphaTests", "BetaTests", "WidgetTests"]))

        #expect(line == "totals: ✔ passed · Swift Testing 5 tests across 4 bundles, counted from the event stream (the console tallied 3 of them: 3 tests in 2 suites), 0 skipped")
    }

    /// The proof a gate skips on agrees with the line: a run whose dropped tally the stream accounts for may stand for its tree, and one with a target the stream never ended may not.
    @Test
    func theProofFollowsTheStreamsAccount() {
        let ran = ["AlphaTests", "BetaTests", "GizmoTests"]

        #expect(Self.proved(Self.console(ran: Self.allTargets, tallied: ran), stream: Self.stream(of: Self.allTargets)))
        #expect(!Self.proved(Self.console(ran: ran, tallied: ran), stream: Self.stream(of: ran)))
    }

    /// One ending is not a bundle that finished: the stream declared both of WidgetTests' tests and ended one, so the shortfall stands and says how far the stream got.
    @Test
    func aTargetTheStreamEndedOnlySomeTestsOfIsNoAccount() throws {
        let stream = Self.streamWithWidget([Self.record("WidgetTests", "seven()"), [Self.record("WidgetTests", "eight()")[0]]].flatMap(\.self))

        #expect(try Self.totals(Self.widgetTallyDropped, stream: stream) == Self.widgetShortfall)
        #expect(!Self.proved(Self.widgetTallyDropped, stream: stream))
    }

    /// A test the stream started and never ended is a process that stopped partway, however the console's relay ends.
    @Test
    func aTestStartedAndNeverEndedIsNoAccount() throws {
        let eight = Self.record("WidgetTests", "eight()")
        let stream = Self.streamWithWidget(Self.record("WidgetTests", "seven()") + eight[0 ... 1])
        let lines = Self.console(ran: ["AlphaTests", "BetaTests", "GizmoTests"], tallied: ["AlphaTests", "BetaTests", "GizmoTests"]) + ["✔ Test seven() passed after 0.001 seconds."]

        #expect(try Self.totals(lines, stream: stream) == Self.widgetShortfall)
        #expect(!Self.proved(lines, stream: stream))
    }

    /// Every declared test ended, but a second iteration of one started and never did, so a process stopped partway and the shortfall stands.
    @Test
    func anIterationStartedAndNeverEndedIsNoAccount() throws {
        let id = Self.streamID("WidgetTests", "eight()")
        let restarted = [
            #"{"kind":"test","payload":{"id":"\#(id)","isParameterized":false,"kind":"function","name":"eight()","sourceLocation":{"fileID":"WidgetTests\/Checks.swift","line":3,"column":6}},"version":"6.4.0"}"#,
            #"{"kind":"event","payload":{"instant":{"absolute":3,"since1970":0},"iteration":2,"kind":"testStarted","messages":[],"testID":"\#(id)"},"version":"6.4.0"}"#,
        ]
        let stream = Self.streamWithWidget(Self.record("WidgetTests", "seven()") + Self.record("WidgetTests", "eight()") + restarted)

        #expect(try Self.totals(Self.widgetTallyDropped, stream: stream) == "totals: ⚠ incomplete — 3 of 4 test bundles the package declares printed a count; every count this answer read reports a pass, and none of them speaks for the bundle that printed none · Swift Testing 6 tests in 3 suites across 3 bundles, 0 skipped")
        #expect(!Self.proved(Self.widgetTallyDropped, stream: stream))
    }

    /// The console relayed an ending the stream does not hold, so the stream's count is not the run's, and the shortfall stands.
    @Test
    func aStreamShortOfTheConsolesEndingsIsNoAccount() throws {
        let lines = Self.widgetTallyDropped + ["✔ Test nine() passed after 0.001 seconds."]
        let stream = Self.stream(of: Self.allTargets)

        #expect(try Self.totals(lines, stream: stream) == "totals: ⚠ incomplete — 3 of 4 test bundles the package declares printed a count; every count this answer read reports a pass, and none of them speaks for the bundle that printed none · Swift Testing 6 tests in 3 suites across 3 bundles, 0 skipped")
        #expect(!Self.proved(lines, stream: stream))
    }
}
