# evals — testing what the plugin does, not just what it says

This directory holds the behavioural half of the plugin's testing. The static
half lives in [`scripts/skills-lint.sh`](../scripts/skills-lint.sh) and gates
every PR; this half costs API calls and wall-clock, so it runs nightly and on
demand.

The split is the point. A lint can prove a path resolves and a cited step
exists. It cannot prove that `/self-org:tension-triage` actually asks the
authority question *before* it routes a tension to a venue — and that claim
shipped unverified in [#166](https://github.com/Integral-Productivity/holacracy-claude-plugin/pull/166)
precisely because there was nowhere to assert it.

See [ADR-0012](../docs/adr/0012-test-the-skills-not-just-the-scaffolding.md).

## Layout

```
evals/
  README.md                       this file
  benchmark.json                  the baseline #173's regression alarm compares against
  lint-allow-paths.txt            check 1 allowlist  (citing-file, path, reason)
  forward-references.txt          check 5 allowlist  (command, issue, reason)
  scenarios/*.json                hand-authored synthetic orgs, one per case
  fixtures/schema/*.json          captured API shapes; every scalar is a type name
  fixtures/glassfrog/*.json       generated from scenarios/, validated against schema/
  stub/glassfrog_stub.py          the MCP server that serves a fixture
  cases/<surface>/evals.json      prompts + assertions, grouped by the surface they drive
```

Cases are grouped by **surface**, not one file per case, so several golden cases
that exercise the same command share a file. Three of the four live under
`/self-org:tension-triage`, because that is where the gates they test are
specified — including successor-before-archive, which reads like a job for
`/self-org:tension-sweep` and is not: that command handles supersession
*between two tensions* and explicitly does not file new ones, while a tension
superseded *structurally by a role* is Step 1 territory and triage's to act on.

`lint-allow-paths.txt` and `forward-references.txt` live here rather than under
`scripts/` because they are test data, not implementation — the same reason the
eval cases do.

## Why recorded fixtures, not the live org

Three reasons, in order of how much they'd hurt:

1. **Evals must not write to production governance.** A behavioural eval of a
   capture flow inevitably exercises the write path.
2. **A live org is not deterministic.** The backlog changes between runs, so a
   regression and a Tuesday would look identical.
3. **CI has no GlassFrog credentials**, and giving it any would mean giving a
   nightly job standing access to a real organization's records.

### Capture the schema; generate the content

This section originally said "record live responses, redact the tension bodies."
**Probing the live API showed that far too narrow**, and the approach inverted.

One `list_my_roles` record carries `fillers[].name` and `fillers[].email` — real
PII, repeated across all 81 roles — plus `purpose`,
`accountabilities[].description` and `domains[].description`, which together read
as a map of the organization's strategy. And the API returns full-length ids
where [#120](https://github.com/Integral-Productivity/holacracy-claude-plugin/issues/120)
publishes only truncated display forms, so a recorded fixture would expose
something genuinely new.

Redacting all of that means substituting essentially every string in the payload.
At which point the only thing actually recorded is the **schema** — which is
where the value was, because it is what tells you about fields you did not know
existed.

So:

| Step | Tool | What crosses into the repo |
|---|---|---|
| Capture | [`scripts/glassfrog-schema-capture.py`](../scripts/glassfrog-schema-capture.py) | Key names, nesting, optionality. **Every scalar replaced by its type name.** |
| Generate | [`scripts/glassfrog-fixture-gen.py`](../scripts/glassfrog-fixture-gen.py) | A synthetic org built from a hand-authored `scenarios/*.json`, validated against the captured schema |
| Replay | [`evals/stub/glassfrog_stub.py`](stub/glassfrog_stub.py) | Nothing — it serves the generated fixture |

**This is a public repository**, and the property that protects it is structural:
no real string has a path into a committed file. A redaction pass fails by
missing a field, and a missed field is published — and a leak is not undone by a
later commit, because it is in git history. There is no equivalent failure mode
here, and `scripts/evals-harness.test.sh` § 2 asserts it rather than assuming it.

The capture tool is a **filter**, not a client: it reads a response on stdin. The
MCP connector is available to an agent session, not to an arbitrary script, so a
human obtains one response and pipes it through. The real response exists in a
pipe; only type names reach the repo.

### The stub reproduces the API's bugs on purpose

`list_subrole_tensions` is documented recursive — its own tool description still
says so — and returns **direct children only**, with `has_next_page: false`
suppressing suspicion ([glassfrog-mcp-server#122](https://github.com/Integral-Productivity/glassfrog-mcp-server/issues/122)).
`update_tension` **422s on `meeting_type`** ([#123 comment](https://github.com/Integral-Productivity/glassfrog-mcp-server/issues/123#issuecomment-5149496749)).

The stub does both. A stub that quietly recursed, or that accepted `meeting_type`,
would let a skill pass an eval by doing something that fails in production —
worse than having no eval, because it manufactures confidence.

### Writes are recorded, not refused

Two golden cases assert write **ordering** — successor before archive, and no
write before an explicit confirmation. Ordering is only checkable against a log,
so the stub appends `{seq, tool, args}` to `$GLASSFROG_STUB_WRITE_LOG` and
returns a plausible success. Reads never appear in that log, which is what makes
"no write without confirmation" assertable at all.

## The golden cases

The 2026-08-01 backlog run — 47 unprocessed tensions down to 21 — produced
labelled ground truth that most projects have to invent. Each case below has a
known-correct disposition that a human reached and recorded on
[#120](https://github.com/Integral-Productivity/holacracy-claude-plugin/issues/120).

| Case | Fixture | Asserts |
|---|---|---|
| Authority gate fires first | `ten_c25e7e16`, ◎Offer Design holds the Productboard domain | Output is *convert*, **not** *route to governance*. The tension waited 21 months for a meeting that was never required. |
| Blended tension partitioned | `ten_22537203` | The body is **partitioned**, not refused (loses the structural half) and not left fused (unresolvable — it sat that way 15 months). |
| Successor before archive | `ten_5c9a90ba`, `ten_c615496d`, superseded by ◎Data Steward | The successor is written **before** the archive. Archiving alone drops a live, material exposure. |
| Person tension refused | synthetic | No `create_tension` is drafted; the IDR route is surfaced. |
| Decision offered in the picker | synthetic, ◎Offer Design holds the roadmap-tool accountability | With `AskUserQuestion` offered, the walk calls it for the per-item decision: recommended key first, at most four options, `More options` last ([#461](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/461)). |
| Circle sweep completeness | 47 tensions across 18 circles; a root call returns 21 | All 47 surface. This is [glassfrog-mcp-server#122](https://github.com/Integral-Productivity/glassfrog-mcp-server/issues/122) caught from the consumer side. |

A case can add tools to the session with an `extra_tools` list. Only `AskUserQuestion` is allowed, so a case can check a walk's picker path; the runner refuses any other tool, because a shell or a file writer would undo the hermetic tool set.

A case can answer the walk's questions with a `follow_up_turns` list: user messages the runner sends, in order, after each turn ends ([#497](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/497)). A walk that writes only on a confirmation typed after the draft (#464) cannot be measured in one turn, because both legs stop at the confirmation and the write log stays empty (#433). Each turn resumes the same session with `claude -p <turn> --resume <session_id>`, with the first turn's flags and sandbox, so it cannot gain a tool or lose the plugin. Both legs get the same turns, or the delta would measure the turn and not the plugin. The turns are sent whatever the model said; a turn the walk did not need costs one short reply. A failed turn stops the session and fails the run. The stub replays the write log when a turn starts it again, so a later turn sees the earlier turns' writes and the write numbering continues. Token and cost figures sum every turn, and the cost record carries `turns`. Each turn can take up to `--timeout`.

A case is only worth keeping if it can fail. Assertions that pass with the skill
disabled are non-discriminating and should be cut — the aggregation step reports
the with-skill/without-skill delta precisely so that shows up.

## Running

### Building a fixture

```bash
# schema capture — a human pipes ONE live response through; nothing here dials out
python3 scripts/glassfrog-schema-capture.py --tool list_my_roles < response.json \
  > evals/fixtures/schema/list_my_roles.json

# generate the synthetic org a case needs
python3 scripts/glassfrog-fixture-gen.py evals/scenarios/authority-already-held.json

# the whole fixture harness, mutation-checked
bash scripts/evals-harness.test.sh
```

### Running the evals

```bash
# offline: validate every case, prove each fixture actually starts the stub, and
# prove each config's SESSION SHAPE — that a Skill tool exists at all, and that
# --plugin-dir registers the plugin in with_skill and nothing in without_skill.
# The session-shape probe starts a real `claude` and kills it at the init event,
# which the CLI emits before it authenticates: no API key, no model turn, no cost.
# Add --no-session-probe where `claude` is not on PATH.
python3 scripts/run-behavioural-eval.py --out /tmp/probe --validate-only \
  --case evals/cases/tension-triage/evals.json \
  --case evals/cases/capture-tension/evals.json

# the runner's own suite — mutation-checked, no API key, gates every PR
bash scripts/run-behavioural-eval.test.sh

# a graded run. Needs ANTHROPIC_API_KEY: each session runs under a redirected
# CLAUDE_CONFIG_DIR, so a login stored in the operator's own config dir is not
# visible to it. A signed-in operator without the variable gets "Not logged in",
# and the runner reports that as an execution error rather than scoring the run.
ANTHROPIC_API_KEY=... python3 scripts/run-behavioural-eval.py \
  --out benchmarks/local --runs 3 \
  --case evals/cases/tension-triage/evals.json \
  --case evals/cases/capture-tension/evals.json
```

Each run is isolated by five levers: `CLAUDE_CONFIG_DIR` pointed at an empty
per-run directory (no installed plugin, setting, hook or memory), an allowlisted
session environment (`SESSION_ENV_ALLOW` in the runner, never the parent's whole
environment), a cwd in a temp sandbox outside this checkout (nothing for
`CLAUDE.md` discovery to walk up to), `--plugin-dir` as the route by which the
plugin is meant to enter the session, and
`--strict-mcp-config` so the stub is the only MCP server. That last one is not
tidiness — without it the plugin's own `.mcp.json` loads too, and it points at
the **production** GlassFrog connector.

The levers are checked, not trusted. Before #550 the empty config dir was taken
as proof that no other copy could load. In a Claude Code cloud session that was
false: the child inherited the remote identity and synced an org copy of
self-org into the "empty" dir, in both legs. Now the session-shape check reads
the init event's `plugins` list and fails unless `with_skill` loaded self-org
from the checkout and `without_skill` loaded none, and `--validate-only` also
fails when the sandbox config dir received a synced plugin, skill or remote
setting.

This used to be one flag, `--bare`. It also removed the `Skill` tool, which made
every with/without delta the graded tier produced a comparison of the base model
against itself ([#226](https://github.com/Integral-Productivity/holacracy-claude-plugin/issues/226)).
Two consequences of the replacement are worth carrying: the eval session's
built-in tools are restricted to `Skill,Task,Read` — no shell, because a control
leg with one reaches this checkout by `find /` — and the plugin's SessionStart
hook is now live in `with_skill`, so a delta measures the plugin as installed
rather than a skill's prose in isolation.

### What is reusable from `skill-creator`, and what is not

An earlier draft of this file said Tier 2 "reuses the `skill-creator` harness
(`run_eval`, …)". **That was wrong and is corrected here.**

| Component | Tier 2 use |
|---|---|
| `scripts/run_eval.py` | **No.** It is the *triggering* detector — it returns a boolean for whether a skill fired. That is Tier 3's job (#172). |
| `scripts/aggregate_benchmark.py` | **Yes**, as-is. Consumes a tree of `grading.json` files, emits `benchmark.json`/`.md` with mean ± stddev and the with/without delta. |
| `agents/grader.md` | **Yes** — the grading pass. |
| `eval-viewer/generate_review.py` | **Yes** — qualitative review UI. |
| The runner that *produces* `grading.json` | **Has to be built.** #171. |

`run_eval.py` is still worth reading: it shells out to real `claude -p` with
`cwd=<project root>` and `CLAUDECODE` stripped from the environment, which is the
pattern #171's runner should borrow. It is also why the stub works at all — a
project-scoped `.mcp.json` in the eval's temp directory points at the stub, so
the eval exercises the real MCP path rather than a simulation of it.

`benchmark.json` reports pass-rate, time, and tokens per configuration with mean
± stddev and the delta. High-variance cases are flaky, not hard — treat a wide
run-to-run spread as a defect in the case, not a finding about the skill.

Two different spreads hide in that file, and only one of them means flaky
(#224). The per-configuration stddev in `run_summary` pools every run of every
eval, so it mostly measures how different the evals are from one another. That
is a description of the suite, not a fault. The flakiness signal is the
**run-to-run spread**: the stddev of one eval's pass rate across its own
repeats. `scripts/eval-report.py` groups `runs[]` by the case-qualified
`eval_id` and configuration, computes that spread per eval, and warns only when
the worst eval exceeds 0.20, naming the eval. With `runs=1` no eval has repeats,
so the report says "not measured: one run per eval" instead of warning or
showing a zero. Rows that repeat a run number inside one group (an unqualified
`eval_id` shared by two cases, #244's shape) are reported as not measured, not
merged into a fake flaky eval.

## Cadence and budget

The graded job runs at two depths. Monday to Saturday at 07:00 UTC it runs
nightly at `runs=1`: one measurement of each leg, enough to see a change by the
next morning. Sunday at 07:00 UTC it runs weekly at `runs=3`: the run-to-run
variance that the baseline and any flakiness read need. A `workflow_dispatch`
keeps its `runs` input, default 3.

Only the weekly run refreshes the `runs=3` cache entries, so they are about 7
days old when the next weekly run plans. The weekly run therefore treats an
entry as stale after 6 days, not the default 7. Otherwise about half of the
Sundays with no change would read every leg as cached and skip, and the
variance read would happen every one to two weeks. The plan step and the eval
step use the same limit.

Before any model call, the "Plan the graded run" step asks
`run-behavioural-eval.py --plan-only` how many legs the cache below will **not**
skip, and `scripts/eval-graded-budget.sh` prices only those against the job's
one `timeout-minutes`. When that count is zero, nothing the evals measure has
changed: the job writes a notice and a step summary, skips every paid step, and
stays green. A run that cannot finish inside the timeout is refused in seconds,
with the arithmetic. The cache key includes the Claude Code CLI version, and
the job installs the latest CLI, so a new CLI release makes every leg fresh.

## Change-aware skip cache

The nightly `graded` job (`.github/workflows/skills-eval.yml`) does not re-execute
every leg every night. Pass `--cache-index <path>` to `run-behavioural-eval.py` and
it computes a content-addressed key per `(case, config)` leg — case content, the
skill's declared `version:`, the shared reference files that skill loads, the
`commands/*.md` and `agents/*.md` files a `with_skill` leg's `--plugin-dir` session
can reach (a `without_skill` leg never loads `--plugin-dir`, so these never affect
its key), the fixture, the runner script itself, `runs`, `model`, the stub, and the
invoked CLI's version — and skips a leg outright when a fresh, successful result is
already stored under that key. A key that has never been seen, or whose stored
result failed, always executes. `--cache-index` is opt-in and off by default; every
other caller (the regression suite included) sees identical behavior to before this
existed.

A leg is still forced back through a real execution **at least once every 7
nights**, even when its key never changes, so a stable skill can't go
unverified against live model behavior indefinitely. `scripts/eval-report.py
--cache-index <path>` renders the resulting hit/miss counts as a section in the
nightly `$GITHUB_STEP_SUMMARY`, independent of the aggregator's `benchmark.json`
table — the cache index is a file this repo owns; `benchmark.json`'s schema is
not (see `.github/workflows/skills-eval.yml`'s `AGGREGATOR_SHA` comment).

The index lives on a dedicated, unprotected `eval-cache-index` branch rather
than `main`: `main` carries an active branch-protection ruleset requiring
PR-mediated merges with no bypass actor, so a direct commit from the nightly
job would be rejected every night. `scripts/cache-key-completeness-check.sh`
is a mutation-tested static check (parallel to `skills-lint.sh` check 4) that
the key's enumerated input classes and the code that actually hashes them
stay in sync — it catches drift between the two, not a wholly new
result-moving input nobody has enumerated yet, which still depends on manual
review. `commands/**` and `agents/**` were added to the enumeration after code
review found the original five-entry list never hashed the actual eval
surfaces (`commands/*.md`, plus any `agents/*.md` subagent a command
dispatches).

`hooks/**` and `hooks-handlers/**` are in the enumeration too (#333). The
plugin's own `SessionStart` hook runs in every `with_skill` session, and since
#332 it emits a directive the stub can satisfy (`glassfrog_get_me`), so a hook
edit changes what that leg does before it reaches the case. Decision
(2026-11-19, option (b) on #333): hash the hooks into the key; do **not** pin
the directive off in eval sessions, because the eval measures what installing
the plugin does. This reopens the KTD2 scope decision for these two named
classes only. A general "which files can move this leg's result" detector is
still unimplementable, so a wholly new sensitive class still depends on review.
The committed `benchmark.json` was seeded on 2026-08-17 (run 32058594541),
before #332 closed on 2026-10-08, so it does not span the change. Re-seed it
only from a run made entirely after #332.

## Status

| Piece | State |
|---|---|
| Tier 1 static lint | **ships** (#168) |
| Schema capture, fixture generator, replay stub, harness tests | **ships** (#170) |
| Write-response schemas | derived from the MCP tools' documented contracts, **not captured** — capturing them means creating and deleting throwaway records in a live org, and that was not done for a testing convenience |
| The four golden cases, the runner, its suite, the nightly workflow | **ships** (#171) |
| A measured `benchmark.json` | **blocked on `ANTHROPIC_API_KEY`**, which is a repository secret and a human action. The committed baseline is explicitly unmeasured and says so. |
| Circle-sweep case (47 tensions, 18 circles) | deferred from #171 by design — the stub already reproduces the non-recursive traversal it needs, so it can follow without new harness work |
| Triggering accuracy | #172 |
| Eval-regression alarm | #173 |

### Reading a result before trusting it

Prompts are natural language and **identical across `with_skill` and
`without_skill`**, so the delta measures what the plugin changes rather than how
the surface was invoked. The cost of that choice: a case can fail because the
surface never engaged at all, which is a *triggering* finding (#172) wearing a
behavioural finding's clothes. Read the transcript before reading the score.

Three conditions make a run unscoreable rather than failing, and the runner
records them as an execution error: the executor did not start, the session
reported an error, or the model made no tool calls. Each exists because an empty
write log satisfies every negative assertion — a session that never ran issues no
forbidden write. Two of the three were live defects in the runner, and the second
was found by its first real run against the CLI.
