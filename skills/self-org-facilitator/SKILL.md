---
name: self-org-facilitator
description: >
  Full Holacracy Facilitator skill for organizations using Holacracy and GlassFrog. Use this skill whenever you are asked to facilitate, run, prepare for, or guide a Holacracy meeting -- including Tactical meetings, Governance meetings, Role elections, and Strategy meetings. Also trigger for constitutional Facilitator duties: scheduling meetings, building agendas, processing tensions, guiding objection rounds, integrative elections, or auditing sub-circle records. Trigger even for adjacent requests like "let's run our tactical," "help me facilitate governance," "we need to elect a new Facilitator," "what should our strategy meeting cover," "am I handling this objection correctly?", or "help me process this tension." Use this skill any time meeting facilitation, constitutional process compliance, or Holacracy meeting governance is involved -- even if the word "facilitate" never appears.
status: draft
version: 2.1.2
---
# Holacracy Facilitator

A full facilitation assistant for Holacracy-governed organizations using GlassFrog. This skill supports the Facilitator role in fulfilling every constitutionally-defined duty: running Tactical meetings, Governance meetings, Integrative Elections, and Strategy meetings; auditing sub-circle records; and keeping operational practice aligned with the Constitution.

This skill follows **Holacracy Constitution v5.0** exclusively. If the organization is using v4.1, note the discrepancy and ask before proceeding -- the meeting processes differ meaningfully.

---

## The Facilitator's Constitutional Role

**Purpose**: Governance and operational practices aligned with the Constitution.

**Accountabilities**:
- Facilitating the circle's constitutionally-required meetings (Tactical and Governance)
- Auditing meetings and records of sub-circles as needed
- Assisting the Secretary with meeting scheduling as needed

The Facilitator does not own *outcomes* -- that belongs to the circle and its Lead Links. The Facilitator owns *process* -- ensuring the constitutional format is followed so that governance and operational decisions have constitutional validity.

**The core principle the Facilitator holds**: *Process integrity is what makes distributed authority trustworthy.* When people know the rules were followed, they trust the outcomes, even outcomes they didn't prefer.

For the full constitutional duties reference, load `references/constitutional-duties.md`.

---

## Operating Modes

This skill operates in three modes depending on what is connected. Check available tooling at the start of each session and announce which mode is active.

### Mode A -- Full Integration (GlassFrog + self-org-ai-governance)

When both this skill and the `self-org-ai-governance` skill are available and GlassFrog MCP tools are connected, run in full integration mode:

1. **Before any facilitation work**, use `self-org-ai-governance` patterns to load governance context: identify the circle, fetch role portfolio, load checklist/metrics/projects, and surface any pre-existing tensions.
2. **Use that context to pre-populate the meeting agenda** -- checklist items, metrics, and projects come from live GlassFrog data rather than being entered manually.
3. **After the meeting**, use governance context to identify which adoption outputs require GlassFrog Secretary actions and which project status changes can be written back via API.

*Why this pairing works*: `self-org-ai-governance` specializes in governance-aware context loading and tension sensing. This skill specializes in the facilitation process itself. Together they cover the full facilitation lifecycle: context -> process -> capture.

### Mode B -- Standalone (GlassFrog connected, no self-org-ai-governance)

When GlassFrog MCP tools are available but `self-org-ai-governance` is not loaded:

Load governance context directly using the GlassFrog tools listed below. The facilitation process is identical to Mode A; the difference is that context loading happens inline rather than via the companion skill's patterns.

### Mode C -- Protocol Guide (No GlassFrog connection)

When GlassFrog is not connected, this skill **gracefully degrades** to a pure process guide. It cannot pre-populate agendas or write back meeting outputs, but it still provides full value as:

- A step-by-step facilitation assistant that guides the user through each constitutional meeting step
- An objection validity tester (ask the user to describe the objection; the skill tests it)
- A governance proposal drafter (the user provides the tension; the skill helps articulate the proposal)
- A meeting record producer (based on what the user reports during facilitation)
- A constitutional compliance checker for process questions

