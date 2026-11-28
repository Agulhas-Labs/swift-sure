//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCore
import Testing

/// A test name is not a test: two suites of one file can each declare a function of one name, and the run's own outcomes say how many of that name failed.
struct RunFailureSameNameTests {
    @Test
    func twoSameNamedTestsInOneFileStayTwoFailures() {
        let answer = Self.answer([
            "✘ Test same() recorded an issue at GizmoTests.swift:22:9: Expectation failed: alpha == 1",
            "✘ Test same() failed after 0.001 seconds with 1 issue.",
            "✘ Test same() recorded an issue at GizmoTests.swift:26:9: Expectation failed: beta == 2",
            "✘ Test same() failed after 0.001 seconds with 1 issue.",
            "✘ Test run with 2 tests in 2 suites failed after 0.001 seconds with 2 issues.",
        ])

        #expect(answer.contains { $0.hasPrefix("2 failures · ") })
        #expect(answer.filter { $0.hasPrefix("  same() — ") } == ["  same() — GizmoTests.swift:22:9", "  same() — GizmoTests.swift:26:9"])
        #expect(!answer.contains { $0.contains("failing test (") || $0.contains("failing tests (") })
    }

    /// The counter-case of the exclusion: one failed test of its name is still grouped.
    @Test
    func oneTestWithTwoIssuesStaysOneFailingTest() {
        let answer = Self.answer([
            "✘ Test same() recorded an issue at GizmoTests.swift:22:9: Expectation failed: alpha == 1",
            "✘ Test same() recorded an issue at GizmoTests.swift:23:9: Expectation failed: beta == 2",
            "✘ Test same() failed after 0.001 seconds with 2 issues.",
            "✘ Test run with 1 test in 1 suite failed after 0.001 seconds with 2 issues.",
        ])

        #expect(answer.contains { $0.hasPrefix("1 failing test (2 issues) · ") })
        #expect(answer.filter { $0.hasPrefix("  same() — ") }.count == 1)
    }

    /// A case of a parameterised test is never grouped: two issues in each of two cases print as four failures, each case's second issue its own entry.
    @Test
    func aParameterisedTestWithTwoIssuesPerCaseKeepsEveryIssue() {
        let answer = Self.answer([
            "✘ Test param(x:) recorded an issue with 1 argument x → 1 at Param.swift:6:9: Expectation failed: x == 10",
            "↳ x == 10 → false",
            "↳   x → 1",
            "✘ Test param(x:) recorded an issue with 1 argument x → 2 at Param.swift:6:9: Expectation failed: x == 10",
            "↳ x == 10 → false",
            "↳   x → 2",
            "✘ Test param(x:) recorded an issue with 1 argument x → 1 at Param.swift:7:9: Expectation failed: x == 20",
            "↳ x == 20 → false",
            "↳   x → 1",
            "✘ Test param(x:) recorded an issue with 1 argument x → 2 at Param.swift:7:9: Expectation failed: x == 20",
            "↳ x == 20 → false",
            "↳   x → 2",
            "✘ Test param(x:) with 2 test cases failed after 0.001 seconds with 4 issues.",
            "✘ Test run with 1 test in 0 suites failed after 0.001 seconds with 4 issues.",
        ])
        let entries = [
            "  param(x:) with x → 1 — Param.swift:6:9",
            "    Expectation failed: x == 10 → false x → 1",
            "    … and 1 more case of this expectation: x → 2 (their values differ — see the raw log)",
            "  param(x:) with x → 1 — Param.swift:7:9",
            "    Expectation failed: x == 20 → false x → 1",
            "    … and 1 more case of this expectation: x → 2 (their values differ — see the raw log)",
        ]

        #expect(answer.contains { $0.hasPrefix("4 failures · 1 signature · 1 file") })
        #expect(answer.contains { $0.hasPrefix("  param(x:) with x → 1 — Param.swift:7:9") })
        #expect(Array(answer.drop { !$0.hasPrefix("  param(x:)") }.prefix(entries.count)).map { $0.replacingOccurrences(of: " (not in a changed file)", with: "") } == entries)
        #expect(!answer.contains { $0.contains("failing test") })
    }

    @Test
    func anXCTestTestWithTwoFailuresKeepsTheFailureCount() {
        let answer = Self.answer([
            "Test Case '-[GizmoTests.AlphaTests testDoubling]' started.",
            "/src/GizmoTests.swift:40: error: -[GizmoTests.AlphaTests testDoubling] : XCTAssertEqual failed: (\"1\") is not equal to (\"2\")",
            "/src/GizmoTests.swift:41: error: -[GizmoTests.AlphaTests testDoubling] : XCTAssertEqual failed: (\"3\") is not equal to (\"4\")",
            "Test Case '-[GizmoTests.AlphaTests testDoubling]' failed (0.001 seconds).",
            "✘ Test fresh() recorded an issue at GizmoTests.swift:50:9: Expectation failed: a == 1",
            "✘ Test fresh() recorded an issue at GizmoTests.swift:51:9: Expectation failed: b == 2",
            "✘ Test fresh() failed after 0.001 seconds with 2 issues.",
            "✘ Test run with 1 test in 1 suite failed after 0.001 seconds with 2 issues.",
        ])
        let header = answer.first { $0.contains(" signature") }

        #expect(header?.hasPrefix("4 failures · ") == true)
        #expect(!answer.contains { $0.contains("failing test (") || $0.contains("failing tests (") })
    }
}

extension RunFailureSameNameTests {
    /// The answer a failed run prints for the raw `lines`, split into its lines without the receipt.
    static func answer(_ lines: [String]) -> [String] {
        var filter = RunOutputFilter(invokedAs: ["swift", "test"])
        for line in lines {
            filter.consume(line: line)
        }
        return RunReportRenderer(kind: .swiftTest, workingDirectory: URL(fileURLWithPath: "/Users/dev/Gizmo"), changedFiles: .of([]))
            .render(filter.finish(exitCode: 1), exitCode: 1, logURL: nil)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.hasPrefix("raw:") }
    }
}
