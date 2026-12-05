# Project Close Flow -- Shared Reference

This document specifies the canonical **close flow** for one GlassFrog project: a sign-out against the project's definition of done (DoD), a decision for each open action, the close itself, a short after-action review (AAR), and a router that sends each learning to a tension or a role note. Loaded by:

- The `/self-org:close-project` command, the only surface that runs it today.

A later surface that closes a project (for example a flow session over several stages) loads this file. It never starts `/self-org:close-project`, because that command is user-only (CLAUDE.md, § Commands that write to GlassFrog are user-only).

This is the **Close** stage of the project row in `../../docs/surface-map.md`. It is not the hygiene close in `./project-triage-gates.md` Step 1: triage finds projects whose outcome was reached some time ago and closes them as part of a walk. This flow runs at the moment the role-holder says the work is finished, one project at a time, and keeps what the project taught.

---

## The Constitutional Safeguard

> **Draft and confirm only.** Do not call `glassfrog_update_project`, `glassfrog_update_action`, `glassfrog_create_action`, `glassfrog_create_role_project`, or `glassfrog_create_role_note` without an explicit human confirmation of the draft shown. One project per run; never batch. The role-holder judges what "done" means; the flow shows the evidence and never closes a project on its own judgment.

The project belongs to a role, and closing it is that role's own call. The flow is an assistant to the sign-out, not an auditor over it: a clause with no evidence is shown, and the role-holder chooses what happens to it.

**A past-tense title is not evidence.** Projects are titled in past tense as a Holacracy convention. Status lives only in the status field. Never count a title as proof that the outcome was reached (`./project-triage-gates.md` Step 1 states the same rule).

---

## Step 1 -- Resolve the project and its role

1. **Resolve the actor and the roles the actor fills** per `./actor-and-role-resolution.md` Steps 1-2. Use the bounded call shape in Step 2; do not restate it here.
2. **Find the project.**
   - An id (`proj_...`) or a GlassFrog project URL: call `glassfrog_get_project(project_id)`.
   - Text: call `glassfrog_list_my_projects` with no `status` filter, paged to the end per `./paged-list-reads.md` Step 1, keep the projects that are `current` or `waiting`, and compare the text with each one's description. The filter takes one value, so a `current` filter would hide a `waiting` project. One match: use it. Several: ask which one, in the host's question tool. None: say so and stop.
3. **Check the status.** A project that is not `current` or `waiting` is already closed (`completed`, `archived`, `cancelled`) or not started (`scheduled`, `someday`). Say so in one line and stop. Write nothing.
4. **Check the role.** The project's `role_id` must be a role the actor fills. If it is not, the close is the other role's call: draft the sign-out for its filler (Steps 2-3 as text), write nothing, and stop.
5. **Read the evidence once.** Read the project's `note`. Call `glassfrog_list_role_actions(role_id)`, page it to the end per `./paged-list-reads.md` Step 1, and keep the actions whose `parent_project_id` is this project. A role can hold more actions than one page, so the action that proves a clause, or an open action the close must decide, can be on a later page.

Announce the context in the first response, for example: *"Closing **Volunteer rota published** on **Operations Steward of Example Circle**."*

## Step 2 -- Sign out each DoD clause

1. **Find the clauses.** Read the trailing `DoD:` line of the description (the DoD-as-body convention in `./project-well-formedness.md` and `./project-capture-flow.md` Step 4). Split it into clauses at semicolons, or at list markers when it is a list. A `DoD:` line with no separator is one clause.
2. **No DoD line.** Treat the description itself as the single clause: "the outcome the description names is true."
3. **Find evidence for each clause.** Evidence is one of:
   - a line in the project's note that says the clause is true;
   - a `completed` action on the project whose description does the work the clause names;
   - the user's own statement in this session that the clause is true.

   Nothing else is evidence. A `current` action is work still to do, not evidence.

   Search the actions from every page of the Step 1 read. "No evidence" is an absence, and `./paged-list-reads.md` Step 2 allows an absence only from the whole list. If a page of that read failed, say so above the sign-out: a clause shown as `no evidence` may have its evidence on the page that did not load.
