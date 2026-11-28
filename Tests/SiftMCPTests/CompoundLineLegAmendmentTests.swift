//
// Copyright © Agulhas Labs
//

import Foundation
@testable import SiftCLI
import SiftCore
@testable import SiftMCP
import Testing

/// A line of several statements whose lookup would be answered in place alone runs with that lookup replaced on the line by the call that answers it, every other statement kept as written.
@Suite(.temporaryDirectories)
struct CompoundLineLegAmendmentTests {
    /// The issue's shape: two windows and a member grep, which alone is answered with the member's digest.
    static var windowsAndGrep: String {
        "sed -n 1,20p Sources/App/Depot.swift; sed -n 30,40p Sources/App/Depot.swift; grep -n 'func stock3()' Sources/App/Depot.swift"
    }

    /// The call that answers the member grep alone, spelled for Bash.
    static let stock3 = "\(ProductName.current.binary) digest 'Depot.stock3()'"

    /// The member grep that call answers.
    static var grep3: String {
        "grep -n 'func stock3()' Sources/App/Depot.swift"
    }

    /// The hook's decision on `command` run from `root` in permission mode `mode`, judged against `permission`, answered by the real answerer; the lookup gate's index check is the real one where asked for.
    private static func decide(
        _ command: String,
        in root: URL,
        mode: String? = "auto",
        permission: WrappedRunPermission = WrappedRunPermission(allowed: [], vetoed: []),
        agent: HookAgent = .claude,
        advice: URL? = nil,
        realGate: Bool = false
    ) async throws -> Decided {
        let backoff = try InPlaceAnswerTests.backoff()
        let advice = try advice ?? TemporaryDirectory.make("advice")
        let usage = try TemporaryDirectory.make("usage").appendingPathComponent("usage.jsonl")
        let log = try TemporaryDirectory.make("suppressions").appendingPathComponent("suppressions.jsonl")
        let decided = await InPlaceAnswerTests.onItsOwnThread { () -> (json: String?, verdict: String)? in
            var payload: [String: Any] = ["tool_name": "Bash", "tool_input": ["command": command, "description": "Look"], "session_id": "s1", "tool_use_id": "toolu_line"]
            if let mode {
                payload["permission_mode"] = mode
            }
            guard let lookup = PreToolUseCommand.lookup(command: command, payload: payload, in: root.path, noting: SuppressionLog(fileURL: log), couldAnswer: { realGate ? AdvisableName.couldAnswer($0, from: $1) : true }) else {
                return nil
            }
            let decided = PreToolUseCommand.outcome(
                to: lookup,
                session: "s1",
                context: AdviceContext.resolve(sessionID: "s1", transcriptPath: nil),
                payload: payload,
                cwd: root.path,
                ledger: AdviceLedger(directory: advice),
                usage: UsageLog(fileURL: usage),
                suppressions: SuppressionLog(fileURL: log),
                timeBudget: InPlaceAnswerTests.roomy,
                answerer: { match, gone, _ in InPlaceAnswerer.answer(match, serverGone: gone, timeBudget: InPlaceAnswerTests.roomy, backoff: backoff) },
                serverPresence: { _, _ in false },
                runPermission: { _ in permission },
                agent: agent
            )
            return (decided.json, decided.verdict.line)
        }
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let rows = text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let object = decided?.json.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let specific = object?["hookSpecificOutput"] as? [String: Any]
        let amended = (specific?["updatedInput"] as? [String: Any])?["command"] as? String
        let usageText = (try? String(contentsOf: usage, encoding: .utf8)) ?? ""
        return Decided(json: decided?.json, verdict: decided?.verdict ?? "no lookup", amended: amended, rows: rows, usageRows: usageText.split(separator: "\n").count)
    }

    /// The issue's line runs with only the member grep replaced by its digest, and the context names what was answered.
    @Test
    func theMemberGrepBesideWindowsIsReplacedByItsDigest() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide(Self.windowsAndGrep, in: root)

