//
// Copyright © Agulhas Labs
//

import Fieldwork
import Foundation
import SiftCore
import SiftMCP

/// The hook's amendment of a shell line of several statements: each statement that alone would be answered in place with one index call is put on the line as that call, and every other byte runs as written.
///
/// Only a plain sequence is amended (``SiftMCP/CompoundLineLegs``), only under Claude Code, and only where the calls put on the line can reach the user as no prompt the line as written would not (``SiftMCP/WrappedRunPermission/addsNoPrompt(legs:mode:)``). A window is never replaced, since no call prints the lines a folded window prints, and a line the hook answers whole, a build, a line of windows alone and a line the ledger already allows a re-run of keep the reading they always had.
struct CompoundLineAmendment {
    /// The hook's input.
    let payload: [String: Any]
    /// The context the ledger keys this call's session by.
    let context: AdviceContext
    /// The directory the line runs in.
    let directory: String?
    /// The ledger the line's key and each call are noted in.
    let ledger: AdviceLedger
    /// The log the amendment's row is written to.
    let suppressions: SuppressionLog
    /// The agent the hook answers.
    let agent: HookAgent

    /// `shell` with each statement answered alone by one index call replaced on the line by that call, sent back as the tool's new input with a sentence naming what was answered, or `nil` where no statement is replaced or the line is one this leaves alone.
    ///
    /// The identical line re-run is let through as written: its key is noted as a denial is (``SiftMCP/AdviceLedger/noteDenial(session:command:)``), which is what the sentence promises, so where that note does not land nothing is amended.
    func decided(
        _ lookup: PreToolUseCommand.Lookup,
        shell: String?,
        timeBudget: TimeInterval,
        readingPermission: () -> WrappedRunPermission,
        answerer: (InPlaceShape.Match, Bool, TimeInterval) -> InPlaceAnswerer.Outcome
    ) -> (json: String?, verdict: PreToolUseCommand.Verdict)? {
        let started = Date()
        guard agent == .claude, lookup.rule != "RunAdvice", let shell else { return nil }
        // A line of windows is the fold's, and a line the hook answers whole keeps that answer.
        guard ShellWindowLine.reading(shell)?.runsOthers ?? true, !Self.isAnsweredWhole(lookup, ledger: ledger, session: context.key),
              let legs = CompoundLineLegs.legs(of: shell, in: directory)
        else { return nil }
        let lineKey = AdviceLedger.key(forShell: shell)
        guard ledger.rerunsAllowed(session: context.key, among: [lineKey]).isEmpty else { return nil }
        let permission = readingPermission()
        let mode = payload["permission_mode"] as? String
        // Without a mode that prompts for nothing and with no allow rule at all, no call could be put on the line, so nothing is asked of the index.
        guard !permission.hasUnreadableSettings, !permission.vetoes(line: shell),
              mode == "auto" || mode == "bypassPermissions" || !permission.allowed.isEmpty
        else { return nil }
        let allowed = ledger.rerunsAllowed(session: context.key, among: legs.map { AdviceLedger.key(forShell: $0.statement) })
        let digests = ledger.digests(session: context.key)
        var answers: [AnsweredLeg] = []
        for leg in legs {
            let remaining = timeBudget - Date().timeIntervalSince(started)
            guard remaining > 0 else { break }
            if !allowed.contains(AdviceLedger.key(forShell: leg.statement)), let answer = answer(to: leg, digests: digests, remaining: remaining, by: answerer) {
                answers.append(answer)
                continue
            }
            // A statement that may move the shell or change the tree leaves every lookup after it to be read as written: the index answers for the tree as it stands now.
            guard ReadOnlyStatement.keepsTheTree(leg.statement, in: leg.directory) else { break }
        }
        guard !answers.isEmpty, permission.addsNoPrompt(legs: answers.map(\.command), mode: mode),
              ledger.noteDenial(session: context.key, command: lineKey)
        else { return nil }
        // Noted as the in-place answer notes its calls, so the context is not offered a digest it was just handed. No usage
        // row is written here: the call put on the line writes its own when the line runs, and a second would count it twice.
        for answered in answers.map(\.answered) {
            let resolvedNothing = DigestMiss.isMiss(inAnswer: answered.reason)
            ledger.noteIndexCall(
                session: context.key,
                calls: IndexSuggestion.rooted(answered.calls.map { "\($0.tool) \($0.target)" }, at: answered.root),
                digests: [answered.root: resolvedNothing ? [] : answered.calls.filter { $0.tool == "digest" }.map(\.target)]
            )
        }
        let commands = answers.map(\.command)
        suppressions.note(symbol: commands.joined(separator: "; "), directory: directory, rule: ReplayVerdict.amendedLegs, call: payload["tool_use_id"] as? String)
        var input = payload["tool_input"] as? [String: Any] ?? [:]
        input["command"] = CompoundLineLegs.line(shell, replacing: answers.map { ($0.leg, $0.command) })
        return (
            HookOutput.preToolUseAmendment(input: input, context: Self.notice(for: answers)),
            PreToolUseCommand.Verdict(token: "amended", call: TerseCall.joining(answers.flatMap { $0.answered.calls.map { "\($0.tool) \($0.target)" } }), rule: ReplayVerdict.amendedLegs)
        )
    }