4. **Show the sign-out** as one block, one line per clause:

   ```
   Sign-out: <project description>
     1. <clause>   met   -- <evidence, in a few words>
     2. <clause>   no evidence
   Open actions on this project: <n>, listed below | none
   ```

   List each `current` action on the project by its description. Point 6 decides each one before the close.
5. **Decide each clause with no evidence.** Show one decision per clause, in the host's question tool per `./decision-keys.md` Step 3. Make no recommendation: the role-holder judges done. The keys:

   ```
   Clause 2: <clause>
   [o] carry over   -- draft a new action or project for this clause on the same role
   [w] write        -- record a waiver line: this clause is waived, and why
   [q] quit         -- stop the close; the project stays as it is
   ```

   A typed answer that gives evidence ("the rota went out on Monday") is evidence: mark the clause met and move on.

   - **`[o] carry over`.** Draft one item on the same role. Draft an **action** when the clause is one physical step, and a **project** when it is an outcome that needs more than one step. Leave `parent_project_id` unset, because the project is closing. Show the draft with `[y] yes  [e] edit  [n] no`. On `[y]`, write it:

     ```
     glassfrog_create_action(role_id, description, status: "current")
     glassfrog_create_role_project(role_id, description, status: "current", note: "Carried over from <closing project> -- <clause>")
     ```

     Keep the returned id for the close note line (Step 3). On `[n]`, show the clause decision again.
   - **`[w] write`.** Ask for the reason in one line, then draft the waiver line `Close <timestamp>: waived -- <clause> (<reason>)`. On the user's confirmation, append it to the project's note with `glassfrog_update_project(project_id, note: <old note + line>)`. Read the note first; never overwrite it.
   - **`[q] quit`.** Stop. Write nothing further. The project keeps its status, and every write already confirmed in this run stays. Say what was written, if anything, and end the run.

6. **Decide each open action.** After the clauses, show one decision for each `current` action whose `parent_project_id` is this project, in the host's question tool per `./decision-keys.md` Step 3. An action left `current` under a `completed` project drops out of view, so every open action gets a decision. Make no recommendation: the role-holder knows whether the work was done, is still needed, or was dropped. The keys:

   ```
   Open action: <action description>
   [c] complete  -- the work is done: set the action to completed
   [l] unlink    -- the work is still needed: clear its parent project; it stays current on the same role
   [a] archive   -- the work is dropped: set the action to archived
   [q] quit      -- stop the close; the project stays as it is
   ```

   Show the write for the key chosen with `[y] yes  [n] no`. On `[y]`, write it:

   ```
   glassfrog_update_action(action_id, status: "completed")       # [c]
   glassfrog_update_action(action_id, parent_project_id: null)   # [l]
   glassfrog_update_action(action_id, status: "archived")        # [a]
   ```

   `parent_project_id: null` is how the server unlinks an action from its parent project; the action keeps its role and its `current` status. On `[n]`, show the action decision again. On `[q]`, stop as for a clause.

**Order of writes.** Every carry-over and every open-action decision is written before the close in Step 3. A failed write therefore never leaves a closed project with a lost clause or an orphaned action. If a write fails, report the error, keep the draft, and show that decision again.

## Step 3 -- Close the project

When every clause is met, carried over, or waived, and every open action is decided, draft the close:

```
Project:   <description>
Status:    current -> completed
Note line: Close <timestamp>: completed -- <evidence summary>[; carried over: <ids>][; waived: <n> clause(s)][; actions: <n> completed, <n> unlinked, <n> archived]

[c] complete  [q] quit
```

- **`[c] complete`.** Write one call, note and status together:

  ```
  glassfrog_update_project(project_id, note: <old note + note line>, status: "completed")
  ```

  Read the note first; never overwrite it.
- **`[q] quit`.** Stop as in Step 2.

