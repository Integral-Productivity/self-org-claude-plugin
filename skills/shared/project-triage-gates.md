# Project Triage Gates -- Shared Reference

This is the canonical set of checks a GlassFrog **project** passes through during readiness triage. It is the project twin of `./triage-gates.md`, which is tension-specific; the two are kept apart because callers cite steps by number. Loaded by:

- The `/self-org:project-triage` slash command, the only surface that writes a triage state, in both its standard pass and its `needs-info` resolution mode.

Triage answers one question per project: **what does this project need next before anyone can act on it?** It does not judge quality. The five critic lenses belong to `/self-org:project-review`; triage never runs them and never drafts a reframe. See [ADR-0018](../../docs/adr/0018-separate-project-readiness-from-project-quality.md).

Every step **drafts and never writes**. A write happens only after the user confirms that one project, and only in the shape Step 6 sets out.

Run the steps in order. **Stop at the first step that resolves the project.** Steps 1-4 are the reality gates: a project that fails one leaves triage through its GlassFrog `status`, never a tag (`./triage-states.md` Step 1). Step 5 routes the survivors.

---

## Step 1 -- Is the outcome already reached?

**Evidence.** The project's note or description says the outcome shipped, a later project on the same role records it as done, or the user says so. A past-tense title is **not** evidence: projects are titled in past tense as an idiom, and status lives only in the status field.

**Outcome.** Draft `status: completed` with a note line naming the evidence (`Triage <timestamp>: completed -- <evidence>`). This is the hygiene path for a project whose outcome was reached some time ago. The deliberate close at the moment work finishes, with a DoD sign-out and a learning router, is `/self-org:close-project` (`./project-close-flow.md`); triage does not run it.

## Step 2 -- Is it a duplicate?

**Evidence.** Another `current` project in scope describes the same outcome. Compare outcomes, not wording.

**Outcome.** Name **one survivor**: the member with a next action, otherwise the older one, otherwise the user's pick. Draft `status: archived` on the other member only, with a note line naming the survivor. Drop the survivor from the rest of the pass, and never close a project whose named survivor was completed or archived earlier in the same pass. When the project under walk **is** the survivor, this gate does not resolve it: note the other member for archive when it is reached, and continue this project to Steps 3-5. Without this rule each member of a pair finds the other and both get archived.

## Step 3 -- Is it superseded?

**Evidence.** A different project, or a role created since, now carries the outcome. As in `./triage-gates.md` Step 4, ask whether this project would still be needed if the other one finished.

**Outcome.** A project counts as superseded **only when its successor already exists**. Draft `status: archived` with a note line naming the successor. Triage has no create-project write: if the successor does not exist yet, the gate passes and Step 5 routes the project to `needs-info` with the missing successor named as the question.

## Step 4 -- Is the owner role gone?

**Evidence.** The project's `role_id` no longer resolves (`glassfrog_get_role_context` returns not found).

**Outcome.** Draft `status: archived` with a note line saying the role was removed. If the work still matters, say so and suggest `/self-org:sense-tension` for the role that should hold it; triage does not move projects between roles.

**An unfilled role is not a gate failure.** Its work sits with the Circle Lead until the role is filled. Route it at Step 5 to `needs-info`, naming the Circle Lead as the role that decides.

---

## Step 5 -- Route the survivor

A project that passes Steps 1-4 is routed to **exactly one** state from `./triage-states.md` Step 1, in this order:

1. **No next action** (no `current` action whose `parent_project_id` is this project), an outcome the owner must clarify, a missing successor (Step 3), or an unfilled owner role (Step 4) -> `needs-info`. The open question goes in the note line, addressed to the role that must answer it.

   **Who must answer sets the status** (ADR-0022):
   - the owner role, or the Circle Lead when the owner role is unfilled -> status stays `current`;
   - another role, another circle, or an outside party -> draft `status: waiting`, because the project is blocked on someone else;
   - unclear -> the owner role, so the project stays `current`.

   The `needs-info` tag is written in both cases, so one tag lists the whole queue.
2. Otherwise, apply executor-fit (`./project-well-formedness.md` B3) to the next action: if an AI agent can carry it out without further human judgment -> `ready-for-agent`; if it needs a person for judgment, relationship, or access -> `ready-for-human`.

`needs-triage` is written only when the user asks to reopen a project. Deferring writes nothing.

Never write a rubric verdict (`needs-next-action`, `needs-outcome`, and the rest in `./project-well-formedness.md`) or `archived` as a tag. Those are findings and a status; `./triage-states.md` Step 2 refuses any name outside its table.

Read action evidence once per role, not once per project: `glassfrog_list_role_actions(role_id)`, paged to the end per `./paged-list-reads.md` Step 1, returns every action with its `parent_project_id`, `created_at`, and `updated_at`. Group by project. "No next action" and "no recent action" are absences, so draw them only from the whole list (`./paged-list-reads.md` Step 2); a project whose action sits on page two is neither idle nor missing its next action.

---

## Step 6 -- The note line and the movement rule

### The note line

Every write carries its reason. Append one line to the project's `note` (read the note first; never overwrite it):

