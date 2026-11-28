# SwiftSure

[![Release](https://img.shields.io/github/v/release/Agulhas-Labs/swift-sure)](https://github.com/Agulhas-Labs/swift-sure/releases)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-blue)](LICENSE)
![Platform: macOS 13+, Apple silicon](https://img.shields.io/badge/platform-macOS%2013%2B%20Apple%20silicon-lightgrey)

**What broke, who calls it, and whether anything ran: Swift answers your AI agent can trust.**

SwiftSure (`swift-sure`, also run as `swift sure …`) sits beside Claude Code, Cursor and Codex. Everything runs on
your machine.

## The problem

- An agent reads a whole build log to find one failing test, and pays for every line.
- A filtered test run that matched nothing prints "passed", and the agent believes it.

## Before and after

This repository's own test suite on 28 Nov 2026. `swift test` printed 26,308 lines, and these are the last three:

```
✔ Test aZeroUseVerdictNamesOnlyASkippedFileAsSuch() passed after 3.925 seconds.
✔ Suite WhereTestCoverageClassificationTests passed after 256.569 seconds.
━ Test run with 5467 tests in 861 suites passed after 256.580 seconds with 2 known issues.
```

That tail counts one of the run's two test bundles. `swift-sure run -- swift test` printed six lines, the whole
verdict, and filed the full log:

```
✔ swift test
  Swift Testing (bundle 1 of 2, 4039 tests in 594 suites): 0 failures, 1 known issue
  Swift Testing (bundle 2 of 2, 5467 tests in 861 suites): 0 failures, 2 known issues
totals: ✔ passed · Swift Testing 9506 tests in 1455 suites across 2 bundles, 0 skipped
inventory: 9506 declared, 9506 reported (38 outside this run's scope: Demo Spaced Tests ×2, DemoLogicTests ×8, DemoUITests ×12, +1 more)
raw: swift-sure (worktree verify) @ 6220f0c (Swift clean) · .swift-sure/runs/run-20261128-091011Z-355193a4.log (26308 lines in, 6 out), kept for the next 4 runs
```

The `inventory:` line is the check a tail cannot make: every test the sources declare reported a result.

### What a failure looks like

One failing test in a three-test package. The agent's `swift test` printed 21 lines (the tail is below):

```
✘ Test aFailingTest() recorded an issue at Gizmo.swift:9:5: Expectation failed: depot.count == 2
↳ depot.count == 2 → false
↳   depot.count → 1
✘ Test aFailingTest() failed after 0.001 seconds with 1 issue.
✘ Test run with 3 tests in 0 suites failed after 0.001 seconds with 1 issue.
Note: Some test targets reported failures:
  - Gizmo (Swift Testing)
```

`swift-sure run -- swift test` printed this, and filed the full log:

```
✘ swift test — exit 1
  aFailingTest() — Tests/Gizmo/Gizmo.swift:9 (body :6-10) (not in a changed file)
    Expectation failed: depot.count == 2 → false depot.count → 1
totals: ✘ failed · Swift Testing 3 tests in 0 suites, 1 failing, 0 skipped
inventory: 3 declared, 3 reported
raw: Depot @ 8c1eabf (Swift clean) · .swift-sure/runs/failed-a6fea85e-run-20261022-115723Z-b97033e8.log (21 lines in, 6 out), kept until it passes or 5 newer failures
```

**Measured:** on 18 build and test outputs, `run` cut the bytes by a median 89%, and located 68 of 68 failures the
logs held; `tail -50` of the same logs named 42 of them in full ([results](Benchmarks/RESULTS-run-compression.md),
measured on 0.1.8, 22 Oct 2026). That is output size, not an agent's session cost.

## Quick start

```sh
brew install agulhas-labs/tap/swift-sure
swift-sure install      # finds Claude Code, Cursor and Codex, asks once for each; the full set
swift-sure doctor       # proves each agent runs what the install wrote
swift-sure run -- swift build --build-tests
```

From a release tarball instead, the first command in the unpacked bundle is `sh install.sh`, which registers Claude Code only;
`swift-sure install` afterwards covers Cursor and Codex too ([INSTALL.md](Distribution/INSTALL.md)).

Then start a new agent session. The install is one per machine: the hooks apply in every project for that agent.
For the build and test hooks only (no MCP server, rule, session primer or lookup hooks), `swift-sure install --run-only`;
re-running with or without the flag switches the mode. Needs macOS 13+ on Apple silicon. An agent running the install has no terminal
to answer in, so it names the agent: `swift-sure install --agent claude` (or `cursor` or `codex`, both
experimental). A release bundle and building from source: [INSTALL.md](Distribution/INSTALL.md) and
[the guide](Docs/Guide.md#2-install).

## Builds and tests that tell the truth

`swift-sure run -- <command>` wraps `swift build`, `swift test` and `xcodebuild` and prints only what failed, with each
failure at its file and line; the full log is filed. The Claude Code hooks rewrite a bare build or test into it.

`swift-sure run` keeps errors at their file, line and column; a filtered run that ran nothing fails instead of
passing; an unfiltered `swift test` is counted against the tests the index declares (the `inventory:` line above).
The build and test hooks (all that `--run-only` installs) are the `PreToolUse` hook that rewrites a bare build or test into
`swift-sure run --`, the `PostToolUse` hooks that report a build's diagnostics, and the `Stop` gate.

- `swift-sure test` runs a scheme's tests across several simulators, or a package's across several `swift test`
  processes.
- `swift-sure flakes` counts how often each test has been recorded failing across wrapped runs.
- `swift-sure affected` lists the tests that reference what a diff changed, as `-only-testing:` arguments; it never
  runs or skips anything.

## The index

The default install also registers the lookups. They add about 1,250 tokens to the start of every session (the tool
definitions, the session primer and the rule), and whether that is earned back depends on the work. Measured on the
0.4.6 candidate: longer work in a large private app cost a pooled 13.5% less, short lookups and fixes in two
open-source iOS apps showed no detectable difference, and build and test work was cheapest with `--run-only`
([the evidence](#the-evidence)). If you only want the build and test side, install with `--run-only`.

**Answers grep can't give.** `where`, `search`, `strings` and `digest` answer from an index of your
code and, after a build, the compiler's own index store, and every answer says which tree it describes and how
fresh it is. `where` separates real callers from comments and same-named methods; `search` finds code by shape:

```
$ swift-sure search 'kind:func attr:Test calls:Task'
7 declaration(s) in 5 file(s) — scanned 2396 file(s)

Tests/SiftCoreTests/FileScopeScanWidthTests.swift:
  :84-97  FileScopeScanWidthTests.aCancelledScanSaysOneMay() — @Test func aCancelledScanSaysOneMay() async throws
```

(The first of seven matches, from this repository.) Add `!has:await` to ask for the ones that never await.
The server exposes only the query tools (`digest`, `where`, `search`, `strings`); everything else, including
`affected`, stays on the command line.

**Guardrails on every change.** The lookup hooks also check what the agent is about to do. A whole-file `Read` of a big Swift
file comes back as its digest, and a smaller one is read as asked; an Edit or Write that leaves a `.swift` file unparseable (so does a `Bash` call that leaves one unparseable, such as `sed -i`) comes straight back with its
errors; a bare `swift test` is pointed at `swift-sure run`. Asked by hand what the hook does with that command
in an auto-mode session (`swift-sure pre-tool-use --command 'swift test' --permission-mode auto --verdict`), it prints one line:

```
amended	swift-sure run -- swift test	RunAdvice
```

The hook rules and what Cursor does differently are in [the guide](Docs/Guide.md#cursor-swift-sure-install-hook---agent-cursor-experimental).

## The evidence

- **Output size.** On 18 build and test outputs from a clone of this repository, green and red, `run` cut the bytes by
  a median 89%; every answer but one was smaller than its log (a no-op `swift build`: 187 B against 175 B), every
  failure the logs held was reported (two crashes by their signal), and none was invented. Deterministic, no model; it
  says nothing about how an agent behaves ([results](Benchmarks/RESULTS-run-compression.md), measured on 0.1.8,
  22 Oct 2026).
- **Session cost of the index.** Paired benches on the 0.4.6 candidate (one model, six run paths and two repeats per arm
  per task) found a pooled -13.5% on nine longer tasks in a large private codebase, whose corpus nobody else can
  re-run: tracing UI text -38%, understanding a large type -28%, a long open-ended chain -22%, log triage -21% and a
  locate-and-fix -8%; a one-call caller lookup cost 5.9% more and a rename sweep 7.5% more, and two tasks showed no
  detectable difference. Split by part, the work after a session's start cost 30% less, and the 1,253 tokens the
  install adds to that start gave a quarter of it back. On short lookups and fixes in two public iOS apps, whose tasks
  are in [fieldwork-bench](https://github.com/Agulhas-Labs/fieldwork-bench), there was no detectable difference
  (+1.2% and +3.4%, both intervals across zero). Tasks were picked by the author
  ([results](Benchmarks/RESULTS-0.4.6.md)).
- **Build and test fixes.** On four such tasks in swift-format (a SwiftPM package, no index store), on the 0.4.6
  candidate, the default install cost a pooled 4.1% less [-8.3k, -0.3k] and `--run-only` 15.2% less [-24.1k, -10.4k],
  almost all of it from fixing a build error (-35% and -44%), where `run`'s answer replaced the raw build output
  ([results](Benchmarks/RESULTS-0.4.6.md)).

The method, the other runs and a rerun recipe are in [Benchmarks/](Benchmarks/README.md).

## Privacy and uninstall

Nothing leaves your machine; there are no network calls ([what checks that](Docs/Guide.md#10-what-it-touches)). The index is a SQLite file at `.swift-sure/index.db`, kept out
of `git status`. `swift-sure install` copies each settings or rule file it rewrites to `.bak-swift-sure` first, and
`swift-sure uninstall` takes it all back out (`--purge` also deletes every index and log).
[What it touches](Docs/Guide.md#10-what-it-touches) lists every file.

## Read on

- [The guide](Docs/Guide.md): setup, configuration, freshness, every command.
- [The DocC catalog](Docs/SwiftSure.docc/): getting started, the four tools, builds and tests, the hooks.
- [SwiftSure.md](SwiftSure.md): the rule an agent reads. [Docs/Capabilities.md](Docs/Capabilities.md): what it can and cannot do.
- [Docs/Design.md](Docs/Design.md) and [Docs/AnswerContract.md](Docs/AnswerContract.md): how it works, and what every answer promises.
- [CHANGELOG.md](CHANGELOG.md).

## Related

- [simwalk](https://github.com/Agulhas-Labs/simwalk): deterministic UI walks of a running iOS app.
- [Fieldwork](https://github.com/Agulhas-Labs/swift-fieldwork): the shared agent-setup library behind both.

## License

Apache 2.0. See [LICENSE](LICENSE).
