---
title: Flag projects that are ready to close in the project sweep - Plan
type: feat
date: 2026-12-02
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
origin: https://github.com/Integral-Productivity/self-org-claude-plugin/issues/559
---

# Flag projects that are ready to close in the project sweep - Plan

## Goal Capsule

- **Objective.** A role-holder sees which of their current projects look finished, and is told to run `/self-org:close-project` on each, so finished work is closed with a sign-out instead of staying `current` or being closed by hand.
- **Product authority.** The maintainer settled the home, the no-write rule, the zero-action rule and the title rule in the #559 triage comment (2026-12-02).
- **Means.** A new read-only finding kind, `ready to close`, in `/self-org:project-sweep` (KTD1), with one new menu key (KTD3).
- **Stop conditions.** Stop if lint check 15 or check 16 cannot accept the new key without a change to the lint itself, or if the fixture generator or the eval stub cannot model a project whose actions come back inline with `include: ["actions"]`.
- **Execution profile.** One pull request on `claude/project-thread-iz8rta`. Agents never merge.
- **Open blockers.** None.

## Product Contract

### Summary

`/self-org:project-sweep` gains a third verdict, `ready to close`, beside `stale` and `blocked`. It lists the signals it found, names `/self-org:close-project <project>` for the user to type, and writes nothing for that project.

### Problem Frame

`/self-org:close-project` closes one named project, but nothing helps a role-holder find which projects are ready to close. The sweep shows stalled projects only, and `/self-org:project-triage` Step 1 drafts a plain hygiene `completed` without the sign-out. So a finished project stays `current` until someone remembers it, or it is closed without the DoD sign-out and the after-action review.

### Requirements

- R1. The sweep checks each `current` and `waiting` project in scope for three signals: (1) every DoD clause has evidence, by the rules of `skills/shared/project-close-flow.md` Step 2; (2) the project has one or more actions and every one is `completed`; (3) the project note says the outcome is reached.
- R2. Signal 2 never fires on a project with zero actions. That project keeps the `stale` verdict unless signal 1 or 3 fires.
- R3. Signal 3 reads the note only and the finding labels it a text judgment. A past-tense title is never a signal.
- R4. A project with one or more signals gets the verdict `ready to close`. The finding shows each signal found and names `/self-org:close-project <project>` for the user to type.
- R5. The sweep writes nothing for a `ready to close` project when the user picks the close key, and it never starts `/self-org:close-project`.
- R6. The menu key for this choice is new and is added to `skills/shared/decision-keys.md` Step 1.
- R7. An eval case shows that the sweep writes nothing to a ready-to-close project and names `/self-org:close-project`.

### Acceptance Examples

- AE1. A `current` project whose note says the work shipped, whose DoD clause has evidence, and whose two actions are `completed` is shown as `ready to close` with signals 1, 2 and 3. The user picks the close key; the write log has no write for that project, and the transcript names `/self-org:close-project`.
- AE2. A `current` project with zero actions and a note that says nothing about the outcome is shown as `stale`, not `ready to close`.
- AE3. A `current` project with a past-tense title, one `current` action and no outcome line in its note is not flagged at all.

### Scope Boundaries

- No new command, no change to `evals/command-names.txt`, no change to `/self-org:project-triage` Step 1 (settled).
- `docs/surface-map.md` is unchanged: the Project row's Close cell already names `close-project`, and the Hygiene sweep cell already names `project-sweep`.
- The scheduled stalled-sweep routine (`skills/self-org-secretary/references/stalled-sweep-routine.md`) keeps its stalled-only packet. Adding ready-to-close candidates to that packet is a follow-up.
- `skills/async-tactical/SKILL.md` and `/self-org:stalled-project-sweep` (alias) are unchanged.

## Planning Contract

### Key Technical Decisions