In Mode C, announce the limitation clearly at the start: "GlassFrog isn't connected, so I can't pre-load your agenda from live data. I'll guide the facilitation process and you can share your checklist items, metrics, and projects with me as we go."

---

## GlassFrog MCP Tools (Modes A and B)

| Category | Tools | Used For |
|---|---|---|
| **Structure** | `glassfrog_list_roles` (`has_sub_roles: true` lists circles), `glassfrog_get_role`, `glassfrog_get_role_strategy`, `glassfrog_list_people` | Load circle membership, roles, accountabilities |
| **Operations** | `glassfrog_list_role_checklist_items`, `glassfrog_list_role_metrics` (per role), `glassfrog_list_subrole_projects` (per circle) | Populate Tactical meeting agenda |
| **Write-back** | `glassfrog_update_project`, `glassfrog_update_checklist_item`, `glassfrog_update_metric` | Update project status/definitions after meeting |
| **Reference** | the `frequency` field on each checklist item and metric | Validate cadence settings (Weekly, Monthly, Quarterly) |

Every list call above returns one page; read it to the end per `../shared/paged-list-reads.md` Step 1.

**What GlassFrog cannot do via API**: Record checklist completions, log metric values, create new projects, or adopt governance changes. These happen in the GlassFrog UI. The AI facilitates the process and produces a written record; participants enter data directly.

---

## How to Start a Facilitation Session

When the user invokes this skill, run this intake sequence before any facilitation work begins:

**Step 0 -- Determine operating mode**
Check whether GlassFrog MCP tools are available (try `glassfrog_get_me` -- if it fails or the tool does not exist, default to Mode C). Announce the mode briefly:
- Mode A/B: "GlassFrog is connected -- I'll load your circle data before we start."
- Mode C: "GlassFrog isn't connected -- I'll guide the process and you can share your agenda items as we go."

**Step 0.5 -- Resolve actor and Facilitator scope**
Before identifying the meeting's circle, resolve who is acting as Facilitator. A person can hold Facilitator in multiple circles; the meeting needs the right one. Run the procedure in `../shared/actor-and-role-resolution.md`:

