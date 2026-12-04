# Tension Capture Flow -- Shared Reference

This document specifies the canonical **B-flow** used by every tension capture in this plugin: the on-demand `/self-org:sense-tension` command, the ambient detection in `self-org-ai-governance`, and the `tension-capture` subagent.

The B-flow is **draft-and-confirm**: Claude proposes a complete tension (sensing role + body + suggested meeting venue), the human confirms or edits per-tension, and only on explicit confirmation does the API call fire. No auto-file. No silent file. Per-tension confirmation, never batched. The "suggested meeting venue" is an annotation for the user's own mental routing — there is no `meeting_type` field on tensions in the GlassFrog API ([glassfrog-mcp-server#58](https://github.com/Integral-Productivity/glassfrog-mcp-server/issues/58)); all filed tensions go to a role's durable backlog.

This is the v0.3 contract. Option D (auto-file from explicit human statements) and AI-agent self-filing are deferred to v0.4 with their own ADRs.

---

## The Constitutional Safeguard

> **Draft and confirm only.** Do not call `glassfrog_create_tension` without explicit human confirmation. Do not call `glassfrog_update_tension` or `glassfrog_delete_tension` without explicit human confirmation. Do not process tensions on the human's behalf -- processing happens in human governance and tactical meetings.

This is non-negotiable across every code path in this plugin. The principle: Claude is a tension *sensor* and *capture assistant*; humans are tension *processors*. The new GlassFrog tension write endpoints do not change that boundary. They change *how cheaply* the human can capture what they're sensing.

**"Explicit human confirmation" means a `y` in answer to the Step 6 block, in this conversation.** Three things that are *not* confirmation, each of which a real session has mistaken for one:

| Not confirmation | Why it isn't |
|---|---|
| *"Capture that for me"* in the opening prompt | That is assent to **run the flow** (Step 1), not to write the body you have not drafted yet. The user cannot confirm a draft they have not seen. |
| Having improved the tension | A better body is still a body the user has not read. Quality is not consent. |
| Having reframed a person tension into a role tension | Passing `./triage-gates.md` Step 2 by reframing gets you *to* the gate, not *through* it. See that step's "Surfacing the reframe". |

If you reach the end of your turn with a drafted tension and no answer, the correct end state is **the draft, unwritten, with the question outstanding**. That is the flow succeeding, not stalling.

---

## The Capture Flow

### Step 1 -- Determine intent

The flow can begin in three ways:

1. **Explicit command.** User runs `/self-org:sense-tension` (optionally with the tension text as `$ARGUMENTS`). Intent is clear; proceed.
2. **Ambient detection.** `self-org-ai-governance` is loaded and Claude observes tension language in conversation ("I keep hitting...", "no one owns...", "we can't get...", "I'm frustrated by..."). Claude **pauses** and offers to capture: *"That sounds like a tension worth filing -- want me to draft one?"* If the user assents, proceed. If they deflect, drop it and continue the original work.
3. **Pattern 3 follow-up.** A tension surfaced by data-mining tension sensing (`../self-org-ai-governance/references/engagement-patterns.md` Pattern 3) is offered for capture. User confirms or skips; proceed for those they confirm.

Never proceed past Step 1 without the user's clear assent to capture.

### Step 2 -- Resolve sensing role

Follow the procedure in `./actor-and-role-resolution.md`, **but with the target = any role the actor fills in the relevant circle** (not a single named target role).

1. **Resolve actor + role roster** -- follow `./actor-and-role-resolution.md` Steps 1-2. Do not restate the call shape here; Step 2 is bounded and paged for a reason.
2. Map each role's `parent_role_id` to its circle name, per the same Step 2 -- the roster carries no circle name of its own.
3. Narrow to the circle implied by the tension's content (use conversation context, or ask).
4. Within that circle, identify the role(s) the actor fills that the tension's content most plausibly attaches to.
5. If exactly one plausible sensing role -> use silently.
6. If multiple -> ask: *"This could be filed on [Role A] or [Role B] -- which feels closer to the gap you're sensing?"*
7. If zero (the actor fills no role in that circle) -> name the constraint per `./triage-gates.md` Step 5.

**Unattended:** steps 3 and 6 do not ask, and an unattended run never files. It drafts the tension in the run's output instead, for a person to file later. When the circle or the sensing role is not clear, it also writes the `Operating **unbound**:` line from `./actor-and-role-resolution.md` Step 3 (section "Unattended Sessions and the Unbound State").

