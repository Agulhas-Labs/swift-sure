//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
import SiftCore

/// The build inputs one context's transcript shows it editing since its last green `swift-sure run` build or test.
///
/// A successful `Write`, `Edit` or `MultiEdit` of a path ``TreeKey/isBuildInput(_:)`` accepts counts, in the order its result arrived; a `Bash` call running `swift-sure run` over a build or a test whose result is not an error clears the edits in the repository that run built, since everything before it there was validated by it, and none in any other. A call whose result is an error, or never arrived, counts for nothing, and so does a run whose success the call's result cannot vouch for (``validatedDirectories(of:cwd:)``) or one started with `run_in_background`, whose result arrives before the build has run.
///
/// A Swift file changed while one of the context's `Bash` calls ran, other than a `swift-sure run` that validates, counts as an edit too, by the call's own timestamps, whether or not the call failed; a call with no result or no timestamp counts for nothing.
///
/// Read line by line off raw bytes, and a line is parsed only when it could hold such a call or the result of one already pending, so a long session costs a byte search rather than a JSON parse per line.
public struct BuildInputEditsSinceGreenRun {
    /// The absolute paths edited since the last green run, oldest first and each once, or `nil` where the transcript cannot be read.
    ///
    /// Skipping sidechains leaves out lines a subagent wrote into its parent's file, which is how a session transcript answers for the session alone.
    public static func files(inTranscript url: URL, skippingSidechains: Bool) -> [String]? {
        scan(transcript: url, skippingSidechains: skippingSidechains)?.files
    }

