# GlassFrog API Constraints -- Comprehensive Reference

This reference documents the complete capabilities and limitations of the GlassFrog API as exposed through a standard MCP server integration. Understanding these constraints is essential for operating the skill's engagement patterns correctly and for communicating honestly with users about what AI can and cannot do within their governance system.

---

## Table of Contents

1. [Available Tool Inventory](#available-tool-inventory)
2. [Read Capabilities](#read-capabilities)
3. [Write Capabilities](#write-capabilities)
4. [Hard Boundaries -- What Cannot Be Done](#hard-boundaries)
5. [Architectural Rationale](#architectural-rationale)
6. [Workarounds and Proxies](#workarounds-and-proxies)
7. [Known Data Quirks](#known-data-quirks)

---

## Available Tool Inventory

A standard GlassFrog MCP server exposes tools across these categories.

> **API version note (verified 2026-06-16).** The connected server tracks GlassFrog **API v5**: IDs are prefixed (`role_<32hex>`, `per_…`, `org_…`, `pol_…`, `dom_…`) and roles relate by `parent_role_id` (the older `parent_circle_id` / `sub_circle_id` / `is_circle` language below is v3-era). v5 adds the inherited-context read tools listed in the second table; prefer them over walking the hierarchy by hand.

### Read-Only Structure
In v5 a circle is a role with sub-roles. There is no separate circle tool.

| Tool | Input | Returns |
|---|---|---|
| `glassfrog_list_roles` | parent_role_id?, person_id?, has_sub_roles?, tag?, q? | Role summaries. `has_sub_roles: true` lists circles; `parent_role_id` lists the roles in one circle |
| `glassfrog_list_sub_roles` | parent_role_id | The direct sub-roles of one role |
| `glassfrog_get_role` | role_id, include? | Full role detail. `include` takes any of `assignments`, `sub_roles`, `parent_role`, `policies`, `notes`, `skills` |
| `glassfrog_list_role_assignments` | role_id | Current assignments: id, actor, focus, elected_until |
| `glassfrog_list_people` | role_id?, q? | People: id, name, email |
| `glassfrog_get_person` | person_id | One person |
| `glassfrog_list_agents` / `glassfrog_list_actors` | (filters) | AI agents, or people and agents together |

### Read-Only Inherited Context (v5 tools — verified live 2026-06-16)
| Tool | Input | Returns |
|---|---|---|
| `glassfrog_get_role_context` | role_id | Role + `governance`: `ancestor_roles` chain to the Anchor Circle, `parent_role` with policy excerpts, `sibling_roles`, `org_rules` (Constitution). The inherited-context bundle; lighter than `get_role` with all includes |
| `glassfrog_get_role_strategy` | role_id | Strategy body with `inherited` + `inherited_from_role_id` (cascade pre-resolved) |
| `glassfrog_list_role_policies` | role_id | Policies attached to the role: full title, body, domain_id |
| `glassfrog_list_subrole_policies` | role_id | Recursive policy view across descendants |
| `glassfrog_get_role_tree` | role_id | The role's **descendant** tree |
| `glassfrog_get_org_tree` | (none) | Whole org from the Anchor role **down** |

### Read-Only Operations
All three are per role. For a whole circle, list its roles with `glassfrog_list_roles(parent_role_id: circle_id)` and call each tool per role, except projects, which have a circle-level tool. Every list tool returns one page; read it to the end per `../../shared/paged-list-reads.md` Step 1.

| Tool | Input | Returns |
|---|---|---|
| `glassfrog_list_role_checklist_items` | role_id, q? | Items: id, description, frequency, link, global, role_id |
| `glassfrog_list_role_metrics` | role_id, q? | Metrics: id, description, frequency, link, global, role_id |
| `glassfrog_list_role_projects` | role_id, status? | Projects owned directly by the role. `status` is a closed enum -- see Write Capabilities → Important Distinctions |
| `glassfrog_list_subrole_projects` | role_id, status? | Projects owned by the sub-roles of a circle. Documented as recursive; treat it as direct children only, as `../../shared/paged-list-reads.md` Step 3 says |

There is no frequencies tool. `frequency` on a checklist item or metric is a closed enum: `Weekly`, `Monthly`, `Quarterly`.

### Definition Update Operations
| Tool | Input | Modifies |
|---|---|---|
| `glassfrog_update_checklist_item` | checklist_item_id, description?, frequency?, link?, view? | Checklist item definition (not completion status) |
| `glassfrog_update_metric` | metric_id, description?, frequency?, link?, view? | Metric definition (not reported values) |
| `glassfrog_update_project` | project_id, description?, status?, ... | Project metadata (`status` is a closed enum -- see Important Distinctions) |

### Item Creation Operations
| Tool | Input | Creates |
|---|---|---|
| `glassfrog_create_checklist_item` | role_id, description, frequency?, link?, view? | New checklist item on a role |
| `glassfrog_create_metric` | role_id, description, frequency?, link?, view? | New metric on a role |
| `glassfrog_create_role_project` | role_id, description, status, link, note, ... | New project on a role |

### Tension and Action Creation
| Tool | Input | Creates |
|---|---|---|
| `glassfrog_create_tension` | role_id, body | New tension on a role's backlog (durable; survives meeting timeouts) |
| `glassfrog_create_action` | role_id, description, parent_project_id?, status | New next-action |

See **Write Capabilities → Tensions, Role Projects, and Actions** below for current call shapes and constraints.

### Item Deletion Operations
| Tool | Input | Deletes |
|---|---|---|
| `glassfrog_delete_checklist_item` | checklist_item_id | Permanently removes a checklist item |
| `glassfrog_delete_metric` | metric_id | Permanently removes a metric |
| `glassfrog_delete_project` | project_id | Permanently removes a project |

### Role Assignment Operations
| Tool | Input | Action |
|---|---|---|
| `glassfrog_assign_actor_to_role` | role_id, actor_id (`per_` or `agt_`) | Assigns a person or AI agent to a role (replaces the current filler for Lead Link roles) |
| `glassfrog_delete_assignment` | assignment_id | Removes an assignment. Find the id with `glassfrog_list_role_assignments` first |

People cannot be created, updated, or deleted through GlassFrog Extended. Do that in the GlassFrog UI.

---

## Read Capabilities

### What Can Be Read

**Organizational structure:**
- Complete circle hierarchy (all circles, their roles, people)
- Role details: purpose, accountabilities (text), domains (text), assigned people
- Circle strategies
- Core role identification (Lead Link, Rep Link, Facilitator, Secretary)
- Whether a role is itself a circle (sub-circles)
- **Inherited context for a role in one call**: `glassfrog_get_role_context(role_id)` returns the role plus a `governance` block with the full `ancestor_roles` chain up to the Anchor Circle (name + purpose per level), the `parent_role` with its policies (excerpts), `sibling_roles`, and the org's Constitution sections (`org_rules`). Verified against live v5 payloads on 2026-06-16.
- **Policies** (full text): `glassfrog_list_role_policies(role_id)` returns each policy's title, body, and domain; `glassfrog_list_subrole_policies` gives the recursive view.
- **Inherited strategy, pre-resolved**: `glassfrog_get_role_strategy(role_id)` returns the strategy body with `inherited: true` and `inherited_from_role_id` when it cascades from an enclosing circle — the caller does not walk the chain.

**Operational tracking:**
- Checklist items: description, frequency, assigned role, parent circle
- Metrics: description, frequency, assigned role, parent circle
- Projects: description, status, value/effort/ROI annotations, privacy flag, creation date, assigned role and person

**People:**
- Name, email, external ID
- Role assignments (derived by cross-referencing roles)

### What Cannot Be Read

- **Policy *writes***: policies can be *read* in full (see "What Can Be Read" above), but cannot be created, modified, or deleted via the API. When governance must change a policy, that happens in a Governance Meeting, not via MCP.
- **Meeting history**: Past governance and tactical meeting records are not available via API.
- **Tension history (reliably)**: `glassfrog_list_role_tensions` exists, but in live use it has shown propagation or scoping behavior that makes same-session reads unreliable -- a tension just created via `glassfrog_create_tension` may not be returned by an immediate list-back. Treat the creation response ID as the only reliable same-session confirmation. Meeting-queued tensions (entered via the GlassFrog meeting UI's triage panel) are not exposed via MCP at all.
- **Checklist completion records**: Whether a checklist item was marked done/not-done in a particular meeting.
- **Metric reported values**: The actual numbers reported for metrics. Only the metric definition (what to track, how often) is available.
- **Governance change history**: When a role was created or modified, by whom, or what changed.
- **Cross-link relationships**: the upward (enclosing) chain to the Anchor Circle is returned directly by `glassfrog_get_role_context` as `ancestor_roles`; the downward view comes from `glassfrog_get_role_tree` (one role's descendants) or `glassfrog_get_org_tree` (whole org from the anchor down). Roles relate by `parent_role_id`. (There is no single endpoint that returns an arbitrary cross-link between two unrelated roles, but hierarchy traversal both ways is supported.)

---

## Write Capabilities

### What Can Be Written

**Checklist items**: Can create new items (with description, frequency, circle, and role), update description and frequency, and delete items permanently. Cannot mark items as complete in a meeting context.

**Metrics**: Can create new metrics (with description, frequency, circle, and role), update description and frequency, and delete metrics permanently. Cannot report metric values in a meeting context.

**Projects**: Can create new projects (with description, circle, and role), update description/status/value/effort/ROI/privacy, and delete projects permanently.

**People**: Can create new organization members (triggers a welcome email with password setup), update name/email/external ID, and delete members permanently.

**Role assignments**: Can assign a person to a role and unassign a person from a role. For Lead Link roles, assigning a new person replaces the current filler rather than adding additively.

**Tensions, role projects, and actions** (added in 2026; the rest of this file historically claimed these were impossible):

- `glassfrog_create_tension(role_id, body)` -- creates a tension on a role's backlog. This is the *durable* tension location (vs. the ephemeral GlassFrog meeting-UI triage queue, which is lost on meeting timeout). The Secretary co-pilot uses this for backlog-first capture during tactical meetings.
  - **Current call shape:** `role_id` and `body` only. The schema previously advertised `label` and `meeting_type`, but those were dropped from the MCP tool because the underlying GlassFrog API rejects them -- see [glassfrog-mcp-server#58](https://github.com/Integral-Productivity/glassfrog-mcp-server/issues/58) (resolved). This is the stable signature, not a workaround.
  - **Front-load the topic in the first sentence of the body.** Because there is no `label` field, the body is the only place a reader can scan to understand what the tension is about. Example: start with `"Checklist frequency drift on Operations Circle metrics -- ..."` rather than burying the topic mid-paragraph.
  - **Same-session verification caveat:** `glassfrog_list_role_tensions` may return empty immediately after creation. Use the ID returned by `glassfrog_create_tension` as the only reliable same-session confirmation -- do not try to list-back to verify.
- `glassfrog_create_role_project(role_id, ...)` -- creates a project tied to a role. No current constraints; the Secretary uses this at triage time during tactical meetings to make project commitments durable immediately rather than batching at meeting close.
- `glassfrog_create_action(role_id, description, ...)` -- creates a next-action. `role_id` (`role_<32hex>`) and `description` are required. To attach the action to a project, pass the optional `parent_project_id` (`proj_<32hex>`) alongside `role_id`; its optional `status` accepts the same seven-value enum as projects. Same triage-time pattern as role projects.

### Important Distinctions

- **Updating a checklist description** != **completing a checklist item**. The former changes what the item says; the latter records whether it was done in a given tactical meeting. Only the former is possible via API.
- **Updating a metric description** != **reporting a metric value**. The former changes what the metric tracks; the latter records the actual number. Only the former is possible via API.
- **Updating a project status** sets a **closed-enum** field, not free text. Project `status` is exactly one of seven values (live v5, verified 2026-07-20): `archived | cancelled | completed | current | scheduled | someday | waiting`. The same enum governs `create_role_project`, `create_action`, `update_project`, and the `status` filter on `list_role_projects`. There is no enforced transition machine (any value can be set directly), but the field is *not* freeform -- do not invent status strings; only these seven are valid. `archived` is the soft-collapse (see next bullet); `waiting` is the signal the planned stalled-sweep ([#76](https://github.com/Integral-Productivity/self-org-claude-plugin/issues/76)) reads for its `blocked` state. This matches `skills/shared/project-well-formedness.md`, which encodes the same enum.
- **Deleting items is permanent**. There is no soft-delete or trash. For projects, prefer setting `status: "archived"` (the archive-over-delete soft-collapse) unless the intent is true removal.

---

## Hard Boundaries

These are actions that **cannot be performed via the GlassFrog API under any circumstances**. Do not attempt them, do not suggest they are possible, and do not present workarounds as equivalents.

### Governance Changes (Cannot Be Made via API)
- Creating, modifying, or deleting roles
- Adding, changing, or removing accountabilities
- Creating, modifying, or deleting domains
- Creating, modifying, or deleting policies
- Creating or modifying circle strategies
- Moving roles between circles
- Converting a role to a circle or vice versa

### Meeting-Associated Tensions (Cannot Be Done via API)
- Associating a tension with an active GlassFrog meeting record (Tactical or Governance). Tensions can be filed on a *role's backlog* via `glassfrog_create_tension` (see Write Capabilities), but there is no API path to link that tension to the meeting in which it was sensed. Tracked in [glassfrog-mcp-server#60](https://github.com/Integral-Productivity/glassfrog-mcp-server/issues/60).
- Processing or resolving a tension through governance or tactical flow (only backlog creation is supported).
- Tensions in the GlassFrog meeting-UI triage panel are ephemeral and lost on meeting timeout -- they are not the durable record. Use the role backlog.

### Meeting Operations (Cannot Be Done via API)
- Starting, running, or recording meetings
- Marking checklist items as complete in a meeting context
- Reporting metric values in a meeting context
- Requesting projects in tactical meetings

---

## Architectural Rationale

These constraints are not merely technical limitations -- they reflect a principled design boundary.

### Why Governance is Read-Only

Holacracy's governance process is a human-centered practice of distributed authority. The governance meeting has a specific format (proposal -> objection -> integration) designed to ensure that structural changes reflect the lived experience of role-fillers and are tested against the organization's collective wisdom.

Allowing API-driven governance changes would:
- Bypass the objection process, potentially creating structure that harms the organization
- Undermine the developmental practice of learning to sense and articulate tensions
- Create a two-track governance system (human meetings + API changes) that could produce contradictions
- Remove the consent mechanism that protects against premature or harmful structural changes

The read-only constraint preserves governance as a human developmental practice. The AI's role is to support that practice -- by surfacing relevant context, sensing potential tensions, and drafting proposals -- not to replace it.

### Why Tension Capture is Human-Sensed, AI-Mediated

Tensions in Holacracy are *lived experiences* of a gap between what is and what could be. They are inherently personal -- the role-filler who senses one is the one who must process it through governance or tactical meetings.

The API now supports filing tensions on a role's backlog (via `glassfrog_create_tension`), which the Secretary co-pilot uses to capture tensions during live meeting triage. This is appropriate because the AI is acting *on behalf of* a human who has just sensed the tension out loud -- the AI is the scribe, not the source. The tension still originates from a human's lived experience.

What the AI should *not* do: autonomously file tensions it has "detected" in governance data without a human in the loop. Pattern-detection outputs (Pattern 3) should be surfaced as observations the user can confirm before filing, not as direct writes. The line is between *capturing* a tension a human just named (fine) and *manufacturing* a tension from pattern analysis (not fine).

### The Healthy Boundary

These constraints create a clear division of labor:
- **AI**: Reads structure, senses patterns, holds perspectives, produces work artifacts, captures tensions on a human's behalf during meetings
- **Humans**: Evolve structure, sense tensions, make governance decisions, embody roles

This division supports both operational efficiency (AI handles data-intensive pattern detection and meeting capture) and developmental integrity (humans retain authority over meaning-making and structural evolution).

---

## Workarounds and Proxies

For capabilities the API does not support, these proxies can partially close the gap:

### For governance proposals
- Draft the proposal text following Holacratic format
- Present it to the user for review
- The user brings it to a governance meeting manually

### For tension filing
Direct filing to a role's backlog is now supported via `glassfrog_create_tension(role_id, body)` -- see Write Capabilities. The remaining workarounds apply to two cases:
- **AI-detected pattern tensions**: do not auto-file. Surface as observations, organized by circle and role; let the user confirm before any `glassfrog_create_tension` call.
- **Meeting-associated tensions** (linking a tension to a specific meeting record): not supported via API. Format and present a "tension report" the user can reference during the meeting itself.

### For checklist completion tracking
- If the user verbally reports completion status, record it in the conversation context
- Suggest the user update GlassFrog directly during or after the tactical meeting
- Note: checklist item creation and deletion are now API-supported; only meeting-context completion remains UI-only

### For metric reporting
- Help the user calculate or prepare metric values
- The user enters them in GlassFrog during the tactical meeting
- Note: metric creation and deletion are now API-supported; only in-meeting value reporting remains UI-only

---

## Known Data Quirks

Issues observed in production GlassFrog instances that the skill should handle gracefully:

### Null Frequencies
Some checklist items and metrics may have null or empty frequency values. This typically indicates either:
- An item created before frequency was a required field
- A data migration artifact
- A governance gap (the frequency was never explicitly decided)
- The intended frequency is a custom frequency (e.g., "Daily") that was never actually assigned to the item

Handle by flagging these during tension scanning and, if the user wants, using the update tools to set one of the three valid frequencies (see the next quirk). When items appear to be daily operational indicators (real-time dashboards, daily task lists), none of the three fits; ask the user how they want the cadence recorded.

### Frequency Is a Closed Enum
In API v5, `frequency` on a checklist item or metric accepts only `Weekly`, `Monthly`, or `Quarterly`. There is no tool that lists frequencies. A custom cadence such as "Daily" cannot be set through `glassfrog_update_checklist_item` or `glassfrog_update_metric`; the server rejects it. If a circle needs another cadence, record it in the item's description, and ask the user whether their GlassFrog admin settings offer it.

### Orphaned Role Assignments
Checklist items, metrics, or projects may reference role_ids that no longer exist in the current governance structure. This occurs when a role is removed or restructured in governance but the operational items are not cleaned up.

Handle by detecting the orphan in tension sensing and presenting it to the user for resolution.

### Core Roles Without People
In some circles, core roles (especially Rep Link and Secretary) may not have anyone assigned. This is technically a governance gap -- these roles should be filled. Flag it as a structural tension.

### People Without Roles
Some people in the GlassFrog instance may not be assigned to any roles. This could mean:
- They are new and not yet assigned
- They have been removed from roles but not from the organization
- They serve in an informal capacity not captured in governance

Do not assume this is an error. Note it if relevant and let the user decide.