    /// The commands that print `answered`, each spelled for Bash as its answer's opening line names it, with `--root` where the tree it answered from is not the one `directory` sits in.
    static func commands(for answered: InPlaceAnswerer.Answered, runFrom directory: String?) -> [String] {
        let openingLine = answered.reason.prefix { $0 != "\n" }
        let calls = InPlaceAnswer.calls(inOpeningLine: openingLine) ?? answered.calls.map { "\(ProductName.current.binary) \($0.tool) \(ShellWord.quoted($0.target))" }
        let ownTree = CallerRoot.root(forCallerIn: directory).map(CanonicalPath.of)
        let rooting = ownTree == CanonicalPath.of(answered.root) ? "" : " --root \(ShellWord.quoted(answered.root))"
        return calls.map { "\($0)\(rooting)" }
    }

    /// The call put on the line in place of `leg`, where the hook would answer it alone with one call within `remaining` seconds and this context holds none of the files it reads whole.
    private func answer(
        to leg: CompoundLineLegs.Leg,
        digests: [String: Set<String>],
        remaining: TimeInterval,
        by answerer: (InPlaceShape.Match, Bool, TimeInterval) -> InPlaceAnswerer.Outcome
    ) -> AnsweredLeg? {
        guard let match = Self.replaceable(leg),
              !match.wholeReadPaths.contains(where: { DigestedFiles.isDigested($0, among: digests) || ledger.holds($0, session: context.key) }),
              case let .answered(answered) = WholeReadWorth.weighing(Self.answered(match, payload: payload, remaining: remaining, by: answerer), of: match, payload: payload),
              answered.calls.count == 1
        else { return nil }
        let commands = Self.commands(for: answered, runFrom: leg.directory)
        guard commands.count == 1 else { return nil }
        return AnsweredLeg(leg: leg, answered: answered, command: commands[0])
    }

    /// Whether the hook's reading of the line without the amendment answers it whole in place: its in-place reading leaves nothing else on the line to print.
    ///
    /// The reading is the one the hook goes on to take: a line with a window this context has not located goes to the fold and is answered whole only where it is all windows, and one whose every window it has located is read as it would be without the fold.
    static func isAnsweredWhole(_ lookup: PreToolUseCommand.Lookup, ledger: AdviceLedger, session: String) -> Bool {
        let reading = lookup.shellWindows == nil ? lookup : ShellWindowHook.locatesEveryWindow(of: lookup, ledger: ledger, session: session) ? lookup.ordinaryReading?.lookup : nil
        guard let inPlace = reading?.inPlace else { return false }
        return !inPlace.runsOtherStatements
    }

    /// The in-place reading of `leg` where it is the whole statement and the hook would answer it alone: one pipeline stage, no window, no redirection, nothing teed, nothing else printing.
    private static func replaceable(_ leg: CompoundLineLegs.Leg) -> InPlaceShape.Match? {
        guard ShellSyntax.segments(of: leg.statement).count == 1, ShellWindowLine.reading(leg.statement) == nil, !ReadOnlyStatement.carriesARedirect(leg.statement),
              let match = InPlaceShape.match(forShell: leg.statement, in: leg.directory),
              match.isWholeCommand, !match.runsOtherStatements, !match.windowed.contains(true), match.teedFiles.isEmpty
        else { return nil }
        return match
    }

    /// `answerer`'s outcome for `match`, with the overrun and the worth of the turn read as the in-place answer reads them.
    private static func answered(
        _ match: InPlaceShape.Match,
        payload: [String: Any],
        remaining: TimeInterval,
        by answerer: (InPlaceShape.Match, Bool, TimeInterval) -> InPlaceAnswerer.Outcome
    ) -> InPlaceAnswerer.Outcome {
        InPlaceOverrun.$current.withValue(InPlaceOverrun()) {
            WorthBeforeAnswer.$current.withValue(WorthBeforeAnswer(payload: payload)) { answerer(match, true, remaining) }
        }
    }

    /// The one sentence handed beside the amended line: which statements were answered from the index, by which call, and that the identical original line re-run prints them as written.
    private static func notice(for answers: [AnsweredLeg]) -> String {
        let named = answers.map { "`\($0.leg.statement)` with `\($0.command)`" }.joined(separator: ", ")
        let them = answers.count == 1 ? "it" : "them"
        return "\(ProductName.current.binary) answered \(named) from the index in place on this line and ran the rest as written; the identical original line re-run prints \(them) as written."
    }
}

extension CompoundLineAmendment {
    /// A statement put on the line as the one call that answers it.
    struct AnsweredLeg {
        /// The statement as the line spells it.
        let leg: CompoundLineLegs.Leg
        /// The in-place answer it would be given alone.
        let answered: InPlaceAnswerer.Answered
        /// The call put on the line in its place, spelled for Bash.
        let command: String
    }
}