### Step 3 -- Run the gates (Steps 1–2 of `./triage-gates.md`)

**Step 1 — does the authority that would resolve this already exist?** If the sensing role already holds the domain or accountability the tension is about, say so before capturing anything: *"◎[Role] already holds [domain]. This may not need to be a tension at all — it may just need doing."* Capturing a tension the actor could simply act on is how a backlog fills with work waiting on permission nobody was withholding.

**Step 2 — role tension, person tension, or both?** If person tension, **refuse to draft `create_tension`** and surface the IDR / direct-conversation route. Do not proceed. If genuinely blended, partition the body per the gate's worked example and carry only the structural half forward.

Whenever you reframe or partition, say so in your own words before Step 6 — the gate's "Surfacing the reframe" rule. The body you carry forward must be one the user would recognise as their tension, and they can only tell you that if you show them what you changed.

Both gates run *before* drafting the body, because drafting a tension and then refusing to write it is wasted work and confuses the user about what the system is willing to do.

### Step 4 -- Draft the tension body

Preserve the user's own words as much as possible. Tensions are lived experiences; the user's framing is part of the data.

Four guidelines:

- **Front-load the topic in the first sentence.** Because the API has no `label` field, the body is the only thing a backlog reader can scan. Start with the topic, then the detail. *"Vendor approval bottleneck on Operations Circle — IT Governance hasn't responded to our request in 3 weeks, blocking Tool X rollout"* beats *"We've been waiting weeks for IT Governance to respond to a vendor approval, which is blocking Tool X rollout — the issue is..."*
- **Keep it concrete.** "The IT Governance role hasn't responded to our approval request in 3 weeks, blocking the rollout of Tool X" is better than "we have an IT problem."
- **Name the gap, not the desired fix.** Tensions describe what *is* vs. what *could be*. Proposed solutions belong in the governance proposal that processes the tension, not in the tension body itself.
- **Attribution-on-behalf-of.** If the tension is being carried for someone else (per `./triage-gates.md` Step 2, "Carrying tensions on behalf of others"), prepend the body with `Sensed by [name], carried as [role]:` *before* the front-loaded topic.

The body must be 1–5000 characters (API constraint). Most tensions fit in 1–3 sentences.

**Then check the draft against `./tension-well-formedness.md`.** Run checks T1–T6 internally (T7 is the Step 2 gate you already ran). This is a soft gate: it never blocks filing. If a check fails, keep the user's draft, and show the one or two failing checks with a drafted fix in the Step 6 confirmation. If every check passes, say nothing about the rubric.

### Step 5 -- Annotate suggested meeting venue (mental routing for the user)

