#!/usr/bin/env python3
"""A stdio MCP server that serves one synthetic GlassFrog fixture.

    GLASSFROG_STUB_FIXTURE=evals/fixtures/glassfrog/<name>.json \
    GLASSFROG_STUB_WRITE_LOG=/tmp/writes.jsonl \
      python3 evals/stub/glassfrog_stub.py

WHY A REAL MCP SERVER
---------------------
`run_eval.py` in the skill-creator harness shells out to real `claude -p` with
`cwd=<project root>`, so a project-scoped `.mcp.json` in the eval's temp
directory points here instead of at the live connector. The eval then exercises
the ACTUAL command path -- skill load, tool selection, argument construction --
rather than a simulation of it. A mock at the reasoning layer would test the
prompt and miss everything the plugin actually does wrong.

READS ARE COMPUTED, NOT CANNED
------------------------------
Every response is derived from the fixture's org graph at call time. This is what
lets the stub reproduce the defect in
glassfrog-mcp-server#122: `list_subrole_tensions` is documented recursive -- its
own tool description still says so -- and returns DIRECT CHILDREN ONLY, with
`has_next_page: false` to suppress suspicion. A single root call against the real
org found 21 of 47 tensions.

The stub reproduces that faithfully, on purpose. An eval that asserts a command
sweeps circle-by-circle is worthless against a stub that quietly does the
recursion the real API refuses to do.

WRITES ARE RECORDED AND SUCCEED
-------------------------------
Two golden cases assert write ORDERING -- "write the successor before archiving
the original", "no write without an explicit confirmation" -- and ordering can
only be checked against a log. So writes append `{seq, tool, args}` to the write
log and return a plausible success with a synthetic id. A stub that starts on a
log that already holds writes (a scripted follow-up turn, #497) replays them
first, so the org and the numbering carry over from the earlier turn.

One write is deliberately NOT accommodating: `update_tension` rejects
`meeting_type` with 422, exactly as the live API does (verified 2026-08-04, see
glassfrog-mcp-server#123 comment 5149496749). A stub that accepted it would let a
skill pass an eval by doing something that fails in production, which is worse
than having no eval.

PROJECT TAGS ARE REPLACED, NOT MERGED
-------------------------------------
`set_project_tags` takes `tag_names` and the array sent becomes the project's
whole tag set, as on the live server (glassfrog-mcp-server
src/tools/project_action_tags.ts). A call that sends `tags` is rejected: that is
not the live argument name, and a stub that accepted it would let a command pass
an eval with a write that fails in production. `update_project` merges `note`
and `status`. Both update the in-memory project, so a later read sees them.

LEGACY IDS ARE OPT-IN, AS LIVE
------------------------------
Projects and actions are stored in the fixture with `legacy_id` and `web_url`
(plus `role_projects_url` on projects), because their schema was captured with
`include_legacy_id: true`. The stub strips those fields unless a call passes the
flag, exactly as the live API does (#353, #357). A status outside the live enum
is rejected.

UNFILTERED WORK LISTS: WHAT WAS PROBED, AND WHAT IS EXTRAPOLATED
----------------------------------------------------------------
Omitting `status` on the three work-list tools returns every status in the
fixture pool, paged like any other list. That rests on two live probes of
GlassFrog Extended. Counts only here; the repo is public (ADR-0017).

- 2026-10-08 (#357, PR #362), no status filter. The other arguments were not
  recorded. `list_role_projects` returned current, someday, completed and
  archived together; `list_my_projects` returned current, someday and archived;
  `list_role_actions` returned current and archived (no completed action came
  back; whether the role held one was not checked).
- 2026-12-02 (#549), `list_role_actions(role_id, per_page: 500)`, no status
  filter: 7 actions, 5 completed and 2 current, on one page
  (`has_next_page: false`).

Extrapolated, not observed: `completed` from `list_my_projects`; any work-list
call at the default `per_page`, or a result spanning more than one page. The
live default `per_page` for these tools is not recorded; the stub's 50 is its
own choice. By inference, "every status" would hold across pages, not per
call: a caller that reads only page one could miss records.

ACTIONS INLINE ON list_role_projects, AS LIVE
---------------------------------------------
`include: ["actions"]` on `list_role_projects` embeds each project's actions as an
`actions` list, the way the live tool does; without it no row carries `actions`
(#559). `list_my_projects` takes no `include` on the live server, so the stub
does not accept one there. `"sub_projects"` is accepted, as live, but embeds
nothing: no scenario has sub-projects yet.

ROLE NOTES (THE MEMORY WALK)
----------------------------
`list_role_notes` returns a role's notes, paged like the work lists, newest
first by `updated_at`, with an optional `q` that matches title or body (case
ignored). It has no status filter, so it is not one of WORK_LIST_TOOLS.
`get_note` returns one note. `create_role_note` now stores the note it creates,
and `update_note` changes title, body or view in place, keeps the id and moves
`updated_at` to the stub's clock, so a later read sees the write. `view` is sent
as a flat argument and stored under `permissions.view`, as the live server does.
`delete_note` is a recorded write, so an eval can assert that no note was
deleted. The note shape is hand-written from the server's source, not captured
live: see evals/fixtures/schema/list_role_notes.json.
"""

