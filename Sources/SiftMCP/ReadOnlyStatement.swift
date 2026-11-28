//
// Copyright © Agulhas Labs
//

import Foundation
import SiftCore

/// Which statements of a shell line leave the shell in the directory it was in and the tree as it was, so a lookup after one on the line still reads what the index holds of the tree.
///
/// The rule is closed: a statement is one only where it is shown to be, and every other is not — a `cd` spelled through `builtin`, `command` or `eval`, a sourced file, a branch switch or checkout, a generator, an edit, a function, a command whose output goes to a file.
public struct ReadOnlyStatement {
    /// The commands that read and print and do nothing else, each with the operands it may be handed: any at all, or a first word among the subcommands that only read.
    ///
    /// Each entry was checked against what the command does: `ls`, `pwd`, `wc`, `true` and `:` write no file and move nothing; of `git`, `status`, `diff`, `log`, `show`, `rev-parse`, `ls-files` and `blame` print the repository's state, and `branch` with flags alone lists the branches (a branch named after it would be made, renamed or deleted); of this tool, the query commands print from the index and change nothing in the tree. A `git` option before the subcommand (`-C`, `-c`, `--git-dir`) points it at another repository or configuration, so it is not read as one of these, and a word naming an output file (`--output`) is never allowed.
    static let commands: [String: Operands] = [
        "ls": .any,
        "pwd": .any,
        "wc": .any,
        "true": .any,
        ":": .any,
        "git": .subcommands(["status", "diff", "log", "show", "rev-parse", "ls-files", "blame"], flagsOnly: ["branch"]),
        ProductName.current.binary: .subcommands(["digest", "where", "search", "strings", "status", "help", "affected"], flagsOnly: []),
    ]

    /// The commands a read may be piped into after it: each prints a part or a count of what it is handed.
    static let filters: Set<String> = ["head", "tail", "grep", "wc", "sort", "uniq"]

    /// The commands a lookup the hook's own reading matches may run as: each reads the files it names and prints them.
    static let lookupVerbs: Set<String> = ["grep", "egrep", "fgrep", "rg", "cat", "head", "tail"]

    /// The redirections that send output nowhere a file is written: away, or into another stream.
    nonisolated(unsafe) static let silentRedirect = #/(?:^|\s)(?:[12]?>/dev/null|&>/dev/null|2>&1|1>&2|>&2)(?=\s|$)/#

    /// Whether `statement`, run from `directory`, leaves the shell and the tree as they were: an assignment alone, a literal `echo` or `printf`, a read the hook's own reading takes as one (a window, or a grep, `rg`, `cat`, `head` or `tail` lookup), or one of ``commands``, each piped into nothing but ``filters`` and sending its output to no file.
    public static func keepsTheTree(_ statement: String, in directory: String?) -> Bool {
        let segments = ShellSyntax.segments(of: statement)
        guard let first = segments.first, !writesAFile(statement), segments.dropFirst().allSatisfy({ isFilter(ShellQuery($0)) }) else { return false }
        let head = ShellQuery(first)
        guard let verb = head.invocation.first else { return segments.count == 1 }
        if segments.count == 1, CompoundLine.printedText(of: statement) != nil {
            return true
        }
        if case .window = ShellWindowLine.leg(of: statement) {
            return true
        }
        if lookupVerbs.contains(verb), !head.editsInPlace, InPlaceShape.match(forShell: statement, in: directory) != nil {
            return true
        }
        return onlyReads(head)
    }

    /// Whether `statement` carries a redirection of any kind, which a call put in its place would not keep.
    public static func carriesARedirect(_ statement: String) -> Bool {
        ShellSyntax.segments(of: statement).contains { ShellQuery($0).executableText.contains { $0 == ">" || $0 == "<" } }
    }

    /// Whether any stage of `statement` reads from or writes to anything but its own streams and the null device.
    private static func writesAFile(_ statement: String) -> Bool {
        ShellSyntax.segments(of: statement).contains { segment in
            ShellQuery(segment).executableText.replacing(silentRedirect, with: " ").contains { $0 == ">" || $0 == "<" }
        }
    }

    /// Whether `stage` is one of ``filters`` handed nothing that names a file for it to write.
    private static func isFilter(_ stage: ShellQuery) -> Bool {
        let words = stage.invocation
        guard let verb = words.first, filters.contains(verb) else { return false }
        let operands = words.dropFirst()
        return switch verb {
        case "sort":
            // `-o` names the file the sorted lines are written to.
            !operands.contains { $0.hasPrefix("--o") || ($0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("o")) }
        case "uniq":
            // A second operand is the file the lines are written to, so none is taken.
            operands.allSatisfy { $0.hasPrefix("-") }
        default:
            true
        }
    }

    /// Whether `stage` runs one of ``commands`` with operands its entry allows.
    private static func onlyReads(_ stage: ShellQuery) -> Bool {
        let verb = stage.invokesSift ? ProductName.current.binary : stage.invocation.first ?? ""
        let operands = stage.invokesSift ? Array(stage.wordsAfterBinary() ?? []) : Array(stage.invocation.dropFirst())
        guard let allowed = commands[verb], !operands.contains(where: { $0.hasPrefix("--output") }) else { return false }
        switch allowed {
        case .any:
            return true
        case let .subcommands(reading, flagsOnly):
            guard let subcommand = operands.first else { return false }
            return reading.contains(subcommand) || flagsOnly.contains(subcommand) && operands.dropFirst().allSatisfy { $0.hasPrefix("-") }
        }
    }
}

extension ReadOnlyStatement {
    /// The operands an entry of ``ReadOnlyStatement/commands`` may be handed.
    enum Operands {
        /// Any operands at all.
        case any
        /// A first word among the subcommands that read, with anything after it, or among those that read only with flags alone, with nothing after it but flags.
        case subcommands(Set<String>, flagsOnly: Set<String>)
    }
}
