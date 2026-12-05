---
description: Sweep a role's or circle's GlassFrog projects for stall, for empty projects and for finished work. Shows each finding as a card with its GlassFrog link. Offers per item to re-energize (draft a next-action) or archive a stale or blocked project. For a project that holds only its title, asks for sources first, then offers an interview, an edit in GlassFrog, or an honest route; never recommends archive. Names /self-org:close-project for finished work, with no write. Per-item confirm.
argument-hint: ['scope: "mine" | "recent" | circle name, optional; default "mine"']
disable-model-invocation: true
---

# /self-org:project-sweep

Back-of-loop lifecycle sweep for GlassFrog **projects**. It surfaces projects that have stopped moving and offers, one at a time, to **re-energize** them (draft a concrete next-action) or **archive** them (`status: "archived"` — the soft-collapse the plugin prefers over deletion). It also surfaces projects that look **ready to close** and names `/self-org:close-project` for the user to type; for those it writes nothing. A project that holds only its title is **empty**: the sweep cannot judge it, so it asks for sources and offers ways to fill it in instead of recommending archive. It is the "suspenders" of the project-triage effort: the guardrail keeps new projects well-formed and the review panel audits their form, but neither watches for *decay over time* — this does.

This is the project-side twin of `/self-org:tension-sweep` (which sweeps filed tensions). Where that sweep dedups, this one re-energizes or retires.

Load the rubric `skills/shared/project-well-formedness.md` at the start — it defines the `stale`, `empty`, `blocked` and `ready-to-close` states this sweep emits (states it reserves specifically for this sweep) and the closed project-status enum. This command owns the *detection* logic that produces those states; the rubric owns their meaning.

## What this command does

1. **Resolve actor + role roster.** Follow `skills/shared/actor-and-role-resolution.md` Steps 1-2: `glassfrog_get_me`, then `glassfrog_list_my_roles`.

2. **Resolve scope from $ARGUMENTS.** Default is `mine`:
   - `mine` (default) — the actor's own `current` projects across every role they fill. For each role, `glassfrog_list_role_projects(role_id, status: "current", include: ["actions"], include_legacy_id: true)`.
   - `recent` — the same set, restricted to projects whose `created_at` is older than the age threshold (the corroboration signal, surfaced explicitly so the user sees *why* each qualifies).
   - A circle name — that circle's projects across its roles: `list_role_projects(role_id, include: ["actions"], include_legacy_id: true)` per role plus `glassfrog_list_sub_projects` for the recursive view.

   `include_legacy_id: true` makes GlassFrog Extended return each project's `web_url`, the link the card in step 5 prints (`skills/shared/glassfrog-id-and-url-resolution.md`). `glassfrog_list_sub_projects` does not take that argument, so its records carry no link.

   **Why the default is `mine`, not `session`:** the tension twin defaults to `session` because tensions are filed into an in-conversation cache. Projects have no such cache — they live only in GlassFrog. So the project analog of "the things in front of me right now" is `mine`: the actor's own current projects.

   Also read each role's `status: "waiting"` projects, with `include: ["actions"]` and `include_legacy_id: true` — the `blocked` signal (step 4) lives there, a `current`-only load would miss it, and the `ready to close` signals read a waiting project's actions too.

   Page every list call above to the end per `skills/shared/paged-list-reads.md` Step 1, with the same arguments on every page. The staleness heuristic in step 4 reads an absence (no next action), so it runs only on the whole list (Step 2 of that file).

   If a target can't be resolved (actor fills no role in the named circle, no projects found), name the constraint honestly and stop.

3. **Load each project with its actions.** The `include: ["actions"]` parameter returns the project's attached actions inline — this is what lets the sweep see whether a next-action exists without a second call per project.

