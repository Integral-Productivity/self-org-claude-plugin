# Paged List Reads -- Shared Reference

GlassFrog list tools return **one page** per call, not the whole list. The default page holds 50 items. A read that takes the first page and treats it as the whole list loses every record after it, and says nothing about the loss. A role with more actions than one page then shows a met clause as unmet, a busy project as idle, or a project with a next action as one without.

This file is the one place that says how to read a GlassFrog list in full. A surface that reads a list cites it, by the step it needs, instead of restating the loop. `scripts/skills-lint.sh` check 21 fails a command, skill, or subagent that names a work-list tool and never cites this file (#569).

The work-list tools are the ones that list actions, projects, and tensions: `glassfrog_list_role_actions`, `glassfrog_list_subrole_actions`, `glassfrog_list_project_actions`, `glassfrog_list_my_actions`, `glassfrog_list_role_projects`, `glassfrog_list_subrole_projects`, `glassfrog_list_sub_projects`, `glassfrog_list_my_projects`, `glassfrog_list_role_tensions`, and `glassfrog_list_subrole_tensions`. Every other `glassfrog_list_*` tool pages the same way, and the same steps apply to it.

---

## Step 1 -- Page until the list says it is done

Every list response carries a `pagination` envelope beside its `items`:

```
glassfrog_list_role_actions(role_id)
  -> { items: [...], pagination: { per_page, has_next_page, next_cursor } }
glassfrog_list_role_actions(role_id, cursor: <next_cursor>)   # repeat while has_next_page
```

1. Make the first call with the arguments the surface names.
2. Read `pagination.has_next_page`. When it is `true`, call the same tool again with **the same arguments** plus `cursor: <next_cursor>`. Do not change a filter, `include`, or `per_page` between pages, or the cursor points into a different list.
3. Repeat until `has_next_page` is `false`. Union the `items` of every page; that union is the list.
4. A response with no `pagination` envelope is one whole list. Treat it as complete.

A surface may set `per_page` when its records are large. The role roster pages at `per_page: 10`, because each role embeds its whole governance (`./actor-and-role-resolution.md` Step 2). A larger `per_page` is not a way to skip the loop: whatever page size you ask for, read `has_next_page` on every response.

## Step 2 -- Conclude absence only from the whole list

A conclusion that something is **not there** needs every page: a clause with no evidence, a project with no next action, a project with no recent action, no open tension, no duplicate. Before you write such a conclusion, check that the last page you read said `has_next_page: false`.

- **A page fails.** When a later page errors, the read is incomplete. Keep what the earlier pages returned, and say which list was cut short. Do not turn the missing pages into "none": an absence drawn from a cut-short list is a gap, and the surface reports it as a gap.
- **Stop early only to find one known item.** A surface looking for one specific record (a target role in the roster, a project by its exact id) may stop paging once it has found it. It may not stop early and then conclude that anything else is absent.

## Step 3 -- What a full read does not promise

`has_next_page: false` means this call's list is done. It does not mean the call covered what its description says.

- `glassfrog_list_subrole_tensions` is documented as recursive and returns direct children only, with `has_next_page: false` on the last page (glassfrog-mcp-server#122). Treat every `list_subrole_*` call as direct-children-only: sweep each sub-circle and union the results, as `/self-org:tension-triage` step 3 does.
- A status filter takes one value. A read that needs two statuses makes one paged read per status and unions them.
- `glassfrog_get_project(project_id, include: ["actions"])` embeds the project's actions in one record and has no pages. It is a single read, not a list read.