        #expect(decided.amended == "sed -n 1,20p Sources/App/Depot.swift; sed -n 30,40p Sources/App/Depot.swift; \(Self.stock3)")
        #expect(decided.verdict.hasPrefix("amended\t"), "\(decided.verdict)")
        #expect(decided.verdict.hasSuffix("\t\(ReplayVerdict.amendedLegs)"), "\(decided.verdict)")
        #expect(decided.json?.contains("permissionDecision") != true)
        #expect(decided.json?.contains("the identical original line re-run prints it as written") == true)
        #expect(decided.usageRows == 0)
        #expect(decided.rows.contains { $0["rule"] as? String == ReplayVerdict.amendedLegs && $0["symbol"] as? String == Self.stock3 && $0["call"] as? String == "toolu_line" })
    }

    /// A lookup beside an `ls` is replaced, and the `ls` still runs.
    @Test
    func aLookupBesideAListingIsReplaced() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide("grep -n 'func stock3()' Sources/App/Depot.swift; ls", in: root)

        #expect(decided.amended == "\(Self.stock3); ls")
    }

    /// Two lookups each answered alone are both replaced.
    @Test
    func twoAnsweredLookupsAreBothReplaced() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide("grep -n 'func stock3()' Sources/App/Depot.swift; ls; grep -n 'func stock7()' Sources/App/Depot.swift", in: root)

        #expect(decided.amended == "\(Self.stock3); ls; \(ProductName.current.binary) digest 'Depot.stock7()'")
        #expect(decided.json?.contains("prints them as written") == true)
    }

    /// A lookup after a `cd` is read from where the `cd` moved, through the lookup gate's real index check.
    @Test
    func aLookupAfterAChangeOfDirectoryIsReadFromThere() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide("cd Sources && ls && grep -n 'func stock3()' App/Depot.swift", in: root, realGate: true)

        #expect(decided.amended == "cd Sources && ls && \(Self.stock3)")
    }

    /// In default mode an allow rule covering the call lets the line be amended.
    @Test
    func anAllowRuleCoveringTheCallAmendsInDefaultMode() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide(Self.windowsAndGrep, in: root, mode: nil, permission: WrappedRunPermission(allowed: ["\(ProductName.current.binary) digest *"], vetoed: []))

        #expect(decided.verdict.hasPrefix("amended\t"), "\(decided.verdict)")
    }

    /// Lines and settings the amendment leaves alone, each keeping the verdict it had before.
    static let leftAlone: [LeftAlone] = [
        // Default mode with no allow rule: the call would prompt.
        LeftAlone(line: windowsAndGrep, mode: nil, verdict: "allowed\t\twindowBeside"),
        // Default mode with an allow rule that does not cover the call.
        LeftAlone(line: windowsAndGrep, mode: nil, allowed: ["git status"], verdict: "allowed\t\twindowBeside"),
        // A deny rule naming the call itself.
        LeftAlone(line: windowsAndGrep, vetoed: ["\(ProductName.current.binary) digest *"], verdict: "allowed\t\twindowBeside"),
        // A deny rule naming a statement on the line.
        LeftAlone(line: windowsAndGrep, vetoed: ["sed *"], verdict: "allowed\t\twindowBeside"),
        // A join the sequence does not read.
        LeftAlone(line: "sed -n 1,20p Sources/App/Depot.swift || grep -n 'func stock3()' Sources/App/Depot.swift", verdict: "allowed\t\twindowBeside"),
        // A substitution.
        LeftAlone(line: "echo $(date); grep -n 'func stock3()' Sources/App/Depot.swift; ls", verdict: "allowed\t\tnotAnswerable"),
        // A piped lookup.
        LeftAlone(line: "grep -n 'func stock3()' Sources/App/Depot.swift | head -3; ls", verdict: "allowed\t\totherStatementsRun"),
        // No statement answered alone.
        LeftAlone(line: "sed -n 1,20p Sources/App/Depot.swift; ls", verdict: "allowed\t\twindowBeside"),
    ]

    @Test(arguments: leftAlone)
    func aLineOrSettingTheAmendmentLeavesAloneKeepsItsVerdict(_ case: LeftAlone) async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide(`case`.line, in: root, mode: `case`.mode, permission: WrappedRunPermission(allowed: `case`.allowed, vetoed: `case`.vetoed))

        #expect(decided.amended == nil)
        #expect(decided.verdict == `case`.verdict, "\(decided.verdict)")
        #expect(!decided.rows.contains { $0["rule"] as? String == ReplayVerdict.amendedLegs })
    }

    /// A statement before a lookup that may move the shell or change the tree leaves the lookup as written: the index answers for the tree as it stands before the line runs.
    static let stopsAmendment: [LeftAlone] = [
        LeftAlone(line: "builtin cd Sources; \(grep3) && echo AFTER", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "command cd Sources; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "eval cd Sources; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: ". ./env.sh; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "source env.sh; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "git switch -q x && sed -n 1,20p Sources/App/Depot.swift && \(grep3)", verdict: "allowed\t\twindowBeside"),
        LeftAlone(line: "git checkout x; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "git -C other status; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "git stash; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "make gen; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "python3 gen.py; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "touch Sources/App/Depot.swift; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        // An edit on the line makes it no lookup at all, and the amendment is never asked.
        LeftAlone(line: "sed -i '' s/a/b/ Sources/App/Depot.swift; \(grep3)", verdict: "no lookup"),
        LeftAlone(line: "ls > out.txt; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
        LeftAlone(line: "myfunc; \(grep3)", verdict: "allowed\t\totherStatementsRun"),
    ]

    @Test(arguments: stopsAmendment)
    func aStatementThatMayChangeTheTreeStopsAmendmentAfterIt(_ case: LeftAlone) async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide(`case`.line, in: root)

        #expect(decided.amended == nil, "\(decided.amended ?? "")")
        #expect(decided.verdict == `case`.verdict, "\(decided.verdict)")
        #expect(!decided.rows.contains { $0["rule"] as? String == ReplayVerdict.amendedLegs })
    }

    /// Lines whose statements before the lookup each leave the tree as it was, with the line each runs as.
    static let stillAmended: [(line: String, amended: String)] = [
        ("git status --short && \(grep3)", "git status --short && \(stock3)"),
        ("git diff a b; \(grep3)", "git diff a b; \(stock3)"),
        ("ls Sources | head -30; \(grep3)", "ls Sources | head -30; \(stock3)"),
        ("sed -n 1,20p Sources/App/Depot.swift; \(grep3)", "sed -n 1,20p Sources/App/Depot.swift; \(stock3)"),
        ("F=Sources/App/Depot.swift; ls; \(grep3)", "F=Sources/App/Depot.swift; ls; \(stock3)"),
        ("echo start; pwd; \(grep3)", "echo start; pwd; \(stock3)"),
    ]

    @Test(arguments: stillAmended)
    func aLookupAfterStatementsThatKeepTheTreeIsReplaced(line: String, amended: String) async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide(line, in: root)

        #expect(decided.amended == amended, "\(decided.verdict)")
    }

    /// Only the lookups before a statement that may change the tree are replaced.
    @Test
    func onlyTheLookupsBeforeAStatementThatMayChangeTheTreeAreReplaced() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide("\(Self.grep3); make gen; grep -n 'func stock7()' Sources/App/Depot.swift", in: root)

        #expect(decided.amended == "\(Self.stock3); make gen; grep -n 'func stock7()' Sources/App/Depot.swift", "\(decided.verdict)")
    }

    /// A redirected lookup runs as written, its redirect kept, and the lookup after it is still replaced.
    @Test
    func aRedirectedLookupRunsAsWrittenBesideAReplacedOne() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)
        let redirected = "grep -n 'func stock7()' Sources/App/Depot.swift 2>/dev/null"

        let decided = try await Self.decide("\(redirected); ls; \(Self.grep3)", in: root)

        #expect(decided.amended == "\(redirected); ls; \(Self.stock3)", "\(decided.verdict)")
    }

    /// A line the hook answers whole in place is still answered whole, even where a leg on it could be replaced alone.
    @Test(arguments: [
        "cd ROOT; cat Sources/App/Depot.swift; grep -n 'func stock3()' -A12 Sources/App/Depot.swift",
        "F=Sources/App/Depot.swift; grep -n 'func stock3()' -A8 Sources/App/Depot.swift",
    ])
    func aLineAnsweredWholeStaysAnsweredWhole(line: String) async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide(line.replacingOccurrences(of: "ROOT", with: root.path), in: root)

        #expect(decided.amended == nil, "\(decided.amended ?? "")")
        #expect(decided.verdict.hasPrefix("in-place\t"), "\(decided.verdict)")
        #expect(decided.verdict.hasSuffix("\tShellAdvice"), "\(decided.verdict)")
    }

    /// Under Cursor the line keeps its verdict.
    @Test
    func cursorKeepsTheVerdict() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide(Self.windowsAndGrep, in: root, agent: .cursor)

        #expect(decided.amended == nil)
        #expect(decided.verdict == "allowed\t\twindowBeside", "\(decided.verdict)")
    }

    /// The identical line re-run after an amendment runs as written.
    @Test
    func theIdenticalLineReRunRunsAsWritten() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)
        let advice = try TemporaryDirectory.make("advice")

        let first = try await Self.decide(Self.windowsAndGrep, in: root, advice: advice)
        let again = try await Self.decide(Self.windowsAndGrep, in: root, advice: advice)

        #expect(first.amended != nil)
        #expect(again.amended == nil)
        #expect(again.verdict.hasPrefix("allowed\t"), "\(again.verdict)")
    }

    /// A build beside a lookup keeps the build's refusal: the amendment never takes the line from the build's advice.
    @Test
    func aBuildBesideALookupKeepsTheBuildsRefusal() async throws {
        let root = try await InPlaceAnswerTests.indexedRepository(padding: InPlaceAnswerTests.pastTheFloor)

        let decided = try await Self.decide(
            "swift test; grep -n 'func stock3()' Sources/App/Depot.swift",
            in: root,
            mode: nil,
            permission: WrappedRunPermission(allowed: ["\(ProductName.current.binary) digest *"], vetoed: [])
        )

        #expect(decided.amended == nil)
        #expect(decided.verdict.hasPrefix("deny\t"), "\(decided.verdict)")
        #expect(decided.verdict.hasSuffix("\tRunAdvice"), "\(decided.verdict)")
    }
}

extension CompoundLineLegAmendmentTests {
    /// What the hook decided: its output, its verdict line, the command it put in place of the line where it amended it, and the suppression rows it wrote.
    struct Decided {
        let json: String?
        let verdict: String
        let amended: String?
        let rows: [[String: Any]]
        /// The rows the usage log was given: none for an amendment, whose call writes its own when the line runs.
        let usageRows: Int
    }

    /// A line and the settings it is judged against, with the verdict it keeps.
    struct LeftAlone: Sendable, CustomTestStringConvertible {
        let line: String
        var mode: String? = "auto"
        var allowed: [String] = []
        var vetoed: [String] = []
        let verdict: String

        var testDescription: String {
            "\(line) [\(mode ?? "default"), allow \(allowed), deny \(vetoed)]"
        }
    }
}