4. **Apply the staleness heuristic** (the detection logic; the rubric reserves the states, this command produces them):

   - **`empty`:** a `current` project that holds only its title. All four of these must hold:
     1. **The note is empty.** Ignore lines that tools wrote: a `Triage <ts>:` line from `/self-org:project-triage` and a `Source:` line. A note that holds only those lines counts as empty.
     2. **The description has no `DoD:` line.**
     3. **The project has zero actions.**
     4. **The title fails the rubric's A1 outcome test** (`skills/shared/project-well-formedness.md`, A1): it names an activity or a topic, not an end-state. This is a **text judgment**, and the finding labels it so. GlassFrog stores the title as the description, so this test is what separates a bare title ("Website stuff") from a title that already says what done looks like ("Published the 2027 pricing page"). A title that passes A1 is not `empty`; with no actions it is `stale`.

     `empty` is about missing information, not a missing next action. The rubric defines the state; this step detects it.
   - **`stale` — primary signal:** a `current` project with **zero attached actions**. This is rubric dimension A2 restated: *a project without a next-action is stalled by definition.* No-action is the trigger.
   - **Age — corroborating only:** an old `created_at` (default **90 days**; override via the scope/threshold argument) *raises confidence* and is shown in the finding, but **never trips `stale` on its own.** A project with a live next-action is not stale no matter how old it is; an action-less project two weeks old is a weaker `stale` than an action-less project a year old, and the finding says so.
   - **`blocked`:** `status: "waiting"` — a first-class signal the rubric reserves for this sweep. Present it as `blocked`, not `stale`: the project isn't neglected, it's waiting on something. The re-energize/archive offer still applies (the dependency may be dead), but the framing is different.
     When a `waiting` project carries the `needs-info` triage tag, or its last triage line routes `needs-info`, it is waiting on an answer `/self-org:project-triage` recorded (ADR-0022). Show that line's question and who must answer, and point to `/self-org:project-triage needs-info`, which records the answer and moves the project back to `current`. `[u]` here adds an action but leaves the project `waiting`; only the resolution mode moves it.
   - **`ready to close`:** a `current` or `waiting` project that shows one or more of these signals. Each signal reads only data the sweep already loaded.
     1. **DoD evidenced.** The description has a trailing `DoD:` line, and every clause in it has evidence. Split the clauses and judge the evidence by `skills/shared/project-close-flow.md` Step 2, points 1 and 3, so the sweep and the close flow agree on what evidence is. The user's own statement does not count here: the sweep has not asked for it. A project with no `DoD:` line does not get this signal. (The close flow's rule that the description is then the one clause is a sign-out rule, not a detection rule.)
     2. **All actions completed.** The project has **one or more** actions and every one is `completed`. A project with **zero** actions never gets this signal: zero actions is the `stale` signal above, not finished work.
     3. **Note says the outcome is reached.** A line in the project's note says the outcome is reached, shipped or done. This is a **text judgment**, and the finding labels it so. Read the note only. A past-tense **title** is never a signal: past tense is how Holacracy practice names projects, not a status.
   - **Precedence.** One verdict per project, in this order: `ready to close`, then `empty`, then `stale`, then `blocked`. When `ready to close` fires on a project that is also `stale` or `blocked`, the verdict is `ready to close`. The finding still lists the stale or blocked signals, so nothing is hidden. Reason: a finished project needs the sign-out and the after-action review in `/self-org:close-project`, and `[a] archive` would skip them. An `empty` project is never also `stale` in the finding: the stalled offer (draft a next action) needs an outcome the project does not yet have.
   - **Exempt — never flagged:** `status: "someday"` and `status: "scheduled"`. These are *deliberately* not-now; treating them as stalled would punish correct backlog hygiene.

   **Be honest about the heuristic.** GlassFrog exposes **no last-touched timestamp** for a project. Staleness here is *inferred* from `created_at` plus action-absence — it cannot see a project that was actively discussed yesterday but never had an action attached. Say this out loud when presenting findings: a long-horizon project (a multi-quarter outcome that legitimately moves slowly) can look identical to an abandoned one. The user's per-item judgment is the real filter; the heuristic only decides what to *show* them.

