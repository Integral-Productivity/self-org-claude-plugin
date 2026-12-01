---
description: Close one GlassFrog project when its work is finished. Signs off each definition-of-done clause against evidence (carry over, waive, or stop for a clause with none), decides each open action (complete, unlink, or archive), sets the project to completed after confirmation, then asks a three-question after-action review and routes each learning to a tension, a role note, or nowhere. One project per run; every write is confirmed.
argument-hint: "<project id, URL, or description>"
disable-model-invocation: true
---

# /self-org:close-project

Closes one project with a sign-out and a learning router. Runs the flow in `skills/shared/project-close-flow.md`.

This is the **Close** stage of the project row in `docs/surface-map.md`. Use it at the moment a project's work is finished. The hygiene close in `/self-org:project-triage` finds projects whose outcome was reached some time ago; this command closes the project you just finished and keeps what it taught.

## What this command does

1. **Parse $ARGUMENTS.** Take one project: a `proj_...` id, a GlassFrog project URL, or words from its description. If `$ARGUMENTS` is empty, ask which project to close.
2. **Run `skills/shared/project-close-flow.md`** from Step 1 to Step 6:
   - Step 1 resolves the project and its role, and stops if the project is already closed or belongs to a role you do not fill.
   - Step 2 signs off each clause of the project's `DoD:` line, or the description when there is none. A clause with no evidence gets `[o] carry over`, `[w] write` (a waiver line), or `[q] quit`. Then each `current` action on the project gets `[c] complete`, `[l] unlink` (it stays current on the role), `[a] archive`, or `[q] quit`.
   - Step 3 sets `status: completed` with one note line, after confirmation.
   - Steps 4-5 ask three after-action questions and route each learning to a tension (through the `tension-capture` subagent), the role note, or nowhere.
   - Step 6 prints a summary.

## Behaviour

- **One project per run.** To close several, run the command once for each.
- **Every write is confirmed.** The sign-out shows the evidence; you judge done.
- **Carry-overs and action decisions are written before the close.** A failed write never leaves a closed project with a lost clause or an orphaned action.
- **A past-tense title is not evidence.** Project titles are past tense by convention.
- **Routing nothing is fine.** If the project taught nothing worth keeping, the run ends after the close.

## What this command does NOT do

- It does not archive a dropped project. Run `/self-org:project-triage` for that ([ADR-0019](../docs/adr/0019-the-triage-state-vocabulary-lives-in-the-plugin.md)).
- It does not change the project's goals or targets. It changes an open action only by the key you choose for it.
- It does not close tensions, actions, or checklist items. Those Close cells are tracked gaps in `docs/surface-map.md`.
- It does not delete anything.
