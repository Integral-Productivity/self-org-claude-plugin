# 31. The project sweep elaborates an empty project through the project-capture subagent

Date: 2026-12-03

Provenance: [#564](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/564) (sweep well-formedness), the requirements merged in [#572](https://github.com/Integral-Productivity/self-org-claude-plugin/pull/572), and the build plan `docs/plans/2026-12-02-1436-feat-project-sweep-empty-project-plan.md`.

## Status

Accepted (2026-12-03). Kraig Parkinson merged the build in [#579](https://github.com/Integral-Productivity/self-org-claude-plugin/pull/579) and accepted this ADR the same day.

## Context

In a field run of `/self-org:project-sweep`, the first project was a bare
title: no note, no `DoD:` line, no actions. The sweep's only trigger for that
case was "zero actions", so it treated the project as an ordinary stalled one
and recommended archive. It showed no link and offered only unstick, archive,
defer and quit. The person had to decide about work that the record could not
describe, with no way to look at it or fill it in.

Two rules stood in the way of filling it in from the sweep:

1. **The `project-capture` subagent files new projects only.** Its
   constitutional safeguard said it does not review, reframe, archive or
   re-own existing projects, because that is `/self-org:project-review`'s job.
2. **`/self-org:project-review` never calls `glassfrog_update_project`.** It
   shows description reframes as drafts that the person applies, because a
   reframe rewrites words that the role-filler chose.

An empty project has no words of its role-filler to rewrite. The missing
information is the whole problem, and the person sweeping is usually the one
who can supply it.

## Decision

1. **The sweep hands an empty project to `project-capture`.** When the person
   picks `[i] interview` on an `empty` finding, the sweep dispatches the
   `project-capture` subagent in a new existing-project mode for that one
   project. The subagent asks for the outcome and a first next action, shows
   one confirmation block, and writes only on an explicit yes. A separate
   user-only command was considered and not chosen: it would take the person
   out of the walk for the one choice the walk exists to offer.
2. **The write is append-only.** The subagent appends its note text after any
   tool-written `Triage <ts>:` and `Source:` lines and appends a
   `DoD: <end-state>` line to the description. It never removes those lines,
   never rewrites the title text, never changes the owner or the status, and
   writes no `DoD:` line when one already exists.
3. **Only the owner role's filler gets the interview.** The sweep offers
   `[i]` only when the person sweeping fills the project's owner role. For a
   role they do not fill, the sweep recommends `[b] needs info`, which names
   `/self-org:project-triage <circle>` so the role's filler can answer.
4. **The write order is fixed.** Just before writing, the subagent reads the
   project again with `glassfrog_get_project`. If the note is no longer empty
   or a `DoD:` line has appeared, it writes nothing and shows what is there
   now. Otherwise it sends one `glassfrog_update_project` carrying both `note`
   and `description`, then calls `glassfrog_create_action` for the first next
   action. If a write fails part way, it reports which of the note, the
   `DoD:` line and the action were written.

The "do not reframe existing projects" rule stays for every other case. The
existing-project mode is the only exception, and only for a project the sweep
found `empty`.

## Consequences

- An empty project gets a way forward inside the walk, and archive is no
  longer the default answer for work nobody can judge.
- GlassFrog has no conditional write, so a short race window between the
  re-read and the write remains. Someone could fill the note in GlassFrog in
  that window, and the subagent's append would then follow their text. This
  is accepted: the append never removes their words.
- Triage tags stay with `/self-org:project-triage`
  ([ADR-0019](0019-the-triage-state-vocabulary-lives-in-the-plugin.md)). The
  sweep names that command for `needs-info` and writes no tag itself.
- `/self-org:project-review` keeps its rule against `glassfrog_update_project`.
  Reframing a project that already has content stays a human edit.

## Not decided here

- Projects that have a note but fail other rubric checks (#564).
- The rename of the sweep's `stale` verdict to `stalled` (#573).
- A batch answer for many empty projects in one sweep.