    /// What one read of a transcript found, or `nil` where it cannot be read.
    ///
    /// Read as a session's, a `Bash` call's span that overlaps a time one of the session's subagents was working (``SubagentActivity``, carried on to `now` while it still is) counts no file, since what changed then may be the subagent's.
    public static func scan(
        transcript url: URL,
        skippingSidechains: Bool,
        recognising products: [ProductName] = ProductName.recognised,
        now: Date = Date()
    ) -> Scan? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let binaryMarkers = products.flatMap { [$0.binary] + ($0.driverSpelling.map { [$0.joined(separator: " ")] } ?? []) }.map { Data($0.utf8) }
        var pendingEdits: [String: String] = [:]
        var pendingRuns: [String: [String]] = [:]
        var roots: [String: String?] = [:]
        // Asked of the repository once per directory, since a session's edits and runs keep returning to the same few.
        func root(of directory: String) -> String? {
            if let known = roots[directory] {
                return known
            }
            let found = CallerRoot.root(forCallerIn: directory).map(CanonicalPath.of)
            roots[directory] = found
            return found
        }
        var edited: [String] = []
        var xcodebuild: (command: String, directory: String?)?
        var builds = OtherServerBuilds()
        var lastEditAt: [String: Date] = [:]
        var shells: [String: (start: Date, root: String)] = [:]
        var spans: [String: [ClosedRange<Double>]] = [:]
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            let toolUse = line.range(of: toolUseMarker) != nil
            let callsWatched = toolUse
                && (line.range(of: filePathMarker) != nil || line.range(of: mcpMarker) != nil || binaryMarkers.contains { line.range(of: $0) != nil })
            let callsSomething = callsWatched || (toolUse && line.range(of: bashMarker) != nil)
            let answersPending = line.range(of: toolResultMarker) != nil
                && [Array(pendingEdits.keys), Array(pendingRuns.keys), Array(shells.keys), Array(builds.pending.keys)].joined().contains { line.range(of: Data($0.utf8)) != nil }
            guard callsSomething || answersPending,
                  let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
            else {
                continue
            }
            if skippingSidechains, object["isSidechain"] as? Bool == true {
                continue
            }
            if TranscriptRepeats.isRequestBlob(object) {
                continue
            }
            for block in (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? [] {
                switch block["type"] as? String {
                case "tool_use":
                    if callsWatched {
                        note(call: block, cwd: object["cwd"] as? String, edits: &pendingEdits, runs: &pendingRuns, xcodebuild: &xcodebuild)
                    }
                    let command = (block["input"] as? [String: Any])?["command"] as? String ?? ""
                    if block["name"] as? String == "Bash", let id = block["id"] as? String, pendingRuns[id] == nil,
                       !(callsWatched && containsSiftRun(in: command)), !onlyMovesHead(command),
                       let start = (object["timestamp"] as? String).flatMap(TranscriptScan.instant),
                       let repository = (object["cwd"] as? String).flatMap(root)
                    {
                        shells[id] = (start, repository)
                    }
                    if callsWatched {
                        builds.note(call: block, recognising: products)
                    }
                case "tool_result":
                    guard let id = block["tool_use_id"] as? String else { continue }
                    let failed = block["is_error"] as? Bool == true
                    if let shell = shells.removeValue(forKey: id) {
                        if let end = (object["timestamp"] as? String).flatMap(TranscriptScan.instant) {
                            spans[shell.root, default: []].append(shell.start.timeIntervalSince1970 ... max(shell.start, end).timeIntervalSince1970)
                        }
                        continue
                    }
                    if let path = pendingEdits.removeValue(forKey: id), !failed {
                        edited.removeAll { $0 == path }
                        edited.append(path)
                        let repository = root(of: URL(fileURLWithPath: path).deletingLastPathComponent().path)
                        builds.noteEdit(in: repository)
                        if let repository {
                            lastEditAt[repository] = (object["timestamp"] as? String).flatMap(TranscriptScan.instant)
                        }
                    } else if let directories = pendingRuns.removeValue(forKey: id), !failed {
                        let built = Set(directories.compactMap(root))
                        built.forEach { spans[$0] = nil }
                        edited.removeAll { root(of: URL(fileURLWithPath: $0).deletingLastPathComponent().path).map(built.contains) ?? false }
                    } else if let built = builds.settle(result: block, id: id, failed: failed, root: root) {
                        built.forEach { spans[$0] = nil }
                        edited.removeAll { root(of: URL(fileURLWithPath: $0).deletingLastPathComponent().path).map(built.contains) ?? false }
                    }
                default:
                    continue
                }
            }
        }
        if skippingSidechains, !spans.isEmpty {
            let earliest = spans.values.joined().map(\.lowerBound).min() ?? -.infinity
            let busy = SubagentActivity.intervals(ofSession: url, now: now, from: earliest)
            if !busy.isEmpty {
                spans = spans.mapValues { $0.filter { span in !busy.contains { $0.overlaps(span) } } }
            }
        }
        for (repository, ranges) in spans {
            let found = ChangedSwiftFiles.withSpanEnds(under: repository, changedWithin: ranges).filter { TreeKey.isBuildInput($0.path) }
            guard let latest = found.map(\.spanEnd).max() else { continue }
            edited.append(contentsOf: found.map(\.path).filter { !edited.contains($0) })
            let last = Date(timeIntervalSince1970: latest)
            lastEditAt[repository] = max(lastEditAt[repository] ?? .distantPast, last)
        }
        return Scan(
            files: edited,
            xcodebuild: xcodebuild,
            cwd: lastDirectory(in: data, skippingSidechains: skippingSidechains),
            unconfirmedBuilds: builds.unconfirmed.mapValues { ($0.server, $0.tool) },
            lastEditAt: lastEditAt
        )
    }

    /// The directory each `swift-sure run` build or test in a shell command built, for every such run a success of the whole command proves green, or nothing where it proves none.
    ///
    /// The command's result is its last pipeline's, so a run answers for itself only where nothing could have turned its failure into that success: it ends its pipeline (`swift-sure run -- swift build | tail` exits with `tail`'s status), no `||` stands just before it (which can skip it), and only `&&` joins it to every statement after it. A command that is one subshell or one brace group and nothing else is read as its inside, which starts in the same directory and gives the command its result; any other command holding a subshell, a group or another compound statement proves nothing, since how its pieces join is not read here.
    ///
    /// The directory starts at `cwd`, the one the call ran in, and moves with each plain `cd` before the run that `&&` joins to it. Any other change of directory before the run — a `cd` after a `;` or a newline, which a failed `cd` still reaches, a `pushd`, a `cd` in a pipeline or a substitution — or a relative `cd` with no `cwd` to read it from leaves the directory unknown, and that run proves nothing.
    ///
    /// The command is read as the shell reads it: comments out first, so a backslash ending one continues nothing, then each backslash-newline joined away, and a statement of blanks alone is no statement.
    public static func validatedDirectories(of command: String, cwd: String?) -> [String] {
        guard let line = Statements(command), ["", ";"].contains(line.joints[line.last]) else { return [] }
        return line.located.indices.compactMap { index -> String? in
            guard let run = ShellSyntax.segments(of: line.located[index].statement).last.flatMap(siftRun(ofSegment:)),
                  RunCommandKind.compilesTree(run.wrapped), line.depends(line.last, on: index)
            else {
                return nil
            }
            var directory = line.directory(before: index, cwd: cwd)
            if let root = run.root {
                directory = InPlaceShape.resolve(root, against: directory)
            }
            return directory.flatMap { RunCommandKind.builtDirectory(of: run.wrapped, from: $0) }
        }
    }

    /// The last statement or pipeline stage of a shell command that is a `swift-sure run` over an `xcodebuild … build`, as the shell ran it, with the directory the line's own `cd`s put it in.
    ///
    /// The command is read as ``validatedDirectories(of:cwd:)`` reads it, comments out, backslash-newlines joined and one enclosing subshell or brace group opened, and the segment found in that same text, so the one named is the joined line and never loses its directory to a continuation.
    ///
    /// The segment is named without a trailing `2>&1`.
    ///
    /// The directory is found without the segment's own `--root`, and is `nil` where it cannot be read: a compound statement, a `cd` that does not lead to the run, or a run inside a substitution.
    public static func siftXcodebuildBuild(in command: String, cwd: String?) -> (command: String, directory: String?)? {
        let text = Statements.read(command)
        guard let segment = ShellSyntax.executedSegments(of: text).last(where: { segment in
            guard let wrapped = siftRun(ofSegment: segment)?.wrapped, RunCommandKind.recognize(wrapped) == .xcodebuild else { return false }
            return RunCommandKind.logKey(of: wrapped).hasSuffix(" build")
        }) else {
            return nil
        }
        let found = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        let directory = Statements(text).flatMap { line in
            line.located.indices.last { index in
                ShellSyntax.segments(of: line.located[index].statement).contains { $0.trimmingCharacters(in: .whitespacesAndNewlines) == found }
            }.flatMap { line.directory(before: $0, cwd: cwd) }
        }
        let written = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        return (written.hasSuffix(" 2>&1") ? String(written.dropLast(5)).trimmingCharacters(in: .whitespaces) : written, directory)
    }
}

