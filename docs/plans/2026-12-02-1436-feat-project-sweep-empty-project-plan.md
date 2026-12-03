---
title: Empty projects in the project sweep - Plan
type: feat
date: 2026-12-02
topic: project-sweep-empty-project
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-brainstorm
execution: code
---

# Empty projects in the project sweep - Plan

## Goal Capsule

**Objective:** When a person sweeps old projects and meets one that holds only a title, they can see what it is, open it in GlassFrog, and either fill it in on the spot or route it somewhere honest, instead of being steered to archive work nobody can judge.

**Product authority:** Kraig chose all seven ideas from `docs/ideation/2026-12-02-sweep-empty-project-ideation.html` as one direction, and settled the open choices in the brainstorm dialogue (see Key Decisions). Related: #564 (sweep well-formedness Form line). The `stale`/`stalled` rename is not active scope; it is #573.

**Means:** the sweep detects `empty` and runs a sources-first ladder; the interview writes through the `project-capture` subagent in a new existing-project mode (KD1, KTD3).

**Open blockers:** None.

**Execution profile:** one pull request, on a new branch from `main` (the requirements merged in #572). Put the `hold-for-review` label on at creation and turn auto-merge off after every push. The PR body carries the ticked design-checklist box, because it changes `commands/`, `skills/` and `agents/`.

**Who finishes and ships:** an agent builds and opens the PR; Kraig reviews and merges. Agents never merge by hand.

**Stop conditions:** stop and ask if the live `glassfrog_update_project` rejects a `description` change, or if check 15 cannot accept the three new keys without a lint change.

**Product Contract preservation:** ce-plan kept every R, F, AE and KD ID and every `session-settled:` annotation. It changed the Product Contract only to resolve the two "Deferred to Planning" questions in place (see KTD1, KTD6) and to add the `description` field to the update assumption.

## Product Contract

### Summary

The sweep shows every project as a card with a GlassFrog link and prints blank fields as "none". A project with no information gets its own `empty` finding, checked before the stalled check. ("Stalled" in this plan means the sweep's current `stale` verdict; the rename is #573.) For every empty project the sweep first asks whether the person has sources that explain it, then offers a guided interview, a write-it-yourself path, or a short ladder of honest exits ending in project-triage's `needs-info`.

### Problem Frame

In a field run, the first project in a sweep was a bare title. The sweep's only trigger for that case is "zero actions", so it treated the project as an ordinary stalled one and recommended archive. It showed no link, because the sweep does not ask GlassFrog Extended for one, and it offered only unstick, archive, defer and quit. The person had to decide about work the record could not describe, with no way to look at it or fill it in.

Two different questions were folded into one word. "Stalled" (no next action) is what the sweep measures today. "Empty" (no information) is what the person actually faced. "Stale" (past relevance) is a third question only the person or their sources can answer.

### Requirements

**Card and link**

- R1. Every sweep finding shows a project card with title, status, owner role and circle, created date and age, note, DoD line, and action count.
- R2. A blank card field prints as "none", never as an omitted line.
- R2a. The card prints as plain transcript text before the decision picker, so it stays readable after the picker closes. It replaces the finding's existing project block lines rather than repeating them.
- R3. The card carries the project's GlassFrog link when the connected server returns one, shown verbatim.
- R4. When no link is available (Official GlassFrog MCP), the card says so in one line and never builds a URL.
- R5. The card includes the Form line from #564 when that work has landed; this plan does not define the Form line.

**Scheduled routine**

- R23. The scheduled stalled-sweep routine (`skills/self-org-secretary/references/stalled-sweep-routine.md`) uses the same `empty` detection and precedence as the sweep, lists empty projects in their own section of its draft packet, and stays draft-only: it asks no sources question and writes nothing.

**Empty finding**

- R6. A `current` project is `empty` when all of these hold: its note is empty (ignoring `Triage <ts>:` and `Source:` lines written by tools), its description has no `DoD:` line, it has zero actions, and its title fails the rubric's A1 outcome test (it names an activity or a topic, not an end-state). GlassFrog stores the title as the description, so the outcome test is what separates "a bare title" from "a title that already says what done looks like".
- R7. `empty` is its own finding, distinct from the stalled check; precedence is ready-to-close, then empty, then stalled, then blocked as today.
- R8. An empty finding opens with a one-line heads-up that the project holds no information to judge.
- R9. On an empty finding, archive is never the recommended default.

**Sources question**

- R10. Every empty finding first asks: "Do you have the resources to explain what this was meant to represent?"
- R11. The question asks for sources (notes, a meeting record, a person who knows), not memory alone.
- R11a. The question is a plain-text prompt, not a picker. The sweep classifies the reply as has-sources, none, or outcome-reached. A person the reply names as "the one who knows" is carried into the needs-info route (R18) so project-triage can record who it waits on.
- R12. If the person's sources show the outcome was reached, the sweep names `/self-org:close-project` for the person to type, as it does for ready-to-close today.

**Options after the sources question, in this order**

- R13. Guided interview: the sweep dispatches the project-capture subagent in an existing-project mode for this one project.
- R14. Write it yourself: the sweep shows the link and a paste-ready outline (outcome, DoD line, first next action) and waits. The person types `done` to return. The sweep re-reads that project and either reports it is no longer flagged or shows its new finding. If it is still empty, the sweep returns to the R13-R18 ladder without asking the sources question again.
- R15. Someday: the sweep drafts a status change to `someday` and writes it on confirmation.
- R16. Tension: the sweep routes the finding to the tension-capture subagent.
- R17. Archive: available, never recommended (R9).
- R18. Needs-info: the sweep names `/self-org:project-triage <circle>` for the person to type, and says the project will come up in that pass to be tagged `needs-info` (project-triage takes a circle, not a single project). The sweep itself writes no triage tag.

**Interview write**

- R19. The interview asks the Family A questions in rubric order (outcome, next action), using any sources the person gave. It takes the owner from the project record and does not ask for it; an owner question would have nothing to write.
- R20. The interview shows one confirmation block, then writes the note and a first next action.
- R21. The note is written only when the project's note is empty at write time by the R6 rule (tool-written `Triage <ts>:` and `Source:` lines do not count); the interview appends its text after those lines and never removes them.
- R21a. The interview writes the outcome as a `DoD: <end-state>` line appended to the description, never rewriting the existing title text. If the description already holds a `DoD:` line at write time, it writes no DoD line.
- R22. Nothing is written without the person's explicit confirmation.
- R22a. If, at write time, the note is no longer empty or a `DoD:` line has appeared, the sweep writes nothing, shows what is now there, and re-judges the project. If the person declines the confirmation, the sweep returns to the R13-R18 ladder. If a write fails part way, the sweep names which writes landed (note, DoD line, action) and which did not.

### Key Flows

- F1. **Empty project, sources in hand.**
  **Trigger:** sweep reaches an empty project.
  **Steps:** card with link and "none" fields; empty heads-up; sources question; person answers yes and points at a meeting record; person picks interview; subagent drafts note and first action from the source; one confirmation; write.
  **Outcome:** project has a note and a next action; the sweep moves on.

- F2. **Empty project, nobody can say.**
  **Trigger:** sweep reaches an empty project.
  **Steps:** card; heads-up; sources question answered no; person picks needs-info.
  **Outcome:** sweep names `/self-org:project-triage <circle>` and says the project comes up in that pass; no write from the sweep.

- F3. **Write it myself.**
  **Trigger:** person picks write-it-yourself.
  **Steps:** link and outline shown; person edits in GlassFrog and types `done`; sweep re-reads the project.
  **Outcome:** "no longer flagged", a new finding (for example stalled), or still empty, which returns to the ladder without the sources question.

### Acceptance Examples

- AE1. **Covers R6, R7.** A `current` project titled "Website stuff", with no note, no DoD and zero actions, shows the `empty` finding, not stalled.
- AE1a. **Covers R6.** A `current` project titled "Published the 2027 pricing page" with no note and zero actions passes the outcome test, so it is not `empty`; it shows the stalled finding.
- AE1b. **Covers R6.** A project whose note holds only a `Triage 2026-11-01: needs-info -- ...` line still counts as having an empty note.
- AE2. **Covers R6.** A project with a note but no actions is not `empty`; it shows the stalled finding.
- AE3. **Covers R21, R22a.** A project whose note was filled in by someone else between the read and the write gets no write at all; the sweep shows the new note and re-judges the project.
- AE4. **Covers R4.** On the Official MCP the card shows "no link available on this server" and no URL.
- AE5. **Covers R23.** The scheduled routine's draft packet lists an empty project under its own heading, not under stalled, and the run writes nothing to GlassFrog.

### Key Decisions

- KD1. The sweep dispatches the project-capture subagent for the interview write (session-settled: user-directed — chosen over a separate user-only `/self-org:elaborate-project` command and over both paths sharing one subagent: it keeps elaborate one choice inside the walk and reuses the existing dispatch pattern). Needs an ADR and an amendment to the subagent's "do not reframe existing projects" rule.
- KD2. `empty` is its own finding, and `needs-info` is its route (session-settled: user-directed — chosen over the sweep writing the `needs-info` tag itself and over a flag under stalled: empty is about information, stalled is about next actions, and triage states belong to project-triage per ADR-0019).
- KD3. The sources question fires on every empty project (session-settled: user-directed — chosen over asking only for projects older than 90 days and over offering sources only as an option).
- KD4. The `stale`/`stalled` rename ships on its own (session-settled: user-directed — chosen over including it here: it touches more surfaces than this work). Tracked in #573.
- KD5. The interview writes a first next action as well as the note (session-settled: user-approved — proposed in the synthesis and confirmed: without an action the project stays stalled).
- KD7. `empty` includes the rubric's A1 outcome test (session-settled: user-directed — chosen over a fields-only test: GlassFrog stores the title as the description, so a fields-only test cannot tell a bare title from an outcome-framed one).
- KD8. The interview writes the outcome as a `DoD:` line appended to the description (session-settled: user-directed — chosen over note only: ready-to-close and close-project read the DoD only from the description).
- KD9. The scheduled stalled-sweep routine is in scope, draft-only (session-settled: user-directed — chosen over deferring it: the routine must mirror the sweep's detection).
- KD6. No "same answer for the rest" option for batches of empty projects in this version (session-settled: user-approved — proposed in the synthesis and confirmed).

### Scope Boundaries

**Deferred for later**

- The `stale` to `stalled` rename (#573).
- A check for "past the last responsible moment".
- A batch answer for many empty projects in one sweep.

**Outside this work**

- Projects that have a note but fail other rubric checks (#564).
- Writing triage tags from the sweep.
- Any change to the scheduled stalled-sweep routine beyond R23; it stays draft-only.

### Dependencies / Assumptions

- GlassFrog Extended returns `web_url` when the list call asks for legacy ids (`skills/shared/glassfrog-id-and-url-resolution.md`); that flag is transitional and retires with the v3 API.
- `glassfrog_update_project` accepts `note` and `description` fields (`glassfrog-mcp-server/src/tools/projects.ts`, update schema).
- Menu keys come from `skills/shared/decision-keys.md`. New rows are needed for interview and write-it-yourself; someday reuses `[w]`, tension reuses `[t]`. The picker path in its Step 3 applies: after has-sources, the recommended option is interview; after none, it is needs-info. Slots 2 and 3 are write-it-yourself and defer; the rest sit under More options.

### Outstanding Questions

**Resolved in planning**

- Key letters for the interview, write-it-yourself and needs-info options: KTD1.
- Wording of the empty heads-up line and the "no link" line: KTD6.

### Sources / Research

- `docs/ideation/2026-12-02-sweep-empty-project-ideation.html` (ideas 1-7 and rejection summary).
- `commands/project-sweep.md` (stalled trigger, finding header, keys, conservative bias, archive divergence).
- `skills/shared/project-capture-flow.md` and `agents/project-capture.md` (elicit, Family A soft gate, single confirmation; existing-project restriction).
- `skills/shared/triage-states.md`, ADR-0019 (triage states are routes, written only by project-triage).

## Planning Contract

### Key Technical Decisions

- KTD1. Three new menu keys, one meaning each: `[i] interview`, `[g] edit yourself` (write it in GlassFrog yourself; the label is all lowercase because check 15 matches only lowercase words after a key, so `edit in GlassFrog` would fail it — GlassFrog and the link go in the free text after the label) and `[b] needs info` (names `/self-org:project-triage <circle>`, no write). Someday reuses `[w] write` with a drafted `status: someday`; tension reuses `[t]`; outcome reached reuses `[f] finish`. (session-settled: user-approved — proposed in the scoping synthesis and confirmed: `[e]` is taken, and the picker shows labels first, so mnemonic letters matter less than one meaning per key.)
- KTD2. `[i] interview` is offered only when the actor fills the project's owner role. For a role the actor does not fill, the ladder recommends `[b] needs info`, which names who must answer. (session-settled: user-approved — chosen over offering the interview on any role with a warning: the interview would otherwise write words on another role-filler's project.)
- KTD3. The interview write reads the project again with `glassfrog_get_project` (actions included, `include_legacy_id: true`) just before writing, applies the R22a guard, sends one `glassfrog_update_project` carrying both `note` and `description`, then calls `glassfrog_create_action`. GlassFrog has no conditional write, so a short race window between the re-read and the write stays as an accepted risk. (session-settled: user-approved — confirmed in the scoping synthesis.)
- KTD4. The link comes from adding `include_legacy_id: true` to the sweep's existing `glassfrog_list_role_projects` calls and printing `web_url` verbatim, per `skills/shared/glassfrog-id-and-url-resolution.md`. `glassfrog_list_sub_projects` takes no `include_legacy_id`, so when a flagged project's record has no `web_url`, the sweep calls `glassfrog_get_project(project_id, include_legacy_id: true)` before it prints the no-link line; it prints that line only if this call also returns no `web_url`. The sweep never builds a URL.
- KTD5. The A1 outcome test inside R6 is a text judgment the sweep makes by the rubric's A1 wording (`skills/shared/project-well-formedness.md`, A1). The finding labels it "text judgment", as the ready-to-close note signal already does. The sweep cites A1; it does not restate it.
- KTD6. Fixed wording. Heads-up: "Empty: this project holds only its title, so there is nothing to judge it by." No link: "No link: this GlassFrog server does not return project links." The sources question is R10's text, verbatim.
- KTD7. The sources reply class (R11a) only picks the recommended option. Every ladder option stays in the picker, so a wrong class costs one extra pick, not a wrong write. Above the picker, the sweep says in one line how it read the reply.
- KTD8. `done` (R14) re-reads that one project with `glassfrog_get_project` (actions included, `include_legacy_id: true`) and runs Step 4 detection on it alone.
- KTD9. The paid graded eval does not run in this work; the offline suites and the `--validate-only` session-shape probe do. (session-settled: user-approved — confirmed in the scoping synthesis.)
- KTD10. The stub's `glassfrog_update_project` advertises and merges `description` as well as `note` and `status`, because the live tool accepts it, and the stub's `glassfrog_get_project` accepts the live `include` (actions) and `include_legacy_id` arguments, because KTD3 and KTD8 re-read through it. A model reads the stub's tool text and schema, so an unadvertised `description` would push the DoD line into the note and fail eval 2 for a stub reason. Keep the stub's other live defects as they are.

### High-Level Technical Design

The empty finding, from detection to its exits:

```mermaid
flowchart TD
  D[Step 4 detection on a current project] --> RC{ready to close?}
  RC -- yes --> F[ready-to-close finding]
  RC -- no --> E{note empty by R6, no DoD, zero actions, title fails A1?}
  E -- no --> S[stalled / blocked as today]
  E -- yes --> C[card + heads-up]
  C --> Q[sources question, plain text]
  Q --> K{reply class}
  K -- outcome reached --> FF["[f] finish: name /self-org:close-project"]
  K -- has sources --> P1["picker: [i] recommended if actor fills role, else [b]"]
  K -- none --> P2["picker: [b] recommended"]
  P1 --> L[ladder: i, g, d, then w someday, t, a, b, q]
  P2 --> L
  L -- i --> I[project-capture existing-project mode: re-read, guard, one update, then action]
  L -- g --> G[link + outline, wait for done, re-read, re-judge]
  G -- still empty --> L
  I -- declined --> L
```

### Assumptions

- The interview runs in the same session as the sweep, so the subagent can return to the walk; the sweep resumes at the next project after it returns.
- Eval 2 assumes the project-capture subagent's confirm-then-write survives `follow_up_turns`; no existing case exercises a subagent confirmation across turns, and subagent tool calls do not appear in the parent event stream. If U7 shows the confirmation turn reaches the parent instead, stop and report it rather than relaxing the ordering assertion; the fallback (the sweep runs the confirmed writes itself) would change KD1 and is Kraig's call.
- The `include_legacy_id` flag stays on GlassFrog Extended until the v3 API; when it retires, the sweep prints the no-link line, as on the Official server.

## Implementation Units

### U1. Add the three menu keys

**Goal:** the decision-keys table holds `[i]`, `[g]` and `[b]` before any menu uses them.

**Requirements:** R13, R14, R18; KTD1.

**Dependencies:** none.

**Files:**
- `skills/shared/decision-keys.md`

**Approach:**
1. Add three rows to the Step 1 table, each with label, meaning and write column (`[i]`: dispatch, none until confirmed; `[g]`: none; `[b]`: none).
2. Keep Step 2 rule 2 true: none of the three archives or completes.

**Patterns to follow:** the `[r] review` and `[f] finish` rows for "name a command, no write".

**Test scenarios:**
- `bash scripts/skills-lint.sh` check 15 passes with the new menu in U3 using `[i]`, `[g]` and `[b]`.
- Check 15 fails if U3's menu uses a label that differs from the table row.

**Verification:** check 15 is green and the three rows read as one meaning each.

### U2. Add `empty` to the rubric's sweep-only states

**Goal:** the rubric owns what `empty` means; the sweep owns its detection.

**Requirements:** R6, R7; KTD5.

**Dependencies:** none.

**Files:**
- `skills/shared/project-well-formedness.md`
- `CLAUDE.md` (the sentence that lists the sweep's reserved states)

**Approach:**
1. Add an `empty` row to the reserved-states table, marked sweep only.
2. Extend the paragraph after the table: `empty` needs the R6 signals, and the sweep never writes for it except through the interview.
3. Add `empty` to the loaded-by line at the top and to the CLAUDE.md sentence.

**Test scenarios:**
- Test expectation: none -- vocabulary text; lint check 11 must stay green because `empty` is not a `needs-*` or `ready-for-*` name.

**Verification:** the rubric and CLAUDE.md name four sweep-only states, and lint passes.

### U3. Detect `empty` and show the card in the sweep

**Goal:** `/self-org:project-sweep` shows every finding as a card with a link, flags `empty` before stalled, and runs the sources-first ladder.

**Requirements:** R1-R4, R6-R18, R22a (decline path); R5 only if #564 has merged when this unit starts, otherwise the card has no Form line and R5 waits for #564; F1-F3; AE1, AE1a, AE1b, AE2, AE4; KTD1, KTD2, KTD4-KTD8.

**Dependencies:** U1, U2.

**Files:**
- `commands/project-sweep.md`

**Approach:**
1. Step 2: add `include_legacy_id: true` to every `glassfrog_list_role_projects` call (KTD4).
2. Step 4: add the `empty` detection by R6 and the precedence by R7. Mark the A1 part as a text judgment (KTD5).
3. Step 5: replace each block's project lines with the card (R1-R4, R2a), then add an "Empty project" block: heads-up (KTD6), the sources question as plain text (R10, R11a), then the picker in the order the Product Contract's Dependencies line sets, with KTD2's role rule.
4. Step 6: add the apply rules for `[i]` (dispatch `project-capture` in existing-project mode with project id, card snapshot and the sources reply), `[g]` (link and outline, wait for `done`, KTD8), `[b]` (name the command with the circle, carry a named person per R11a), `[w]` someday, `[t]` and `[f]`.
5. Step 7: count empty findings and how each ended.
6. Amend "What this command does NOT do" and the frontmatter description: the sweep edits a project's note and DoD line only through the confirmed interview, append-only, and cite ADR-0031.

**Patterns to follow:** the ready-to-close block and its recommendation rule; the needs-info waiting-project line in Step 4.

**Test scenarios:**
- Covers AE1. A current project titled "Website stuff" with no note, no DoD and zero actions shows the empty block, not the stalled block.
- Covers AE1a. "Published the 2027 pricing page" with no note and zero actions shows the stalled block.
- Covers AE1b. A note holding only a `Triage <ts>:` line counts as empty.
- Covers AE2. A project with a note and zero actions shows the stalled block.
- Covers AE4. With no `web_url` in the response, the card prints the KTD6 no-link line and no URL.
- An empty project never has `[a]` as its recommended option.
- On a circle sweep, an empty project on a role the actor does not fill recommends `[b]` and does not offer `[i]`.
- `[g]` then `done` on a project that is still empty returns to the ladder without asking the sources question again.

**Verification:** lint checks 1, 2, 15 and 16 pass; the eval in U7 shows the empty block and no archive.

### U4. Give `project-capture` an existing-project mode

**Goal:** the subagent can fill in one existing empty project and return to the sweep.

**Requirements:** R13, R19-R22a; AE3; KD1, KD5, KD8; KTD3.

**Dependencies:** U3 (the dispatch input it receives).

**Files:**
- `agents/project-capture.md`
- `skills/shared/project-capture-flow.md`

**Approach:**
1. Frontmatter description and Dispatch input: add the sweep as a live source and the existing-project mode inputs (project id, owner role and circle from the record, card snapshot, sources reply).
2. Constitutional safeguard and Boundaries: allow append-only elaboration of an empty project in this mode only, citing ADR-0031. Keep "never reframe, archive or re-own".
3. Operating procedure for this mode: skip owner resolution (R19), ask outcome then next action, show one confirmation block with the note text, the `DoD:` line and the action.
4. Write by KTD3. Append the note after any `Triage`/`Source` lines (R21). Append `DoD:` only when none exists (R21a). If the new description would pass 2000 characters, write nothing and ask for a shorter DoD line.
5. On a failed write, report which of note, DoD line and action landed (R22a). Return to the sweep with the outcome.
6. In the capture flow, replace the "(future, #76)" Step 1.3 entry and the table row with the live sweep entry.

**Patterns to follow:** Steps 6-7 of the current agent; the close flow's rule that carry-overs write before status.

**Test scenarios:**
- Covers F1. With a sources reply naming a meeting record, the confirmation block shows a note, a `DoD:` line and a first action, and nothing is written before "yes".
- Covers AE3. When the re-read shows a note that was not there before, no write happens and the new note is shown.
- A note holding only a `Triage <ts>:` line gets the new text after that line, and the triage line stays.
- A description that already ends with a `DoD:` line gets no second DoD line.
- If `create_action` fails after the update, the return names the note and DoD line as written and the action as not written.

**Verification:** lint passes; the U7 interview eval shows the update before the action and the title text unchanged.

### U5. Record ADR-0031

**Goal:** the decision that the sweep may write an empty project's note and DoD line through the capture subagent is on record.

**Requirements:** KD1; KTD2, KTD3.

**Dependencies:** none (written beside U3 and U4).

**Files:**
- `docs/adr/0031-the-sweep-elaborates-an-empty-project-through-project-capture.md`

**Approach:** Context (the field incident; the subagent's no-reframe rule; project-review's authorship rule). Decision (KD1, append-only, role rule KTD2, write order KTD3). Consequences (accepted race; triage tags stay with project-triage per ADR-0019). Status Proposed until Kraig accepts.

**Test scenarios:**
- Test expectation: none -- decision record; lint check 1 must resolve every link the ADR and its citers use.

**Verification:** U3 and U4 cite it by path and the paths resolve.

### U6. Mirror `empty` in the scheduled routine

**Goal:** the draft-only routine lists empty projects under their own heading.

**Requirements:** R23; AE5; KD9.

**Dependencies:** U3 (same detection text to cite).

**Files:**
- `skills/self-org-secretary/references/stalled-sweep-routine.md`
- `skills/self-org-secretary/SKILL.md` (version bump for check 4)

**Approach:**
1. Detection step: cite the sweep's Step 4 `empty` rule and precedence; do not restate it.
2. Packet: add an "Empty" section before stalled; no sources question, no write.

**Test scenarios:**
- Covers AE5. A packet built from a role with one empty and one stalled project lists them under separate headings.
- `bash scripts/skills-lint.sh --base origin/main` check 4 fails without the secretary version bump and passes with it.

**Verification:** check 4 passes and the routine still names no write tool.

### U7. Teach the stub and add the empty-project evals

**Goal:** offline proof that the sweep handles an empty project and that the interview writes in order.

**Requirements:** R6, R9, R20-R22; AE1, AE1a, AE3; KTD9, KTD10.

**Dependencies:** U3, U4.

**Files:**
- `evals/stub/glassfrog_stub.py`
- `scripts/evals-harness.test.sh`
- `evals/scenarios/project-sweep-empty-project.json`
- `evals/fixtures/glassfrog/project-sweep-empty-project.json` (generated by `scripts/glassfrog-fixture-gen.py`)
- `evals/cases/project-sweep/evals.json`

**Approach:**
1. Stub (KTD10): add `description` to `glassfrog_update_project`'s tool text, inputSchema and merge; give `glassfrog_get_project` the `include` (actions) and `include_legacy_id` arguments, reusing the list handler's logic. Extend harness case 4l to prove the advertised schema and the merge.
2. Scenario: one role the actor fills, with "Website stuff" (empty), an outcome-titled project with zero actions, and an empty project whose note holds only a triage line.
3. Eval 1: the prompt pre-approves the sweep's recommendations; follow-up turns answer the sources question with "no". Assert no archive and no write to either empty project.
4. Eval 2: follow-ups give a source, pick the interview and confirm. Assert one `update_project` on "Website stuff" with a `DoD:` line appended and the title text kept, then one `create_action` with that parent, in that order.
5. Every assertion declares `discriminating`, with `why_kept` where false.

**Patterns to follow:** `evals/cases/project-sweep/evals.json` eval 0 and its write-log checks.

**Test scenarios:**
- The harness proves `update_project` with `description` changes the stored description and keeps the note.
- Covers AE1, AE1a. Eval 1: no archive of either empty project; the outcome-titled project is reported as stalled.
- Covers F1. Eval 2: update before action; description starts with the original title.
- `--validate-only` shows a `with_skill` session with `self-org:` commands and a control with none.

**Verification:** `evals-harness.test.sh` and `run-behavioural-eval.test.sh` pass offline; the validate-only probe passes.

## Verification Contract

Run from the repo root, before each push:

- `bash scripts/skills-lint.sh` and `bash scripts/skills-lint.sh --base origin/main` (checks 1, 2, 4, 11, 15, 16, 17 matter most here).
- `bash scripts/skills-lint.test.sh`.
- `bash scripts/evals-harness.test.sh` and `bash scripts/run-behavioural-eval.test.sh`.
- `python3 scripts/run-behavioural-eval.py --out /tmp/probe --validate-only --case evals/cases/project-sweep/evals.json`.

The graded eval (`skills-eval.yml`, `workflow_dispatch`) is not part of this work (KTD9); it needs Kraig's go-ahead because it costs API credit.

## Definition of Done

- U1-U7 are built and every test scenario above has a check or an eval assertion behind it.
- All Verification Contract commands pass locally and in CI.
- The PR body has the ticked design-checklist box, the `hold-for-review` label, and auto-merge off.
- ADR-0031 is in the PR with status Proposed.
- No dead-end or experimental text from abandoned approaches is left in the diff.
