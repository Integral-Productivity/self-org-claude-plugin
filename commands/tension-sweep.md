---
description: Sweep recent or session-filed tensions for supersession (Step 4 of triage-gates). For each pair where one tension subsumes another, offer to archive the subsumed one or merge specifics into the surviving body.
argument-hint: ['scope: "session" | "recent" | circle name, optional; default "session"']
disable-model-invocation: true
---

# /self-org:tension-sweep

End-of-session deduplication for filed tensions. Applies the supersession test from `skills/shared/triage-gates.md` Step 4 — *"would the tension still exist if the other were resolved?"* — to pairs of tensions in scope, and offers to archive or merge subsumed ones.

This command is also offered implicitly by the `self-org-ai-governance` skill when Claude detects session-closing signals ("done for now", "that's it for today"). Invoking it explicitly is an override or a manual trigger.

## What this command does

1. **Resolve scope from $ARGUMENTS.** Default is `session`: tensions filed during the current Claude session via the session-tension cache populated by the `tension-capture` subagent at Step 7 of `skills/shared/tension-capture-flow.md`. Alternatives:
   - `recent` -> tensions with `status: "unprocessed"` on any role the actor fills (roster resolved per `skills/shared/actor-and-role-resolution.md` Steps 1-2, then per-role `glassfrog_list_role_tensions`).
   - A circle name -> unprocessed tensions on roles the actor fills in that circle, via `list_role_tensions`.

   **Why the default is `session`:** `glassfrog_list_role_tensions` is unreliable for same-session reads (propagation/scoping). Tensions filed earlier in this Claude session may not appear in a fresh `list_role_tensions` call. The session-tension cache is the only reliable source for fresh tensions; using it for the default sweep is what lets the implicit session-close offer actually find the tensions it just filed.

2. **Load the in-scope tensions.**
   - For `session`: read the in-conversation session-tension cache. Each cache entry has `{ tension_id, role_id, role_name, circle_name, body, suggested_venue, filed_at }`.
   - For `recent` or a named circle: resolve the roster per `skills/shared/actor-and-role-resolution.md` Steps 1-2, then `glassfrog_list_role_tensions(role_id, status: "unprocessed")` per role, each paged to the end per `skills/shared/paged-list-reads.md` Step 1, and aggregate.

3. **Apply the supersession test** (`skills/shared/triage-gates.md` Step 4) across all candidate pairs:
   - For each pair (A, B), ask: "Would Tension A still be a felt gap if Tension B were resolved?"
   - If no -> A is superseded by B. Flag the pair.
   - If yes for both directions -> both stand; do not flag.

4. **Present flagged pairs to the user one at a time:**

   ```
   Supersession candidate

     Surviving:  [B body excerpt]    (ten_yyy on [Role/Circle])
     Subsumed:   [A body excerpt]    (ten_xxx on [Role/Circle])

   Rationale: [why A appears subsumed by B]

   Action:
     [a] archive A   -> update_tension(ten_xxx, status: "archived")
     [m] merge into B -> update_tension(ten_yyy, body: "<original B body>\n\nAlso: <A specifics>") and archive A
     [k] keep both    -> no action
     [x] exchange A and B (subsume B into A) -> swap roles, retry
   ```

   The keys follow `skills/shared/decision-keys.md`: each key has one meaning in every walk.

   **Picker first.** When the host offers a multiple-choice question tool, show this decision in it, per `skills/shared/decision-keys.md` Step 3: the verdict and one sentence of reason above, then the recommended key, the two likeliest other keys, and `More options`. The block above is the fallback for a host with no question tool.

5. **Apply the user's decision** via `glassfrog_update_tension` calls. For `m` (merge), the merge is two calls: update B's body, then archive A.
6. **Summarize at the end.** Number of pairs detected, number archived, number merged, number kept.

## Behaviour

- **Per-pair decision.** Never batched. The user can quit at any time and remaining pairs are left alone.
- **Conservative bias.** When in doubt, recommend keeping both. Two tensions describing the same gap from different angles can both be useful for the role-filler's own clarity; only collapse when one truly subsumes the other.
- **Asymmetric pairs only.** Supersession is directional: A subsumed by B is not the same as B subsumed by A. The command surfaces the directional pair; the user can flip it with `r`.
- **Cross-circle supersession is rare but valid.** A tension on one role can sometimes be made moot by a tension on a sister role in another circle. The sweep does not artificially limit to one circle unless the user scopes it.
- **Grounding.** The test is the plugin's, by analogy with Constitution v5.0 S.5.3.2(c): an objection counts only if the concern "does not already exist even in the absence of the Proposal". The same independence logic transposes to whether two tensions in an inbox are independent. The Constitution itself does not rule on supersession between tensions.

## When the implicit offer fires

The `self-org-ai-governance` skill teaches Claude to recognize session-closing signals — "done for now", "that's it", "closing out", "wrapping up" — and offer the sweep before retro/closing:

> *"Before we close, would you like me to sweep the tensions filed this session for supersession?"*

If the user assents, this command runs with default scope (`session`). If they decline, no action. The implicit offer is silent when the session-tension cache is empty.

## What this command does NOT do

- It does not delete tensions. Archive is the only collapse mechanism.
- It does not process tensions (`status: "processed"`) — that's for `/self-org:tension-triage` and only for catch-up of tensions actually worked in meetings.
- It does not file new tensions; if the sweep surfaces a *meta*-tension ("the inbox keeps getting these overlapping items because [structural reason]"), this command will note it but not file it — that's a job for `/self-org:sense-tension` afterwards.
- It does not run automatically. Implicit offer + explicit command, both opt-in.