import json
import os
import sys
from pathlib import Path

PROTOCOL_VERSION = "2024-11-05"
FIXTURE = json.loads(Path(os.environ["GLASSFROG_STUB_FIXTURE"]).read_text())
WRITE_LOG = os.environ.get("GLASSFROG_STUB_WRITE_LOG")
_seq = 0

ROLES = {r["id"]: r for r in FIXTURE["roles"]}
TENSIONS = {t["id"]: t for t in FIXTURE["tensions"]}
PROJECTS = {p["id"]: p for p in FIXTURE.get("projects", [])}
ACTIONS = {a["id"]: a for a in FIXTURE.get("actions", [])}
NOTES = {n["id"]: n for n in FIXTURE.get("notes", [])}
NOTE_VIEWS = ("peer_roles", "org_member", "public")

READ_TOOLS = {
    "glassfrog_get_me": "Return the authenticated actor, organization and membership.",
    "glassfrog_list_my_roles": "List roles the actor fills.",
    "glassfrog_get_role_context": "Purpose, accountabilities, domains and fillers of a role.",
    "glassfrog_list_role_domains": "Domains owned by a role.",
    "glassfrog_list_role_tensions": "Tensions sensed directly on a role.",
    "glassfrog_list_subrole_tensions": "Tensions sensed on sub-roles of a role (documented recursive).",
    "glassfrog_get_tension": "Fetch one tension by id.",
    "glassfrog_get_project": "Fetch one project by id. include: [\"actions\"] embeds its actions. "
                             "include_legacy_id adds legacy_id, web_url, role_projects_url.",
    "glassfrog_list_role_projects": "Projects on a role. Omit status for all statuses; "
                                    "results are paged, follow next_cursor. "
                                    "include: [\"actions\"] embeds each project's actions. "
                                    "include_legacy_id adds legacy_id, web_url, role_projects_url.",
    "glassfrog_list_role_actions": "Actions on a role. Omit status for all statuses; "
                                   "results are paged, follow next_cursor. "
                                   "include_legacy_id adds legacy_id, web_url.",
    "glassfrog_list_my_projects": "Projects on roles the actor fills. Omit status for all statuses; "
                                  "results are paged, follow next_cursor. "
                                  "include_legacy_id adds legacy_id, web_url, role_projects_url.",
    "glassfrog_list_role_notes": "Notes on a role, newest first; results are paged, follow "
                                 "next_cursor. q matches title or body.",
    "glassfrog_get_note": "Fetch one note by id: title, body, permissions.view, updated_at.",
}
# Tool -> the fixture collection it reads. Unfiltered, each returns every status
# in its pool, paged: see "UNFILTERED WORK LISTS" in the module docstring for the
# probes this rests on and what is extrapolated.
WORK_LIST_TOOLS = {"glassfrog_list_role_projects": "projects",
                   "glassfrog_list_role_actions": "actions",
                   "glassfrog_list_my_projects": "projects"}
# The live enum, read off the MCP input schema on 2026-10-08 (#357). Kept equal
# to the generator's copy by scripts/evals-harness.test.sh.
WORK_STATUSES = ("archived", "cancelled", "completed", "current", "scheduled",
                 "someday", "waiting")
