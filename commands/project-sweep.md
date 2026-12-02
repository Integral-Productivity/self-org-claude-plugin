---
description: Sweep a role's or circle's GlassFrog projects for stall and for finished work. Surfaces stale or blocked projects and offers per item to re-energize (draft a next-action) or archive. Flags projects that look ready to close and names /self-org:close-project for the user to type, with no write. Per-item confirm; never auto-archives.
argument-hint: ['scope: "mine" | "recent" | circle name, optional; default "mine"']
disable-model-invocation: true
---

# /self-org:project-sweep

Back-of-loop lifecycle sweep for GlassFrog **projects**. It surfaces projects that have stopped moving and offers, one at a time, to **re-energize** them (draft a concrete next-action) or **archive** them (`status: "archived"` — the soft-collapse the plugin prefers over deletion). It also surfaces projects that look **ready to close** and names `/self-org:close-project` for the user to type; for those it writes nothing. It is the "suspenders" of the project-triage effort: the guardrail keeps new projects well-formed and the review panel audits their form, but neither watches for *decay over time* — this does.

This is the project-side twin of `/self-org:tension-sweep` (which sweeps filed tensions). Where that sweep dedups, this one re-energizes or retires.

Load the rubric `skills/shared/project-well-formedness.md` at the start — it defines the `stale`, `blocked` and `ready-to-close` states this sweep emits (states it reserves specifically for this sweep) and the closed project-status enum. This command owns the *detection* logic that produces those states; the rubric owns their meaning.

## What this command does

1. **Resolve actor + role roster.** Follow `skills/shared/actor-and-role-resolution.md` Steps 1-2: `glassfrog_get_me`, then `glassfrog_list_my_roles`.

2. **Resolve scope from $ARGUMENTS.** Default is `mine`:
   - `mine` (default) — the actor's own `current` projects across every role they fill. For each role, `glassfrog_list_role_projects(role_id, status: "current", include: ["actions"])`.
   - `recent` — the same set, restricted to projects whose `created_at` is older than the age threshold (the corroboration signal, surfaced explicitly so the user sees *why* each qualifies).
   - A circle name — that circle's projects across its roles: `list_role_projects(role_id, include: ["actions"])` per role plus `glassfrog_list_sub_projects` for the recursive view.

   **Why the default is `mine`, not `session`:** the tension twin defaults to `session` because tensions are filed into an in-conversation cache. Projects have no such cache — they live only in GlassFrog. So the project analog of "the things in front of me right now" is `mine`: the actor's own current projects.

   Also read each role's `status: "waiting"` projects, with `include: ["actions"]` — the `blocked` signal (step 4) lives there, a `current`-only load would miss it, and the `ready to close` signals read a waiting project's actions too.

   If a target can't be resolved (actor fills no role in the named circle, no projects found), name the constraint honestly and stop.

3. **Load each project with its actions.** The `include: ["actions"]` parameter returns the project's attached actions inline — this is what lets the sweep see whether a next-action exists without a second call per project.