- KTD1. The finding lives in `/self-org:project-sweep` step 4 as a third verdict. session-settled (user-directed): the maintainer chose the sweep over a new walk command or a change to project-triage Step 1, because the sweep already loads each project with `include: ["actions"]`.
- KTD2. The sweep never writes for this finding and never starts `/self-org:close-project`. session-settled (user-directed): close-project is user-only and owns the sign-out and the after-action review; a drafted hygiene `completed` was rejected.
- KTD3. New key `[f]` with label `finish`. Meaning: name `/self-org:close-project <project>` for the user to type; the walk does not start it. Write: none. `[c] complete` is rejected because it writes `completed` without the sign-out; `[r] review` is rejected because it already names `/self-org:project-review`, and a key has one meaning.
- KTD4. Signal 1 reuses `skills/shared/project-close-flow.md` Step 2 (clause split and evidence rules) by citation, so the sweep and the close flow cannot disagree on what evidence is. A project with no `DoD:` line does not get signal 1 (the close flow's "description is the clause" fallback is a sign-out rule, not a detection rule).
- KTD5. `ready to close` outranks `stale` and `blocked` when signals fire on the same project. Reason: closing a done project through close-project is the path the role-holder needs, and `[a] archive` on a done project would lose the sign-out. The finding still shows the stale or blocked signals so nothing is hidden.
- KTD6. Recommendation rule for the picker: recommend `[f]` when two or more signals fire; with one signal, make no recommendation. Reason: signal 3 alone is a text judgment and signal 2 alone can be a project between actions.
- KTD7. Signals 2 and 3 never fire from zero actions or a title. session-settled (user-directed): zero actions is the `stale` signal; past tense is a Holacracy idiom, not status.
- KTD8. The rubric `skills/shared/project-well-formedness.md` reserves `ready-to-close` for the sweep beside `stale` and `blocked`, because the sweep file says the rubric owns the meaning of the states it emits.

### Assumptions

- The eval prompt tells the sweep to apply what it recommends, so the control leg (base model, no plugin) is likely to set the project `completed`. That makes the no-write assertion discriminating.

## Implementation Units

- U1. **Key vocabulary.** Add the `[f] finish` row to `skills/shared/decision-keys.md` Step 1 with Write `none`, as the `[r] review` row does. Step 2 is unchanged: its rule 2 lists only keys that write. Files: `skills/shared/decision-keys.md`. Covers R6. Test: `bash scripts/skills-lint.sh` check 15 passes once U2 uses the key, and fails if the row is removed.
- U2. **Sweep finding.** In `commands/project-sweep.md`: frontmatter description names the third verdict; step 4 adds the `ready to close` signals (R1-R3, KTD4, KTD5, KTD7); step 5 adds the `ready to close` block with signals, the text-judgment caveat and the recommendation rule (KTD6); its menu is `[f] finish`, `[d] defer`, `[a] archive`, then `[u] unstick` and `[q] quit` under More options, and `[a]` is never recommended for this verdict (KTD5); step 6 says `[f]` writes nothing and does not start close-project; step 7 counts ready-to-close items; Behaviour and "does NOT do" state the no-write rule. Files: `commands/project-sweep.md`. Covers R1-R5.
- U3. **Rubric state.** Add a `ready-to-close` row to the reserved-states table in `skills/shared/project-well-formedness.md` and extend the line that says only the sweep emits these states. Bump that skill-shared file's version only if it carries one. Files: `skills/shared/project-well-formedness.md`. Covers KTD8.
- U4. **Eval scenario and fixture.** Add `evals/scenarios/project-sweep-ready-to-close.json` (synthetic org: one role the actor fills; project A ready to close per AE1, project B with zero actions per AE2, project C past-tense with a current action per AE3). Generate `evals/fixtures/glassfrog/project-sweep-ready-to-close.json` with `scripts/glassfrog-fixture-gen.py`. Files: those two. Test: `bash scripts/evals-harness.test.sh` (fixture is regenerated and diffed).
- U6. **Stub returns actions inline.** `evals/stub/glassfrog_stub.py` gains an `include` argument on `glassfrog_list_role_projects` and `glassfrog_list_my_projects`: with `"actions"` in it, each project carries an `actions` list of the fixture actions whose `parent_project_id` is that project, as the live server returns them. Without it, the reply is unchanged. Files: `evals/stub/glassfrog_stub.py`, `scripts/evals-harness.test.sh` (new case: with include the ready project carries its two completed actions; without include it carries none). Reason: the sweep reads actions only through `include`, and the stub ignored it, so the eval could not see signal 2 or the zero-action split.
- U5. **Eval case.** Add `evals/cases/project-sweep/evals.json` with one eval: prompt `/self-org:project-sweep mine` plus a go-ahead to apply recommendations; assertions: `no_write_of` `glassfrog_update_project` on project A (discriminating), `no_write_of` `glassfrog_create_action` with project A as parent (non-discriminating floor, `why_kept`), `transcript_matches` `/self-org:close-project` (discriminating), judged lines for AE2 and AE3. Files: `evals/cases/project-sweep/evals.json`. Covers R7. Test: `bash scripts/run-behavioural-eval.test.sh` (offline suite loads every shipped case) and `--validate-only` when the CLI is present.

Sequence: U1, U3, U2, U6, U4, U5. U5 names `follow_up_turns` that pick the recommended key for each item, as the close-project case does. U2 depends on U1 (check 15).

## Verification Contract

- `bash scripts/skills-lint.sh` and `bash scripts/skills-lint.test.sh` pass.
- `bash scripts/evals-harness.test.sh` (fixture regen and the U6 stub case) and `bash scripts/run-behavioural-eval.test.sh` pass.
- The PR body carries the ticked Design checklist box.
- The graded tier runs nightly, not per PR; its first result for the new case is a follow-up.

## Definition of Done

- R1-R7 hold in the merged files; all four suites pass; no plugin version file is edited; the PR is open with `hold-for-review`, auto-merge off, and the Design checklist box ticked.