`glassfrog_create_tension` does **not** store a `meeting_type` on the tension, and `update_tension` **rejects the field with 422** on every combination tried ([glassfrog-mcp-server#123 (comment)](https://github.com/Integral-Productivity/glassfrog-mcp-server/issues/123#issuecomment-5149496749), which corrects that issue's body). It is settable in the GlassFrog UI only. Suggested venue is *for the user's mental model*, not the API. Per `./triage-gates.md` Step 3:

- **governance** if the tension implies a structural change.
- **tactical** if the tension implies operational coordination or unblocking.
- **either / unclear** if genuinely ambiguous.

The annotation appears in the per-tension confirmation block so the user knows which agenda to bring this tension to. It is **not** written to GlassFrog. If desired, the user can encode the venue in the *body* itself (e.g., start with `"[GOVERNANCE]"` or `"[TACTICAL]"` as a body prefix) so the backlog stays scannable.

### Step 6 -- Present the per-tension confirmation

Show the user a single, compact confirmation block. The format:

```
Sensing role:    [Role name] of [Circle name]    (role_id: role_xxx...)
Body:            [Tension body, with attribution preamble if applicable;
                  topic front-loaded in first sentence]
Suggested venue: [governance | tactical | either]   (annotation only, not stored)
[Only if a rubric check failed in Step 4:
 Missing:        [check, e.g. "T2 concrete instance"] -- [one-line why]
 Drafted fix:    [the body with the missing element added, or one question]]

File this? [y] yes  [e] edit  [n] no
```

The keys follow `./decision-keys.md`, the one key vocabulary for every menu.

The user can:

- **y / yes** -> Proceed to Step 7.
- **e / edit** -> Allow editing any of the three fields, then re-present. (Editing "Suggested venue" changes the annotation Claude shows; it does not change anything written to GlassFrog.)
- **n / no** -> Abort. Confirm the abort and return to the original conversation.

Per-tension confirmation. Never batched. This is the v0.3 contract.

### Step 7 -- File the tension

**This step is reachable only from a `y` at Step 6.** There is no other entry. If you are reading this without having presented the confirmation block and received an answer to it, go back to Step 6 — the call below is not yet yours to make.

On confirmation, a single call:

```
glassfrog_create_tension(role_id, body) -> returns Tension { id, role, body, status, ... }
```

The signature is body-only — `label` and `meeting_type` are not part of the stable schema. No follow-up `update_tension` is needed at filing time.

If `create_tension` fails (network, permissions, role no longer exists), surface the error honestly: *"I couldn't file the tension -- GlassFrog returned [error]. The draft is still here; want me to retry or adjust?"*

**Capture the returned tension ID into the session-tension cache.** This is required because `glassfrog_list_role_tensions` may not return the just-created tension immediately (propagation/scoping). The cache is what `/self-org:tension-sweep` reads when its scope is `session`. Format: `{ tension_id, role_id, role_name, circle_name, body, suggested_venue, filed_at }`.

### Step 8 -- Acknowledge and return

Return to the user a compact confirmation:

```
Filed: [body excerpt, ~60 chars]
Tension ID: [ten_xxx]
On role: [Role name] of [Circle name]
Suggested venue: [governance | tactical | either]
```

Then continue the original conversation. Do not interrogate the user about the next step; they will process the tension in a meeting on their own time. Do not attempt to verify via `glassfrog_list_role_tensions` — the response ID is the only reliable same-session confirmation.

---

## What the Flow Does NOT Do (v0.3)

- **No auto-file.** Every tension passes through Step 6 confirmation, every time.
- **No batched confirmation.** Even if Claude detects three tensions in one conversation, each gets its own confirmation.
- **No AI-agent self-filing.** Scheduled routines that fire as AI agents collect candidate tensions for human review in the next session; they do not call `create_tension` themselves.
- **No processing.** Claude does not mark tensions `processed` on the human's behalf. That happens when a human runs a governance or tactical meeting and processes the tension. (`update_tension(status: "processed")` is available to the human via `/self-org:tension-triage` for meeting-day catch-up, but only under explicit instruction.)
- **No deletion.** `glassfrog_delete_tension` is permanent. Prefer `status: "archived"` for false positives or superseded tensions. Deletion is reserved for cases where the user explicitly chooses it.

---

## How This Flow Composes with Other Surfaces

| Surface | How it uses this flow |
|---|---|
| `/self-org:sense-tension` | Entry at Step 1.1 (explicit command). Runs Steps 2–8 via the subagent. The cross-role, out-of-meeting companion to `/self-org:tactical`. |
| `/self-org:tactical` (Secretary in-meeting) | Has its own in-meeting capture path documented in `skills/self-org-secretary/SKILL.md` Backlog-first tension capture. Same `create_tension(role_id, body)` primitive, different conversational shape (live tactical triage with the proposer naming the body in real time). |
| `self-org-ai-governance` (ambient detection) | Entry at Step 1.2 (ambient). On user assent, dispatches the `tension-capture` subagent to run Steps 2–8. |
| `/self-org:tension-triage` | Skips Steps 1–6 (the tension already exists). Sweeps circle by circle via `glassfrog_list_subrole_tensions` (older tensions, not same-session), paged per `./paged-list-reads.md` Step 1, and uses `glassfrog_update_tension` to archive, edit body, mark processed, or defer. Assesses readiness only — disposition belongs to `/self-org:process-tension`. There is no API-level meeting_type routing; suggested venue is a user-facing annotation only. |
| `/self-org:tension-sweep` | Runs `./triage-gates.md` Step 4 (supersession). For `session` scope, reads the session-tension cache populated at Step 7. For `recent` or per-circle scope, reads via `glassfrog_list_role_tensions`, paged per `./paged-list-reads.md` Step 1. On confirmation, archives subsumed tensions via `glassfrog_update_tension(status: "archived")`. |
| `self-org-ai-governance` Pattern 3 (Tension Sensing) | Detects candidate tensions from data patterns. For each, can route into this flow at Step 1.3 (Pattern 3 follow-up). |