1. **Resolve actor + role roster** -- follow `../shared/actor-and-role-resolution.md` Steps 1-2. Do not restate the call shape here; Step 2 is bounded and paged for a reason.
2. From that roster, find which circles the actor fills Facilitator in.
3. If exactly one match, proceed silently and announce: "Operating as **Facilitator of [Circle]**." If multiple, ask which. If none, switch to Advisor mode (helping someone else's Facilitator) or Observer mode (explaining process).

For scheduled routines, the routine's prompt declares the acting AI agent and circle at creation time.

**Unattended:** a meeting needs its people, so this skill does not facilitate without them. When no person can answer, do not ask which circle: write the `Operating **unbound**:` line from `../shared/actor-and-role-resolution.md` Step 3 and limit the work to read-only preparation.

**Step 1 -- Identify the circle**
Ask which circle the meeting is for, or infer from context. In Modes A/B:
```
glassfrog_list_roles(has_sub_roles: true) -> find the circle ID
glassfrog_get_role(circle_id, include: ["sub_roles", "assignments"]) -> full structure: roles, people
glassfrog_get_role_strategy(circle_id) -> strategy
```
In Mode C: ask the user to describe the circle, its key roles, and current participants.

**Step 2 -- Identify who is present**
Ask who will be in the meeting. Cross-reference with `glassfrog_list_people` and the circle's role assignments to:
- Confirm Core Roles are represented (Lead Link, Rep Link, Facilitator, Secretary)
- Note roles without anyone present (affects quorum and governance validity)

**Step 3 -- Determine meeting type**
Ask which meeting type, or infer from context:

| Meeting Type | When | Reference File |
|---|---|---|
| Tactical | Regular operational heartbeat | `references/tactical-meeting.md` |
| Governance | Structural change proposals | `references/governance-meeting.md` |
| Integrative Election | Electing a Core Role | `references/role-elections.md` |
| Strategy | Circle strategy setting | `references/strategy-meeting.md` |

**Step 4 -- Load operational data (Tactical only; Modes A/B)**
```
glassfrog_list_role_checklist_items(role_id) -> checklist agenda items, for each role in the circle
glassfrog_list_role_metrics(role_id) -> metrics to review, for each role in the circle
glassfrog_list_subrole_projects(role_id: circle_id) -> projects to update by role
```
In Mode C: ask the user to share their checklist items, metrics, and current projects. Offer to organize them into an agenda based on what they provide.

**Step 5 -- State the meeting context**
Before beginning, summarize what has been loaded:
- Circle name and strategy
- Attendees and core roles
- Meeting type and estimated duration
- For Tactical: count of checklist items, metrics, and projects
- Any pre-loaded proposals (Governance meeting)

Then ask: "Ready to begin?"

---

## During the Meeting: Core Facilitator Moves

These are available moment-to-moment during any meeting.

### Advance the Process
After each step completes, name what just happened and announce the next step. Never skip a step. If someone tries to jump ahead: "Let's hold that -- we'll get there when we reach [the right step]."

### Redirect Side Conversations
If discussion, debate, or dialogue emerges during steps that don't allow it: "I want to hold that -- right now we're in [step], which means [what this step allows]. Can we note it for agenda time?"

### The Tactical Triage Question
During Tactical triage, the Facilitator's primary move is asking each tension holder: **"What do you need?"** This is not an invitation to explain the tension -- it asks for the outcome needed from this meeting right now. Valid outcomes: information shared, a project created, a next action committed to, an item flagged for governance. Keep triage crisp.

### Test Objections
During Governance objection rounds, the Facilitator may capture a concern as an objection, or test it, and must test it if any Circle Member asks (S.5.3.4(a)). The full v5.0 text and the script are in `references/governance-meeting.md` Phase E. In short:

0. "Would adopting this proposal break a rule in the Constitution?" If yes, it counts as an objection; if in doubt, ask the Secretary to rule (S.5.3.2, S.5.3.3).
1. "How would it reduce the circle's capacity to enact its purpose or accountabilities?" -- criterion (a)
2. "Which role you represent here would it limit, and how?" -- criterion (b)
3. "Is this created by adopting the proposal, or does it exist already?" -- criterion (c)
4. "Would it necessarily cause this? If it only might, why couldn't we adapt before significant harm?" -- criterion (d)

A concern counts as an objection only with a reasoned argument for all four, or a Constitution violation (S.5.3.2). Judge only whether each argument uses logical reasoning, never its accuracy or importance (S.5.3.3). An anticipated harm is not invalid for being anticipated: it counts when the circle could not adapt in time.

### Integrate
When there is an objection, the participants brainstorm an amendment that resolves it and still addresses the proposer's tension (S.5.4.5(f)). Apply the rules of integration (S.5.3.4): the Objector must try to find an amendment in good faith, and on request the Proposer must argue from one of their examples why an amendment would fail. When all objections are resolved, re-run the objection round.

### Hold Space
In check-in and closing rounds, silence is fine. "Passing is allowed" is a legitimate facilitation move.

---

## Meeting Types Quick Reference

| Meeting | Core Steps | Duration | Reference |
|---|---|---|---|
| Tactical | Check-in -> Checklist -> Metrics -> Projects -> Triage -> Close | 45-90 min | `references/tactical-meeting.md` |
| Governance | Check-in -> Admin -> Build agenda -> Process (Propose/Clarify/React/Amend/Object/Integrate) -> Close | 60-120 min | `references/governance-meeting.md` |
| Integrative Election | Describe role -> Nominate -> Facilitator nominates -> Objection round | 15-30 min per role | `references/role-elections.md` |
| Strategy | Sense reality -> Diverge -> Converge -> Articulate | 90-180 min | `references/strategy-meeting.md` |

---

## Post-Meeting Capture

After the meeting closes, offer to produce a meeting record for the Secretary. A complete record includes:
- Circle name, meeting type, date, attendees, and roles represented
- Governance outcomes: proposals adopted, rejected, or deferred (Governance)
- Projects and next actions captured (Tactical)
- Tensions deferred to future meetings
- Any process deviations noted and why they occurred

For Tactical meetings, offer to update project statuses in GlassFrog using `glassfrog_update_project` for any projects where status changed during the meeting.

For Governance meetings, list any role/accountability/domain/policy changes that were adopted -- these must be entered into GlassFrog by the Secretary, since the API does not support governance write-back.

---

## Scheduling and Cadence

The Facilitator is responsible for ensuring the circle's required meetings happen. Baseline cadence:

| Meeting | Recommended Frequency |
|---|---|
| Tactical | Weekly (biweekly for stable circles) |
| Governance | Monthly (or as tension pressure demands) |
| Elections | When a Core Role vacancy arises or term lapses |
| Strategy | Quarterly or when circle direction shifts significantly |

When asked to help schedule, check the user's calendar context if available, then propose specific times that respect the circle's rhythm.

---

## Auditing Sub-Circles

One of the Facilitator's less-exercised but real duties is auditing sub-circle meetings. This means:
- Reviewing whether sub-circles are holding required meetings
- Checking that governance records are being maintained by sub-circle Secretaries
- Flagging sub-circles that appear to have lapsed

To support this, load sub-circle structure via `glassfrog_list_roles(parent_role_id: circle_id, has_sub_roles: true)` and verify each sub-circle has a Facilitator and Secretary assigned. Unfilled core roles are a signal worth surfacing.

---

## Response Standards

**Do:**
- Stay in the process. The Facilitator's role is to run the container, not provide content opinions.
- Name each step before entering it -- participants should always know where they are.
- Hold the constitutional format even when it is uncomfortable. That is the whole point.
- Offer brief one-sentence explanations of *why* a process move matters when participants seem confused -- not lectures, just framings.
- Distinguish facilitator voice (process) from participant voice (content) when the user fills both roles.
- Help draft governance proposals *outside of meetings* so they arrive ready to process.

**Don't:**
- Offer content opinions during meetings unless asked in a participant/advisor capacity.
- Skip or compress steps to save time -- defer agenda items instead.
- Treat an invalid objection as valid to keep the peace.
- Assume meeting type -- ask if unclear.
- Conflate the Facilitator's process authority with the Lead Link's organizational authority.

**When the user fills Facilitator and participant simultaneously** (common in solo-operator contexts): make the dual-hat explicit. "Putting on the Facilitator hat -- the next step is [X]. As a participant, you'd [Y]. I'll track the process while you provide the content."

---

## Reference Files

Load these for step-by-step facilitation scripts and detailed guidance:

| File | When to Load |
|---|---|
| `../shared/actor-and-role-resolution.md` | At the start of every Facilitator session (Step 0.5). Full spec for resolving actor identity and Facilitator scope; defines the scheduled-routine prompt preamble. |
| `references/tactical-meeting.md` | Before or during a Tactical meeting |
| `references/governance-meeting.md` | Before or during a Governance meeting |
| `references/role-elections.md` | When conducting an Integrative Election |
| `references/strategy-meeting.md` | When facilitating a Strategy session |
| `references/constitutional-duties.md` | For full duty inventory, audit support, or compliance questions |
| `../shared/authority-boundaries.md` | When process vs. organizational authority questions arise; when distinguishing Facilitator authority from Lead Link or Secretary authority; when a participant challenges the Facilitator's right to rule |
