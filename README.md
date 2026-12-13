# self-org

A Claude Code plugin for engaging with [Holacracy](https://www.holacracy.org/) from inside Claude — AI co-pilots that energize each of the four Core Roles (Facilitator, Secretary, Lead Link, Rep Link), a governance-aware operating frame for AI working inside any Holacracy-governed organization, and the GlassFrog MCP wired in as a connector so the skills can read live circle structure, roles, checklists, metrics, and projects.

Before 1.0 the plugin was named `holacracy`. See [Upgrading from `holacracy`](#upgrading-from-holacracy).

## Install

Two channels serve the plugin. Both track the `stable` branch, so both get the same release at the same time.

**Anyone** — from this repo's own catalog:

```
/plugin marketplace add Integral-Productivity/self-org-claude-plugin
/plugin install self-org@integral-productivity-self-org
```

**Integral Productivity members** — from the labs marketplace, the canonical channel (private; needs org access):

```
/plugin marketplace add Integral-Productivity/marketplace-labs
/plugin install self-org@integral-productivity-labs
```

Install from one channel, not both. Two registrations give two answers to "which version am I on" (#122).

The core `Integral-Productivity/marketplace` does not list this plugin, and will not: self-org is a Domain plugin, which stays in labs by design. [ADR-0016](docs/adr/0016-labs-is-the-canonical-channel-and-this-repo-self-hosts-the-public-one.md) records the decision. `scripts/install-channel-check.sh` fails CI if this section names a channel that does not serve the plugin.

### Upgrading from `holacracy`

Version 1.0 renamed the plugin from `holacracy` to `self-org`. "Holacracy" is a trademark of HolacracyOne, and its terms bar the mark from the name of a derivative work ([ADR-0020](docs/adr/0020-the-plugin-name-carries-no-trademark.md)). Behavior did not change. The names did.

1. Uninstall the old plugin: `/plugin uninstall holacracy@<catalog>`, where `<catalog>` is `integral-productivity-labs` or `integral-productivity-holacracy`.
2. Install the new one with the line for your channel above. The self-hosted catalog is now `integral-productivity-self-org`; run `/plugin marketplace update` first if your client still shows the old catalog name.
3. Sign in to GlassFrog again when Claude asks. The connector's credential is stored under the plugin's name, so the old sign-in does not carry over.
4. Type `/self-org:<command>` where you typed `/holacracy:<command>`. Every command kept its name after the colon.
5. Optional: rename your scheduled routines from `holacracy/<role>/...` to `self-org/<role>/...`. The SessionStart hook accepts both for now.

The `HOLACRACY_*` environment variables and the `~/.claude/holacracy/` ledger path did not change.

## What's included

**Core Role co-pilots**

- [`self-org-facilitator`](skills/self-org-facilitator/SKILL.md) — AI co-Facilitator for Tactical, Governance, Election, and Strategy meetings
- [`self-org-secretary`](skills/self-org-secretary/SKILL.md) — AI co-Secretary for records, scheduling, constitutional interpretation, and meeting capture
- [`self-org-lead-link`](skills/self-org-lead-link/SKILL.md) — AI co-Lead Link for strategy, role assignment, resource allocation, and governance tension drafting
- [`self-org-rep-link`](skills/self-org-rep-link/SKILL.md) — AI co-Rep Link for tension triage, enclosing-circle meeting prep, and constraint removal

**Governance frame**

- [`self-org-ai-governance`](skills/self-org-ai-governance/SKILL.md) — operating framework for AI engaging with any Holacracy-governed organization through GlassFrog. Grounds AI work in real role structure rather than generic assumptions.

**Operational tracking**

- [`checklist-metric-audit`](skills/checklist-metric-audit/SKILL.md) — audits a circle's checklist items and metrics against its purpose, accountabilities, and domains via a coverage matrix, then remediates the portfolio directly through the GlassFrog MCP. Checklist items and metrics are **operational, not governance** (Constitution Art. 3.2), so no proposal is required — changes apply after per-change confirmation, with destructive edits (delete, merge) always confirmed individually. Gaps that actually need a new accountability or domain are escalated to `/self-org:sense-tension` instead.

**Async Tactical**

- [`async-tactical`](skills/async-tactical/SKILL.md) — a read-only Tactical briefing for one circle, for scheduled or unattended runs. It reads checklist items, metrics, unprocessed tensions, projects and actions, flags stale and blocked projects, and names follow-up commands for a person. It never writes to GlassFrog and never stops to ask a question. Use `/self-org:tactical` for the live meeting.

**Shared references**

- [`skills/shared/authority-boundaries.md`](skills/shared/authority-boundaries.md) — cross-role authority reference loaded by the four role skills when authority questions span more than one Core Role.
- [`skills/shared/actor-and-role-resolution.md`](skills/shared/actor-and-role-resolution.md) — actor identity + role/circle resolution procedure. Every role skill loads this to figure out who's acting and from which circle/role before producing any output. Defines the prompt preamble for scheduled routines.
- [`skills/shared/triage-gates.md`](skills/shared/triage-gates.md) — the five canonical gates a tension passes through, in the order that makes each worth asking: **already-held authority** (does the sensing role already hold the domain or accountability, or has a role been created since that supersedes this?), role-vs-person (with the blended-tension partition), suggested-meeting-venue annotation (governance vs tactical, for the user's mental model — not an API field), supersession check (by analogy with Constitution v5.0 S.5.3.2(c)), and role-attribution policy. Authority is first because on a real 35-tension pass it changed the disposition every time it fired. Loaded by Pattern 3, Pattern 5 (proactive sensing), the `tension-capture` subagent, and the `/self-org:*` tension commands. See [ADR-0011](docs/adr/0011-separate-tension-readiness-from-tension-disposition.md).
- [`skills/shared/tension-capture-flow.md`](skills/shared/tension-capture-flow.md) — the draft-and-confirm B-flow used to file tensions to a role's GlassFrog backlog via `glassfrog_create_tension(role_id, body)`. Per-tension confirmation; no auto-file; constitutional safeguard preserved.
- [`skills/shared/project-well-formedness.md`](skills/shared/project-well-formedness.md) — the rubric for judging whether a GlassFrog project is well-formed (outcome / next-action / owner / DoD) and well-placed (goal / authority / assignment). State vocabulary, DoD-as-body-convention, and the live status enum. Loaded by `/self-org:project-review`.
- [`skills/shared/project-review-critics.md`](skills/shared/project-review-critics.md) — the five critic lenses, the finding schema, and the severity/floor/cap/dedupe rules for `/self-org:project-review`. Seeds the deep-review subagents.
- [`skills/shared/project-capture-flow.md`](skills/shared/project-capture-flow.md) — the draft-and-confirm P-flow used to file a well-formed project at intake: soft-gate on the rubric's Family A (teach + drafted fix, never hard-block), then the additive write chain `glassfrog_create_role_project(role_id, description, status:"current")` → `glassfrog_create_action(…, parent_project_id:<new project>)` for the first next-action, plus a light skippable goal-link nudge. Per-project confirmation; no auto-file. Loaded by `/self-org:commit-project` and the `project-capture` subagent.
- [`skills/shared/project-close-flow.md`](skills/shared/project-close-flow.md) — the close flow for one finished project: DoD sign-out (carry over, waive, or stop per clause with no evidence), carry-overs written before `status: completed`, a three-question after-action review, and a router that sends each learning to a tension, one role note, or nowhere. Loaded by `/self-org:close-project`.

**Subagents**

- [`agents/tension-capture.md`](agents/tension-capture.md) — handles the multi-step tension capture flow (resolve sensing role → triage → draft body → per-tension confirm → `glassfrog_create_tension(role_id, body)`). Dispatched by `/self-org:sense-tension` and by ambient tension-language detection in `self-org-ai-governance`. The Secretary-scoped `/self-org:tactical` flow has its own in-meeting capture path documented in `skills/self-org-secretary/SKILL.md` — this subagent is the cross-role, out-of-meeting surface.
- [`agents/project-critic.md`](agents/project-critic.md) — read-only single-lens critic for the deep-review path of `/self-org:project-review`. The command fans out five in parallel (one per lens) against a single named project for genuine adversarial independence; each returns findings in the canonical schema and never writes.
- [`agents/project-capture.md`](agents/project-capture.md) — handles the multi-step project capture flow (resolve owner role → soft-gate on rubric Family A → draft outcome + first next-action → per-project confirm → `create_role_project` then `create_action` with `parent_project_id` → light skippable goal nudge). Dispatched by `/self-org:commit-project`. The capture-time twin of the `project-critic` review path; never auto-files, one project per dispatch.
- [`agents/self-org-coach.md`](agents/self-org-coach.md) — context-isolated heavy lifting. Handed a heavyweight task — a Governance Meeting transcript to capture (today, from [`/self-org:governance`](commands/governance.md)); org-wide policy/role audits or cascade drafting as the v0.5 policy work lands — it does the read-heavy work in its own context window, drafts the output to a file, and returns a short structured summary. **Read-only on GlassFrog** (a `tools` allowlist of read tools only, with every write also denied): it never files, so the main session reviews the draft and performs any write under human confirmation — the two-stage review pattern.

**Slash commands**

Command names follow one rule by act type ([ADR-0028](docs/adr/0028-commands-are-named-by-act-type.md)). An authority act on one work item starts with its authority verb (`sense-tension`, `commit-project`, `close-project`). A backlog walk starts with the work item it walks (`tension-triage`, `tension-sweep`, `project-triage`, `project-review`, `project-sweep`, `portfolio-audit`). Six commands were renamed in this change. Their old names (`capture-tension`, `capture-project`, `supersession-sweep`, `stalled-project-sweep`, `review-project`, `audit-portfolio`) still work as aliases until 2.0.0.

Commands that write to GlassFrog start only when you type them. Claude does not start them on its own ([#464](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/464)). The two triage walks are the exception.

- [`/self-org:context`](commands/context.md) — resolve and display the current actor + role roster across circles. Optionally focus on one circle (`/self-org:context Operations Circle`).
- [`/self-org:check-authority`](commands/check-authority.md) — informational authority lookup for a scenario, grounded in `authority-boundaries.md` and the Constitution. Surfaces the path to a formal Secretary ruling when appropriate.
- [`/self-org:tactical`](commands/tactical.md) — prime Secretary scope for an in-meeting Tactical capture session. Operates MCP-first (durable role-backlog capture, not the ephemeral GlassFrog meeting UI queue) and reads the routine ledger for a pre-tactical-prep packet — the same store the session-start hook reads — pull-building one on demand if none is on file. Accepts an optional circle-name argument (`/self-org:tactical Operations Circle`).
- [`/self-org:governance`](commands/governance.md) — prime **both** the Facilitator and Secretary skills together for a Governance Meeting (IDM facilitation + governance capture). Resolves the actor's standing in the target circle into three cases — Core Role holder, Circle Member (a real IDM participant, oriented to their touchpoints), or no-role (Observer/Advisor) — and surfaces a pre-governance-prep packet if a routine has produced one. A supplied transcript is handed to the `self-org-coach` subagent, which captures it in an isolated context and returns a draft for review (the coach is read-only on GlassFrog; any filing happens back in the main session under confirmation). Accepts an optional circle-name argument (`/self-org:governance Operations Circle`).
- [`/self-org:sense-tension`](commands/sense-tension.md) — capture a tension to a role's GlassFrog backlog outside the in-meeting context, via a draft-and-confirm flow. Optional `$ARGUMENTS` for inline tension text. Files exactly one tension per invocation; the constitutional safeguard requires explicit human confirmation before any write. The cross-role, cross-session companion to `/self-org:tactical`'s in-meeting capture.
- [`/self-org:tension-triage`](commands/tension-triage.md) — walk the unprocessed tensions on the actor's roles and decide, per tension, **whether each is ready to be processed**: archive false positives, edit bodies that no longer scan, name authority the role already holds, flag supersession, defer the rest. Sweeps circle-by-circle (18 calls against a real org, versus 81 per-role) because `list_subrole_tensions` is not recursive despite its docs. Readiness only — *disposition* belongs to `/self-org:process-tension` ([#160](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/160), not yet shipped). Renamed from `/self-org:process-inbox`, which survives as a deprecated alias; see [ADR-0011](docs/adr/0011-separate-tension-readiness-from-tension-disposition.md).
- [`/self-org:tension-sweep`](commands/tension-sweep.md) — sweep tensions filed in the current session for supersession (`skills/shared/triage-gates.md` Step 4). Offers archive or merge for subsumed tensions. Also offered implicitly by `self-org-ai-governance` on session-close signals. Useful because in-flow capture can produce overlapping tensions that benefit from a single review pass.
- [`/self-org:routines`](commands/routines.md) — register a draft-only routine for a circle (Secretary pre-tactical-prep, or the stalled-project sweep), or list active routines. The minimal surface for the agentic-routines mechanism; draft-only, with no proactive fire unless the `scheduled-tasks` MCP is present.
- [`/self-org:project-triage`](commands/project-triage.md) — readiness triage for GlassFrog **projects**. Walks current projects that are untriaged (or `needs-info` and moved since), runs four reality gates first (outcome reached, duplicate, superseded, owner role gone) and closes failures through their status, then routes each survivor to one state from the closed list (`needs-info`, `ready-for-agent`, `ready-for-human`). Saves the state as a project tag plus a timestamped note line, on per-project confirmation, so the next pass resumes. A `needs-info` project waiting on someone other than its owner also moves to `waiting` (ADR-0022 in `docs/adr/`). `/self-org:project-triage needs-info [circle]` walks the whole `needs-info` queue, `current` and `waiting`, asks each open question, and records the answer. Readiness only; see [ADR-0018](docs/adr/0018-separate-project-readiness-from-project-quality.md).
- [`/self-org:project-review`](commands/project-review.md) — adversarial review of one GlassFrog **project** against the well-formedness rubric. Runs five critic lenses (actionability, goal-alignment, scope-authority, assignment-fit, red-team) via independent critic subagents; surfaces findings with drafted fixes; applies additive fixes (`create_action`, `link_goal_supporting_project`) with a per-item confirmation, leaves reframes/archives as advisory drafts, and routes scope/assignment gaps to the tension flow. No argument or a circle name now dispatches to `/self-org:project-triage` (deprecated). Never auto-writes.
- [`/self-org:commit-project`](commands/commit-project.md) — capture-time well-formedness guardrail: file a **new** project as a well-formed outcome with a first next-action, via a draft-and-confirm flow. Optional `$ARGUMENTS` for inline project text. Soft-gates on the rubric's Family A (outcome-framed / first next-action / clear owner), teaching the missing element with a drafted fix rather than hard-blocking; files additively (`create_role_project` then `create_action` with `parent_project_id`) with one per-project confirmation, then a light skippable goal-link nudge. The capture-time twin of `/self-org:project-review` — prevents thin projects at intake instead of cleaning them up after the fact. Never auto-files; one project per invocation.
- [`/self-org:close-project`](commands/close-project.md) — close one finished **project** with a sign-out and a learning router. Signs off each clause of the project's `DoD:` line against evidence (the note, completed actions, or your statement; never a past-tense title). A clause with no evidence is carried over as a new action or project, waived with a note line, or stops the close. Then sets `status: completed` with one note line, asks three after-action questions, and routes each learning to a tension (through the `tension-capture` subagent), one role note, or nowhere. Per-item confirmation; one project per run.
- [`/self-org:project-sweep`](commands/project-sweep.md) — back-of-loop lifecycle sweep for GlassFrog **projects**. Surfaces un-moving projects (no next-action, old `created_at`, or `status: "waiting"`) and offers per item to re-energize (draft a next-action) or archive (`status: "archived"`). Per-item confirm; never auto-archives; archive-over-delete. The project-side twin of `/self-org:tension-sweep`, and — unlike `/self-org:project-review` — it *performs* the archive write (a lifecycle transition, not an authorship edit). Schedulable as a draft-only routine.
- [`/self-org:memory-review`](commands/memory-review.md) — walk one **role's** raw learnings (GlassFrog role notes written since the last walk) and keep its curated memory current. Per item: promote into the curated note (at most 15 lines), keep for the next walk, or retire a curated line. One confirmation writes the curated note and a dated change-log note; it never deletes a note. Each grounded session then shows a brief of at most 5 lines from that curated note.
- [`/self-org:portfolio-audit`](commands/portfolio-audit.md) — audit a circle's **checklist items and metrics** against its purpose, accountabilities, and domains. Resolves actor + circle scope (optional circle-name argument), builds a coverage matrix over the circle role and every sub-role, and surfaces gaps, mis-owned items, missing frequencies, and checklist/metric instrument mismatches with drafted candidates and dispositions. Unlike the governance surfaces, it **applies** approved changes directly via the GlassFrog MCP — operational, not governance — with per-change confirmation for deletes and merges.

**Session hook**

- [`hooks/session-start`](hooks/hooks.json) emits up to two things at session start, fail-silent on any error:
  - **A role-grounding directive** (on wherever it can actually be satisfied). It *demands* that the session resolve and announce its active Holacratic role/circle — per [`skills/shared/actor-and-role-resolution.md`](skills/shared/actor-and-role-resolution.md) — before its first substantive action, and flag any cross-role remit boundary. It is **honest by construction**: the hook has no GlassFrog access at fire time, so the directive requests the grounding and explicitly never claims it happened. Every payload names the plugin version that produced it, and when the hook has nothing to surface it says so in one line rather than emitting nothing — a hook that writes nothing leaves no trace, which is how a stale copy went undetected for two weeks ([#122](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/122)). **It is emitted as-is only when an authenticated GlassFrog connector is detected** ([#283](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/283)). The directive tells the session to call `glassfrog_get_me` before its first action; without a connector — which includes every non-interactive session, since OAuth cannot run there — that instruction cannot be carried out. Detection reads the harness's own MCP OAuth store for a glassfrog entry with a non-empty access token: local, no network. On macOS that store is the login Keychain item `Claude Code-credentials`; elsewhere, or when that item cannot be read, it is `${CLAUDE_CONFIG_DIR:-~/.claude}/.credentials.json` ([#318](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/318)). That store cannot see a **claude.ai connector** (Cowork, claude.ai), whose OAuth lives on claude.ai's side, so when it shows no connector the hook emits a **conditional directive** instead ([#332](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/332)): ground only if a `glassfrog_get_me` tool is in the session's tool list, from any server; otherwise make no GlassFrog call and carry on. Neither form ever asks a question, because a `SessionStart` payload has no guarantee of a human at the other end. Scope it with env vars: `HOLACRACY_GROUNDING_ASSUME_GLASSFROG=on` forces the capability gate open for deployments whose token lives where this check cannot see it (a managed store, or a keychain item under another name); `HOLACRACY_GROUNDING_EXCLUDE=<regex>` turns it **off** where `$PWD` matches (the normal way to scope it — always-on with named exclusions, so a misconfiguration is visible rather than silent); `HOLACRACY_GROUNDING_DIRECTIVE=off` disables it entirely; `HOLACRACY_GROUNDING_REQUIRE_GLASSFROG=on` and `HOLACRACY_GROUNDING_REQUIRE_PATH=<regex>` are opt-in gates, and exclusion wins over both. (Track A PDCA-1, [#62](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/62); amended by [ADR-0008](docs/adr/0008-session-injected-honest-grounding-directive.md#amendments).)
  - **A routine briefing** (silent unless due). When the agentic-routines mechanism has registered routines for this actor and a routine packet is within its surfacing window or a last fire failed, this surfaces a brief briefing (the packet summary, its freshness, and a full-draft pointer).
- [`scripts/grounding-readout.sh`](scripts/grounding-readout.sh) — a lightweight, honest-by-construction readout of the grounding experiment: greps session transcripts for the three signals (resolve+announce, remit-crossing flag, chapter-mark) and prints counts and rates against the 0-baseline. `scripts/grounding-readout.sh --since YYYY-MM-DD`.

## Testing

The markdown in this repo *is* the product, so it is tested like code rather than reviewed like prose.

- [`scripts/skills-lint.sh`](scripts/skills-lint.sh) — six static checks over every shipped file: relative paths resolve from the file citing them, `Step N` citations name headings that exist, frontmatter carries the keys its artifact type needs, a skill's `version:` moved when its content did, referenced slash commands exist (or are declared forward references against an open issue), and no shared reference is orphaned. Deterministic, offline, about a second; gates every PR.
- [`scripts/skills-lint.test.sh`](scripts/skills-lint.test.sh) — the lint's own suite, mutation-checked: for each check, a fixture that violates only that check must fail the lint *and* pass with that check disabled. The second half is what proves a check is load-bearing rather than incidentally covered.
- [`evals/`](evals/README.md) — behavioural evaluation: does a skill actually do what it says? Costs model calls, so it runs nightly rather than per-PR. Golden cases come from a real 47-tension backlog run with recorded correct dispositions.
- [`scripts/run-behavioural-eval.py`](scripts/run-behavioural-eval.py) — the nightly runner. Starts an isolated session (allowlisted environment, empty config dir, plugin source verified at init) against a synthetic GlassFrog served by [`evals/stub/`](evals/stub/glassfrog_stub.py), once with the plugin loaded and once without, and grades the transcript. Ordering claims — *write the successor before archiving the original*, *no write without a confirmation* — are checked mechanically against the stub's write log rather than judged, so they cost no tokens and cannot drift between nights.
- [`scripts/run-behavioural-eval.test.sh`](scripts/run-behavioural-eval.test.sh) — the runner's own suite, mutation-checked, and it gates every PR even though the runner itself only runs nightly. It substitutes a fake model that replays a scripted plan through the *real* stub, so every path but the model is exercised offline.

The tiering, and why a documentary rule is not an enforced rule, are recorded in [ADR-0012](docs/adr/0012-test-the-skills-not-just-the-scaffolding.md).

## GlassFrog connector

The plugin ships an `.mcp.json` that wires up the [GlassFrog](https://app.glassfrog.com) MCP server at:

```
https://ipllc-glassfrog-mcp-server.vercel.app/mcp
```

This is an HTTP MCP server protected by OAuth — **each user authorises with their own GlassFrog API key on first use**. No API keys are shared across users. The server is hosted by Integral Productivity LLC for convenience; the upstream server source is currently private.

The server is named **GlassFrog Extended**. That keeps it distinct from GlassFrog's own hosted MCP (`https://app.glassfrog.com/api/v5/mcp`), which has 17 camelCase tools (`glassfrog_createTension`), no proposal lifecycle and no tension reads. The plugin's skills need both of those, so it stays on GlassFrog Extended rather than repointing to GlassFrog's server. The case convention tells you which server a tool name comes from: snake_case names such as `glassfrog_create_tension` are GlassFrog Extended's. `.mcp.json` registers it under the key `glassfrog-extended`, so its tools appear as `mcp__plugin_self-org_glassfrog-extended__glassfrog_*`.

**Upgrading from a version that used the key `glassfrog`:** Claude Code stores the OAuth credential under the server name, so the renamed server starts unauthenticated. Run `/mcp`, select `glassfrog-extended`, and authenticate once with your GlassFrog API key. If you wrote permission rules or tool lists against `mcp__plugin_self-org_glassfrog__*`, change them to the new prefix.

### Which GlassFrog API does GlassFrog Extended use?

GlassFrog Extended calls the **GlassFrog REST API v5** (`https://api.glassfrog.com/api/v5`), through Integral Productivity's shared GlassFrog SDK. It moved from v3 to v5 in its v2.0.0 release, and v3 is no longer used anywhere in the chain. You need a **v5 GlassFrog API key**, scoped to your user account.

**If you authorised with a key generated before the v5 cutover:** v3 and v5 keys are separate keyspaces, and a v3 key does not authenticate against v5. Generate a v5 key using the steps below, then re-authenticate `glassfrog-extended` from `/mcp`.

### Generate a GlassFrog v5 API key

GlassFrog Extended sends your key to GlassFrog in an `X-Auth-Token` header, and the key carries the same permissions as your user account. To create one:

1. Log into [app.glassfrog.com](https://app.glassfrog.com)
2. Click your name → **Profile / Account**
3. Navigate to **API Keys** (not OAuth applications — this is a separate, simpler credential)
4. Generate a new **v5** key — label it something memorable like `claude-self-org-plugin`. A v3 key will not work.
5. Copy the key immediately (it will not be shown again — if you lose it, regenerate)

There is only one token type to choose from — API keys carry the same scopes as your GlassFrog user account, so anything you can read or write in the GlassFrog UI is available to the MCP. Revoke or regenerate the key from the same page if you ever need to.

### First use

The first time a skill invokes a `glassfrog_*` tool, Claude runs the OAuth handshake against the MCP server — paste your API key when prompted. Tokens then refresh in the background; re-authentication is only required after 30 days of inactivity or if you regenerate the underlying GlassFrog API key.

### What the hosted server does with your key and data

GlassFrog Extended is run by Integral Productivity LLC on Vercel. This is what it does, as read from its source on 2026-10-21:

- **Your API key.** The server checks your key against GlassFrog once, then puts it inside the OAuth tokens it gives your MCP client. It keeps no database of keys or users. Access tokens last 24 hours; refresh tokens last 30 days and renew while you use them.
- **The tokens are signed, not encrypted.** Anyone who can read a token from your client's storage can decode your GlassFrog API key from it. Treat the tokens with the same care as the key.
- **Revocation.** The server cannot revoke a token. To cut off access, regenerate your GlassFrog API key; every token made from the old key then stops working.
- **Your GlassFrog data.** Each tool call is passed to the GlassFrog API with your key, and the answer goes back to your client. The server code writes none of that content to storage or to its own logs. Vercel, the host, keeps standard request logs (time, path, status).
- **No warranty.** The server is offered as is, with no uptime or support commitment. The server's source is private for now.

If you prefer not to route your key through a third party, use GlassFrog's own hosted MCP (`https://app.glassfrog.com/api/v5/mcp`) instead. Some skills need tools it does not have yet; [#340](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/340) tracks making it the default.

### Working without GlassFrog

All seven skills degrade gracefully if GlassFrog Extended is not connected. They will operate on constitutional knowledge and context the user provides directly, and will name that limitation clearly (e.g., "I don't have live governance data, so I'm working from what you've shared.").

### Tension capture and the underlying API surface

The three new tension commands rely on `glassfrog_create_tension(role_id, body)`, `glassfrog_list_role_tensions`, `glassfrog_get_tension`, `glassfrog_update_tension`, and `glassfrog_delete_tension`. The MCP server hosted at the URL above includes them. Two practical caveats documented in [`glassfrog-api-constraints.md`](skills/self-org-ai-governance/references/glassfrog-api-constraints.md):

- **Body-only create.** `glassfrog_create_tension` takes `role_id` and `body` only. The `label` and `meeting_type` fields are not part of the stable signature ([glassfrog-mcp-server#58](https://github.com/Integral-Productivity/glassfrog-mcp-server/issues/58)). Front-load the topic in the first sentence of the body since there is no label.
- **Same-session list-back is unreliable.** Immediately after creation, `glassfrog_list_role_tensions` may not include the new tension (propagation/scoping). The capture subagent treats the `create_tension` response ID as the only reliable same-session confirmation; the supersession sweep uses an internal session-ID cache for the same reason.

If a server without these tools is wired up in its place (GlassFrog's hosted v5 MCP, for example, has `glassfrog_createTension` and no tension reads), the `tension-capture` subagent sees from the session's tool list that `glassfrog_create_tension` is missing, says so, and offers a plain-text tension formatted for manual entry. It does not yet file through `glassfrog_createTension`; [#340](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/340) tracks that. The inbox/sweep commands degrade with a clear message.

## What's coming

The plugin is being expanded across releases. v0.2.0 shipped the foundation (actor + role-context awareness, the first two slash commands, conditional SessionStart hook). **v0.3.0 (this release) adds proactive tension capture**: a `tension-capture` subagent, three tension-focused slash commands, ambient detection of tension language during conversation, and the draft-and-confirm contract that lets Claude file to the GlassFrog tension inbox without crossing into tension *processing*. See [`docs/adr/0003-glassfrog-tension-api-adoption.md`](docs/adr/0003-glassfrog-tension-api-adoption.md) for the design rationale.

The next two releases continue building from that base:

**Agentic routines — now landing**
- Shared [`skills/shared/agentic-routines.md`](skills/shared/agentic-routines.md) defines the routine-catalog mechanism: the substrate bridge (the `scheduled-tasks` MCP fires a routine, the routine writes the `routines.jsonl` ledger, the session-start hook surfaces it), the prompt preamble for scheduled work, and the draft-only safeguard. See [`docs/adr/0006-routine-substrate-scheduler-fires-ledger-surfaces.md`](docs/adr/0006-routine-substrate-scheduler-fires-ledger-surfaces.md).
- The first routine: **Secretary pre-tactical-prep** ([`skills/self-org-secretary/references/pre-tactical-prep-routine.md`](skills/self-org-secretary/references/pre-tactical-prep-routine.md)), registered via [`/self-org:routines`](commands/routines.md).
- The second routine: **stalled-project sweep** ([`skills/self-org-secretary/references/stalled-sweep-routine.md`](skills/self-org-secretary/references/stalled-sweep-routine.md)) — assembles a stalled-project review packet on a cadence so stall-catching stops depending on anyone remembering to run [`/self-org:project-sweep`](commands/project-sweep.md). Registered via [`/self-org:routines register stalled-sweep <circle>`](commands/routines.md). This is the surface that takes on the "projects lacking recent updates" inference the pre-tactical routine deferred (GlassFrog exposes no last-touched timestamp; the sweep infers staleness honestly and says so).
- Routines never auto-file proposals, auto-issue rulings, auto-assign roles, or auto-archive projects. They draft for human review.

**Still planned**
- Per-role routine catalogs for Facilitator, Lead Link, Rep Link, and more Secretary routines (post-tactical anti-pattern audit, quarterly strategy review, pre-enclosing-circle prep, weekly self-audit).
- Connector-gated packet elements once GlassFrog exposes the reads: "projects lacking recent updates" and "overdue/next actions".
- Tension-capture graduations (each gated on its own ADR):
  - **Option D** — auto-file from explicit human tension statements ("file this as a tension: ...") without the per-tension confirmation block.
  - **AI-agent self-filing** — scheduled routines that fire as AI-agent role-fillers gain the ability to file tensions on their own role.

**Planned — Policy work + new skills**
- New `self-org-policy-steward` skill: cross-circle policy inventory, conflict/gap audit, single-circle proposal drafting, **cascading multi-circle proposal drafting** (filing N proposals across N circles with rollup tracking, two-stage review).
- New skills: `self-org-circle-member`, `self-org-tension-coach`, `self-org-role-onboarding`, `self-org-cross-circle-coordination`.
- Slash commands: `/self-org:policy:audit`, `/self-org:policy:cascade` — dispatching org-wide audits and cascade drafting to the now-shipped `self-org-coach` subagent (added in v0.10.0 for governance-transcript capture).

Tracked as issues on this repo as the work is broken out.

## License

MIT — see [LICENSE](LICENSE), with one exception. Two reference files quote the [Holacracy Constitution v5.0](https://www.holacracy.org/constitution/5-0/), which HolacracyOne licenses under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Those two files are under CC BY-SA 4.0. [NOTICE](NOTICE) lists them and gives the full attribution.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report a security problem privately, as [SECURITY.md](SECURITY.md) describes. Everyone who takes part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Trademarks

Holacracy® is a registered trademark of HolacracyOne, LLC. GlassFrog is a product of HolacracyOne. This plugin is an independent project by Integral Productivity LLC. HolacracyOne does not make, endorse, or support it.
