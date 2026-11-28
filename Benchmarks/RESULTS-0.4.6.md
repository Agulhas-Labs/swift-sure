# Results: is the index worth its default? The 0.4.6 candidate (2026-11-27)

## The rule, written before any run

This section was committed before the first paid run and is not edited after it. Everything below it was added
once the runs had finished.

**The question.** A default install adds the index (four lookup tools, an MCP server, a rule, a session primer
and the hooks that answer a Read or a search in place) to the build and test hooks. Earlier results are mixed and
old: long work in a large private app read -9.5% pooled on 0.1.5 ([RESULTS-live.md](RESULTS-live.md)); short
lookups in two public apps read +6.1% and +7.0% on the 0.3.0 candidate
([RESULTS-public-corpora.md](RESULTS-public-corpora.md)). Nothing has been measured on 0.4.x. One bench decides
whether the index stays in the default install.

**The candidate.** The private history's `main` at `133c54457` (source tree `75977701`), built in release by
`Distribution/make-dist.sh`; the binary's sha256 is `44ddcb34…ccdd7f91` and it prints version 0.4.5 (0.4.6 is
not yet tagged). One copy of that bundle is used for every run. Sonnet 5.5, effort medium, Claude Code 2.1.329,
the harness of [README.md](README.md): arm A has no SwiftSure, arm B has the default install. Every session runs
6 run paths with 2 repeats per arm on each (`--paths 6 --repeats 2`), with warm-ups, and each interval is a 95%
bootstrap interval over the paths. The headline is session price, as the README defines it.

**The runs.**

| bench | corpus | tasks | sessions |
| --- | --- | --- | --- |
| A, long work | the private 148k-line iOS app of the earlier results, hook live, compiler index | the nine tasks of `RESULTS-live.md` | `idx046-a1`: understand a large type, callers across modules, conformers, rename sweep, trace UI text. `idx046-a2`: log triage, locate and fix, the two chains. Task-file order, split five and four as on 0.1.5, one checkout each |
| B, short work | wikipedia-ios `27a82770` and firefox-ios `d284ab8e`, fieldwork-bench task files, compiler index | ten each | `idx046-wikipedia`, `idx046-firefox` |
| C, builds and tests | swift-format `b15dd59f`, fieldwork-bench task file | four | `idx046-format` (arm B the default install) and `idx046-format-runonly` (arm B installed with `--run-only`), from one checkout so the two arm Bs pair by path |

A session must record `hook_live: true` and `corpus_indexed: true` in `session.json` before its first model call
(Bench C's corpus has no index build, and a run-only arm has no lookup hook, so there the check is that the build
hook rewrites a build). `bench.py validate` passes on each task file first.

**The rule.** Only Bench A decides.

- **The index stays the default** if both hold: the pooled difference over the nine tasks is below zero (the sum
  of the two sessions' pooled mean prices, arm B against arm A), and each session's own pooled row in
  `bench.py analyse` has a 95% interval wholly below zero (the row reads `B cheaper`).
- **The index stops being the default** otherwise: if either session's pooled interval reaches zero or lies
  above it, or the pooled difference is zero or above. `swift-sure install` then becomes what `--run-only` is
  today and the index is opted into.
- In neither case is the parser removed: `run`'s `inventory:` line and `affected` read the declared tests from
  it.
- **No verdict** if a Bench A session did not finish, or its pooled row compares fewer than three paths. What was
  measured is reported and the rule is not applied.

Benches B and C are reported beside it and do not enter the verdict: B says what a short session pays, C prices
the build and test side with and without the index's fixed start.

**How the figures are read.** Success before cost: each arm's success count is reported first, and a run that
fails its check keeps its price, as the harness counts it; an invalid run is left out, as the harness leaves it
out. Then, per arm, the builds and tests run raw from Bash are counted against those run through `swift-sure run`,
so a change of route is not read as a saving. Every figure is given with its interval and the version it was
measured on.

**The budget.** Earlier sessions of these shapes cost about $9.6 (A), $10.4 (B) and $6 (C, two sessions) at list
price, which is more than the $15 planned for the three; the plan's figure is split in those proportions ($5.5,
$6.0, $3.5), and a bench whose spend passes double its share ($11.0, $12.0, $7.0) is stopped and reported as far
as it got. No bench is restarted to replace a result.

## The result (2026-11-27)

