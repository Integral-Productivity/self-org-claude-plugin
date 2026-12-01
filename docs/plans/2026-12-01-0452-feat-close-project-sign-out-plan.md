---
title: Close a project with a sign-out and a learning router
type: feat
date: 2026-12-01
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-brainstorm
execution: code
origin: docs/ideation/2026-11-29-holacracy-project-flow-ideation.html (idea 1)
---

# Close a project with a sign-out and a learning router

## Goal Capsule

- **Objective.** Give a role-holder one command to start when a GlassFrog project is finished. The command checks the Definition of Done (DoD), closes the project, and turns what was learned into a tension or a role note.
- **Product authority.** The plugin maintainer decided every scope choice below in the 2026-12-01 brainstorm.
- **Means.** One thin user-only command over a shared close flow, plus a Close lifecycle stage (KTD1, KTD4).
- **Stop conditions.** Stop and ask if a lint check cannot accept a new stage column without a change to its own logic beyond its closed-list parse, or if the stub cannot record the writes AE1 and AE2 need.
- **Execution profile.** One pull request on a `claude/` branch. Agents never merge.
- **Open blockers.** None.

## Product Contract

### Summary

Add `/self-org:close-project`, a user-only command that closes one project. It runs a DoD sign-out, sets `status: completed` after confirmation, asks three after-action review (AAR) questions, and routes each learning to a tension or a role note. It can route nothing. Add a **Close** lifecycle stage so the gap is visible for the other work-item types.

### Problem Frame

Today a role-holder sets `completed` in GlassFrog by hand and moves on. Nothing checks the DoD, and nothing captures what the project taught. The only plugin path to `completed` is `project-triage` Step 1 (`skills/shared/project-triage-gates.md`), which is a hygiene walk that runs later, not at the moment the work ends. The lifecycle in `CONCEPTS.md` has no Close stage, so the surface map cannot show this gap.

### Requirements

**Command shape**

- R1. A new command `commands/close-project.md` closes one named project per run. It does not batch.
- R2. The command is user-only (`disable-model-invocation: true`), because it writes to GlassFrog (CLAUDE.md, check 17).
- R3. Every GlassFrog write is confirmed per item before it is sent.

**Sign-out**

- R4. The command reads the trailing `DoD:` line of the project description and checks each clause against evidence: the project note, its actions, or the user's statement. A past-tense title is not evidence.
- R5. When the project has no DoD line, the command treats the description as the single clause.
- R6. For each clause without evidence, the user picks one of three: carry over, waive, or stop.
- R7. Carry over drafts a new action or project for the clause on the same role, and files it only after confirmation.
- R8. Waive records a note line naming the clause and the reason.
- R9. Stop ends the run, writes nothing further, and leaves the project `current`.

**Close**

- R10. When every clause has evidence, a carry-over, or a waiver, the command drafts `status: completed` with one note line that names the evidence. It writes after confirmation.

**After-action review and router**

- R11. After the close, the command asks three AAR questions: what was planned against what happened, why the gap occurred, and what to keep or change.
- R12. Each learning is routed to one of two sinks: a tension or a role note. The user can route a learning to nothing.
- R13. A tension route dispatches the existing `tension-capture` subagent. It does not start a user-only command.
- R14. A role note route drafts the note on the project's role and writes it after confirmation.
- R15. When no learning is routed, the run ends with no write and no warning.

**Lifecycle and naming**

- R16. `CONCEPTS.md` § Work-item lifecycle gains a **Close** stage in its closed list.
- R17. `docs/surface-map.md` gains a Close column. The Project cell names `close-project`. The Tension, Action, and Checklist item or metric cells each name a new tracking issue.
- R18. `evals/command-names.txt` gains the verb `close`, with an amendment to ADR-0028 in the same pull request.

### Key Flows

1. User types `/self-org:close-project <project>`. The command resolves the project and its role.
2. Sign-out walks the DoD clauses (R4-R9). Stop ends here.
3. Close confirmation (R10).
4. AAR questions (R11), then one routing decision per learning (R12-R15).
5. Summary: the status written, carry-overs filed, and learnings routed.

### Acceptance Examples

- AE1 (covers R6, R9). A project has two DoD clauses and one has no evidence. The user picks stop. The project stays `current`, and no write occurs.
- AE2 (covers R7, R10). The same project, and the user picks carry over. A new action is filed after confirmation, then the project is set `completed` after a second confirmation.
- AE3 (covers R15). The user answers the AAR questions and routes nothing. The run ends after the close, with no further write.
- AE4 (covers R13). A learning is routed to a tension. The `tension-capture` subagent drafts it and files it only after the user confirms.

### Key Decisions