5. **Present flagged projects to the user one at a time.** Every finding opens with the **project card**, printed as plain text before any picker so it stays readable after the picker closes:

   ```
     Project:  [title]
     Link:     [web_url]
     Status:   [status] · owned by [Role] of [Circle]
     Created:  [date] (~[age])
     Note:     [note excerpt] | none
     DoD:      [DoD line] | none
     Actions:  [open count] open of [total] | none
   ```

   - A blank field prints `none`. Never leave a line out: a missing line hides the gap the card exists to show.
   - **Link.** Print the record's `web_url` exactly as returned; never build a URL from an id. When the record has no `web_url` (a project read through `glassfrog_list_sub_projects`), call `glassfrog_get_project(project_id, include_legacy_id: true)` first. When that also returns none (the Official GlassFrog MCP server, or after `include_legacy_id` retires), print this line instead: `No link: this GlassFrog server does not return project links.`
   - The card replaces the old one-line project header in each block below; do not print both.

   ```
   Stalled project  [N of M]

     [project card]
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

     [project card]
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

   An `empty` project gets its own block. It runs in three parts: the card and a heads-up, then the sources question, then the decision.

   ```
   Empty project  [N of M]

     [project card]
     Verdict:  empty
     Empty: this project holds only its title, so there is nothing to judge it by.
     Signals:  no note · no DoD line · no actions · title names an activity or topic (text judgment, rubric A1)

   Do you have the resources to explain what this was meant to represent?
   ```

   **The sources question is plain text, not a picker,** and it is asked on every `empty` project. It asks for sources (notes, a meeting record, a person who knows), not memory alone. Read the reply as one of three classes, and say in one line above the decision how you read it (for example *"You named a meeting record, so the interview is first."*):

   - **has sources** — the reply points at notes, a record, or a person who knows. A person named as the one who knows is carried into `[b]` below.
   - **none** — nobody at hand can say.
   - **outcome reached** — the sources show the work is done.

   The class only picks the recommended option. Every option below stays in the decision, so a wrong reading costs one extra pick, never a wrong write.

   ```
   Action:
     [i] interview      -> dispatch project-capture for this project; it writes a note, a DoD line and a first action only on your yes
     [g] edit yourself  -> open the link in GlassFrog, fill it in from the outline, type done; no write here
     [d] defer          -> no action; leave it as-is
     More options:
     [w] write          -> status "someday" (draft: current -> someday)
     [t] route tension  -> dispatch tension-capture with this finding
     [a] archive        -> update_project(proj_xxx, status: "archived")
     [b] needs info     -> name /self-org:project-triage [circle] for you to type; no write
     [f] finish         -> name /self-org:close-project [project] for you to type; no write
     [q] quit           -> stop the sweep; everything not yet acted on stays untouched
   ```

   - **Recommended option:** after **has sources**, `[i]`; after **none**, `[b]`; after **outcome reached**, `[f]`. Options 2 and 3 are `[g]` and `[d]`; the rest sit under `More options`.
   - **`[i]` only for the role's own filler.** Offer `[i]` only when the actor fills the project's owner role. For a role the actor does not fill, leave `[i]` out and recommend `[b]`: the interview would otherwise write words on another role-filler's project, and `[b]` names who must answer.
   - **Never recommend `[a]`** for this verdict. Archive stays in the list: the person may know the work is dead. But the sweep cannot judge a project that holds nothing.

   The keys follow `skills/shared/decision-keys.md`: each key has one meaning in every walk.

   **Picker first.** When the host offers a multiple-choice question tool, show this decision in it, per `skills/shared/decision-keys.md` Step 3: the verdict and one sentence of reason above, then the recommended key, the two likeliest other keys, and `More options`. The block above is the fallback for a host with no question tool.

   For `[u]`, draft the next-action *first* and show it, so the user confirms a concrete step rather than a blank promise — the same "make the next physical action explicit" discipline the rubric's A2 test applies.

6. **Apply the user's decision:**
   - `[u]` — `glassfrog_create_action` with `parent_project_id` (this project), the owning `role_id`, the drafted `description`, and `status: "current"`. Trust the returned id as the same-session confirmation — do **not** list-back to verify (same propagation caveat as tensions).
   - `[a]` — `glassfrog_update_project(project_id, status: "archived")`. This is the one lifecycle write the sweep performs.
   - `[f]` — **no write.** Name `/self-org:close-project <project>` for the user to type, then go on to the next item. The sweep does not start the command and does not set `status: "completed"`: `/self-org:close-project` is user-only, and it owns the sign-out, the carry-overs and the after-action review.

   For an `empty` project:

   - `[i]` — dispatch the `project-capture` subagent (`agents/project-capture.md`) in its **existing-project mode**, for this one project. Pass the project id, the owner role and circle from the record, the card as shown, and the user's reply to the sources question. The subagent asks for the outcome and a first next action, shows one confirmation block, and writes only on yes ([ADR-0031](../docs/adr/0031-the-sweep-elaborates-an-empty-project-through-project-capture.md)). When it returns:
     - **written** — say what it wrote, then go on to the next item.
     - **declined** — show this project's decision again, without the sources question.
     - **changed under us** (someone filled the note or added a `DoD:` line since the sweep read it) — the subagent wrote nothing and showed what is there now. Run step 4 on this project again and show its new finding, or say it is no longer flagged.
     - **partly written** — repeat which of the note, the `DoD:` line and the action were written, then go on.
   - `[g]` — **no write.** Show the link (or the no-link line) and this outline to paste in GlassFrog:

     ```
     Note:          what this project is for, and the sources that explain it
     Description:   keep the title; add a line  DoD: <the end-state that means done>
     First action:  the next physical step toward it
     ```

     Then wait. When the user types `done`, read this one project again with `glassfrog_get_project(project_id, include: ["actions"], include_legacy_id: true)` and run step 4 on it alone. If nothing flags, say it is no longer flagged. If another verdict flags (for example `stale`), show that block. If it is still `empty`, show this project's decision again, without the sources question.
   - `[b]` — **no write.** Name `/self-org:project-triage <circle>` for the user to type, and say this project comes up in that pass to be tagged `needs-info` (project-triage takes a circle, not one project). When the sources reply named a person who knows, say so: *"In that pass, record that it waits on [person]."* The sweep writes no triage tag: triage states belong to project-triage (ADR-0019).
   - `[w]` — `glassfrog_update_project(project_id, status: "someday")`: the draft the block showed. `someday` is exempt from this sweep, so the project stops coming up until someone moves it back.
   - `[t]` — dispatch the `tension-capture` subagent (`agents/tension-capture.md`) with this finding, for a project whose real issue is that nobody should own it here.
   - `[a]` and `[f]` — as for the other verdicts above.
   - Surface any write failure honestly — never swallow it: *"I couldn't apply that — GlassFrog returned [error]. The draft is still here; retry or adjust?"*

7. **Summarize at the end.** Projects swept; stale, empty, blocked and ready-to-close counts; next-actions drafted; projects archived; projects named for `/self-org:close-project`; items deferred. For empty projects, also say how each one ended: filled in by interview, edited in GlassFrog, moved to someday, routed as a tension, archived, named for `/self-org:project-triage`, or deferred.

## Behaviour

- **Per-item decision — never batched.** Each project is its own confirm. `[q]` stops the whole sweep; everything not yet acted on stays untouched.
- **Never auto-archive.** Archiving always requires an explicit per-item keystroke. The heuristic decides what to *surface*; only the human decides what to retire.
- **Conservative bias.** When a `stale` verdict is thin (action-less but recent, or a plausibly-slow long-horizon outcome), lean toward recommending `[u]` or `[d]` over `[a]`. Retiring a live-but-slow project is the costly false positive; leaving a dead one one more cycle is cheap. An `empty` project never gets `[a]` as its recommendation: there is nothing in it to judge.
- **Ready to close is read-only.** The sweep never writes for a `ready to close` project when the user picks `[f]`, and never starts `/self-org:close-project`. It names the command; the user types it.
- **Archive over delete — always.** The sweep never calls `glassfrog_delete_project`. Archive is the soft-collapse; a mistakenly-archived project is recoverable, a deleted one is not.
- **Degrade gracefully.** If a read tool is unavailable on an older MCP server, name the constraint and sweep with what you have (*"Your GlassFrog MCP server doesn't return actions inline yet — I can't detect the no-action signal, so I'll flag on age and `waiting` status only, less reliably."*).

## What this command does NOT do

- It does **not** delete projects. Archive (`status: "archived"`) is the only collapse mechanism.
- It does **not** edit project descriptions, re-frame outcomes, re-assign roles, or make governance changes — those are `/self-org:project-review`'s job. This sweep is lifecycle-only: restart it, or retire it. The one exception is an `empty` project: through the confirmed `[i]` interview, the `project-capture` subagent appends a note and a `DoD:` line and adds a first action. It never removes text and never rewrites the title ([ADR-0031](../docs/adr/0031-the-sweep-elaborates-an-empty-project-through-project-capture.md)).
- It does **not** write triage tags. For an empty project that nobody can explain, it names `/self-org:project-triage` (ADR-0019).
- It does **not** auto-archive, batch, or act without a per-item human keystroke.
- It does **not** invent a last-touched timestamp. It infers staleness and says so.
- It does **not** close a project. It never sets `status: "completed"` and never starts `/self-org:close-project`; for a `ready to close` project it names that command for the user to type.
- It does **not** read a past-tense title as done. Status lives in the status field; the note and the actions are the only evidence.

### Deliberate divergence from `/self-org:project-review`

`/self-org:project-review` refuses to call `glassfrog_update_project` at all — there, archive is an *advisory draft* the human applies themselves, to protect the role-filler's authorship of their own project *wording*. **This sweep diverges on purpose:** it performs `update_project(status: "archived")` on per-item confirm. Archiving is a *lifecycle transition*, not a rewrite of the role-filler's words, and lifecycle management is this command's entire reason to exist. Re-energize (`create_action`) is additive and matches project-review exactly. Do not "reconcile" the two surfaces by making this sweep advisory-only — the difference is the design.

## Scheduling

This sweep can run as a scheduled, draft-only **agentic routine** so stall-catching stops depending on anyone remembering to run it. The routine assembles a stalled-project review *packet* to the routine ledger for the session-start hook to surface; it never archives or drafts actions itself — those writes stay behind this command's per-item confirm. See `skills/self-org-secretary/references/stalled-sweep-routine.md` for the routine content and `/self-org:routines register stalled-sweep <circle>` to turn it on.