```
Triage 2026-10-23T14:05Z: ready-for-human -- the next action needs a signature from a person
Triage 2026-10-23T14:07Z: needs-info -- which region launches first? (Operations Steward)
Triage 2026-10-23T14:08Z: needs-info -- is the budget approved? (waits on Finance circle: budget sign-off)
Triage 2026-10-23T14:09Z: archived -- duplicate of "Onboarding guide published"
Triage 2026-10-23T14:10Z: needs-info -- answered; add first action: draft the launch checklist (Operations Steward)
```

The timestamp is UTC, to the minute, taken **at write time from a real clock** (for example `date -u +%Y-%m-%dT%H:%MZ` where a shell exists), never copied from a draft or from the examples above. Where no clock is available, write the note, read `updated_at` from the `glassfrog_update_project` response, and use that time. The movement rule compares against this timestamp, so a guessed one makes projects look moved or stuck. The part after `--` is the reason or the open question. A `needs-info` line ends with who must answer: `(<owner role>)` for the owner or the Circle Lead, or `(waits on <party>: <what it waits for>)` for anyone else. A line that starts `needs-info -- answered; add first action:` records an answer from the `needs-info` resolution mode that left the project without a next action; the drafted action is a draft, never created.

### The write pair

One confirmation, two calls, **note first**:

1. `glassfrog_update_project(project_id, note=<old note + new line>)` -- with `status` in the same call when a gate closes the project, when a `needs-info` route moves it to `waiting` (Step 5), or when a route takes a `waiting` project back to `current`.
2. For a state, `glassfrog_set_project_tags(project_id, tag_names=...)` as the read-modify-write in `./triage-states.md` Step 3. The argument is `tag_names`.

If the tag write fails, the note still records the decision; report the failure. The reverse order could leave a tag with no reason. When tag writes are unavailable, the status change still rides on the note call, because the note line is the record; the tag stays a draft. Readers of the queue therefore treat a last triage line of `needs-info` as the route when the tag is missing.

### Movement

In the standard pass, a `needs-info` project is shown again only when it has **moved** since its last triage line:

- its `updated_at` is **more than 10 minutes** after that line's timestamp, or
- an action on it was created or updated after that timestamp.

The 10-minute window absorbs the bump from the triage write itself. Actions are checked separately because adding an action does not bump the project's `updated_at`. This is a heuristic: an owner who answers by editing the project within 10 minutes of the triage write is missed until the next edit. Say so when it matters.

The `needs-info` resolution mode ignores movement and walks every `needs-info` project, `current` and `waiting`, with one exception: a project whose last triage line is `needs-info -- answered; add first action:` is counted and not walked until it moves, so a later run does not ask again a question the owner already answered.

A project tagged `ready-for-agent` or `ready-for-human` is counted and not walked. A project whose note has no triage line but carries a state tag set by hand counts as moved.

### The pass record

The note lines record each project. The pass as a whole is recorded as **one GlassFrog role note per role** whose projects this pass wrote, with `glassfrog_create_role_note(role_id, title, body)`. The role note is the record, because role holders read the role in GlassFrog. A copy of it in a drive or a report file is allowed, but it is never the record ([#427](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/427)).

**When.** After the last project write on that role in the pass. A role with no confirmed project write gets no note, and a pass with no confirmed project write writes no note at all. A deferred project, a draft for another role's owner, and a refused tag write are not writes; a note line that was written is.

**Title.** `<YYYY-MM-DD HH:MM local> — project triage`, in the actor's local time, taken from a real clock at draft time, as for the note line.

**Body.** Markdown, in this order:

```markdown
**Scope.** <mode: standard pass | needs-info resolution>. Projects read: <n>. Already triaged and skipped: <n>. Newly triaged: <n>. Deferred: <n>.

| Project | Applied | Why | Follow-ups |
|---|---|---|---|
| [<description>](<web_url>) | <state, or status completed/archived/waiting> | <the reason from the note line> | <tension or action filed, or a drafted follow-up, or none> |

**Findings.** <rubric Family A findings named during the pass, and any `[r]` review hand-off to /self-org:project-review with its result when known; or none>

**Observations.** <patterns across the role's projects worth the role holder's attention; or none>
```

One table row per project walked and written on that role. Link a project by its `web_url`; when it has none, give its description and id. Triage runs no critic lens (ADR-0018), so a lens finding appears only when an `[r]` review produced one. A drafted follow-up action names no person: any filler of the role can take it. Name a person only when that person holds specific knowledge outside the role.

**Confirmation and ownership.** Show the full title and body, then write it only on the user's confirmation of that one note, as for every other write here. A role the actor does not fill gets its note as a draft for its owner, never a write.

**Unattended runs.** A scheduled run writes the role note only where its routine's policy allows that write, the same rule as for the state tag. Otherwise the note stays a draft in the run's report, for a person to confirm (`./agentic-routines.md`).

---

## Outputs of the gates

| Result | Write (after confirmation) |
|---|---|
| Step 1 fails | note line + `status: completed` |
| Step 2, 3 or 4 fails | note line + `status: archived` |
| Routed at Step 5 | note line, then the state tag (read-modify-write) |
| Routed to `needs-info`, another party must answer | note line + `status: waiting`, then the tag |
| Routed from a `waiting` project, nobody else must answer now | note line + `status: current`, then the tag |
| Deferred | nothing |
| End of pass, a role with at least one write | one role note on that role (The pass record) |