4. **Apply the staleness heuristic** (the detection logic; the rubric reserves the states, this command produces them):

   - **`stale` — primary signal:** a `current` project with **zero attached actions**. This is rubric dimension A2 restated: *a project without a next-action is stalled by definition.* No-action is the trigger.
   - **Age — corroborating only:** an old `created_at` (default **90 days**; override via the scope/threshold argument) *raises confidence* and is shown in the finding, but **never trips `stale` on its own.** A project with a live next-action is not stale no matter how old it is; an action-less project two weeks old is a weaker `stale` than an action-less project a year old, and the finding says so.
   - **`blocked`:** `status: "waiting"` — a first-class signal the rubric reserves for this sweep. Present it as `blocked`, not `stale`: the project isn't neglected, it's waiting on something. The re-energize/archive offer still applies (the dependency may be dead), but the framing is different.
     When a `waiting` project carries the `needs-info` triage tag, or its last triage line routes `needs-info`, it is waiting on an answer `/self-org:project-triage` recorded (ADR-0022). Show that line's question and who must answer, and point to `/self-org:project-triage needs-info`, which records the answer and moves the project back to `current`. `[u]` here adds an action but leaves the project `waiting`; only the resolution mode moves it.
   - **`ready to close`:** a `current` or `waiting` project that shows one or more of these signals. Each signal reads only data the sweep already loaded.
     1. **DoD evidenced.** The description has a trailing `DoD:` line, and every clause in it has evidence. Split the clauses and judge the evidence by `skills/shared/project-close-flow.md` Step 2, points 1 and 3, so the sweep and the close flow agree on what evidence is. The user's own statement does not count here: the sweep has not asked for it. A project with no `DoD:` line does not get this signal. (The close flow's rule that the description is then the one clause is a sign-out rule, not a detection rule.)
     2. **All actions completed.** The project has **one or more** actions and every one is `completed`. A project with **zero** actions never gets this signal: zero actions is the `stale` signal above, not finished work.
     3. **Note says the outcome is reached.** A line in the project's note says the outcome is reached, shipped or done. This is a **text judgment**, and the finding labels it so. Read the note only. A past-tense **title** is never a signal: past tense is how Holacracy practice names projects, not a status.
   - **Precedence.** When `ready to close` fires on a project that is also `stale` or `blocked`, the verdict is `ready to close`. The finding still lists the stale or blocked signals, so nothing is hidden. Reason: a finished project needs the sign-out and the after-action review in `/self-org:close-project`, and `[a] archive` would skip them.
   - **Exempt — never flagged:** `status: "someday"` and `status: "scheduled"`. These are *deliberately* not-now; treating them as stalled would punish correct backlog hygiene.

   **Be honest about the heuristic.** GlassFrog exposes **no last-touched timestamp** for a project. Staleness here is *inferred* from `created_at` plus action-absence — it cannot see a project that was actively discussed yesterday but never had an action attached. Say this out loud when presenting findings: a long-horizon project (a multi-quarter outcome that legitimately moves slowly) can look identical to an abandoned one. The user's per-item judgment is the real filter; the heuristic only decides what to *show* them.

5. **Present flagged projects to the user one at a time:**

   ```
   Stalled project  [N of M]

     [description excerpt]              (proj_xxx, owned by [Role] of [Circle])
     Verdict:  stale | blocked
     Signals:  no next-action · created [date] (~[age]) · status "[status]"
     Asks:     [open question] -> [who must answer]   (waiting + needs-info only; answer it with /self-org:project-triage needs-info)
     Caveat:   inferred from age + action-absence; no last-touched timestamp —
               if this is a legitimately slow long-horizon project, defer it.

   Action:
     [u] unstick      -> draft a next-action, then create_action(role_id, parent_project_id, description, status: "current")
     [a] archive      -> update_project(proj_xxx, status: "archived")
     [d] defer         -> no action; leave it as-is
     [q] quit          -> stop the sweep; everything not yet acted on stays untouched
   ```

   A `ready to close` project gets its own block:

   ```
   Ready to close  [N of M]

     [description excerpt]              (proj_xxx, owned by [Role] of [Circle])
     Verdict:  ready to close
     Signals:  DoD evidenced ([clause] -- [evidence]) · all actions completed ([count]) · note says outcome reached (text judgment: "[note line]")
     Also:     [stale or blocked signals, if any]
     Caveat:   the signals suggest done; only the role-holder signs out. Closing runs
               /self-org:close-project, which you type. This sweep writes nothing here.

   Action:
     [f] finish       -> name /self-org:close-project [project] for you to type; no write
     [d] defer        -> no action; leave it as-is
     [a] archive      -> update_project(proj_xxx, status: "archived")
     More options:
     [u] unstick      -> draft a next-action, then create_action(role_id, parent_project_id, description, status: "current")
     [q] quit         -> stop the sweep; everything not yet acted on stays untouched
   ```

   Recommend `[f]` when two or more signals fire. With one signal, make no recommendation: signal 3 alone is a text judgment, and signal 2 alone can be a project between actions. Never recommend `[a]` for this verdict.

   The keys follow `skills/shared/decision-keys.md`: each key has one meaning in every walk.

   **Picker first.** When the host offers a multiple-choice question tool, show this decision in it, per `skills/shared/decision-keys.md` Step 3: the verdict and one sentence of reason above, then the recommended key, the two likeliest other keys, and `More options`. The block above is the fallback for a host with no question tool.

   For `[u]`, draft the next-action *first* and show it, so the user confirms a concrete step rather than a blank promise — the same "make the next physical action explicit" discipline the rubric's A2 test applies.