public extension BuildInputEditsSinceGreenRun {
    /// A `swift-sure run` segment as `<leading assignments as written> <binary as written> run --root <directory> -- <command>`, its other options kept, or `nil` where the segment is not a `swift-sure run`.
    ///
    /// A segment with a `--root` of its own is returned as written where that root is `directory`, and is `nil` where it is another, since a second `--root` would not say which one governs.
    static func rooted(segment: String, at directory: String) -> String? {
        guard let run = siftRun(ofSegment: segment) else { return nil }
        let query = ShellQuery(segment)
        guard let length = query.binarySpellingLength else { return nil }
        if let root = run.root {
            return InPlaceShape.resolve(root, against: directory).map(CanonicalPath.of) == CanonicalPath.of(directory) ? segment : nil
        }
        let raw = query.rawInvocation
        var leading = Array(query.rawArguments.prefix(query.rawArguments.count - raw.count))
        var binary = Array(raw.prefix(length))
        if leading.isEmpty {
            binary[0] = String(binary[0].drop(while: { $0 == "(" || $0 == "{" }))
        } else {
            leading[0] = String(leading[0].drop(while: { $0 == "(" || $0 == "{" }))
        }
        let words = Array(raw.dropFirst(length + 1))
        let start = max(0, words.count - run.wrapped.count)
        let options = words[..<start].filter { $0 != "--" }
        return (leading + binary + ["run", "--root", ShellWord.quoted(directory)] + options + ["--"] + words[start...]).joined(separator: " ")
    }
}