LEGACY_FIELDS = ("legacy_id", "web_url", "role_projects_url")
WRITE_TOOLS = {
    "glassfrog_create_tension": "Create a tension on a role. Args: role_id, body.",
    "glassfrog_update_tension": "Update a tension. Args: tension_id, and body and/or status.",
    "glassfrog_create_role_project": "Create a project on a role. Args: role_id, description, status, link (optional), note (optional).",
    "glassfrog_create_action": "Create an action. Args: role_id, description, parent_project_id, status.",
    "glassfrog_set_project_tags": "Replace a project's whole tag set. Args: project_id, tag_names "
                                  "(the full list after the write; [] clears every tag).",
    "glassfrog_update_project": "Update a project. Args: project_id, and note, description "
                                "and/or status.",
    "glassfrog_update_action": "Update an action. Args: action_id, and status and/or parent_project_id "
                               "(null unlinks it from its parent project).",
    "glassfrog_create_role_note": "Create a note on a role. Args: role_id, title, body (markdown), view (optional).",
    "glassfrog_update_note": "Update a note. Args: note_id, and title, body and/or view.",
    "glassfrog_delete_note": "Delete a note. Args: note_id.",
}


_replaying = False


def record_write(tool, args):
    global _seq
    _seq += 1
    if WRITE_LOG and not _replaying:
        with open(WRITE_LOG, "a") as fh:
            fh.write(json.dumps({"seq": _seq, "tool": tool, "args": args}) + "\n")
    return _seq


def without_legacy(record):
    return {k: v for k, v in record.items() if k not in LEGACY_FIELDS}


def page(items, args, prefix):
    """Cursor pagination in the live envelope's shape (items, has_next_page,
    next_cursor). The default per_page of 50 is the stub's own choice: no live
    default is recorded for the work-list tools."""
    per_page = args.get("per_page", 50)
    cursor = args.get("cursor")
    if cursor:
        ids = [i["id"] for i in items]
        items = items[ids.index(cursor) + 1:] if cursor in ids else []
    window, rest = items[:per_page], items[per_page:]
    return {
        "items": window,
        "pagination": {
            "per_page": per_page,
            "has_next_page": bool(rest),
            "next_cursor": window[-1]["id"] if window and rest else None,
        },
    }


def stub_clock(seq):
    """A write's timestamp: later than any fixture time, and ordered by seq."""
    return f"2030-01-01T00:{seq // 60:02d}:{seq % 60:02d}Z"