- `session-settled:` A new command and a new Close stage, not a mode of `project-review` or an extension of `project-triage` Step 1. Reason: close is an authority act on one item (ADR-0028), and ADR-0021 exists so a missing stage is visible.
- `session-settled:` Unmet clauses get carry over, waive, or stop. The role-holder keeps the authority to judge done.
- `session-settled:` Three AAR questions, chosen over one skippable question.
- `session-settled:` Two sinks only in v1. Tension and role note already have write paths.
- `session-settled:` Past-tense titles are a Holacracy convention, never a status signal.

### Scope Boundaries

**Deferred for later**

- Goal and target progress updates at close.
- The checklist-or-metric sink and the GlassFrog skill sink.
- A read-only committed-to-completed count.
- Archive (not completed) as a close outcome. `project-triage` keeps that path (ADR-0019).

**Outside this work**

- Close commands for tensions, actions, and checklist items. R17 only tracks them.
- The shared project brief (Productboard "Commander's-intent brief"), which this feature depends on for a reliable DoD line. R5 covers projects without one.

### Dependencies / Assumptions

- The DoD is an optional trailing `DoD:` line in the project description (the DoD-as-body convention in `skills/shared/project-capture-flow.md` and the rubric). It is often absent, which is why R5 exists.
- GlassFrog Extended exposes `glassfrog_update_project`, `glassfrog_create_role_note`, `glassfrog_create_action`, and `glassfrog_create_role_project`.

### Outstanding Questions

- Resolved in planning: the sign-out and router live in `skills/shared/project-close-flow.md` (KTD1).
- Resolved in planning: a new eval case proves AE1 and AE2 mechanically (U6).

### Sources / Research

- `skills/shared/project-triage-gates.md` Step 1 (the existing hygiene close).
- `CONCEPTS.md` § Work-item lifecycle; `docs/surface-map.md`; ADR-0021; ADR-0028; ADR-0019.
- Productboard feature "Close with a sign-out and a learning router" (component Project Flow).

## Planning Contract

### Key Technical Decisions

- KTD1. The close logic lives in a new shared flow, `skills/shared/project-close-flow.md`. `commands/close-project.md` only parses the argument and runs the flow. This mirrors `commit-project` over `project-capture-flow.md`, and a later flow session can load the same file without chaining a user-only command (CLAUDE.md § user-only commands).
- KTD2. Menu keys reuse `skills/shared/decision-keys.md` where the meaning already fits: `[c] complete` (R10), `[q] quit` for stop (R9), `[w] write` for a waive note line (R8) or a role note (R14), `[t] route tension` (R13), `[s] skip` for no route (R15), `[y]`/`[n]` for confirmations (R3). Carry over (R7) gets one new key, `[o] carry over`, because `[u] unstick` means a next action for a stalled project. The flow shows each decision in the host's question tool per Step 3 of that file.
- KTD3. Carry over creates an action with `parent_project_id` unset (the project is closing) or a new project, on the same role. The action or project is written before the `completed` status (AE2), so a failed carry-over never leaves a closed project with a lost clause.
- KTD4. ADR-0028 gets an amendment, not a new ADR: one row change that adds `close` to the authority-act verbs, with this plan as the source. ADR-0021 needs no amendment: it already governs a new stage through the closed lists.
- KTD5. The tracking issues for the Close column (Tension, Action, Checklist item or metric) are filed at build time in `Integral-Productivity/self-org-claude-plugin`, because the map's cells must name open issues (check 13 in CI).

### Assumptions

- The stub `evals/stub/glassfrog_stub.py` already handles `glassfrog_update_project`, `glassfrog_create_role_note`, and `glassfrog_create_action` (confirmed by reading it). `glassfrog_create_role_project` support is checked in U6.
- Check 13 parses the stage list from `CONCEPTS.md`, so a new stage row and a new map column need no change to the check itself.

## Implementation Units

### U1. Add the Close stage, the verb, and the key

**Goal:** Make the vocabulary changes that the command depends on, so the lint passes before the command exists.
**Requirements:** R16, R17, R18; KTD2, KTD4, KTD5.
**Dependencies:** none.
**Files:**
- `CONCEPTS.md` (new **Close** row in the Lifecycle stage table)
- `docs/surface-map.md` (new Close column; Project cell `close-project`; three cells name the new issues)
- `evals/command-names.txt` (`verb close`)
- `docs/adr/0028-commands-are-named-by-act-type.md` (amendment)
- `skills/shared/decision-keys.md` (row `[o] carry over`)
**Approach:**
1. File the three tracking issues (KTD5) and use their numbers in the map.
2. Add the stage row and the map column together, because check 13 fails one without the other.
3. Add the key row with Write = "new action or project".
**Execution note:** The Project cell names `close-project` before the command exists, so either land U1 and U3 in one commit or let the cell name the issue until U3.
**Test scenarios:** Test expectation: none. U1 adds no lint check. The existing mutation cases already cover each defect class (c13c and c13f for check 13, the check 18 name case, c15c for check 15).
**Verification:** `bash scripts/skills-lint.sh` and `bash scripts/skills-lint.test.sh` pass with `skills-lint.test.sh` unchanged.

### U2. Write the shared close flow

