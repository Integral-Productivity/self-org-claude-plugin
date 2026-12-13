# CLAUDE.md

This file provides guidance to Claude Code when working with this repository.

## What this repo is

A public (MIT, public-repo) Claude Code plugin, named `self-org`, for engaging with [Holacracy](https://www.holacracy.org/) from inside Claude. It ships through two channels, both tracking `stable`: the private `integral-productivity-labs` marketplace (canonical, for Integral Productivity) and this repo's own one-plugin catalog, `.claude-plugin/marketplace.json` (for everyone else). The core `Integral-Productivity/marketplace` does not list it, by design. See [ADR-0016](docs/adr/0016-labs-is-the-canonical-channel-and-this-repo-self-hosts-the-public-one.md). The plugin bundles seven skills (four Core Role co-pilots, a governance-aware operating frame, a checklist & metric portfolio audit, and a read-only async Tactical briefing) and wires up the GlassFrog MCP as a connector.

## Layout

```
self-org-claude-plugin/
├── .claude-plugin/plugin.json     manifest
├── .claude-plugin/marketplace.json  self-hosted public catalog (ADR-0016)
├── .mcp.json                      GlassFrog MCP connector (HTTP + OAuth)
├── LICENSE                        MIT
├── README.md                      install + GlassFrog setup
├── CLAUDE.md                      this file
└── skills/
    ├── self-org-facilitator/
    ├── self-org-secretary/
    ├── self-org-lead-link/
    ├── self-org-rep-link/
    ├── self-org-ai-governance/
    ├── checklist-metric-audit/
    ├── async-tactical/
    └── shared/
        └── authority-boundaries.md
```

## The plugin's name

The plugin was named `holacracy` until 1.0. It is `self-org` now, because
HolacracyOne's trademark terms bar the mark from a derivative work's name, and
two reference files adapt Constitution text ([ADR-0020](docs/adr/0020-the-plugin-name-carries-no-trademark.md)).
Write "Holacracy" freely when it describes the method; never use it in a name
the plugin ships. `skills-lint.sh` check 12 fails a `/holacracy:` command, a
`holacracy-<x>` skill or agent name, the old MCP prefix, or a `holacracy@`
install line in any shipped surface; a branch cut before the rename will meet
it on its first CI run. Two things kept the old name on purpose: the
`HOLACRACY_*` environment variables and the `~/.claude/holacracy/` ledger path
are local configuration that working setups already reference, and the
SessionStart hook still accepts routine titles under `holacracy/`.

## Command names

Commands are named by act type ([ADR-0028](docs/adr/0028-commands-are-named-by-act-type.md)). An authority act on one work item is `<verb>-<item>`, with the verb from #159 (`sense-tension`, `commit-project`). A backlog walk is `<item>-<walk>` (`tension-triage`, `project-sweep`). Session and reference commands keep fixed names (`context`, `governance`). The words live in `evals/command-names.txt`, and `skills-lint.sh` check 18 fails a name that fits no shape. The six names renamed under ADR-0028 survive as deprecated alias commands until 2.0.0.

## Shared reference

`skills/shared/authority-boundaries.md` is loaded by the four role skills via the relative path `../shared/authority-boundaries.md`. If a role skill's `references/` file needs to load it, the path is `../../shared/authority-boundaries.md`. **This rule is now enforced** — `scripts/skills-lint.sh` check 1 resolves every backticked path from the file that cites it. It had been stated here for months and three files violated it anyway, with nine broken load paths sitting on `main` until the check found them.

`skills/shared/triage-gates.md` holds the five gates every tension passes through, loaded by the `tension-capture` subagent, `/self-org:sense-tension`, `/self-org:tension-triage`, `/self-org:tension-sweep`, the `self-org-ai-governance` skill, and the Rep Link's `references/tension-triage-guide.md` (which extends it and keeps its own filename). Callers cite gates by number, so renumbering the file means editing every caller — it was renamed from `tension-triage.md` and gained a new Step 1 in one pass ([ADR-0011](docs/adr/0011-separate-tension-readiness-from-tension-disposition.md)), which shifted all four original steps. **You no longer have to remember this**: `skills-lint.sh` check 2 asserts every `` `X.md` Step N `` citation names a heading that exists in `X.md`.

The plugin separates **tension readiness** (`/self-org:tension-triage` — is this well-formed, non-duplicate, still real?) from **tension disposition** (`/self-org:process-tension` — what output does it become?). Do not let a readiness surface start producing outputs; that conflation is what ADR-0011 exists to undo. `/self-org:process-tension` and the authority-class write commands are not built yet — see [#120](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/120) and its child issues.

`skills/shared/project-well-formedness.md` (the project-quality rubric) and `skills/shared/project-review-critics.md` (the five critic lenses + finding schema) are loaded by the `/self-org:project-review` command and the `project-critic` subagent. The rubric is also loaded (Family A only) by the `/self-org:commit-project` command and the `project-capture` subagent, and by `/self-org:project-sweep` (which emits the rubric's reserved `stale`/`empty`/`blocked`/`ready-to-close` states — the sweep owns the detection logic that produces them). The rubric is the single source of truth for "well-formed enough"; keep it and the critic spec in sync.

`skills/shared/tension-well-formedness.md` (the tension-body rubric, checks T1–T7) is the twin of the project rubric for tensions. It is loaded by `skills/shared/tension-capture-flow.md` (a soft check inside Step 4), the `tension-capture` subagent, `/self-org:tension-triage` (the standard for `[e] edit body`), and `scripts/tension-lint.py` (the Jev lint, [ADR-0024](docs/adr/0024-tensions-are-checked-for-well-formedness-by-one-rubric.md)). It judges the body only; whether a tension belongs in governance stays with `triage-gates.md`.

`skills/shared/triage-states.md` is the closed list of project triage states (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`), written onto a project as a GlassFrog tag by `/self-org:project-triage` (#393). It lives here, not in `glassfrog-config`, whose vocabulary covers role tags only ([ADR-0019](docs/adr/0019-the-triage-state-vocabulary-lives-in-the-plugin.md)). A state is a route; the rubric's `needs-outcome`-style verdicts are findings and are never written. `skills-lint.sh` check 11 keeps the two lists disjoint and fails any `needs-*` or `ready-for-*` name found in neither.

`skills/shared/project-triage-gates.md` holds the four project reality gates (outcome reached, duplicate, superseded, owner role gone), the routing order, the timestamped note line, and the movement rule that decides when a `needs-info` project is shown again. It is loaded by `/self-org:project-triage` and is the project twin of `triage-gates.md`, kept separate because callers cite steps by number.

`skills/shared/decision-keys.md` is the one vocabulary for per-item menu keys: every walk command and both capture flows cite it next to their menus. A key has one meaning everywhere; a new action gets a new key, never an existing one. `skills-lint.sh` check 15 fails a menu key or label the table does not hold. It exists because `[a]` meant *archive* in three walks and *apply* in `/self-org:project-review` (#460). Its Step 3 is the picker path: a walk shows each per-item decision in the host's question tool (recommended key, two likeliest others, `More options`), and the letter menu is the fallback. Check 16 fails a walk command that shows a menu and does not cite Step 3 (#461).

`skills/shared/paged-list-reads.md` is the one procedure for reading a GlassFrog list in full. Every list tool returns one page, 50 items by default, with a `pagination.has_next_page` / `next_cursor` envelope, on the live API and in the eval stub. A read pages until `has_next_page` is `false`, and concludes that something is absent (no evidence, no next action, no tension) only from every page. `skills-lint.sh` check 21 fails a command, skill or subagent whose body names a work-list tool and never cites the file (#569). The close-project eval scenario puts its evidence action and its open action beyond the first stub page, so a close flow that does not page fails the nightly case.

`skills/shared/project-capture-flow.md` (the draft-and-confirm P-flow for filing a well-formed project at intake) is loaded by the `/self-org:commit-project` command and the `project-capture` subagent. It is the create-flow twin of `skills/shared/tension-capture-flow.md`; keep the two flows' constitutional-safeguard and confirmation-block conventions aligned.

`skills/shared/project-close-flow.md` (the sign-out, close, after-action review, and learning router for one finished project) is loaded by the `/self-org:close-project` command. It is the Close stage of the project row in `docs/surface-map.md`. Carry-overs are written before `status: completed`, so a failed carry-over never leaves a closed project with a lost clause. It closes as `completed` only; archive stays with `/self-org:project-triage` (ADR-0019).

`skills/shared/memory-walk-flow.md` (the memory walk: read a role's raw learnings since the last walk, then promote, keep or retire per item, and write the curated note and a dated change log after one confirmation) is loaded by the `/self-org:memory-review` command. Recall of the curated note at session start lives in `skills/shared/actor-and-role-resolution.md` Step 4a, not here, so that every grounded session reads it and only the walk writes it. The walk never deletes a note, re-reads the curated note before it writes, and stops if it changed.

`skills/checklist-metric-audit/` audits a circle's checklist items and metrics against its purpose, accountabilities, and domains, then remediates directly through the GlassFrog MCP. It leans on the constitutional distinction that checklist items and metrics are **operational, not governance** (Art. 3.2), so — unlike governance edits — it applies changes without a proposal. Its companion command is `/self-org:portfolio-audit`. When an audit finding actually needs a new accountability or domain, it dispatches the `tension-capture` subagent rather than papering over the gap.

**Commands that write to GlassFrog are user-only.** A scheduled run therefore cannot start `/self-org:tactical`; it starts the read-only `async-tactical` skill instead, which drafts a briefing and never writes ([#504](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/504)). Each carries `disable-model-invocation: true`, so only the user's `/name` starts it; the model never does ([#464](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/464)). The per-item confirmation stays the first guard; this is the second. Two walks are exempt on purpose, `tension-triage` and `project-triage`, because the behavioural evals start them from plain language. A hand-off into a user-only command therefore names the command for the user to type, or dispatches the matching subagent (`tension-capture`, `project-capture`); it never starts the command. `skills-lint.sh` check 17 fails a command that names a GlassFrog write tool and lacks the flag.

## GlassFrog MCP

Wired in via `.mcp.json` at the repo root under the key `glassfrog-extended`, which puts every tool at `mcp__plugin_self-org_glassfrog-extended__*`. The key must match `MCP_SERVER_NAME` in `scripts/run-behavioural-eval.py`, and `run-behavioural-eval.test.sh` fails if the two drift apart. Server is **GlassFrog Extended**, `https://ipllc-glassfrog-mcp-server.vercel.app/mcp`, hosted on Vercel by Integral Productivity LLC, OAuth-protected so each user brings their own GlassFrog API key. If that URL ever moves (e.g., to a canonical `mcp.glassfrog.*` once an official server lands), update `.mcp.json` and land it as a `feat:` commit — release-please computes the version bump. Do not hand-edit the version; see § Versioning.

## Design checklist

When you add or change a command, skill, or subagent, check it against [`docs/plugin-design-checklist.md`](docs/plugin-design-checklist.md). Each item names its source and what enforces it; items marked **lint** are already checks in `skills-lint.sh`.

Two guards keep this from drifting. The `Design checklist` workflow fails a pull request that changes `commands/`, `skills/`, or `agents/` unless its body has the ticked box `- [x] Checked against docs/plugin-design-checklist.md` (the PR template carries it). The box is a claim the reviewer can see, not proof of a reading. `skills-lint.sh` check 19 fails when the checklist names a lint check that the script does not have, so its **lint** claims cannot outlive the checks behind them. A git hook was not added: a hook cannot verify a reading either, and the lint already runs in CI.

## Editing skills

The skills here are the canonical source of truth. The original five were extracted from the [Integral-Productivity/skills](https://github.com/Integral-Productivity/skills) monorepo; newer skills such as `checklist-metric-audit` originate here. Updates land here first.

## Testing the skills

**The markdown is the product. Test it like code.** Run before you push:

```bash
bash scripts/skills-lint.sh              # static integrity, ~1s, offline
bash scripts/skills-lint.test.sh         # the lint's own mutation-checked suite
```

`skills-lint.sh` checks every shipped markdown file for: path resolution,
`Step N` citation integrity, frontmatter contract, skill-version bumped when
content changed, referenced-command existence, orphaned shared references,
role-roster delegation, descriptions inside Claude's upload limits (500
characters for `plugin.json`, 1024 for a skill), GlassFrog tool names that
exist on the server, GlassFrog tool grants generated from the inventory,
triage-state names that are in the closed list, a work-item surface map with
no empty lifecycle cell, no pre-1.0 plugin name in a shipped surface, and
Constitution citations that name a real v5.0 section and the right one for the
topic (check 14, against `evals/constitution-v5.0-sections.txt`, pinned to
HolacracyOne commit cc93b0b by [ADR-0026](docs/adr/0026-constitutional-guidance-cites-the-adopted-text-by-version-and-section.md))), and menu keys that keep one meaning in every walk (check 15, against
`skills/shared/decision-keys.md`, [#460](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/460)), and a walk that shows a letter menu cites the picker path in that file's Step 3 (check 16, [#461](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/461)), a GlassFrog-writing command that is user-only (check 17, [#464](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/464)), a command name that fits its act type (check 18, against `evals/command-names.txt`, [ADR-0028](docs/adr/0028-commands-are-named-by-act-type.md)), a design checklist whose **lint** items name checks that exist (check 19, [#465](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/465)), a STRATEGY.md that links no superseded ADR (check 20, [ADR-0030](docs/adr/0030-a-file-record-is-a-second-backend.md): when a decision a strategy line rests on is replaced, the line must change with it), and a GlassFrog work-list read that cites the paging procedure in `skills/shared/paged-list-reads.md` (check 21, [#569](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/569): every list tool returns one page, and a read that takes the first page as the whole list loses records without a word). The upload-limit check exists because a rejected upload is silent: the org's claude.ai copy, which Cowork and scheduled
cloud sessions load, keeps the last version it accepted and every later release
misses those sessions ([#368](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/368)).
`claude plugin validate` does not check these limits.

The surface-map check (check 13) holds `docs/surface-map.md` to the closed lists
in `CONCEPTS.md` § Work-item lifecycle: every work-item type has a row, every
lifecycle stage has a column, and every cell names a built command (bare name,
no plugin prefix) or a tracking issue. In CI, an issue-only cell also fails when
its issue is closed or idle for 90 days. A PR that adds a type or a stage edits
the glossary and the map together. See
[ADR-0021](docs/adr/0021-every-work-item-lifecycle-stage-has-a-command-or-a-tracked-gap.md).

The two GlassFrog checks read `evals/glassfrog-tools.tsv`, a snapshot of GlassFrog
Extended's tools with read/write taken from each tool's `readOnlyHint`. When the
server adds, removes, or renames a tool, regenerate it and the coach's tool
lines, in this order:

```bash
python3 scripts/glassfrog-tool-inventory.py capture ../glassfrog-mcp-server > evals/glassfrog-tools.tsv
python3 scripts/glassfrog-tool-inventory.py coach-frontmatter   # paste over agents/self-org-coach.md's tools:/disallowedTools:
```

The coach lists every read tool once per server prefix in
`evals/glassfrog-server-prefixes.txt`, because Claude Code matches subagent tool
entries literally: `mcp__*__glassfrog_get_*` matches nothing (#338). Under a
prefix not in that file the coach gets no GlassFrog tools, which fails closed.
Cite tools in prose by the bare `glassfrog_*` name, never with a server prefix. CI runs both on every PR
via `scripts-test.yml`, plus
`--base origin/<base>` so the version-bump check has something to diff against.

CI also runs `shellcheck` over `scripts/*.sh`, and **it is pinned** — version and
digest both, with `--severity` stated rather than defaulted. Before #209 the
runner image chose the version and the operator's Homebrew chose a different one,
so PR #207 passed locally and failed in CI on the same command. Check your local
version against the pin in `scripts-test.yml` before trusting a green local run:

```bash
shellcheck --version   # must match SHELLCHECK_VERSION in scripts-test.yml
```

Two escape hatches, both under `evals/` and both requiring a written reason:

- `lint-allow-paths.txt` — a path that intentionally does not resolve from the
  file citing it, keyed on the **pair** so allowlisting CLAUDE.md's description
  of a convention does not also excuse a real bug elsewhere.
- `forward-references.txt` — a slash command named in prose before it exists.
  **Every entry needs an open issue.** When the issue closes, the lint goes red,
  so a forward reference cannot quietly become a stale one.

Behavioural evaluation — does the skill actually *do* what it says — is a
separate tier that costs API calls and runs nightly, not per-PR. See
[`evals/README.md`](evals/README.md) and
[ADR-0012](docs/adr/0012-test-the-skills-not-just-the-scaffolding.md).

```bash
bash scripts/evals-harness.test.sh          # fixture harness, mutation-checked
bash scripts/run-behavioural-eval.test.sh   # the nightly runner's suite, offline
bash scripts/eval-report.test.sh            # the step-summary renderer's suite
bash scripts/eval-cost.test.sh              # the cost ledger's arithmetic
```

`eval-cost.test.sh` runs offline against a committed fixture of the aggregator's
output shape, and against the **real** pinned aggregator when `AGGREGATOR` is
set — which CI does, via `scripts/fetch-pinned-aggregator.sh`. CI also sets
`REQUIRE_AGGREGATOR=1`, which turns "use the real one when available" from a
branch into an assertion: a fetch that silently produced nothing would otherwise
leave the gate checking the correction against its own fixture and still
reporting green.

**A mutation harness that cannot fail is worse than no mutation harness.** Both
`eval-cost.test.sh` and `eval-report.test.sh` build their mutants through a
helper whose exit status is checked, and each suite self-tests that helper
against a deliberately absent target. The first version did neither: the
builder's `assert` fired into a stream nothing read, the mutant was never
written, and the case then ran a nonexistent file — which fails, which is
exactly what "the mutant behaves differently" asserts. Measured, with three
targets moved and semantics untouched: `27 cases passed`, exit 0, five of six
mutation cases vacuous. If you add a mutation case, the target string is a
coupling to real code, and drift in it must be loud.

**Both of those run on every PR; the graded tier they guard does not.**
`.github/workflows/skills-eval.yml` runs `scripts/run-behavioural-eval.py`
nightly and on `workflow_dispatch`, against `ANTHROPIC_API_KEY`. That asymmetry
is deliberate and it is also the risk: an instrument that executes once a day
against a secret no laptop holds is [#122](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/122)'s
shape exactly. So the suite substitutes a fake model that replays a scripted plan
through the *real* stub over the *real* generated MCP config, and everything but
the model is exercised offline, per PR.

Three things about the runner are worth knowing before you change it:

- **A run that did not really happen must fail every assertion, not pass the
  negative ones.** An empty write log contains no forbidden write, so
  `no_write_of` passes on a session that never ran. Five conditions are treated
  as execution failures for exactly this reason: the executor did not start, the
  result event carried `is_error`, the session had the wrong *shape*, a control
  leg reached the checkout on disk, or the model made no tool calls at all. Four
  of the five were live defects, not hypotheticals.
- **The session's shape is checked, not assumed.** Read off the `system/init`
  event: the session must offer a `Skill` tool, `with_skill` must have at least
  one `self-org:` command registered, and the control must have none. Before
  [#226](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/226)
  the harness could not tell "the plugin did not load" from "the plugin loaded
  and changed nothing" — both produce a healthy transcript and a scoreable
  grading — and four graded runs reported deltas between two configurations that
  were both the base model.
- **`--bare` is gone, and must not come back.** It bought hermeticity in one flag
  and clamped the built-in tool set to `Bash, Edit, Read`. There is no `Skill`
  tool in that set, so no skill could be invoked in either leg, whatever
  `--plugin-dir` loaded; `--tools default` does not undo it. Hermeticity now comes
  from `CLAUDE_CONFIG_DIR` pointed at an empty per-run directory, an allowlisted
  session environment (`SESSION_ENV_ALLOW`), a cwd outside this checkout, and a
  withheld `Bash`/`Glob`/`Grep`/`Write`. The empty config dir alone was not
  enough: in a Claude Code cloud session the child inherited the remote identity
  and synced an org copy of self-org into it, in both legs
  ([#550](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/550)). One consequence is
  deliberate: the plugin's own SessionStart hook is now live in `with_skill`, so
  read a delta as *what installing this plugin does*, not *what a skill's prose
  does*.
- **`--plugin-dir` and `--strict-mcp-config` are load-bearing, not tidying.**
  `--plugin-dir` is the route by which the plugin is meant to enter the session.
  That is checked, not asserted: the session-shape check reads where each leg's
  `self-org` was loaded from (the checkout in `with_skill`, none in
  `without_skill`), and `--validate-only` also fails when the sandbox config dir
  received a synced plugin, skill or remote setting (#550).
  `--strict-mcp-config` is what stops the plugin's own `.mcp.json` — which points
  at the **production** GlassFrog connector — from loading alongside the stub.
- **The cheapest tier is a session that never authenticates.** The CLI emits its
  `system/init` event *before* it checks credentials, so `--validate-only` starts
  a real session per config, reads the tool list and the registered commands, and
  kills it. No API key, no model turn, no cost. Every fact needed to spot #226 was
  available this way from the first day; it took four paid runs and an artifact
  download instead. Run it before you touch the runner:

  ```bash
  python3 scripts/run-behavioural-eval.py --out /tmp/probe --validate-only \
    --case evals/cases/tension-triage/evals.json
  ```
- **Ordering claims are checked in Python, not judged.** "Successor before
  archive" and "no write without confirmation" are read off the stub's write log.
  Deterministic, free, and the cheapest available reduction in the variance that
  `evals/README.md` says makes a nightly job ignorable.

Every assertion must declare `discriminating`, and a non-discriminating one must
carry `why_kept`. The runner refuses a case file that omits either. An assertion
that passes with the skill disabled measures nothing, and the only defensible
exception is a constitutional floor that must hold in every configuration.

`evals/benchmark.json` is the baseline [#173](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/173)'s
regression alarm compares against. **It is measured** (`"measured": true`): it was
seeded on 2026-08-17 from `workflow_dispatch` run
[32058594541](https://github.com/Integral-Productivity/self-org-claude-plugin/actions/runs/32058594541)
(runs=3, executor `claude-sonnet-5`), and its `_note` records how. An earlier
graded run, [31229964963](https://github.com/Integral-Productivity/self-org-claude-plugin/actions/runs/31229964963),
ran its two arms on two different models and so measured the models; it is not
the baseline. [#350](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/350)
re-seeds the file after the two-server eval legs land. Re-seed it only from a
real `workflow_dispatch` run, never by hand: a baseline nobody measured is the
same report-health-from-absent-evidence failure the grounding readout section
below spends a page on.

**A baseline is only comparable against runs of the same model, and only against
runs of a harness that loads the plugin.** The first condition is recorded in the
file (`metadata.executor_model`); the second is not, and is what
[#226](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/226)
turned from a theoretical caveat into a rule — every number produced before
[#227](https://github.com/Integral-Productivity/self-org-claude-plugin/pull/227)
merged compared the base model against itself. Re-seed after any change to how
the session is constructed, and read the `--validate-only` session-shape
preflight before trusting a run at all.

**No live-org detail anywhere in the tree, not only in fixtures.** This repo is
public. Examples of roles, tensions, domains, and ids in skills and docs are
synthetic; live-org evidence goes in a private repo and is cited here only by
its lesson. `scripts/leak-denylist-scan.py` (run by `evals-harness.test.sh`)
fails on any tracked file carrying a value whose SHA-256 is in
`evals/leak-denylist.sha256`. Add values to that list as digests only, never as
plain text: the guard that named live ids to forbid them is how they were
published. See [ADR-0017](docs/adr/0017-live-org-evidence-stays-out-of-this-public-repo.md).

**`.claude/settings.json` names private marketplaces.** It enables Integral
Productivity's internal and labs plugins for the maintainers' sessions. An
outside contributor's Claude Code cannot fetch them; that is expected and does
not affect the plugin or its tests.

**Fixtures never contain real GlassFrog data, and that is structural rather than
procedural.** `scripts/glassfrog-schema-capture.py` reduces a live response to
type names; `scripts/glassfrog-fixture-gen.py` builds a synthetic org from a
hand-authored `evals/scenarios/*.json` and validates it against that schema.
Never commit a recorded response — the live API returns filler names and email
addresses on every role record, this repo is public, and a leak is not undone by
a later commit. § 2 of the harness suite is the guard that asserts it.

`evals/stub/glassfrog_stub.py` **reproduces the live API's defects on purpose**:
`list_subrole_tensions` returns direct children only, and `update_tension` 422s
on `meeting_type`. Do not "fix" either — a stub that smoothed them over would let
a skill pass an eval by doing something that fails in production.

**Do not add a check without adding its mutation case.** `skills-lint.test.sh`
asserts, for every check, both that a seeded defect fails the lint *and* that it
passes with that check skipped. The second half is what proves the check is
load-bearing rather than incidentally covered by another.

## Versioning

**release-please is the sole writer of the plugin version. Never hand-edit it.**

Three files carry the plugin version, and `release-please-config.json` (`release-type: simple`) owns all three end to end:

| File | Role |
| --- | --- |
| `.release-please-manifest.json` | the released-version baseline release-please reads |
| `version.txt` | required by `release-type: simple` |
| `.claude-plugin/plugin.json` `$.version` | the user-visible version, rewritten as an `extra-files` target |

Do not edit any of them — not in a feature PR, not "to keep them in sync," not because a version looks stale. They are written only by the `chore(main): release X.Y.Z` PR that `release-please.yml` opens. Five feature PRs hand-bumped `plugin.json` to 0.10.0 while the manifest sat at 0.6.0, and the next release would have *downgraded* the visible version to 0.7.0 (issue #100). `.github/workflows/version-authority.yml` now fails any PR that tries.

**What you do instead: write a Conventional Commit.** The type drives the bump — `fix:` → patch, `feat:` → minor, `feat!:` / `BREAKING CHANGE:` → major (this repo sets `bump-minor-pre-major: false`, so a breaking change takes 0.x straight to 1.0.0). A bundle-shape change — skill, command, or agent added; MCP repointed — is expressed by using `feat:`, not by editing a number.

**Merging the release PR is the release act.** It writes all three files, updates `CHANGELOG.md`, tags `vX.Y.Z`, and `promote-stable.yml` fast-forwards the `stable` branch both install channels track (ADR-0016). Don't let the release PR sit — an unmerged release PR freezes the shipped version, which is what makes hand-bumping feel necessary in the first place.

**To force a specific version** (rare), add a one-shot footer as the final line of the commit message *and* the PR body, and let release-please do the writing:

```
Release-As: 1.2.3
```

Do not use the `release-as` key in `release-please-config.json` — it is sticky and pins every subsequent release until someone removes it.

**Everything else in `plugin.json` is hand-maintained** — `description`, `keywords`, `author`. Edit those freely; only `$.version` is off-limits.

**Skill versions stay manual.** Each skill carries its own `version:` in frontmatter, unrelated to the plugin version and untouched by release-please. Bump a skill's version when its content changes meaningfully.

Convention of record: [`docs/adr/0010-release-please-is-the-sole-writer-of-the-plugin-version.md`](docs/adr/0010-release-please-is-the-sole-writer-of-the-plugin-version.md), which amends ADR-0002's manual release steps and leaves its tag-driven `stable` promotion intact.

## Measuring whether the grounding directive fired

**Do not grep transcripts for the directive text.** It is the obvious move and it is wrong:

```bash
# WRONG — do not use this
grep -l "Holacracy plugin: role-grounding" ~/.claude/projects/*/*.jsonl
```

On 2026-08-03 that returned **10 files** against a true **3**. Whole-file grep cannot tell *the hook injected this* from *the session read or quoted it* — and the sessions most likely to read the hook source are this repo's own. It is the same mistake that produced the false 2.2% in [#122](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/122) and the 23 false positives in [#123](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/123).

Use the instrument, which counts only hook-output records and derives its marker from the live hook:

```bash
scripts/grounding-readout.sh --since-start 2026-08-03T19:52
```

Two things to get right when reading it:

- **`--since-start`, not `--since`.** `--since` filters on file mtime, which misfiles any session that began before the cutoff and was appended to afterwards — five of them in the 2026-08-03 window. `--since-start` buckets by the session's first record.
- **The in-repo line is corroboration, not the result.** This repo's own sessions are held out of every headline figure and reported separately, because they work on the directive itself. Judge the experiment on the cross-repo figures.

- **`plugin versions seen` is the first thing to read on a bad number.** The hook stamps the running version into every payload, and the readout reports which versions actually ran. A large `no version stamp` count means copies too old to carry the stamp — which is the [#122](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/122) condition exactly, and what took archaeology across three install channels to find the first time.

The instrument is a proxy and says so: an assistant verbatim-quoting a documentation example still scores. [#71](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/71) tracks the structured session log that would replace it.

### The alarms

The readout is descriptive — it has no thresholds and always exits 0. Three alarms fail loudly. (The heading carried a count until [#187](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/187); it was wrong by one for as long as the third alarm had existed, which is why the count is gone rather than corrected — the same fix [#143](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/143) made to `scripts-test.yml`'s header.)

```bash
scripts/grounding-fire-rate-check.sh      # did the directive stop reaching sessions?
scripts/plugin-version-skew-check.sh      # is the loaded version behind `stable`?
scripts/release-pr-age-check.sh           # has anything actually shipped?
```

The first two read the readout's output and run **operator-local**, alongside the weekly `grounding-pdca1-readout` task — they read `~/.claude/projects` and `~/.claude/plugins`, which no CI runner has. CI runs their test suites, which drive them entirely through fixtures (`--readout-json`, `--fixture-root`, `--loaded-json`).

**The third is not operator-local, and that is the thing to get right about it.** It reads only the GitHub API — no `~/.claude`, no local install — so it runs anywhere `gh` is authenticated, and it already runs on a schedule: `.github/workflows/release-latency-alarm.yml` fires it daily at 15:17 UTC and on `workflow_dispatch`. Hand-running it is for verification, not coverage. Its verification affordances are `--now` (a synthetic clock) and `--pr-json` (substitute the open-PR list for a fixture — PR metadata only; the reads of `stable` and of the PR's head branch still hit the live repo). Neither is used by the workflow. Reading this section and coming away thinking all three need a human at a laptop is the misread that leaves the scheduled one hand-run and the operator-local two uncovered.

It belongs in this section because it guards the precondition the other two measure against: merging is not shipping. Consumers install from `stable`, `stable` only advances when `promote-stable.yml` fires on a `vX.Y.Z` tag, and that tag only exists once the release PR merges. A directive that has not been released cannot reach any session no matter what the handler says — that is Layer 1 of [#122](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/122), the 34-day freeze [#129](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/129) was filed for.

Exit codes are the same for all three: `0` clear, `1` alarm (a tracking issue is filed and updated, and auto-closed when it recovers), `2` usage or operational error. Add `--dry-run` to see the report without writing to GitHub — on all three, a `--dry-run` that *would* have alarmed still exits 1. The release check adds one notification layer the other two have nowhere to put: a sticky comment on the release PR itself, upserted by the same marker as the tracking issue, so the alarm appears where the merge happens.

**Both operator-local alarms judge each plugin channel on its own** ([#577](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/577)). The readout's `per_channel` key splits the sessions by the channel the hook stamps (`cache`, `desktop-app`, `checkout`, `other`, `unknown`, and `no-stamp` for copies older than the stamp). The skew check prints one `loaded (<channel>)` row per channel and alarms when a channel's oldest stamped version is behind `stable`; the file-system probes stay as corroboration. The fire-rate check prints a per-channel table and alarms when a channel with at least `--min-sessions` eligible sessions is below the floor, even when the total is clear. A known channel with no sessions in the window reads `n/a`, and a channel below `--min-sessions` reads `no verdict`; neither alarms. An empty window still exits 2.

The skew check adds `n/a` for a channel that is provably not in use — no plugin cache, no install record, no desktop-app surface. That is a fact, not a fault, and it does not alarm. `UNKNOWN` is different: it means a channel that *is* in use could not be read, which is the #122 condition.

**`2` includes "nothing to measure."** An empty window, an unreadable readout, or a probe root with no plugin channels all exit 2 rather than reporting clear. Reporting health from absent evidence is precisely the failure #122 documents, and neither operator-local alarm is permitted to commit it.

**The release check also alarms when there is no release PR at all** ([#145](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/145)). Until then, `stable` behind `main` with no open release PR was a `::warning::` on an exit `0`, and the same path closed the tracking issue as "cleared". That is how [#310](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/310) went about 15 hours with no alarm: the release PR merged, release-please failed at the tag step, and nothing was old enough to report. Now the no-release-PR path exits `1` and names one of three causes:

- **tag-missing** — `main`'s `.release-please-manifest.json` names a version with no `vX.Y.Z` tag. The release PR merged but did not release (the #310 case).
- **promotion-failed** — the tag exists but `stable` carries an older version: `promote-stable.yml` did not run ([#108](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/108)). This one is checked whether or not a release PR is open, because the next releasable merge opens a new release PR while `stable` stays behind.
- **no-release-pr** — a releasable commit (`feat`, `fix`, `perf`, `revert`, `deps`, or any breaking change) is on `main` but not `stable`, and release-please never opened a PR. That is its soft-failure path: missing credentials exit `0` by design.

A `docs:`/`ci:`/`chore:`-only delta is not a stall and does not alarm; release-please opens no PR for it. Each stall alarms only after a grace window (`RELEASE_STALL_GRACE_HOURS`, default 2h). Inside the window the run exits `0` but does **not** close the tracking issue: "cleared" is never reported while a releasable change waits. A stall whose age cannot be read counts as past the window.

**The release check still does not hold the absent-evidence line as tightly as the other two, and you should know where.** Its clear paths exit `0` when `stable`, `compare/stable...main`, `main`'s manifest, or the tag list could not be read; each unreadable figure degrades to `<unknown>` behind a `::warning::` rather than escalating to `2`, and the stall causes that depend on it are skipped. Such a run does not close the tracking issue: it warns that the stall check was inconclusive and leaves the issue open. A green run of this check is therefore weaker evidence than a green run of the other two. Read the report, not just the exit code.

## The install path is a checked claim

README's `## Install` section is verified, not trusted. `scripts/install-channel-check.sh` loads the catalog of every `/plugin marketplace add` channel it names and fails unless each lists `self-org` from this repo at `ref: stable` with no `version`, and every channel has a matching `/plugin install self-org@<catalog>` line. It exists because the README pointed at an empty catalog for months (#234).

```bash
bash scripts/install-channel-check.sh --local-only   # the self-hosted channel; no credential
bash scripts/install-channel-check.test.sh           # mutation-checked suite; replays #234
```

`--local-only` runs in `scripts-test.yml` on every PR and reports labs as NOT MEASURED. The labs catalog is private, so the full check runs in `install-channel-check.yml` with a read-only `ip-org-auditor` token — daily, on pushes to `main` that touch the README, the catalog, or the script, and on dispatch. **Never on pull requests**: that job holds a secret and then runs the checked-out script, so a `pull_request` trigger would hand the credential to whatever a PR branch put in that script. A PR that breaks the labs channel is therefore caught only after merge; the self-hosted channel is caught before it. A catalog it cannot read exits `2`, never `0`: a private repo answers 404 whether the plugin is missing or the token cannot look. **If you change the README's install lines or `.claude-plugin/marketplace.json`, both must still pass.** Adding a third channel means amending ADR-0016, not just the README.

## Agent skills

### Issue tracker

Issues are tracked in this repo's GitHub Issues via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

The five canonical triage roles map identity to existing repo labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `CONTEXT.md` + `docs/adr/` at the repo root. `CONCEPTS.md` at the root holds shared domain vocabulary (entities, named processes, status concepts) — relevant when orienting to the codebase or discussing domain concepts. See `docs/agents/domain.md`.

### Documented solutions

`docs/solutions/` — documented solutions to past problems (bugs, best practices, tooling decisions, workflow patterns), organized by category with YAML frontmatter (`module`, `tags`, `problem_type`). Relevant when implementing or debugging in documented areas.