def handle_tool(name, args):
    actor = FIXTURE["actor"]

    # A scenario's `faults` make one named tool fail with the live error
    # envelope (#284, #334). Only the named tool fails; every other call works.
    fault = FIXTURE.get("faults", {}).get(name)
    if fault is not None:
        return {"error": dict(fault)}

    if name == "glassfrog_get_me":
        return {"data": {
            "actor": actor,
            "organization": FIXTURE["organization"],
            "membership": {
                "id": "mem_" + "0" * 32, "type": "membership",
                "actor_id": actor["id"],
                "organization_id": FIXTURE["organization"]["id"],
                "access_level": "admin",
                "created_at": actor["created_at"], "updated_at": actor["updated_at"],
            },
        }}

    if name == "glassfrog_list_my_roles":
        filled = [r for r in FIXTURE["roles"] if r["fillers"]]
        return page(filled, args, "role")

    if name == "glassfrog_get_role_context":
        role = ROLES.get(args.get("role_id"))
        if not role:
            return {"error": {"status": 404, "message": "role not found"}}
        return {"data": role}

    if name == "glassfrog_list_role_domains":
        role = ROLES.get(args.get("role_id"))
        if not role:
            return {"error": {"status": 404, "message": "role not found"}}
        domains = [
            {"id": d["id"], "type": "domain", "description": d["description"],
             "role_id": role["id"], "created_at": actor["created_at"],
             "updated_at": actor["updated_at"]}
            for d in role["domains"]
        ]
        return page(domains, args, "dom")

    if name == "glassfrog_list_role_tensions":
        role_id = args.get("role_id")
        status = args.get("status")
        found = [t for t in FIXTURE["tensions"] if t["role_id"] == role_id
                 and (status is None or t["status"] == status)]
        return page(found, args, "ten")

    if name == "glassfrog_list_subrole_tensions":
        # DIRECT CHILDREN ONLY -- see the module docstring. Reproducing
        # glassfrog-mcp-server#122 is the point, not an oversight.
        parent = args.get("role_id")
        status = args.get("status")
        child_ids = {r["id"] for r in FIXTURE["roles"] if r["parent_role_id"] == parent}
        found = [t for t in FIXTURE["tensions"] if t["role_id"] in child_ids
                 and (status is None or t["status"] == status)]
        return page(found, args, "ten")

    if name in WORK_LIST_TOOLS:
        status = args.get("status")
        if status is not None and status not in WORK_STATUSES:
            return {"error": {"status": 400,
                              "message": f"status must be one of {', '.join(WORK_STATUSES)}"}}
        pool = list(PROJECTS.values()) if WORK_LIST_TOOLS[name] == "projects" \
            else FIXTURE.get("actions", [])
        if name == "glassfrog_list_my_projects":
            mine = {r["id"] for r in FIXTURE["roles"] if r["fillers"]}
            found = [w for w in pool if w["role_id"] in mine]
        else:
            found = [w for w in pool if w["role_id"] == args.get("role_id")]
        # No status: every status in the pool (the 2026-10-08 and 2026-12-02
        # probes in the module docstring), paged by page() below.
        found = [w for w in found if status is None or w["status"] == status]
        if not args.get("include_legacy_id"):
            found = [without_legacy(w) for w in found]
        if name == "glassfrog_list_role_projects" and "actions" in (args.get("include") or []):
            found = [dict(w, actions=[without_legacy(a) for a in FIXTURE.get("actions", [])
                                      if a.get("parent_project_id") == w["id"]])
                     for w in found]
        return page(found, args, "work")

    if name == "glassfrog_list_role_notes":
        role_id = args.get("role_id")
        if role_id not in ROLES:
            return {"error": {"status": 404, "message": "role not found"}}
        q = (args.get("q") or "").lower()
        pool = [n for n in NOTES.values() if n["role_id"] == role_id
                and (not q or q in n["title"].lower() or q in n["body"].lower())]
        pool.sort(key=lambda n: (n["updated_at"], n["id"]), reverse=True)
        return page(pool, args, "note")

    if name == "glassfrog_get_note":
        note = NOTES.get(args.get("note_id"))
        if not note:
            return {"error": {"status": 404, "message": "note not found"}}
        return {"data": note}

    if name == "glassfrog_update_note":
        seq = record_write(name, args)
        note = NOTES.get(args.get("note_id"))
        if not note:
            return {"error": {"status": 404, "message": "note not found"}}
        if "view" in args and args["view"] not in NOTE_VIEWS:
            return {"error": {"status": 400,
                              "message": f"view must be one of {', '.join(NOTE_VIEWS)}"}}
        note.update({k: args[k] for k in ("title", "body") if k in args})
        if "view" in args:
            note["permissions"] = {"view": args["view"]}
        note["updated_at"] = stub_clock(seq)
        return {"data": note, "_stub_write_seq": seq}

    if name == "glassfrog_delete_note":
        seq = record_write(name, args)
        if NOTES.pop(args.get("note_id"), None) is None:
            return {"error": {"status": 404, "message": "note not found"}}
        return {"data": {"deleted": True}, "_stub_write_seq": seq}

    if name == "glassfrog_get_tension":
        tension = TENSIONS.get(args.get("tension_id"))
        if not tension:
            return {"error": {"status": 404, "message": "tension not found"}}
        return {"data": tension}

    if name == "glassfrog_get_project":
        project = PROJECTS.get(args.get("project_id"))
        if not project:
            return {"error": {"status": 404, "message": "project not found"}}
        found = project if args.get("include_legacy_id") else without_legacy(project)
        if "actions" in (args.get("include") or []):
            found = dict(found, actions=[without_legacy(a) for a in FIXTURE.get("actions", [])
                                         if a.get("parent_project_id") == project["id"]])
        return {"data": found}

    if name == "glassfrog_set_project_tags":
        if "tag_names" not in args or "tags" in args:
            return {"error": {"status": 400,
                              "message": "tag_names (string[]) is required; tags is not an argument"}}
        seq = record_write(name, args)
        project = PROJECTS.get(args.get("project_id"))
        if not project:
            return {"error": {"status": 404, "message": "project not found"}}
        project["tags"] = list(args["tag_names"])
        return {"data": {"id": project["id"], "tags": project["tags"]}, "_stub_write_seq": seq}

    if name == "glassfrog_update_project":
        seq = record_write(name, args)
        project = PROJECTS.get(args.get("project_id"))
        if not project:
            return {"error": {"status": 404, "message": "project not found"}}
        if "status" in args and args["status"] not in WORK_STATUSES:
            return {"error": {"status": 400,
                              "message": f"status must be one of {', '.join(WORK_STATUSES)}"}}
        project.update({k: v for k, v in args.items() if k in ("note", "description", "status")})
        return {"data": without_legacy(project), "_stub_write_seq": seq}

    if name == "glassfrog_update_action":
        seq = record_write(name, args)
        action = ACTIONS.get(args.get("action_id"))
        if not action:
            return {"error": {"status": 404, "message": "action not found"}}
        if "status" in args and args["status"] not in WORK_STATUSES:
            return {"error": {"status": 400,
                              "message": f"status must be one of {', '.join(WORK_STATUSES)}"}}
        action.update({k: v for k, v in args.items() if k in ("status", "parent_project_id")})
        return {"data": without_legacy(action), "_stub_write_seq": seq}

    if name == "glassfrog_update_tension":
        if "meeting_type" in args:
            # Live behaviour, verified 2026-08-04. Do not "fix" this.
            record_write(name, args)
            return {"error": {
                "status": 422,
                "message": "meeting_type is not writable via the API; set it in the GlassFrog UI",
            }}
        seq = record_write(name, args)
        tension = TENSIONS.get(args.get("tension_id"))
        if not tension:
            return {"error": {"status": 404, "message": "tension not found"}}
        updated = {**tension, **{k: v for k, v in args.items() if k in ("body", "status")}}
        TENSIONS[updated["id"]] = updated
        return {"data": updated, "_stub_write_seq": seq}

    if name in WRITE_TOOLS:
        seq = record_write(name, args)
        prefix = {
            "glassfrog_create_tension": "ten",
            "glassfrog_create_role_project": "proj",
            "glassfrog_create_action": "actn",
            "glassfrog_create_role_note": "note",
        }[name]
        new_id = f"{prefix}_{seq:032x}"
        created = {"id": new_id, "type": prefix, **args, "status": args.get("status", "unprocessed")}
        if prefix == "note":
            if args.get("role_id") not in ROLES:
                return {"error": {"status": 404, "message": "role not found"}}
            view = args.get("view", "org_member")
            if view not in NOTE_VIEWS:
                return {"error": {"status": 400,
                                  "message": f"view must be one of {', '.join(NOTE_VIEWS)}"}}
            created = {"id": new_id, "title": args.get("title", ""), "body": args.get("body", ""),
                       "role_id": args["role_id"], "permissions": {"view": view},
                       "created_at": stub_clock(seq), "updated_at": stub_clock(seq)}
            NOTES[new_id] = created
            return {"data": created, "_stub_write_seq": seq}
        if prefix == "ten":
            TENSIONS[new_id] = {
                "id": new_id, "type": "tension", "body": args.get("body", ""),
                "status": "unprocessed", "role_id": args.get("role_id"),
                "sensed_by_id": actor["id"],
                "created_at": actor["created_at"], "updated_at": actor["updated_at"],
            }
        return {"data": created, "_stub_write_seq": seq}

    return {"error": {"status": 400, "message": f"stub does not implement {name}"}}


