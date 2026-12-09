//
// Copyright © Agulhas Labs
//

import Foundation

/// Reads one shell statement as a `git` call that only moves `HEAD`, so that the files it changes are what it checked out rather than an edit; it starts nothing.
struct HeadMovingGitStatement {
    /// The `git` subcommands that move `HEAD` or the refs.
    static let verbs: Set = ["merge", "pull", "rebase", "switch", "reset", "cherry-pick", "revert", "fetch", "checkout"]

    /// Whether `statement` is a `git` call ``verbs`` names, its `-C` options stepped over, that writes nothing besides what it checks out.
    ///
    /// A `checkout` with a `--` among its words restores paths, which is an edit; so is a command substitution, a redirect to a file, or a word ``writesBesidesMoving(verb:_:)`` names.
    ///
    /// A `git checkout <rev> <path>` without `--` counts as a move: what it writes is that commit's content, not an edit.
    static func onlyMovesHead(_ statement: String) -> Bool {
        let query = ShellQuery(statement)
        guard !statement.contains("$("), !statement.contains("`"), !query.redirectsOutput else { return false }
        var words = query.invocation[...]
        guard words.popFirst() == "git" else { return false }
        while words.first == "-C", words.count > 1 {
            words = words.dropFirst(2)
        }
        guard let verb = words.popFirst(), verbs.contains(verb), verb != "checkout" || !words.contains("--") else { return false }
        return !writesBesidesMoving(verb: verb, words)
    }

    /// Whether `words`, what follows a head-moving `git` subcommand `verb`, make it write files of its own as well: a stash it re-applies (`--autostash`), a command it runs (`rebase -x`/`--exec`), or a merge or a side of a conflict it writes into the work tree (`checkout` or `switch` `-m`/`--merge`, `--ours`, `--theirs`, `-p`/`--patch`, `--conflict`).
    static func writesBesidesMoving(verb: String, _ words: ArraySlice<String>) -> Bool {
        let flags = words.prefix { $0 != "--" }
        func clusterHolds(_ word: String, _ letter: Character) -> Bool {
            word.hasPrefix("-") && !word.hasPrefix("--") && word.dropFirst().contains(letter)
        }
        if flags.contains("--autostash") {
            return true
        }
        return switch verb {
        case "rebase":
            flags.contains { $0 == "--exec" || $0.hasPrefix("--exec=") || clusterHolds($0, "x") }
        case "checkout", "switch":
            flags.contains { ["--merge", "--ours", "--theirs", "--patch"].contains($0) || $0.hasPrefix("--conflict") || clusterHolds($0, "m") || clusterHolds($0, "p") }
        default:
            false
        }
    }
}