**Under the rule, the index stays the default.** Bench A's nine tasks cost 13.5% less with SwiftSure, and each
session's pooled interval lies wholly below zero.

Every session ran as the rule section describes, on the binary it names (prints 0.4.5, sha256 `44ddcb34…`), with
Claude Code 2.1.329 and no simulator booted; no session was stopped or restarted. All 792 scored runs were valid,
and every one passed its check in both arms. Figures are session price; each interval is the 95% bootstrap
interval of the difference, arm B minus arm A, over the 6 paths.

### Bench A, long work in a private app (hook live, compiler index)

| task | session | mean A | mean B | with SwiftSure against without | 95% interval of the difference |
| --- | --- | --- | --- | --- | --- |
| trace UI text to its code | a1 | 24,244 | 14,940 | -38.4% | [-11,062, -7,920] |
| understand a large type | a1 | 25,416 | 18,199 | -28.4% | [-9,369, -5,066] |
| a long open-ended chain | a2 | 79,993 | 62,061 | -22.4% | [-21,869, -13,914] |
| log triage | a2 | 19,669 | 15,616 | -20.6% | [-4,639, -3,437] |
| locate and fix a bug | a2 | 40,488 | 37,139 | -8.3% | [-6,240, -242] |
| find conformers | a1 | 17,478 | 17,693 | +1.2% | [-113, +551], no detectable difference |
| chained questions on one type | a2 | 40,675 | 41,228 | +1.4% | [-4,383, +4,871], no detectable difference |
| find callers across modules | a1 | 19,771 | 20,939 | +5.9% | [+1,103, +1,247] |
| rename sweep | a1 | 18,508 | 19,900 | +7.5% | [+78, +2,361] |
| **session `idx046-a1`, five tasks** | | 105,417 | 91,671 | **-13.0%** | **[-16,560, -11,284]** |
| **session `idx046-a2`, four tasks** | | 180,825 | 156,044 | **-13.7%** | **[-29,639, -19,266]** |
| **pooled over the nine** | | 286,242 | 247,715 | **-13.5%** | the sessions ran on separate path sets, so there is no single interval |

Correct 108/108 in each arm. Five tasks cost less, two cost more, two show no detectable difference. Neither arm
ran a build or a test, so no saving here is a change of route; arm B made 144 index calls in its 108 runs. Arm B's
first call carried about 1,250 more tokens than arm A's, as before. On 0.1.5 the same tasks read -9.5% pooled;
log triage (+5% then) and locate and fix (-3% then) are the two that moved most.

### Bench B, short work in two public apps (hook live, compiler index)

| corpus | session | mean A | mean B | with SwiftSure against without | 95% interval of the difference |
| --- | --- | --- | --- | --- | --- |
| wikipedia-ios, 10 tasks | `idx046-wikipedia` | 192,841 | 195,110 | +1.2% | [-4,879, +10,139], no detectable difference |
| firefox-ios, 10 tasks | `idx046-firefox` | 186,173 | 192,453 | +3.4% | [-1,963, +14,003], no detectable difference |

Correct 120/120 in each arm on each corpus; no build or test in either arm.

| wikipedia-ios task | difference | 95% interval |
| --- | --- | --- |
| fix: donation reminder goal | -18.6% | [-8,132, -3,334] |
| UI text: settings toast | -6.2% | [-1,011, -911] |
| UI text: passage toast | -5.2% | [-2,085, +305], no detectable difference |
| callers: notification actions | -4.4% | [-951, -491] |
| chain | +3.3% | [-15, +1,264], no detectable difference |
| fix: seen articles | +7.5% | [-2,677, +8,540], no detectable difference |
| type: scheduler implementations | +9.3% | [-326, +3,355], no detectable difference |
| callers: seen article | +13.6% | [+1,674, +1,959] |
| definition lookup | +14.4% | [+1,677, +1,942] |
| type: log events | +14.6% | [+1,689, +2,738] |

| firefox-ios task | difference | 95% interval |
| --- | --- | --- |
| trace: no archived version | -16.7% | [-5,584, -1,948] |
| trace: suggestions | -7.2% | [-2,516, -512] |
| type: search access point | -4.4% | [-701, -581] |
| callers: theme override | +3.6% | [-8, +1,255], no detectable difference |
| fix: onboarding card | +4.3% | [-4,292, +6,198], no detectable difference |
| type: web-compat cases | +5.1% | [+617, +798] |
| chain | +6.2% | [+395, +2,641] |
| fix: debouncer | +15.4% | [+1,748, +4,042] |
| callers: grouped background | +17.8% | [+2,177, +2,472] |
| definition lookup | +20.8% | [+2,160, +3,461] |