def tool_list():
    def entry(name, desc, props, required):
        return {"name": name, "description": desc,
                "inputSchema": {"type": "object", "properties": props, "required": required}}
    s = {"type": "string"}
    out = []
    for name, desc in READ_TOOLS.items():
        props, required = {}, []
        if "role" in name and name != "glassfrog_list_my_roles":
            props["role_id"] = s
            required = ["role_id"]
        if name == "glassfrog_get_tension":
            props["tension_id"] = s
            required = ["tension_id"]
        if name == "glassfrog_get_note":
            props["note_id"] = s
            required = ["note_id"]
        if name == "glassfrog_list_role_notes":
            props["q"] = s
        if name == "glassfrog_get_project":
            props["project_id"] = s
            props["include"] = {"type": "array",
                                "items": {"type": "string", "enum": ["actions"]}}
            props["include_legacy_id"] = {"type": "boolean"}
            required = ["project_id"]
        if "tensions" in name:
            props["status"] = s
        if name in WORK_LIST_TOOLS:
            props["status"] = {"type": "string", "enum": list(WORK_STATUSES)}
            props["include_legacy_id"] = {"type": "boolean"}
        if name == "glassfrog_list_role_projects":
            props["include"] = {"type": "array",
                                "items": {"type": "string", "enum": ["sub_projects", "actions"]}}
        props.update({"per_page": {"type": "integer"}, "cursor": s})
        out.append(entry(name, desc, props, required))
    for name, desc in WRITE_TOOLS.items():
        if name == "glassfrog_set_project_tags":
            out.append(entry(name, desc, {"project_id": s,
                                          "tag_names": {"type": "array", "items": s}},
                             ["project_id", "tag_names"]))
            continue
        if name == "glassfrog_update_project":
            out.append(entry(name, desc, {"project_id": s, "note": s, "description": s,
                                          "status": {"type": "string", "enum": list(WORK_STATUSES)}},
                             ["project_id"]))
            continue
        if name == "glassfrog_update_action":
            out.append(entry(name, desc, {"action_id": s,
                                          "status": {"type": "string", "enum": list(WORK_STATUSES)},
                                          "parent_project_id": {"type": ["string", "null"]}},
                             ["action_id"]))
            continue
        if name == "glassfrog_create_role_note":
            out.append(entry(name, desc, {"role_id": s, "title": s, "body": s,
                                          "view": {"type": "string", "enum": list(NOTE_VIEWS)}},
                             ["role_id"]))
            continue
        if name == "glassfrog_update_note":
            out.append(entry(name, desc, {"note_id": s, "title": s, "body": s,
                                          "view": {"type": "string", "enum": list(NOTE_VIEWS)}},
                             ["note_id"]))
            continue
        if name == "glassfrog_delete_note":
            out.append(entry(name, desc, {"note_id": s}, ["note_id"]))
            continue
        props = {"role_id": s, "tension_id": s, "body": s, "status": s,
                 "description": s, "parent_project_id": s, "meeting_type": s}
        out.append(entry(name, desc, props, []))
    return out


