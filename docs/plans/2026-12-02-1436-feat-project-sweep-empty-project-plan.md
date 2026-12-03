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

**Open blockers:** None. The note write needs a new ADR and an amendment to `agents/project-capture.md`; both are part of this work, not blockers to planning.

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
- `glassfrog_update_project` accepts a `note` field.
- Menu keys come from `skills/shared/decision-keys.md`. New rows are needed for interview and write-it-yourself; someday reuses `[w]`, tension reuses `[t]`. The picker path in its Step 3 applies: after has-sources, the recommended option is interview; after none, it is needs-info. Slots 2 and 3 are write-it-yourself and defer; the rest sit under More options.

### Outstanding Questions

**Deferred to Planning**

- Which key letter the interview and the write-it-yourself path use (a new row in `decision-keys.md`; `[e]` is taken).
- Exact wording of the empty heads-up line and the "no link" line.

### Sources / Research

- `docs/ideation/2026-12-02-sweep-empty-project-ideation.html` (ideas 1-7 and rejection summary).
- `commands/project-sweep.md` (stalled trigger, finding header, keys, conservative bias, archive divergence).
- `skills/shared/project-capture-flow.md` and `agents/project-capture.md` (elicit, Family A soft gate, single confirmation; existing-project restriction).
- `skills/shared/triage-states.md`, ADR-0019 (triage states are routes, written only by project-triage).
