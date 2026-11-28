//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCore
import Testing

/// A Swift Testing test that records more than one issue is one failing test with several issues: counted once in the heading and listed once, its issues beneath it.
struct RunFailureIssuesOfOneTestTests {
    private static let first = (name: "render()", issues: [(line: 54, expectation: "first == 1"), (line: 56, expectation: "second == 2")])
    private static let second = (name: "fits()", issues: [(line: 70, expectation: "third == 3"), (line: 72, expectation: "fourth == 4")])

    @Test
    func oneTestWithTwoIssuesIsOneFailingTestListedOnce() {
        let answer = Self.answer([Self.first], passing: 2)

        #expect(answer == [
            "✘ swift test — exit 1",
            "1 failing test (2 issues) · 2 signatures · 1 file · 0 in changed files (matched by name)",
            "  render() — GizmoTests.swift:54:9",
            "    Expectation failed: first == 1",
            "    :56:9 Expectation failed: second == 2",
            "totals: ✘ failed · Swift Testing 3 tests in 1 suite, 1 failing (2 issues), 0 skipped",
        ])
    }

    @Test
    func twoTestsOneOfThemWithTwoIssuesCountThreeIssues() {
        let answer = Self.answer([Self.first, (name: Self.second.name, issues: [Self.second.issues[0]])], passing: 1)

        #expect(answer.contains("2 failing tests (3 issues) · 3 signatures · 1 file · 0 in changed files (matched by name)"))
        #expect(answer.filter { $0.contains("render() —") && !$0.contains("(named above)") }.count == 1)
        #expect(answer.contains("    :56:9 Expectation failed: second == 2"))
        #expect(answer.last == "totals: ✘ failed · Swift Testing 3 tests in 1 suite, 2 failing (3 issues), 0 skipped")
    }

    @Test
    func twoDifferentTestsWithOneIssueEachStillCountFailures() {
        let answer = Self.answer([(name: Self.first.name, issues: [Self.first.issues[0]]), (name: Self.second.name, issues: [Self.second.issues[0]])], passing: 1)

        #expect(answer.contains("2 failures · 2 signatures · 1 file · 0 in changed files (matched by name)"))
        #expect(!answer.contains { $0.contains("failing test") && !$0.hasPrefix("totals:") })
    }

    @Test
    func aTestAlreadyPrintedUnderOneSignatureIsNotPrintedAgainUnderTheNext() {
        // Two tests, each recording the same two kinds of issue: both signatures lead with the first test.
        let same = [(line: 54, expectation: "first == 1"), (line: 56, expectation: "second == 2")]
        let answer = Self.answer([(name: Self.first.name, issues: same), (name: Self.second.name, issues: same)], passing: 0)

        #expect(answer.filter { $0.contains("render() —") && !$0.contains("(named above)") }.count == 1)
    }
}

extension RunFailureIssuesOfOneTestTests {
    /// The answer a failed run prints for `tests`, each recording its issues in order, beside `passing` tests that passed, split into its lines without the receipt.
    static func answer(_ tests: [(name: String, issues: [(line: Int, expectation: String)])], passing: Int) -> [String] {
        var filter = RunOutputFilter(invokedAs: ["swift", "test"])
        var issueCount = 0
        for test in tests {
            for issue in test.issues {
                filter.consume(line: "✘ Test \(test.name) recorded an issue at GizmoTests.swift:\(issue.line):9: Expectation failed: \(issue.expectation)")
                issueCount += 1
            }
            filter.consume(line: "✘ Test \(test.name) failed after 0.001 seconds with \(test.issues.count) issues.")
        }
        filter.consume(line: "✘ Test run with \(tests.count + passing) tests in 1 suite failed after 0.001 seconds with \(issueCount) issues.")
        let report = filter.finish(exitCode: 1)
        return RunReportRenderer(kind: .swiftTest, workingDirectory: URL(fileURLWithPath: "/Users/dev/Gizmo"), changedFiles: .of([]))
            .render(report, exitCode: 1, logURL: nil)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.hasPrefix("raw:") }
    }
}