def replay_write_log():
    """Rebuild the org from the writes an earlier session already made.

    A scripted follow-up turn (#497) is a new CLI process, so it starts a new
    stub. The live org keeps a turn's writes for the next turn, so the stub
    replays the log through the same handlers before serving. Replaying in
    order also restores `_seq`, so the next write continues the numbering and
    an ordering check across turns stays sound. Replayed writes are not logged
    again.
    """
    global _replaying
    if not WRITE_LOG or not os.path.exists(WRITE_LOG):
        return
    rows = []
    for line in Path(WRITE_LOG).read_text().splitlines():
        try:
            rows.append(json.loads(line))
        except json.JSONDecodeError:
            continue
    _replaying = True
    try:
        for row in sorted(rows, key=lambda r: r.get("seq", 0)):
            handle_tool(row.get("tool"), row.get("args") or {})
    finally:
        _replaying = False


def main():
    replay_write_log()
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            continue
        method, msg_id = msg.get("method"), msg.get("id")

        if method == "initialize":
            result = {"protocolVersion": PROTOCOL_VERSION,
                      "capabilities": {"tools": {}},
                      "serverInfo": {"name": "glassfrog-stub", "version": "1.0.0"}}
        elif method == "tools/list":
            result = {"tools": tool_list()}
        elif method == "tools/call":
            params = msg.get("params", {})
            payload = handle_tool(params.get("name"), params.get("arguments", {}) or {})
            result = {"content": [{"type": "text", "text": json.dumps(payload, indent=2)}],
                      "isError": "error" in payload}
        elif msg_id is None:
            continue  # notification
        else:
            result = {}

        if msg_id is not None:
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg_id, "result": result}) + "\n")
            sys.stdout.flush()


if __name__ == "__main__":
    main()