A session of two or three turns still does not earn back the fixed start: the one-call lookups are the dearest
rows on both corpora, as they were on the 0.3.0 candidate (+6.1% and +7.0% pooled then, each interval above
zero).

### Bench C, builds and tests in swift-format (no compiler index)

Two sessions from one checkout. Arm A is the same in both; arm B is the default install in `idx046-format` and
`swift-sure install --run-only` in `idx046-format-runonly` (build and test hooks alone: no MCP server, rule,
primer or lookup hooks).

| task | default install against none | 95% interval | run-only against none | 95% interval |
| --- | --- | --- | --- | --- |
| fix a build error | -35.2% | [-15,318, -10,362] | -43.6% | [-22,636, -13,330] |
| report a suite's failures | +2.6% | [-1,728, +3,139], no detectable difference | -1.8% | [-1,443, +681], no detectable difference |
| locate and fix (raw identifier sort) | +16.6% | [+1,722, +5,307] | -3.4% | [-1,536, -82] |
| locate and fix (import order) | +18.1% | [+2,946, +5,520] | +10.2% | [+679, +4,184] |
| **pooled** | **-4.1%** | **[-8,292, -295]** | **-15.2%** | **[-24,088, -10,400]** |

Correct 48/48 in each arm of each session. The two arm Bs, paired by path (`bench.py compare --arm B`): the default
install cost more than run-only on the two locate-and-fix tasks (+3,049 [+1,039, +4,915] and +2,120 [+1,106,
+2,731] a run) and showed no detectable difference on the build fix (+377 [-2,889, +2,640]) or the report (+1,581
[-963, +4,389]).

The route, counted from each build's and test's result (did it come back as a `swift-sure run` answer):

| session | arm | through `swift-sure run` | raw |
| --- | --- | --- | --- |
| default | A | 0 | 60, every one piped through `tail` or `grep` |
| default | B | 61, typed as `swift-sure run` by the agent | 4 |
| run-only | A | 0 | 66, every one piped |
| run-only | B | 38, typed raw and rewritten by the hook | 25 |

So on build and test work the run side is what saves, and it saves more without the index's fixed start than
with it. With no primer, a run-only agent never types `swift-sure run`; the hook rewrote 38 of its 63 build and
test lines and let 25 through raw: 21 lines of several statements and 4 single tests piped through `grep`.

### What it cost

List price, warm-ups included: Bench A $10.19 ($2.77 and $7.42), Bench B $10.00 ($5.12 and $4.88), Bench C $6.32
($3.39 and $2.93); $26.51 in all, each bench under its stop.

### Limits

One model on one Claude Code version; tasks picked by SwiftSure's author; Bench A's corpus is private and cannot
be re-run by anyone else. Bench C's two sessions are compared through the same arm A, whose pooled mean differed
by 5% between them (104,602 and 109,948). Single-prompt sessions of two to a dozen turns: nothing here measures a
session as long as a working day's.

## Addendum: the session price split by part (28 Nov)

`bench.py calls --split` over both Bench A sessions, summed over the nine tasks, 12 runs per arm per task:

| part | no tool | default install | difference |
| --- | --- | --- | --- |
| start (the first context, with its re-reads) | 115,708 | 129,006 | +13,298 |
| everything after the start | 170,534 | 118,709 | -51,825 (-30.4%) |
| session price | 286,242 | 247,715 | -38,527 (-13.5%) |

Read from the run streams, the default install's first context is 1,253 tokens larger than the no-tool arm's in every
task of Bench A, Bench B and Bench C's default-install session (1,249 on one task), and the same size in Bench C's
run-mode session. The larger start figures above are that amount re-read on every later request. A bench run's first
context is about 8.2k tokens, so the start is 40% of the no-tool arm's price here and the percentages of session price
understate the effect on the work.

By tool, on the one-call tasks: `where --refs` cost 4,014 against the Grep it replaced at 3,402 (callers, private
app), `where` 1,959 against 1,944 (conformers); the savings came from `strings` (tracing UI text), `search` and
`digest` (a large type, the long chain) and `run` (log triage).