**The timestamp** is UTC, to the minute, from a real clock at write time, as in `./project-triage-gates.md` Step 6. Never copy it from a draft or an example.

**Status is `completed`, never `archived`.** A project the role drops without reaching its outcome is archived, and that path stays with `/self-org:project-triage` ([ADR-0019](../../docs/adr/0019-the-triage-state-vocabulary-lives-in-the-plugin.md)). If the user says the outcome was dropped, not reached, say so and name `/self-org:project-triage` for them to run. Do not start it.

If the write fails, report the error plainly. The project is still open, and the carry-overs and action decisions from Step 2 stay written.

## Step 4 -- Ask the after-action review

After a successful close, ask the three AAR questions in **one** message:

1. What did you plan, and what happened?
2. Why was there a gap, if there was one?
3. What will you keep, and what will you change, next time?

The user can answer in a few words, or say there is nothing to keep. An answer of "nothing" goes straight to Step 6. Do not ask again, and do not suggest learnings the user did not state.

## Step 5 -- Route each learning

1. **Find the learnings.** Each distinct point the user named in question 2 or 3 is one learning. Restate each one in one line, in the user's words.
2. **Decide each learning.** Show one decision per learning, in the host's question tool per `./decision-keys.md` Step 3:

   ```
   Learning: <one line>
   [t] route tension  -- the gap is in the organization: a role, an accountability, a policy, or another circle
   [w] write          -- keep it on this role's record, in the close note for the role
   [s] skip           -- route it nowhere
   ```

   Recommend `[t] route tension` when the learning names a gap that the role cannot fix with its own authority. Recommend `[w] write` when it is a practice this role will keep or change. Otherwise make no recommendation.
3. **A tension route** dispatches the `tension-capture` subagent with the learning as the seed and the project's role as the sensing role. The subagent drafts the tension and files it only after the user confirms (`./tension-capture-flow.md`). This flow never starts `/self-org:sense-tension`, which is user-only.
4. **The role note.** When at least one learning was routed with `[w] write`, draft **one** role note for the run:

   - **Title:** `<YYYY-MM-DD> — close: <project description, about 60 characters>`, in the actor's local date.
   - **Body:** a link to the project (its `web_url`, or its description and id), the evidence for each clause, the carry-overs and waivers, and one bullet per learning routed here.

   Show it with `[y] yes  [e] edit  [n] no`. On `[y]`, write it with `glassfrog_create_role_note(role_id, title, body)`.
5. **No learning routed.** When every learning is skipped, or there were none, write nothing more and give no warning. Routing nothing is a valid result.

## Step 6 -- Summarize

End with one compact block:

```
Closed:        <description excerpt>  (completed)
Carried over:  <id and excerpt per item | none>
Waived:        <clause per waiver | none>
Open actions:  <n> completed, <n> unlinked, <n> archived | none
Learnings:     <n> to a tension, <n> in the role note, <n> skipped | none
```

Then return to the conversation.

---

## What the Flow Does NOT Do

- **No auto-close.** Every write passes a confirmation of the draft shown.
- **No batch.** One project per run.
- **No archive.** Status is `completed` or unchanged. Archive stays with `/self-org:project-triage` (ADR-0019).
- **No open action left under the closed project.** Each one is completed, unlinked, or archived by the role-holder's choice before the close; the flow never picks for them.
- **No goal or target update.** A progress update on the project's goal is deferred.
- **No checklist-item, metric, or GlassFrog-skill sink.** Learnings go to a tension, the role note, or nowhere.
- **No user-only command started.** A tension goes through the `tension-capture` subagent; triage is named for the user to type.
- **No deletion.** `glassfrog_delete_project` is out of scope.

---

## When GlassFrog Is Not Connected

Say so. Do not invent a `role_id` or a project id. Offer to run the sign-out and the AAR as text: the user gives the project description, its DoD line, and the evidence, and the flow drafts the close note line, the carry-over items, and the role note for the user to enter in GlassFrog by hand.
