//
// Copyright © Agulhas Labs
//

import Foundation

/// What a `swift test` run's event stream says about the test bundles its package declares and its console printed no count for.
///
/// **A missing count is not always a missing bundle.** SwiftPM relays each bundle's `Test run with …` tally from `swiftpm-testing-helper`, and under load the relay drops lines, a tally among them, while the event stream the testing library writes keeps every ending (see ``RunEventStreamFold``). A bundle whose every declared test ended in the stream ran to its end, whatever the console relayed. So where the stream ended every test it declared in every target, left none started and unfinished, and holds at least the endings the console relayed, and each declared target it holds no ending from printed a tally of no tests, the shortfall is the console's, and the `totals:` line counts the run's tests from the stream.
///
/// **One ending is not a bundle that finished.** A process that ended some of its tests and then died, or whose relay lost the rest with its tally, leaves a target the stream ended some tests of and not all; that target is named with how many of its tests the stream ended, and the shortfall stands.
///
/// **Otherwise the shortfall stands, and the line names what the stream can.** A declared target the stream holds no ending from either declares no Swift Testing test or did not run, and the log cannot say which: an XCTest-only bundle prints a counter that nothing ties to its name. So those targets are named as what they are, targets the stream holds no ending from, and never as the bundle that printed none.
///
/// **The count is folded only into a clean pass.** A failed run, an exit code that disagrees, a process that opened and never closed, a restart or `--parallel` each keeps the line it had, since each already says the run's counts do not speak for it.
enum RunBundleCoverage: Equatable {
    /// Every one of the `bundles` the package declares is accounted for, and the stream ended `tests` test functions across them.
    case accountedFor(tests: Int, bundles: Int)
    /// The declared targets the event stream holds no ending from, and those it ended only some of the tests of, each in the manifest's order.
    case unaccounted(noEndingFrom: [String], partlyEnded: [PartlyEnded])
}

extension RunBundleCoverage {
    /// A declared target the event stream ended some of its declared tests from, and not all.
    struct PartlyEnded: Equatable {
        let target: String
        let ended: Int
        let declared: Int
    }

    /// What the stream says about the bundles `report` printed no count for, or `nil` where it says nothing: no shortfall, no target names, no stream to read, or a shortfall it accounts for in a run the count cannot be folded into.
    static func of(_ report: RunReport, exitCode: Int32, testBundles: RunTestBundles) -> RunBundleCoverage? {
        guard case let .declaredByManifest(targets) = testBundles, report.reportedBundleCount < targets.count, let streamed = report.streamEndings else {
            return nil
        }
        // The stream names a target by its module, which a manifest's name with a `-` in it is not.
        let declared = Dictionary(streamed.declared.map { (TestIdentifier.moduleName(ofTarget: $0.key), $0.value) }, uniquingKeysWith: +)
        let ended = Dictionary(streamed.ended.map { (TestIdentifier.moduleName(ofTarget: $0.key), $0.value) }, uniquingKeysWith: +)
        let modules = targets.map(TestIdentifier.moduleName(ofTarget:))
        let unheard = zip(targets, modules).filter { ended[$0.1] == nil }.map(\.0)
        let partly = zip(targets, modules).compactMap { target, module in
            ended[module].flatMap { count in
                count < declared[module, default: count] ? PartlyEnded(target: target, ended: count, declared: declared[module, default: count]) : nil
            }
        }
        // A tally of no tests is a bundle that ran and declares no Swift Testing test, so it is one the stream holds no ending from.
        guard let tallies = tallies(of: report), unheard.count <= tallies.count(where: { $0.tests == 0 }), partly.isEmpty else {
            return unheard.isEmpty && partly.isEmpty ? nil : .unaccounted(noEndingFrom: unheard, partlyEnded: partly)
        }
        let tests = Set(modules).reduce(0) { $0 + (ended[$1] ?? 0) }
        guard tests >= tallies.reduce(0, { $0 + $1.tests }), streamed.leftNoneUnfinished, streamed.holdsEveryConsoleEnding, foldable(report, exitCode: exitCode) else {
            return nil
        }
        return .accountedFor(tests: tests, bundles: targets.count)
    }

    /// Whether every bundle the package declares is accounted for, so the run's counts speak for all of them.
    var accountsForEveryBundle: Bool {
        if case .accountedFor = self {
            true
        } else {
            false
        }
    }

    /// The clause the shortfall carries, naming the targets the stream holds no ending from and those it ended only some of the tests of; empty where it names none.
    var shortfallNote: String {
        guard case let .unaccounted(unheard, partly) = self else {
            return ""
        }
        let silent = unheard.isEmpty ? [] : ["holds no ending from \(Self.listed(unheard, joinedBy: "or"))"]
        let short = partly.isEmpty ? [] : ["ended \(Self.listed(partly.map { "\($0.ended) of the \($0.declared) tests in \($0.target)" }, joinedBy: "and"))"]
        return " (the event stream \((silent + short).joined(separator: ", and ")))"
    }

    /// The Swift Testing clause of a run every declared bundle is accounted for in: the stream's test count across the package's bundles, then what the console's own tallies counted; `nil` for any other coverage.
    ///
    /// The cases and suites are not the stream's: the cases are the console's ending lines', as on every other run, and the suites are said only for the tallies that counted them.
    func swiftTestingCounts(_ report: RunReport, skipNote: String) -> String? {
        guard case let .accountedFor(tests, bundles) = self, let tallies = Self.tallies(of: report) else {
            return nil
        }
        let outcomes = report.testOutcomes
        let cases = RunParameterizedCases.note(counts: outcomes.caseCounts, tests: tests, named: outcomes.swiftTestingNames.count)
        let tallied = "\(Self.pluralized(tallies.reduce(0) { $0 + $1.tests }, "test")) in \(Self.pluralized(tallies.reduce(0) { $0 + $1.suites }, "suite"))"
        let issues = RunFailingTests.swiftTesting(issues: tallies.reduce(0) { $0 + $1.failures }, outcomes: outcomes)
        return "Swift Testing \(Self.pluralized(tests, "test"))\(cases) across \(Self.pluralized(bundles, "bundle")), counted from the event stream (the console tallied \(tallies.count) of them: \(tallied))\(issues)\(skipNote)"
    }
}

private extension RunBundleCoverage {
    /// Every Swift Testing tally the console printed, or `nil` where it printed none or one that will not parse, since then no sum of them is the console's.
    static func tallies(of report: RunReport) -> [RunTestTally]? {
        let lines = report.summaryLines.map { String(RunOutputFilter.undecorated($0)) }.filter { $0.hasPrefix("Test run with ") }
        let tallies = lines.compactMap(RunTestTally.parse)
        return tallies.isEmpty || tallies.count != lines.count ? nil : tallies
    }

    /// Whether the run is a clean pass a stream count may be folded into.
    static func foldable(_ report: RunReport, exitCode: Int32) -> Bool {
        report.verdict?.state == .succeeded && exitCode == 0 && report.testProcessOpenings <= report.testProcessClosings
            && report.restarts.isEmpty && !report.parallelSwiftTest
    }

    static func listed(_ items: [String], joinedBy conjunction: String) -> String {
        items.count == 1 ? items[0] : "\(items.dropLast().joined(separator: ", ")) \(conjunction) \(items[items.count - 1])"
    }

    static func pluralized(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }
}