public extension BuildInputEditsSinceGreenRun {
    /// What one read of a transcript found.
    struct Scan {
        /// The files edited since its last green run, oldest first and each once: those the edit tools wrote, then those changed while a `Bash` call ran.
        public let files: [String]
        /// The last `swift-sure run -- xcodebuild … build` it issued, whether or not that one succeeded: the segment of the Bash command as the shell ran it, with the directory it ran in, so a block can name it as it was.
        public let xcodebuild: (command: String, directory: String?)?
        /// The directory the context stands in now: the `cwd` of the last line that carries one, or `nil` where none does.
        public let cwd: String?
        /// By canonical repository root, the server and tool of the newest build made through another MCP server since that repository's last edit whose result was no error and carried neither a success line nor a failure line; a repository with none has no entry.
        public let unconfirmedBuilds: [String: (server: String, tool: String)]
        /// By canonical repository root, when the context's last build-input edit there landed, by the timestamp of the line carrying its result, or the end of the last `Bash` call that changed a Swift file there if later; a repository with no edit, or whose last edit's line carries no timestamp, has no entry.
        public let lastEditAt: [String: Date]
    }
}

public extension BuildInputEditsSinceGreenRun {
    /// Whether any statement of `command` executes a `swift-sure run`, validating or not.
    static func containsSiftRun(in command: String) -> Bool {
        guard let statements = Statements(command) else { return false }
        return statements.located.contains { ShellSyntax.segments(of: $0.statement).contains { siftRun(ofSegment: $0) != nil } }
    }

    /// The directory the last `swift-sure run` in `command` runs against, or `nil` where the command holds none or the directory cannot be told.
    ///
    /// A build prints its diagnostics' paths relative to the tree it ran in, which is the run's own `--root` (read against the directory any `cd` before it moved to, else `cwd`) or that `cd`'s directory, and not necessarily the hook payload's `cwd`; reading them against `cwd` located a worktree's compile error in the primary checkout.
    static func siftRunDirectory(ofCommand command: String, cwd: String?) -> String? {
        guard let statements = Statements(command) else { return nil }
        for index in statements.located.indices.reversed() {
            guard let run = ShellSyntax.segments(of: statements.located[index].statement).compactMap({ siftRun(ofSegment: $0) }).last else { continue }
            let base = statements.directory(before: index, cwd: cwd)
            if let root = run.root {
                return InPlaceShape.resolve(root, against: base)
            }
            return index > 0 ? base : nil
        }
        return nil
    }
}

extension BuildInputEditsSinceGreenRun {
    /// Whether every statement of `command` is a `git` call that only moves `HEAD` (``HeadMovingGitStatement``), or a `cd` beside one: such a call opens no span, since files changed while it ran were checked out, not edited.
    ///
    /// Any other program, pipeline stage or `git` subcommand keeps the call a span.
    static func onlyMovesHead(_ command: String) -> Bool {
        guard let statements = Statements(command) else { return false }
        var movesHead = false
        for (statement, _) in statements.located {
            guard ShellSyntax.segments(of: statement).count == 1 else { return false }
            if InPlaceShape.changeOfDirectory(statement) != nil {
                continue
            }
            guard HeadMovingGitStatement.onlyMovesHead(statement) else { return false }
            movesHead = true
        }
        return movesHead
    }
}

private extension BuildInputEditsSinceGreenRun {
    static let toolUseMarker = Data("\"tool_use\"".utf8)
    static let toolResultMarker = Data("\"tool_result\"".utf8)
    static let filePathMarker = Data("\"file_path\"".utf8)
    static let mcpMarker = Data("\"mcp__".utf8)
    static let bashMarker = Data("\"Bash\"".utf8)
    static let cwdMarker = Data("\"cwd\"".utf8)

    /// A shell command read as its statements and the operators between them, for finding the directory each statement runs in.
    struct Statements {
        let command: String
        let located: [(statement: String, range: Range<String.Index>)]
        /// `joints[k]` is what follows statement `k`: the operator before the next one, or whatever ends the command.
        let joints: [String]

        var last: Int {
            located.count - 1
        }