**Goal:** Specify the sign-out, close, AAR and router as one shared flow.
**Requirements:** R3-R15; KTD1, KTD2, KTD3.
**Dependencies:** U1.
**Files:** `skills/shared/project-close-flow.md`
**Approach:**
1. Step 1 resolves the project and its role per `skills/shared/actor-and-role-resolution.md` (bounded call shape).
2. Step 2 reads the trailing `DoD:` line (R4) or falls back to the description (R5), and shows one decision per unmet clause (R6-R9).
3. Step 3 drafts the close (R10) and orders the writes per KTD3.
4. Step 4 asks the three AAR questions (R11) in one message.
5. Step 5 shows one routing decision per learning (R12-R15). A tension route dispatches the `tension-capture` subagent (R13).
6. Step 6 prints a summary (Key Flows step 5).
**Patterns to follow:** `skills/shared/project-capture-flow.md` (confirmation block, no list-back, GlassFrog-not-connected fallback); `skills/shared/project-triage-gates.md` Step 1 (note-line format and the past-tense rule).
**Test expectation:** covered by U1 lint and the U6 eval; the flow file has no unit tests of its own.
**Verification:** each R-ID from R3 to R15 maps to one step; lint check 1 resolves every path the file cites.

### U3. Add the close-project command

**Goal:** Give the user the entry point.
**Requirements:** R1, R2.
**Dependencies:** U2.
**Files:** `commands/close-project.md`
**Approach:** Frontmatter with `disable-model-invocation: true` and an `argument-hint` for one project. The body parses `$ARGUMENTS`, runs the flow from U2, and states one project per run.
**Patterns to follow:** `commands/commit-project.md`.
**Test scenarios:**
- Removing `disable-model-invocation` fails check 17.
**Verification:** check 17 and check 18 pass; the design-checklist box is ticked in the PR body.

### U4. Point the existing surfaces at the close

**Goal:** Keep the docs and the hygiene walk consistent with the new command.
**Requirements:** R16, R17.
**Dependencies:** U3.
**Files:**
- `CLAUDE.md` (shared-reference paragraph for `project-close-flow.md`)
- `README.md` (command list)
- `skills/shared/project-triage-gates.md` (Step 1 names `close-project` as the deliberate path)
**Approach:** Add one sentence each. Do not change triage behaviour.
**Test expectation:** none -- prose only; lint check 5 covers the command reference.
**Verification:** `bash scripts/skills-lint.sh` passes.

### U5. Add the synthetic scenario and fixture

**Goal:** Give the eval a project to close.
**Requirements:** AE1-AE4.
**Dependencies:** none.
**Files:**
- `evals/scenarios/close-project.json`
- `evals/fixtures/glassfrog/close-project.json` (generated)
**Approach:** One role with one `current` project whose description ends in a two-clause `DoD:` line. The note gives evidence for one clause only. Generate the fixture with `scripts/glassfrog-fixture-gen.py`. All names are synthetic (ADR-0017).
**Test scenarios:**
- The fixture validates against the captured schema (evals-harness § 2).
**Verification:** `bash scripts/evals-harness.test.sh` passes, including the leak denylist scan.

### U6. Add the behavioural eval case

**Goal:** Prove the stop and ordering rules from the write log.
**Requirements:** R7, R9, R10, R15; AE1-AE3.
**Dependencies:** U3, U5.
**Files:**
- `evals/cases/close-project/evals.json`
- `evals/stub/glassfrog_stub.py` (only if `create_role_project` is missing)
**Approach:** Eval 0 picks stop and asserts no writes. Eval 1 carries an advance go-ahead to carry over and to route no learning. It asserts that the carry-over write comes before the `completed` status, and that no role-note or tension write follows the status write. Each assertion declares `discriminating`; a non-discriminating floor carries `why_kept`.
**Test scenarios:**
- Covers AE1. Stop on the unmet clause: the write log is empty.
- Covers AE2. Carry over, then complete: the action write precedes the status write.
- Covers AE3. No learning routed: no role-note or tension write follows the status write.
**Verification:** `bash scripts/run-behavioural-eval.test.sh` passes offline, and `--validate-only` on the new case shows `close-project` registered in `with_skill` only.

## Verification Contract

Run before each push:

```bash
bash scripts/skills-lint.sh
bash scripts/skills-lint.test.sh
bash scripts/evals-harness.test.sh
bash scripts/run-behavioural-eval.test.sh
python3 scripts/run-behavioural-eval.py --out /tmp/probe --validate-only --case evals/cases/close-project/evals.json
```

The graded nightly eval is not a gate for this PR. Read its first graded run of the new case after merge.

## Definition of Done

- U1-U6 are done, and every command in the Verification Contract passes.
- The three tracking issues are open and named in the surface map.
- The PR uses a `feat:` Conventional Commit, does not touch any version file, and has the design-checklist box ticked.
- No abandoned or experimental code is left in the diff.