6. **Apply the user's decision:**
   - `[u]` — `glassfrog_create_action` with `parent_project_id` (this project), the owning `role_id`, the drafted `description`, and `status: "current"`. Trust the returned id as the same-session confirmation — do **not** list-back to verify (same propagation caveat as tensions).
   - `[a]` — `glassfrog_update_project(project_id, status: "archived")`. This is the one lifecycle write the sweep performs.
   - `[f]` — **no write.** Name `/self-org:close-project <project>` for the user to type, then go on to the next item. The sweep does not start the command and does not set `status: "completed"`: `/self-org:close-project` is user-only, and it owns the sign-out, the carry-overs and the after-action review.
   - Surface any write failure honestly — never swallow it: *"I couldn't apply that — GlassFrog returned [error]. The draft is still here; retry or adjust?"*

7. **Summarize at the end.** Projects swept; stale, blocked and ready-to-close counts; next-actions drafted; projects archived; projects named for `/self-org:close-project`; items deferred.

## Behaviour

- **Per-item decision — never batched.** Each project is its own confirm. `[q]` stops the whole sweep; everything not yet acted on stays untouched.
- **Never auto-archive.** Archiving always requires an explicit per-item keystroke. The heuristic decides what to *surface*; only the human decides what to retire.
- **Conservative bias.** When a `stale` verdict is thin (action-less but recent, or a plausibly-slow long-horizon outcome), lean toward recommending `[u]` or `[d]` over `[a]`. Retiring a live-but-slow project is the costly false positive; leaving a dead one one more cycle is cheap.
- **Ready to close is read-only.** The sweep never writes for a `ready to close` project when the user picks `[f]`, and never starts `/self-org:close-project`. It names the command; the user types it.
- **Archive over delete — always.** The sweep never calls `glassfrog_delete_project`. Archive is the soft-collapse; a mistakenly-archived project is recoverable, a deleted one is not.
- **Degrade gracefully.** If a read tool is unavailable on an older MCP server, name the constraint and sweep with what you have (*"Your GlassFrog MCP server doesn't return actions inline yet — I can't detect the no-action signal, so I'll flag on age and `waiting` status only, less reliably."*).

## What this command does NOT do

- It does **not** delete projects. Archive (`status: "archived"`) is the only collapse mechanism.
- It does **not** edit project descriptions, re-frame outcomes, re-assign roles, or make governance changes — those are `/self-org:project-review`'s job. This sweep is lifecycle-only: restart it, or retire it.
- It does **not** auto-archive, batch, or act without a per-item human keystroke.
- It does **not** invent a last-touched timestamp. It infers staleness and says so.
- It does **not** close a project. It never sets `status: "completed"` and never starts `/self-org:close-project`; for a `ready to close` project it names that command for the user to type.
- It does **not** read a past-tense title as done. Status lives in the status field; the note and the actions are the only evidence.

### Deliberate divergence from `/self-org:project-review`

`/self-org:project-review` refuses to call `glassfrog_update_project` at all — there, archive is an *advisory draft* the human applies themselves, to protect the role-filler's authorship of their own project *wording*. **This sweep diverges on purpose:** it performs `update_project(status: "archived")` on per-item confirm. Archiving is a *lifecycle transition*, not a rewrite of the role-filler's words, and lifecycle management is this command's entire reason to exist. Re-energize (`create_action`) is additive and matches project-review exactly. Do not "reconcile" the two surfaces by making this sweep advisory-only — the difference is the design.

## Scheduling

This sweep can run as a scheduled, draft-only **agentic routine** so stall-catching stops depending on anyone remembering to run it. The routine assembles a stalled-project review *packet* to the routine ledger for the session-start hook to surface; it never archives or drafts actions itself — those writes stay behind this command's per-item confirm. See `skills/self-org-secretary/references/stalled-sweep-routine.md` for the routine content and `/self-org:routines register stalled-sweep <circle>` to turn it on.