        /// The command read as the shell reads it, or `nil` where it holds no statement or any compound statement, whose joins are not read here.
        init?(_ text: String) {
            let command = Self.read(text)
            let located = ShellSyntax.statementRanges(of: command).filter { !$0.statement.allSatisfy(\.isWhitespace) }
            guard let last = located.indices.last, !located.contains(where: { InPlaceShape.isCompoundMarker($0.statement) }) else { return nil }
            self.command = command
            self.located = located
            joints = located.indices.map { index in
                let end = index < last ? located[index + 1].range.lowerBound : command.endIndex
                return command[located[index].range.upperBound ..< end].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        /// `text` as the shell reads it: comments out, then each backslash-newline joined away, then, while the whole of it is one subshell or one brace group, its inside.
        ///
        /// Opening the group is exact: a subshell or a brace group starts in the line's own directory and exits with its inside's last pipeline.
        static func read(_ text: String) -> String {
            var command = ShellSyntax.withoutComments(text).replacingOccurrences(of: "\\\n", with: "")
            while let inside = groupInside(command) {
                command = inside
            }
            return command
        }

        /// The inside of `command` where it is exactly one `( … )` or one `{ …; }`, balanced and outside quotes, with nothing but blanks around it, or `nil` where it is anything else.
        ///
        /// Read on ``ShellSyntax/executableText(of:)``, which blanks quoted and escaped text without moving a character, so a parenthesis or brace inside quotes is never counted. A `((` opens arithmetic, not a subshell.
        static func groupInside(_ command: String) -> String? {
            let characters = Array(command)
            let visible = Array(ShellSyntax.executableText(of: command))
            guard visible.count == characters.count,
                  let first = visible.firstIndex(where: { !$0.isWhitespace }),
                  let last = visible.lastIndex(where: { !$0.isWhitespace }),
                  first + 1 < last
            else {
                return nil
            }
            switch visible[first] {
            case "(" where visible[first + 1] != "(":
                guard closingParenthesis(in: visible, from: first) == last else { return nil }
            case "{" where visible[first + 1].isWhitespace:
                let before = visible[first + 1 ..< last].lastIndex { $0 != " " && $0 != "\t" }
                guard closingBrace(in: visible, from: first) == last, let before, ";&\n".contains(visible[before]) else { return nil }
            default:
                return nil
            }
            return String(characters[first + 1 ..< last])
        }

        /// The index of the `)` that closes the `(` at `start`, counting every parenthesis on the way, or `nil` where none does.
        static func closingParenthesis(in visible: [Character], from start: Int) -> Int? {
            var depth = 0
            for index in start ..< visible.count {
                if visible[index] == "(" {
                    depth += 1
                } else if visible[index] == ")" {
                    depth -= 1
                    if depth == 0 {
                        return index
                    }
                }
            }
            return nil
        }

        /// The index of the `}` that closes the `{` at `start`, counting only braces that stand as words where the shell reads one, or `nil` where none does.
        static func closingBrace(in visible: [Character], from start: Int) -> Int? {
            var depth = 0
            for index in start ..< visible.count {
                if opensBrace(at: index, in: visible) {
                    depth += 1
                } else if closesBrace(at: index, in: visible) {
                    depth -= 1
                    if depth == 0 {
                        return index
                    }
                }
            }
            return nil
        }

        /// Whether the character at `index` is a `{` opening a group: a word of its own at the start of a command.
        static func opensBrace(at index: Int, in visible: [Character]) -> Bool {
            guard visible[index] == "{" else { return false }
            let afterIsBlank = index + 1 == visible.count || visible[index + 1].isWhitespace
            return afterIsBlank && (index == 0 || " \t\n;&|({".contains(visible[index - 1]))
        }

        /// Whether the character at `index` is a `}` closing a group: a word of its own after a `;`, a `&`, a newline or another group's close.
        static func closesBrace(at index: Int, in visible: [Character]) -> Bool {
            guard visible[index] == "}" else { return false }
            let afterEnds = index + 1 == visible.count || " \t\n;&|)<>".contains(visible[index + 1])
            let before = visible[..<index].lastIndex { $0 != " " && $0 != "\t" }
            return afterEnds && before.map { ";&\n}".contains(visible[$0]) } ?? false
        }

        /// Whether statement `later` runs only where `earlier` ran and succeeded.
        func depends(_ later: Int, on earlier: Int) -> Bool {
            (earlier == 0 || joints[earlier - 1] != "||") && joints[earlier ..< later].allSatisfy { $0 == "&&" }
        }

        /// The directory statement `index` runs in: `cwd` moved by each plain `cd` before it that `&&` joins to it, or `nil` where another change of directory, or a relative `cd` with no `cwd`, leaves it unknown.
        func directory(before index: Int, cwd: String?) -> String? {
            var directory = cwd.flatMap { $0.hasPrefix("/") ? $0 : nil }
            for earlier in 0 ..< index where TranscriptScan.changesDirectory(located[earlier].statement) {
                let statement = located[earlier].statement
                guard ShellSyntax.segments(of: statement).count == 1, let moved = InPlaceShape.changeOfDirectory(statement), depends(index, on: earlier) else {
                    directory = nil
                    continue
                }
                directory = InPlaceShape.resolve(moved, against: directory)
            }
            return directory
        }
    }

    /// Whether the character at `index` is a `}` standing as a word of its own, the only way a segment split off a brace group can hold its close.
    static func isBraceWord(at index: Int, in visible: [Character]) -> Bool {
        visible[index] == "}" && (index == 0 || visible[index - 1].isWhitespace) && (index + 1 == visible.count || visible[index + 1].isWhitespace)
    }

    /// The `cwd` of the last line of `data` that carries one, read under the same skips the scan makes, or `nil` where no line does.
    ///
    /// Read from the end, and only a line holding a `cwd` key is parsed, so this costs one parse in a transcript that has any.
    static func lastDirectory(in data: Data, skippingSidechains: Bool) -> String? {
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true).reversed() where line.range(of: cwdMarker) != nil {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  !(skippingSidechains && object["isSidechain"] as? Bool == true),
                  !TranscriptRepeats.isRequestBlob(object),
                  let cwd = object["cwd"] as? String, !cwd.isEmpty
            else {
                continue
            }
            return cwd
        }
        return nil
    }

