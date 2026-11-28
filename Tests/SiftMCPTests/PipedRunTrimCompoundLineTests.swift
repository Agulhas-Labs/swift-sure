//
// Copyright © Agulhas Labs
//

import Foundation
import SiftCore
@testable import SiftMCP
import Testing

/// Covers a line of several statements whose builds or tests are piped only into trimmers: each such statement loses its pipe, the rest of the line stays as written, and a statement whose pipe decides what runs next keeps it.
struct PipedRunTrimCompoundLineTests {
    /// Every cut statement keeps its first stage, every raw build on the line is wrapped, and the separators and the other statements are left byte for byte.
    @Test(arguments: [
        (
            "swift build --build-tests 2>&1 | tail -15; swift test --filter GizmoTests 2>&1 | tail -15",
            "swift-sure run -- swift build --build-tests; swift-sure run -- swift test --filter GizmoTests",
            ["swift-sure run -- swift build --build-tests", "swift-sure run -- swift test --filter GizmoTests"]
        ),
        (
            "grep -rn \"duplicate\" Tests | head -3; swift build --build-tests 2>&1 | tail -15",
            "grep -rn \"duplicate\" Tests | head -3; swift-sure run -- swift build --build-tests",
            ["swift-sure run -- swift build --build-tests"]
        ),
        ("cd App && swift test 2>&1 | tail -5", "cd App && swift-sure run -- swift test", ["swift-sure run -- swift test"]),
        (
            "swift build 2>&1 | tail -5\nswift test --filter GizmoTests 2>&1 | tail -5",
            "swift-sure run -- swift build\nswift-sure run -- swift test --filter GizmoTests",
            ["swift-sure run -- swift build", "swift-sure run -- swift test --filter GizmoTests"]
        ),
        ("swift build; swift test | tail -40", "swift-sure run -- swift build; swift-sure run -- swift test", ["swift-sure run -- swift build", "swift-sure run -- swift test"]),
        ("swift build && swift test | tail -40", "swift-sure run -- swift build && swift-sure run -- swift test", ["swift-sure run -- swift build", "swift-sure run -- swift test"]),
        ("swift test | tail -5 ;  swift build | grep error", "swift-sure run -- swift test ;  swift-sure run -- swift build", ["swift-sure run -- swift test", "swift-sure run -- swift build"]),
    ])
    func eachCutStatementLosesItsPipe(shell: String, line: String, legs: [String]) throws {
        let trim = try #require(PipedRunTrim.of(shell))

        #expect(trim.line == line)
        #expect(trim.legs == legs)
    }

    /// A statement followed by `&&`, `||` or `&` keeps its pipe, as does a raw build on a line that also runs the product, and a line with nothing else to cut is left alone.
    @Test(arguments: [
        "swift test | tail -5 && echo done",
        "swift test | tail -5 || true",
        "swift test | tail -5 & swift build | tail -5",
        "swift-sure run -- swift test && swift build | tail -5",
        "swift-sure run -- swift test; swift build | tail -5",
        "swift test | sort -u; swift build | tail -5",
    ])
    func aPipeThatDecidesWhatRunsNextIsKept(shell: String) {
        #expect(PipedRunTrim.of(shell) == nil, "\(shell)")
    }

    /// A line of several statements carrying a comment or a here-document body is left alone, since either can hold a statement's text before the statement itself.
    @Test(arguments: [
        "cat > run.sh <<'X'\n\(ProductName.current.binary) run -- swift test | tail -3; echo y\nX\n\(ProductName.current.binary) run -- swift test | tail -3; echo y",
        "# \(ProductName.current.binary) run -- swift test | tail -3; echo y\n\(ProductName.current.binary) run -- swift test | tail -3; echo y",
    ])
    func aCommentOrHereDocumentLeavesTheLineAlone(shell: String) {
        #expect(PipedRunTrim.of(shell) == nil, "\(shell)")
    }

