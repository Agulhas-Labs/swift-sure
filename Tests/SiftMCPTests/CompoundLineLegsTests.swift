//
// Copyright © Agulhas Labs
//

import Foundation
import SiftCore
@testable import SiftMCP
import Testing

/// Covers reading a shell line into the statements the hook judges one by one, and rebuilding it with some of them replaced.
@Suite(.temporaryDirectories)
struct CompoundLineLegsTests {
    /// A plain sequence is read statement by statement, each from the directory the line runs in.
    @Test
    func aSequenceIsReadStatementByStatement() throws {
        let legs = try #require(CompoundLineLegs.legs(of: "sed -n 1,5p A.swift; ls && grep -n x B.swift\necho done", in: "/repo"))

        #expect(legs.map(\.statement) == ["sed -n 1,5p A.swift", "ls", "grep -n x B.swift", "echo done"])
        #expect(legs.allSatisfy { $0.directory == "/repo" })
    }

    /// A `cd` is no leg, and moves where the statements after it run.
    @Test
    func aChangeOfDirectoryMovesTheLegsAfterIt() throws {
        let root = try TemporaryDirectory.make("legs")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true)

        let legs = try #require(CompoundLineLegs.legs(of: "ls; cd Sources && grep -n x A.swift", in: root.path))

        #expect(legs.map(\.statement) == ["ls", "grep -n x A.swift"])
        #expect(legs.first?.directory == root.path)
        #expect(legs.last?.directory == root.appendingPathComponent("Sources").path)
    }

    /// A `cd` to a directory that is not there cannot be followed.
    @Test
    func anUnfollowableChangeOfDirectoryIsNoSequence() throws {
        let root = try TemporaryDirectory.make("legs")

        #expect(CompoundLineLegs.legs(of: "cd Missing && grep -n x A.swift; ls", in: root.path) == nil)
    }

    /// Lines that are no plain sequence of two statements or more.
    @Test(arguments: [
        "grep -n x A.swift",
        "grep -n x A.swift || ls",
        "grep -n x A.swift & ls",
        "echo $(date); grep -n x A.swift",
        "echo `date`; grep -n x A.swift",
        "grep -n x A.swift; ls |",
        "grep -n x A.swift; exit",
        "exec ls; grep -n x A.swift",
        "if true; then grep -n x A.swift; fi",
        "(ls); grep -n x A.swift",
    ])
    func aLineThatIsNoPlainSequenceHasNoLegs(line: String) {
        #expect(CompoundLineLegs.legs(of: line, in: "/repo") == nil)
    }

    /// Statements that leave the shell where it was and the tree as it was: each entry of the closed list, read through the hook's own classifiers where it is a read.
    @Test(arguments: [
        "ls",
        "ls Sources | head -30",
        "pwd",
        "wc -l Gizmo.swift",
        "true",
        ":",
        "F=Sources/Gizmo.swift",
        "echo start",
        "printf 'start'",
        "git status --short",
        "git diff a b",
        "git log --oneline -5",
        "git show HEAD",
        "git branch",
        "git branch -a",
        "git rev-parse HEAD",
        "git ls-files",
        "git blame Gizmo.swift",
        "\(ProductName.current.binary) digest Gizmo",
        "\(ProductName.current.binary) where Gizmo --files",
        "sed -n 1,20p Gizmo.swift",
        "grep -n 'func spin()' Gizmo.swift",
        "grep -n 'func spin()' Gizmo.swift | head -3",
        "grep -n 'func spin()' Gizmo.swift 2>/dev/null",
        "cat Gizmo.swift",
        "ls 2>&1",
    ])
    func aStatementThatOnlyReadsKeepsTheTree(statement: String) {
        #expect(ReadOnlyStatement.keepsTheTree(statement, in: "/repo"))
    }

    /// Every statement the closed list does not name, or names with operands that write, move or switch.
    @Test(arguments: [
        "builtin cd Sources",
        "command cd Sources",
        "eval cd Sources",
        ". ./env.sh",
        "source env.sh",
        "git switch -q x",
        "git checkout x",
        "git -C other status",
        "git stash",
        "git branch x",
        "git diff --output=out.txt",
        "git",
        "make gen",
        "python3 gen.py",
        "touch Gizmo.swift",
        "sed -i '' s/a/b/ Gizmo.swift",
        "ls > out.txt",
        "ls 2> errors.txt",
        "ls | tee out.txt",
        "ls | sort -o out.txt",
        "ls | uniq - out.txt",
        "echo start > out.txt",
        "F=x > out.txt",
        "myfunc",
        "\(ProductName.current.binary) run -- swift test",
        "\(ProductName.current.binary) test",
        "\(ProductName.current.binary) install",
        "\(ProductName.current.binary) reset",
        "\(ProductName.current.binary)",
        "/bin/ls",
    ])
    func aStatementThatMayChangeTheTreeDoesNot(statement: String) {
        #expect(!ReadOnlyStatement.keepsTheTree(statement, in: "/repo"))
    }

    /// Any redirection at all is carried, a silent one included; a quoted angle bracket is none.
    @Test
    func anyRedirectionIsCarried() {
        #expect(ReadOnlyStatement.carriesARedirect("grep -n 'func spin()' Gizmo.swift 2>/dev/null"))
        #expect(ReadOnlyStatement.carriesARedirect("grep -n 'func spin()' < Gizmo.swift"))
        #expect(!ReadOnlyStatement.carriesARedirect("grep -n 'a > b' Gizmo.swift"))
    }

    /// The legs chosen are replaced, and every other byte of the line is kept as written.
    @Test
    func replacingKeepsEveryOtherByte() throws {
        let line = "sed -n 1,5p A.swift;  ls &&\n  grep -n x B.swift ; grep -n y C.swift"
        let legs = try #require(CompoundLineLegs.legs(of: line, in: "/repo"))

        let rebuilt = CompoundLineLegs.line(line, replacing: [(legs[3], "four"), (legs[2], "three")])

        #expect(rebuilt == "sed -n 1,5p A.swift;  ls &&\n  three ; four")
        #expect(CompoundLineLegs.line(line, replacing: []) == line)
    }
}