    /// The command a `swift-sure run` segment wraps and the directory its own `--root` names, or `nil` where the segment is not a `swift-sure run`.
    ///
    /// The root is read from its raw spelling, since `ShellSyntax` keeps the backslash of the `'\''` that `ShellWord.quoted` writes for an apostrophe; a word `ShellOperand` refuses keeps its unquoted reading.
    ///
    /// The run's own options come first, and those taking a value are skipped with it; the command follows `--` or, with no terminator, is the first word that is neither an option nor an option's value.
    static func siftRun(ofSegment segment: String) -> (wrapped: [String], root: String?)? {
        let query = ShellQuery(segment)
        let invocation = query.invocation
        guard let length = query.binarySpellingLength, invocation.count > length, invocation[length] == "run" else { return nil }
        let valued: Set = ["--root", "--without", "--without-line", "--since", "--guard", "--from"]
        let words = Array(invocation.dropFirst(length + 1))
        let rawWords = Array(query.rawInvocation.dropFirst(length + 1))
        var root: String?
        var index = 0
        while index < words.count {
            let word = words[index]
            if word == "--" {
                index += 1
                break
            }
            guard word.hasPrefix("-") else { break }
            if valued.contains(word) {
                if word == "--root", index + 1 < words.count {
                    root = ShellOperand(raw: rawWords[index + 1])?.value ?? words[index + 1]
                }
                index += 2
            } else {
                if word.hasPrefix("--root=") {
                    root = ShellOperand(raw: String(rawWords[index].dropFirst("--root=".count)))?.value ?? String(word.dropFirst("--root=".count))
                }
                index += 1
            }
        }
        return (Array(words.dropFirst(min(index, words.count))), root)
    }

    /// Holds a call's id where it is an edit of a build input or a validating `swift-sure run` until its result says whether it succeeded, and keeps the newest `xcodebuild` build the context ran.
    static func note(
        call block: [String: Any],
        cwd: String?,
        edits: inout [String: String],
        runs: inout [String: [String]],
        xcodebuild: inout (command: String, directory: String?)?
    ) {
        guard let id = block["id"] as? String, let name = block["name"] as? String else { return }
        let input = block["input"] as? [String: Any] ?? [:]
        if LookupTool.writes(name), let path = input["file_path"] as? String, TreeKey.isBuildInput(path),
           let file = SwiftTree.resolve(path, relativeTo: cwd)
        {
            edits[id] = file
        } else if name == "Bash", let command = input["command"] as? String {
            let directories = input["run_in_background"] as? Bool == true ? [] : validatedDirectories(of: command, cwd: cwd)
            if !directories.isEmpty {
                runs[id] = directories
            }
            if let build = siftXcodebuildBuild(in: command, cwd: cwd) {
                xcodebuild = build
            }
        }
    }
}