    /// A line that might act on the exit status the pipe decides keeps it: `set` or `trap` anywhere, or a later `exit`, `return`, `$?` or `PIPESTATUS`.
    @Test(arguments: [
        "set -e; swift test | tail -3; echo x",
        "set -e\nswift test 2>&1 | tail -3\necho after",
        "trap 'echo failed' ERR; swift test | tail -3",
        "swift test | tail -3; echo $?",
        "swift test 2>&1 | tail -3; exit",
        "swift test | tail -3; return",
        "swift build | tail -5; echo \"${PIPESTATUS[0]}\"",
    ])
    func aLaterReadOfTheExitStatusKeepsThePipe(shell: String) {
        #expect(PipedRunTrim.of(shell) == nil, "\(shell)")
    }

    /// A read of the exit status before the cut statement does not see the change.
    @Test
    func anEarlierReadOfTheExitStatusStillTrims() throws {
        let trim = try #require(PipedRunTrim.of("echo $?; swift test | tail -3"))

        #expect(trim.line == "echo $?; \(ProductName.current.binary) run -- swift test")
        #expect(trim.legs == ["\(ProductName.current.binary) run -- swift test"])
    }

    /// A piped run beside a piped raw build is left as written: the run needs no wrapping and the build would.
    @Test
    func aPipedRunBesideAPipedBuildIsLeftAlone() {
        #expect(PipedRunTrim.of("\(ProductName.current.binary) run -- swift test | tail -3; swift build | tail -3") == nil)
    }

    /// Two piped runs lose their pipes and gain nothing: each is already a run.
    @Test
    func pipedRunsLoseTheirPipesOnly() throws {
        let trim = try #require(PipedRunTrim.of("swift-sure run -- swift build | tail -5; swift-sure run -- swift test --filter GizmoTests 2>&1 | tail -5"))

        #expect(trim.line == "swift-sure run -- swift build; swift-sure run -- swift test --filter GizmoTests")
        #expect(trim.legs == ["swift-sure run -- swift build", "swift-sure run -- swift test --filter GizmoTests"])
        #expect(trim.notice == "swift-sure: the hook dropped `| tail -5`, `2>&1 | tail -5` from this: the run's output is already the failures and a log path; full log on the `raw:` line.")
    }

    /// The notice names each distinct dropped pipe once, in line order, and the raw form of the first cut statement.
    @Test
    func theNoticeNamesEveryDroppedPipeOnce() throws {
        let different = try #require(PipedRunTrim.of("swift build 2>&1 | tail -15; swift test | grep error"))
        let same = try #require(PipedRunTrim.of("swift build 2>&1 | tail -15; swift test 2>&1 | tail -15"))

        #expect(different.notice == "swift-sure: the hook rewrote this to `swift-sure run -- …` and dropped `2>&1 | tail -15`, `| grep error`: the run's output is already the failures and a log path. Raw output: `swift build 2>&1 | cat`; full log on the `raw:` line.")
        #expect(same.notice == "swift-sure: the hook rewrote this to `swift-sure run -- …` and dropped `2>&1 | tail -15`: the run's output is already the failures and a log path. Raw output: `swift build 2>&1 | cat`; full log on the `raw:` line.")
    }

    /// A line of one statement is its first stage alone, a closing `;` dropped, with the notice naming its one pipe.
    @Test
    func aOneStatementLineIsUnchanged() throws {
        let build = try #require(PipedRunTrim.of("swift test 2>&1 | tail -40;"))
        let run = try #require(PipedRunTrim.of("swift-sure run -- swift test | head -4"))

        #expect(build.line == "swift-sure run -- swift test")
        #expect(build.legs == ["swift-sure run -- swift test"])
        #expect(build.notice == "swift-sure: the hook rewrote this to `swift-sure run -- …` and dropped `2>&1 | tail -40`: the run's output is already the failures and a log path. Raw output: `swift test 2>&1 | cat`; full log on the `raw:` line.")
        #expect(run.line == "swift-sure run -- swift test")
        #expect(run.legs == ["swift-sure run -- swift test"])
        #expect(run.notice == "swift-sure: the hook dropped `| head -4` from this: the run's output is already the failures and a log path; full log on the `raw:` line.")
    }
}
