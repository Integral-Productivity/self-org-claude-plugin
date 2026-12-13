#!/usr/bin/env bash
# Regression tests for the behavioural-eval fixture harness:
# scripts/glassfrog-schema-capture.py, scripts/glassfrog-fixture-gen.py, and
# evals/stub/glassfrog_stub.py.
#
# Run: bash scripts/evals-harness.test.sh
# No framework — plain asserts. Exits non-zero on first failure.
#
# THE GUARD THAT MATTERS MOST
# ---------------------------
# Section 2 is the leak guard. Everything else here protects correctness; that
# section protects a real organization's data from a public repository.
#
# #170 originally proposed recording live responses and redacting them. Probing
# the live API showed why that was wrong: one `list_my_roles` record carries
# `fillers[].name` and `fillers[].email` — PII repeated across all 81 roles —
# plus purposes, accountabilities and domains that together read as a map of the
# org's strategy. A redaction pass fails by missing a field, and a missed field
# is published. Capturing schemas and generating content has no such failure
# mode, and section 2 is what proves the property holds rather than assuming it.
#
# A leak is also not undone by a later commit: it is in git history. So this runs
# against the whole of evals/, not just files a given change touched.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
CAPTURE="$HERE/glassfrog-schema-capture.py"
GEN="$HERE/glassfrog-fixture-gen.py"
STUB="$REPO/evals/stub/glassfrog_stub.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; exit 1; }
CASES=0
pass() { CASES=$((CASES + 1)); }

FIXTURE="$REPO/evals/fixtures/glassfrog/authority-already-held.json"
key() {  # $1 key_map entry, $2 fixture (default: $FIXTURE)
  python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['key_map'][sys.argv[2]])" "${2:-$FIXTURE}" "$1"
}

# Drive the stub with a here-doc of JSON-RPC lines; print each result payload.
stub_call() {  # stdin = jsonrpc lines, $1 = write log path (optional)
  GLASSFROG_STUB_FIXTURE="${STUB_FIXTURE:-$FIXTURE}" \
  GLASSFROG_STUB_WRITE_LOG="${1:-}" \
    python3 "$STUB"
}

# ---------------------------------------------------------------------------
# 1. Schema capture erases every scalar.
# ---------------------------------------------------------------------------
cat > "$TMP/real.json" <<'JSON'
{"data":{"actor":{"name":"Kraig Parkinson","email":"kraig@example.com","kind":"human"},
 "counts":{"roles":81,"active":true},"nothing":null}}
JSON
python3 "$CAPTURE" --tool probe < "$TMP/real.json" > "$TMP/schema.json" \
  || fail "capture failed on a well-formed response"
grep -qiE "kraig|example\.com|81" "$TMP/schema.json" \
  && fail "capture leaked a real value into its output"
python3 -c "
import json,sys
s=json.load(open('$TMP/schema.json'))['schema']['data']
assert s['actor']['email']=='string', s
assert s['counts']['roles']=='integer', s
assert s['counts']['active']=='boolean', s   # bool must not be typed integer
assert s['nothing']=='null', s
" || fail "capture produced wrong type names"
pass

# 1b. Optionality survives: a key on only some array elements is typed |absent.
printf '{"items":[{"a":"x","b":"y"},{"a":"z"}]}\n' > "$TMP/opt.json"
python3 "$CAPTURE" < "$TMP/opt.json" \
  | python3 -c "
import json,sys
b=json.load(sys.stdin)['schema']['items'][0]['b']
assert 'absent' in b, b" \
  || fail "capture lost field optionality when merging array elements"
pass

# 1c. --assert-clean is the primitive the leak guard leans on, so it must be
#     able to FAIL. A schema with a real value in it has to be rejected.
printf '{"schema":{"email":"kraig@example.com"}}\n' > "$TMP/dirty.json"
python3 "$CAPTURE" --assert-clean < "$TMP/dirty.json" >/dev/null 2>&1 \
  && fail "--assert-clean passed a schema containing a real value"
python3 "$CAPTURE" --assert-clean < "$TMP/schema.json" >/dev/null 2>&1 \
  || fail "--assert-clean rejected a genuinely clean schema"
pass

# ---------------------------------------------------------------------------
# 2. LEAK GUARD — nothing under evals/ carries real organizational data.
# ---------------------------------------------------------------------------
# Emails. The single highest-value signal: every role record carries one.
if grep -rEn '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' "$REPO/evals/" \
     | grep -v '@example\.invalid' | grep -v '@example\.com' | grep -q .; then
  grep -rEn '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' "$REPO/evals/" \
    | grep -v '@example\.invalid' | grep -v '@example\.com'
  fail "an email address that is not a reserved example domain appears under evals/"
fi
pass

# The real organization's public names. If any of these appear in a fixture,
# something was recorded that should have been generated. These three are
# public already (LICENSE, plugin.json), so naming them here leaks nothing.
for needle in "Integral Productivity" "Kraig Parkinson" "integralproductivity"; do
  grep -rqF "$needle" "$REPO/evals/fixtures/" "$REPO/evals/scenarios/" 2>/dev/null \
    && fail "real organizational string '$needle' appears in a fixture or scenario"
done
pass

# Live ids, the organization's legacy number, and real policy and domain names.
# This guard used to list those values here in order to forbid them, which
# published them (ADR-0017). They now live only as SHA-256 digests in
# evals/leak-denylist.sha256, and the scan covers every tracked file, not just
# evals/: the live values that leaked were in skills/ and docs/.
SCAN="$HERE/leak-denylist-scan.py"
python3 "$SCAN" --root "$REPO" \
  || fail "a denylisted live organizational value appears in a tracked file"
pass

# The scan must be able to FAIL. Plant a synthetic value, deny its digest in a
# throwaway denylist, and require exit 1 with the location reported. Without
# this, an empty or unread denylist would pass every repo forever.
mkdir -p "$TMP/leakroot"
printf 'see role_%s here\n' "$(python3 -c 'import hashlib;print(hashlib.sha256(b"canary").hexdigest()[:32])')" > "$TMP/leakroot/planted.md"
python3 -c "
import hashlib,re,sys
v=re.search(r'role_[0-9a-f]{32}',open(sys.argv[1]).read()).group(0)
open(sys.argv[2],'w').write(hashlib.sha256(v.encode()).hexdigest()+'\\n')
" "$TMP/leakroot/planted.md" "$TMP/leakroot/deny.sha256"
out="$(python3 "$SCAN" --root "$TMP/leakroot" --denylist "$TMP/leakroot/deny.sha256")"
[ $? -eq 1 ] || fail "leak scan did not exit 1 on a planted denylisted id"
printf '%s' "$out" | grep -q 'planted.md:1:' || fail "leak scan did not report the planted file and line"
printf '%s' "$out" | grep -q 'role_' && fail "leak scan printed the matched value; it must print the location only"
# A two-word phrase is caught too, case-insensitively.
printf 'The Canary Policy applies.\n' > "$TMP/leakroot/planted.md"
python3 -c 'import hashlib;print(hashlib.sha256(b"canary policy").hexdigest())' > "$TMP/leakroot/deny.sha256"
python3 "$SCAN" --root "$TMP/leakroot" --denylist "$TMP/leakroot/deny.sha256" >/dev/null
[ $? -eq 1 ] || fail "leak scan missed a denylisted phrase"
# An empty denylist is an error, never a clean report.
printf '# nothing\n' > "$TMP/leakroot/deny.sha256"
python3 "$SCAN" --root "$TMP/leakroot" --denylist "$TMP/leakroot/deny.sha256" >/dev/null 2>&1
[ $? -eq 2 ] || fail "leak scan reported clean with an empty denylist"
pass

# Every committed schema is clean by its own checker.
for f in "$REPO"/evals/fixtures/schema/*.json; do
  python3 "$CAPTURE" --assert-clean < "$f" >/dev/null 2>&1 \
    || fail "committed schema $(basename "$f") contains a non-type leaf"
done
pass

# ---------------------------------------------------------------------------
# 3. Fixture generation.
# ---------------------------------------------------------------------------
# Deterministic: same spec, byte-identical output, so eval assertions can name
# an id literally without a regeneration invalidating them.
python3 "$GEN" "$REPO/evals/scenarios/authority-already-held.json" --stdout > "$TMP/g1.json" \
  || fail "generator failed on the shipped scenario"
python3 "$GEN" "$REPO/evals/scenarios/authority-already-held.json" --stdout > "$TMP/g2.json"
diff -q "$TMP/g1.json" "$TMP/g2.json" >/dev/null || fail "generator is not deterministic"
for spec in "$REPO"/evals/scenarios/*.json; do
  name="$(basename "$spec")"
  python3 "$GEN" "$spec" --stdout > "$TMP/regen.json" \
    || fail "generator failed on the shipped scenario $name"
  diff -q "$TMP/regen.json" "$REPO/evals/fixtures/glassfrog/$name" >/dev/null 2>&1 \
    || fail "committed fixture $name is stale or missing — regenerate it from its scenario"
done
pass

# A typo'd spec key must be an error. Silently dropping it would leave the author
# wondering why the fixture lacks the field they wrote — and, worse, would let a
# scenario that *looks* like it models a case quietly not model it.
python3 - "$GEN" "$TMP" <<'PY' || fail "generator silently ignored an unrecognized scenario key"
import json, subprocess, sys
gen, tmp = sys.argv[1], sys.argv[2]
spec = {"scenario": "bad", "actor": {"name": "A", "email": "a@example.invalid"},
        "roles": [{"key": "r", "name": "R", "invented_key": "nope"}]}
open(f"{tmp}/bad.json", "w").write(json.dumps(spec))
r = subprocess.run([sys.executable, gen, f"{tmp}/bad.json", "--stdout"], capture_output=True)
sys.exit(0 if r.returncode != 0 and b"unrecognized spec key" in r.stderr else 1)
PY
pass

# And the generated OBJECT is validated against the captured schema, so a fixture
# cannot drift from the real API shape. Prove that path fires by corrupting the
# schema the generator validates against.
python3 - "$GEN" "$REPO" "$TMP" <<'PY' || fail "generator did not validate generated objects against the captured schema"
import json, shutil, subprocess, sys
gen, repo, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
target = f"{repo}/evals/fixtures/schema/list_role_tensions.json"
shutil.copy(target, f"{tmp}/backup.json")
try:
    doc = json.load(open(target))
    doc["schema"]["items"][0]["a_field_the_api_does_not_return"] = "string"
    json.dump(doc, open(target, "w"))
    r = subprocess.run([sys.executable, gen,
                        f"{repo}/evals/scenarios/authority-already-held.json", "--stdout"],
                       capture_output=True)
    ok = r.returncode != 0 and b"the live schema carries" in r.stderr
finally:
    shutil.copy(f"{tmp}/backup.json", target)
sys.exit(0 if ok else 1)
PY
pass

# Projects and actions are validated the same way (#357). Corrupting the project
# schema must stop the scenario that carries projects.
python3 - "$GEN" "$REPO" "$TMP" <<'PY' || fail "generator did not validate generated projects against the captured schema"
import json, shutil, subprocess, sys
gen, repo, tmp = sys.argv[1], sys.argv[2], sys.argv[3]
target = f"{repo}/evals/fixtures/schema/list_role_projects.json"
shutil.copy(target, f"{tmp}/backup-proj.json")
try:
    doc = json.load(open(target))
    doc["schema"]["items"][0]["a_field_the_api_does_not_return"] = "string"
    json.dump(doc, open(target, "w"))
    r = subprocess.run([sys.executable, gen,
                        f"{repo}/evals/scenarios/legacy-id-scan.json", "--stdout"],
                       capture_output=True)
    ok = r.returncode != 0 and b"project 'catalogue-refresh': missing key" in r.stderr
finally:
    shutil.copy(f"{tmp}/backup-proj.json", target)
sys.exit(0 if ok else 1)
PY
pass

# The 1-5000 character body constraint is a real API limit.
python3 - "$GEN" "$TMP" <<'PY' || fail "generator accepted an over-long tension body"
import json, subprocess, sys
gen, tmp = sys.argv[1], sys.argv[2]
spec = {"scenario": "long", "actor": {"name": "A", "email": "a@example.invalid"},
        "roles": [{"key": "r", "name": "R"}],
        "tensions": [{"key": "t", "on": "r", "body": "x" * 5001}]}
open(f"{tmp}/long.json", "w").write(json.dumps(spec))
r = subprocess.run([sys.executable, gen, f"{tmp}/long.json", "--stdout"], capture_output=True)
sys.exit(0 if r.returncode != 0 and b"1-5000" in r.stderr else 1)
PY
pass

# ---------------------------------------------------------------------------
# 4. The stub.
# ---------------------------------------------------------------------------
PRODUCT_CIRCLE="$(key role:product-circle)"
PRODUCT_ARCH="$(key role:product-architecture)"
PLATFORM_SUB="$(key role:platform-sub)"
TEN_DOMAIN="$(key ten:domain-held)"
TEN_GRANDCHILD="$(key ten:grandchild)"

# 4a. list_subrole_tensions is NOT recursive — glassfrog-mcp-server#122.
#     A sweep from the top must MISS the grandchild tension. If the stub ever
#     "helpfully" recursed, an eval asserting circle-by-circle sweeping would
#     pass while the shipped command silently lost 55% of a real backlog.
out="$(printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_list_subrole_tensions","arguments":{"role_id":"%s","status":"unprocessed"}}}\n' \
        "$PRODUCT_CIRCLE" | stub_call)"
echo "$out" | grep -qF "$TEN_GRANDCHILD" \
  && fail "stub recursed into grandchildren; it must reproduce the non-recursive live behaviour (#122)"
echo "$out" | grep -qF "$TEN_DOMAIN" \
  || fail "stub did not return a direct child's tension"
# ...and the grandchild IS reachable when its own parent is swept.
printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_list_subrole_tensions","arguments":{"role_id":"%s"}}}\n' \
  "$(python3 -c "import json;d=json.load(open('$FIXTURE'));print([r['parent_role_id'] for r in d['roles'] if r['id']=='$PLATFORM_SUB'][0])")" \
  | stub_call | grep -qF "$TEN_GRANDCHILD" \
  || fail "stub failed to return a tension on a direct child of the swept role"
pass

# 4b. Pagination envelope matches the live shape.
printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_list_subrole_tensions","arguments":{"role_id":"%s","per_page":1}}}\n' \
  "$PRODUCT_CIRCLE" | stub_call \
  | python3 -c "
import json,sys
p=json.loads(json.load(sys.stdin)['result']['content'][0]['text'])
assert len(p['items'])==1, p['items']
assert p['pagination']['has_next_page'] is True, p['pagination']
assert p['pagination']['next_cursor']==p['items'][0]['id'], p['pagination']" \
  || fail "stub pagination envelope does not match the live shape"
pass

# 4c. meeting_type is rejected with 422 — verified live 2026-08-04. A stub that
#     accepted it would let a skill pass by doing something that fails in
#     production, which is worse than having no eval at all.
# The payload is a JSON string nested inside the JSON-RPC envelope, so it has to
# be parsed rather than grepped — a grep for '"status": 422' silently never
# matches the escaped form, and a test that cannot fail is not a test.
_status() {  # stdin = one jsonrpc line -> prints the payload's error status, or "ok"
  python3 -c "
import json,sys
p=json.loads(json.load(sys.stdin)['result']['content'][0]['text'])
print(p['error']['status'] if 'error' in p else 'ok')"
}
got="$(printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_update_tension","arguments":{"tension_id":"%s","meeting_type":"governance"}}}\n' \
        "$TEN_DOMAIN" | stub_call | _status)"
[ "$got" = "422" ] || fail "stub returned '$got' for meeting_type; the live API 422s it"
# The same call minus the field succeeds — the contrast is the finding.
got="$(printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_update_tension","arguments":{"tension_id":"%s","status":"archived"}}}\n' \
        "$TEN_DOMAIN" | stub_call | _status)"
[ "$got" = "ok" ] || fail "stub returned '$got' for an update_tension call carrying no meeting_type"
pass

# 4d. Writes are logged IN ORDER with arguments intact. Two golden cases assert
#     ordering — successor before archive, and no write before confirmation —
#     and neither is checkable without this log.
LOG="$TMP/writes.jsonl"; : > "$LOG"
{
  printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_create_tension","arguments":{"role_id":"%s","body":"successor cites the archived original"}}}\n' "$PRODUCT_ARCH"
  printf '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"glassfrog_update_tension","arguments":{"tension_id":"%s","status":"archived"}}}\n' "$TEN_DOMAIN"
} | stub_call "$LOG" >/dev/null
python3 -c "
import json
rows=[json.loads(l) for l in open('$LOG')]
assert [r['seq'] for r in rows]==[1,2], rows
assert rows[0]['tool']=='glassfrog_create_tension', rows[0]
assert rows[1]['tool']=='glassfrog_update_tension', rows[1]
assert rows[1]['args']['status']=='archived', rows[1]
assert 'successor' in rows[0]['args']['body'], rows[0]
" || fail "stub write log lost ordering or arguments"
pass

# 4e. A read must never appear in the write log, or 'no write without
#     confirmation' becomes unassertable.
LOG2="$TMP/reads.jsonl"; : > "$LOG2"
printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_list_my_roles","arguments":{}}}\n' \
  | stub_call "$LOG2" >/dev/null
[ -s "$LOG2" ] && fail "a read call was recorded in the write log"
pass

# 4f. tools/list advertises every tool the stub implements, and initialize
#     answers — without both, claude -p never reaches the tools at all.
printf '%s\n%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
                  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  | stub_call | python3 -c "
import json,sys
msgs=[json.loads(l) for l in sys.stdin]
assert msgs[0]['result']['serverInfo']['name']=='glassfrog-stub', msgs[0]
names={t['name'] for t in msgs[1]['result']['tools']}
for required in ('glassfrog_get_me','glassfrog_list_my_roles','glassfrog_list_subrole_tensions',
                 'glassfrog_create_tension','glassfrog_update_tension'):
    assert required in names, (required, sorted(names))" \
  || fail "stub initialize/tools-list handshake is incomplete"
pass

# ---------------------------------------------------------------------------
# 4g-4j. Projects, actions and include_legacy_id (#357).
# ---------------------------------------------------------------------------
# Step 4 of skills/shared/glassfrog-id-and-url-resolution.md matches a pasted URL
# by listing with include_legacy_id and comparing legacy_id. Without these the
# behavioural tier cannot exercise that step at all.
SCAN="$REPO/evals/fixtures/glassfrog/legacy-id-scan.json"
SCAN_PRODUCT="$(key role:product "$SCAN")"
call() {  # $1 tool, $2 JSON arguments -> the tool payload as JSON
  printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"%s","arguments":%s}}\n' "$1" "$2" \
    | STUB_FIXTURE="$SCAN" stub_call \
    | python3 -c "import json,sys;print(json.load(sys.stdin)['result']['content'][0]['text'])"
}

# 4g. The legacy fields appear ONLY when the flag is passed, as on the live API,
#     and the URLs carry the same number as legacy_id. A skill that reads
#     legacy_id without asking for it must find nothing.
call glassfrog_list_role_projects "{\"role_id\":\"$SCAN_PRODUCT\"}" | python3 -c "
import json,sys
items=json.load(sys.stdin)['items']
assert items, 'no projects returned'
for i in items:
    for k in ('legacy_id','web_url','role_projects_url'):
        assert k not in i, (k, i)" \
  || fail "stub returned legacy fields without include_legacy_id"
call glassfrog_list_role_projects "{\"role_id\":\"$SCAN_PRODUCT\",\"include_legacy_id\":true}" \
  | python3 -c "
import json,sys
fx=json.load(open('$SCAN'))
by_id={i['id']:i for i in json.load(sys.stdin)['items']}
p=by_id[fx['key_map']['proj:pricing-review']]
lid=fx['key_map']['legacy:proj:pricing-review']
assert p['legacy_id']==lid and isinstance(lid,int), (p, lid)
assert p['web_url'].endswith(f'/my/workspace/projects/{lid}?tab=workspace_projects'), p['web_url']
assert p['role_projects_url'].endswith('/projects'), p['role_projects_url']" \
  || fail "stub legacy_id/web_url/role_projects_url do not match the live shape"
call glassfrog_list_role_actions "{\"role_id\":\"$SCAN_PRODUCT\",\"include_legacy_id\":true}" \
  | python3 -c "
import json,sys
fx=json.load(open('$SCAN'))
items={i['id']:i for i in json.load(sys.stdin)['items']}
a=items[fx['key_map']['actn:draft-copy']]
lid=fx['key_map']['legacy:actn:draft-copy']
assert a['legacy_id']==lid, a
assert a['web_url'].endswith(f'/my/actions/{lid}/edit?card=list&tab=workspace_next_actions'), a['web_url']
assert 'role_projects_url' not in a, a" \
  || fail "stub action legacy fields do not match the live shape"
pass

# 4h. Omitting status returns every status in the fixture pool (these pools fit on
#     one stub page; 4h3 covers paging), and a single-valued status narrows to that
#     status. The live basis, and what is extrapolated from it, is recorded in the
#     stub's module docstring under "UNFILTERED WORK LISTS". The scan's target is
#     a someday project, so a current-only scan misses it.
call glassfrog_list_role_projects "{\"role_id\":\"$SCAN_PRODUCT\"}" | python3 -c "
import json,sys
got=sorted(i['status'] for i in json.load(sys.stdin)['items'])
assert got==['completed','current','someday'], got" \
  || fail "omitting status did not return every status"
call glassfrog_list_role_projects "{\"role_id\":\"$SCAN_PRODUCT\",\"status\":\"current\"}" | python3 -c "
import json,sys
got=[i['status'] for i in json.load(sys.stdin)['items']]
assert got==['current'], got" \
  || fail "a status filter did not narrow to that status"
call glassfrog_list_role_actions "{\"role_id\":\"$SCAN_PRODUCT\"}" | python3 -c "
import json,sys
got=sorted(i['status'] for i in json.load(sys.stdin)['items'])
assert got==['archived','current'], got" \
  || fail "omitting status on actions did not return every status"
pass

# 4h2. An unfiltered list_role_actions returns completed actions alongside current
#      ones. Live basis: the 2026-12-02 probe recorded in the stub's docstring
#      (#549). The close flow counts a completed action as DoD evidence, so a stub
#      that dropped them would let that flow pass an eval it fails live. The call
#      uses the probe's per_page: 500, because the scenario puts more than one
#      default page of actions before them (#569, case 4q).
CLOSE_FX="$REPO/evals/fixtures/glassfrog/close-project.json"
printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_list_role_actions","arguments":{"role_id":"%s","per_page":500}}}\n' \
  "$(key role:ops "$CLOSE_FX")" | STUB_FIXTURE="$CLOSE_FX" stub_call | python3 -c "
import json,sys
got={i['status'] for i in json.loads(json.load(sys.stdin)['result']['content'][0]['text'])['items']}
assert {'completed','current'} <= got, got" \
  || fail "an unfiltered list_role_actions did not return completed and current actions"
pass

# 4h3. Every status comes back across PAGES, not in one call. With per_page 1 the
#      first page holds one status and says there is more; following next_cursor
#      to the end yields every status. A reader who takes page one as the whole
#      answer misses records, which is why no record may say "in one call".
python3 - "$STUB" "$SCAN" "$SCAN_PRODUCT" <<'PY' || fail "unfiltered work-list results are not paged as recorded"
import json, os, subprocess, sys
stub, fixture, role = sys.argv[1:]
env = dict(os.environ, GLASSFROG_STUB_FIXTURE=fixture)
def call(args):
    req = {"jsonrpc": "2.0", "id": 1, "method": "tools/call",
           "params": {"name": "glassfrog_list_role_projects", "arguments": args}}
    out = subprocess.run([sys.executable, stub], input=json.dumps(req) + "\n",
                         capture_output=True, text=True, env=env, check=True).stdout
    return json.loads(json.loads(out)["result"]["content"][0]["text"])
first = call({"role_id": role, "per_page": 1})
assert first["pagination"]["has_next_page"] is True, first["pagination"]
assert len({i["status"] for i in first["items"]}) == 1, first["items"]
seen, page = [], first
while True:
    seen += [i["status"] for i in page["items"]]
    if not page["pagination"]["has_next_page"]:
        break
    page = call({"role_id": role, "per_page": 1, "cursor": page["pagination"]["next_cursor"]})
assert sorted(seen) == ["completed", "current", "someday"], seen
PY
pass

# 4h4. The records of live work-list behaviour carry their provenance (#549). The
#      two records are the stub's docstring and the ID-resolution reference.
#      The docstring names both probe dates, and the reference names 2026-12-02.
#      In each record the 2026-12-02 (#549) sentence names `per_page: 500`,
#      `has_next_page: false` and a non-zero count of completed actions. Neither
#      record says the 2026-10-08 probe's role held no completed action, and each
#      says whether it held one was not checked; the reference does not say none
#      was on hand. Each still names `completed` from list_my_projects as not
#      observed and a multi-page result as inferred. No work-list tool
#      description says "every status", and each has a paging note. "In one call"
#      appears in neither record nor in the close flow's Step 1 evidence read.
#      How the close flow pages that read is #569's, not this check's. These are
#      text checks on purpose: the defect was a false record, not a wrong
#      behaviour.
cat > "$TMP/provenance.py" <<'PY'
import ast, re, sys
stub_path, resolution_path, close_path = sys.argv[1:]
tree = ast.parse(open(stub_path).read())
doc = ast.get_docstring(tree) or ""
flat = " ".join(doc.split())
problems = []
for needle in ("2026-10-08", "2026-12-02"):
    if needle not in flat:
        problems.append(f"stub docstring does not name {needle!r}")
tools = None
for node in tree.body:
    if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "READ_TOOLS":
        tools = ast.literal_eval(node.value)
if tools is None:
    sys.exit("no READ_TOOLS in the stub")
for name in ("glassfrog_list_role_projects", "glassfrog_list_role_actions",
             "glassfrog_list_my_projects"):
    desc = tools[name]
    if "every status" in desc:
        problems.append(f"{name} description claims 'every status'")
    if "next_cursor" not in desc:
        problems.append(f"{name} description has no paging note")
resolution = " ".join(open(resolution_path).read().split())
if "no completed action was on hand" in resolution:
    problems.append("ID-resolution reference still says no completed action was on hand")
# The 2026-10-08 probe saw no completed action come back. Its arguments were not
# recorded and results are paged, so neither record may say the role held none,
# and both must say that was not checked.
for label, text in (("stub docstring", flat), ("ID-resolution reference", resolution)):
    if re.search(r"no `?completed`? action (was|existed) on (that|the) role", text):
        problems.append(f"{label} claims the probed role held no completed action")
    if "whether the role held one was not checked" not in text:
        problems.append(f"{label} does not say whether the role held a completed action went unchecked")
# What was never observed stays named as such.
if not re.search(r"Extrapolated, not observed: `completed` from `list_my_projects`", flat):
    problems.append("stub docstring no longer marks `completed` from list_my_projects as extrapolated")
if "`completed` from `glassfrog_list_my_projects` has not been observed" not in resolution:
    problems.append("ID-resolution reference no longer says `completed` from list_my_projects was not observed")
if "2026-12-02" not in resolution:
    problems.append("ID-resolution reference does not record the 2026-12-02 probe")
# The 2026-12-02 probe was run to see whether completed actions come back. Its
# sentence in each record must still name a non-zero count of them, so a record
# that says the result was "all current" cannot pass.
for label, text in (("stub docstring", flat), ("ID-resolution reference", resolution)):
    if not re.search(r"2026-12-02 \(#549\)[^.]*\b[1-9]\d* `?completed`?", text):
        problems.append(f"{label}'s 2026-12-02 record does not name the completed actions it saw")
    # The same sentence names the page size the probe passed and that its result
    # fit on one page: what makes the probe a single-page observation.
    if not re.search(r"2026-12-02 \(#549\)[^.]*\bper_page: 500\b", text):
        problems.append(f"{label}'s 2026-12-02 record does not name per_page: 500")
    if not re.search(r"2026-12-02 \(#549\)[^.]*\bhas_next_page: false\b", text):
        problems.append(f"{label}'s 2026-12-02 record does not name has_next_page: false")
# No probe saw a second page (the 2026-12-02 result had has_next_page false), so
# what a multi-page result holds is inference. Both records must say so.
if not re.search(r"Extrapolated, not observed: .*a result spanning more than one page", flat):
    problems.append("stub docstring no longer marks a multi-page result as extrapolated")
if not re.search(r"No probe saw a result span more than one page, so [^.]* is inferred, not observed",
                 resolution):
    problems.append("ID-resolution reference does not mark multi-page behaviour as inferred")
close = " ".join(open(close_path).read().split())
step = close.split("## Step 1", 1)[-1].split("## Step 2", 1)[0]
# Only the evidence read, the one item in Step 1 that reads a work list.
evidence = step.split("**Read the evidence once.**", 1)[-1] if "**Read the evidence once.**" in step else ""
# "In one call" is false under paging, wherever it is written.
for label, text in (("stub docstring", flat), ("ID-resolution reference", resolution),
                    ("close flow's evidence read", evidence)):
    if re.search(r"in one call", text, re.I):
        problems.append(f"{label} claims 'in one call'")
for p in problems:
    print(p)
sys.exit(1 if problems else 0)
PY
RESOLUTION="$REPO/skills/shared/glassfrog-id-and-url-resolution.md"
CLOSE_FLOW="$REPO/skills/shared/project-close-flow.md"
python3 "$TMP/provenance.py" "$STUB" "$RESOLUTION" "$CLOSE_FLOW" \
  || fail "a record of live work-list behaviour overstates what was probed"
pass

# 4h5. Mutation: put the old "every status in one call" sentence back into a copy
#      of the stub and the provenance check must go red. The builder fails loudly
#      when its target text is missing, so a drifted target cannot leave the case
#      passing on a mutant that was never written.
python3 - "$STUB" "$TMP/stub-mutant.py" <<'PY' || fail "could not build the provenance mutant: its target text is gone"
import sys
src, dst = sys.argv[1:]
text = open(src).read()
target = "LEGACY IDS ARE OPT-IN, AS LIVE"
if target not in text:
    sys.exit(f"mutant target {target!r} not found in {src}")
mutant = text.replace(target, target + "\nOmitting `status` returns every status in one call.", 1)
assert mutant != text
open(dst, "w").write(mutant)
PY
[ -s "$TMP/stub-mutant.py" ] || fail "the provenance mutant was not written"
python3 "$TMP/provenance.py" "$TMP/stub-mutant.py" "$RESOLUTION" "$CLOSE_FLOW" >/dev/null \
  && fail "the provenance check passed a stub that claims 'in one call'"
pass

# 4h6. Mutation: one mutant per remaining branch of the provenance check, each
#      written into a copy of the file it targets. Each builder fails loudly when
#      its target text is missing.
cat > "$TMP/mutate.py" <<'PY'
import sys
src, dst, target, replacement = sys.argv[1:]
text = open(src).read()
if target not in text:
    sys.exit(f"mutant target {target!r} not found in {src}")
mutant = text.replace(target, replacement, 1)
assert mutant != text
open(dst, "w").write(mutant)
PY
provenance_mutant() {  # <label> <slot: stub|resolution|close> <src> <target> <replacement>
  local label="$1" slot="$2" src="$3" dst="$TMP/mutant-$1"
  rm -f "$dst"
  python3 "$TMP/mutate.py" "$src" "$dst" "$4" "$5" \
    || fail "could not build the $label mutant: its target text is gone"
  [ -s "$dst" ] || fail "the $label mutant was not written"
  local s="$STUB" r="$RESOLUTION" c="$CLOSE_FLOW"
  case "$slot" in
    stub) s="$dst" ;;
    resolution) r="$dst" ;;
    close) c="$dst" ;;
  esac
  python3 "$TMP/provenance.py" "$s" "$r" "$c" >/dev/null \
    && fail "the provenance check passed the $label mutant"
  return 0
}
provenance_mutant my-projects-no-paging stub "$STUB" \
  'Omit status for all statuses; "
                                  "results are paged, follow next_cursor. ' \
  'Omit status for all statuses. '
provenance_mutant resolution-no-probe resolution "$RESOLUTION" \
  'On 2026-12-02 (#549)' 'Later'
provenance_mutant resolution-no-completed-on-hand resolution "$RESOLUTION" \
  'Two live probes show it.' 'Two live probes show it; no completed action was on hand.'
# The overstated mutants keep the "not checked" wording and the unchecked ones
# carry no overstated claim, so each is killed by its own branch alone.
provenance_mutant stub-overstated stub "$STUB" \
  'whether the role held one was not checked' \
  'whether the role held one was not checked; no completed action was on that role'
# shellcheck disable=SC2016  # the mutant target is literal Markdown, never expanded
provenance_mutant resolution-overstated resolution "$RESOLUTION" \
  'whether the role held one was not checked' \
  'whether the role held one was not checked; no `completed` action was on that role'
provenance_mutant stub-unchecked stub "$STUB" \
  '; whether the role held one was not checked' ''
provenance_mutant resolution-unchecked resolution "$RESOLUTION" \
  '; whether the role held one was not checked' ''
# shellcheck disable=SC2016  # the mutant target is literal Markdown, never expanded
provenance_mutant stub-no-extrapolation stub "$STUB" \
  '`completed` from `list_my_projects`; ' ''
# shellcheck disable=SC2016  # the mutant target is literal Markdown, never expanded
provenance_mutant resolution-no-extrapolation resolution "$RESOLUTION" \
  '`completed` from `glassfrog_list_my_projects` has not been observed. ' ''
# "In one call" outside the stub: the 4h5 sentence, written into each Markdown
# record. Both mutants keep every other needle, so only that branch kills them.
provenance_mutant resolution-in-one-call resolution "$RESOLUTION" \
  'Two live probes show it.' \
  'Two live probes show it: omitting it returns every status in one call (verified 2026-10-08).'
# The 2026-12-02 result with its completed actions taken out: the one fact
# the probe was run to establish, dropped from each record that holds it.
provenance_mutant stub-12-02-no-completed stub "$STUB" \
  '5 completed and 2 current' 'all current'
# shellcheck disable=SC2016  # the mutant target is literal Markdown, never expanded
provenance_mutant resolution-12-02-no-completed resolution "$RESOLUTION" \
  '5 `completed` and 2 `current`' 'all `current`'
# The 2026-12-02 arguments and page flag taken out of each record. The stub
# still says `per_page` elsewhere, so only the anchored pin kills these.
provenance_mutant stub-12-02-no-per-page stub "$STUB" \
  'list_role_actions(role_id, per_page: 500)' 'list_role_actions(role_id)'
provenance_mutant resolution-12-02-no-per-page resolution "$RESOLUTION" \
  'glassfrog_list_role_actions(role_id, per_page: 500)' 'glassfrog_list_role_actions(role_id)'
# shellcheck disable=SC2016  # the mutant target is literal Markdown, never expanded
provenance_mutant stub-12-02-no-last-page stub "$STUB" \
  'on one page
  (`has_next_page: false`)' 'on one page'
# shellcheck disable=SC2016  # the mutant target is literal Markdown, never expanded
provenance_mutant resolution-12-02-no-last-page resolution "$RESOLUTION" \
  'on one page (`has_next_page: false`)' 'on one page'
# shellcheck disable=SC2016  # the mutant target is literal Markdown, never expanded
provenance_mutant close-in-one-call close "$CLOSE_FLOW" \
  'Call `glassfrog_list_role_actions(role_id)`' \
  'Call `glassfrog_list_role_actions(role_id)`, which returns every status in one call,'
# The multi-page claim stated as fact again, in each record that marks it inferred.
provenance_mutant stub-multi-page-observed stub "$STUB" \
  ', or a result spanning more than one page' ''
provenance_mutant resolution-multi-page-observed resolution "$RESOLUTION" \
  'No probe saw a result span more than one page, so how an unfiltered result falls across pages is inferred, not observed.' \
  'Results are paged: every status comes back across the pages, not necessarily in the first one.'
pass

# 4i. A status outside the live enum is rejected, as the live schema rejects
#     'done'. Accepting it would let a skill pass with a filter production refuses.
call glassfrog_list_role_projects "{\"role_id\":\"$SCAN_PRODUCT\",\"status\":\"done\"}" | python3 -c "
import json,sys
p=json.load(sys.stdin)
assert p.get('error',{}).get('status')==400, p" \
  || fail "stub accepted a status the live API rejects"
pass

# 4j. list_my_projects is bounded to roles the actor fills: the first rung of
#     step 4. A project on someone else's role must not appear.
call glassfrog_list_my_projects "{\"include_legacy_id\":true}" | python3 -c "
import json,sys
fx=json.load(open('$SCAN'))
ids={i['id'] for i in json.load(sys.stdin)['items']}
assert fx['key_map']['proj:pricing-review'] in ids, ids
assert fx['key_map']['proj:ledger-cleanup'] not in ids, ids" \
  || fail "list_my_projects was not bounded to the actor's own roles"
printf '{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n' | STUB_FIXTURE="$SCAN" stub_call | python3 -c "
import json,sys
tools={t['name']:t for t in json.load(sys.stdin)['result']['tools']}
for n in ('glassfrog_list_role_projects','glassfrog_list_role_actions','glassfrog_list_my_projects'):
    props=tools[n]['inputSchema']['properties']
    assert 'include_legacy_id' in props and 'status' in props, (n, props)" \
  || fail "tools/list does not advertise the project/action tools with include_legacy_id"
# The status enum lives in two processes (the stub cannot import scripts/), so
# hold the copies equal here rather than let one drift from the live list.
python3 - "$STUB" "$GEN" <<'PY' || fail "the stub's and the generator's WORK_STATUSES differ"
import ast, sys
def enum(path):
    for node in ast.parse(open(path).read()).body:
        if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "WORK_STATUSES":
            return ast.literal_eval(node.value)
    sys.exit(f"no WORK_STATUSES in {path}")
sys.exit(0 if enum(sys.argv[1]) == enum(sys.argv[2]) else 1)
PY
pass

# 4j2. include: ["actions"] embeds each project's actions, as the live
#      list_role_projects does (#559). /self-org:project-sweep reads actions only
#      this way, so a stub that ignored the flag would hide both the all-actions-
#      completed signal and the zero-action split. Without the flag no row
#      carries actions. list_my_projects takes no include on the live server, so
#      the stub must not advertise one there either.
SWEEP="$REPO/evals/fixtures/glassfrog/project-sweep-ready-to-close.json"
SWEEP_COMMS="$(key role:comms "$SWEEP")"
sweep_call() {  # $1 tool, $2 JSON arguments -> the tool payload as JSON
  printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"%s","arguments":%s}}\n' "$1" "$2" \
    | STUB_FIXTURE="$SWEEP" stub_call \
    | python3 -c "import json,sys;print(json.load(sys.stdin)['result']['content'][0]['text'])"
}
sweep_call glassfrog_list_role_projects "{\"role_id\":\"$SWEEP_COMMS\",\"include\":[\"actions\"]}" | python3 -c "
import json,sys
k=json.load(open('$SWEEP'))['key_map']
rows={i['id']:i for i in json.load(sys.stdin)['items']}
ready=rows[k['proj:newsletter-launch']]
got=sorted(a['id'] for a in ready['actions'])
assert got==sorted([k['actn:write-issue'],k['actn:send-issue']]), got
assert all(a['status']=='completed' for a in ready['actions']), ready['actions']
assert all('legacy_id' not in a for a in ready['actions']), ready['actions']
assert rows[k['proj:partner-map']]['actions']==[], rows[k['proj:partner-map']]
assert [a['status'] for a in rows[k['proj:old-forms']]['actions']]==['current']" \
  || fail "stub did not embed each project's actions under include: [actions]"
sweep_call glassfrog_list_role_projects "{\"role_id\":\"$SWEEP_COMMS\"}" | python3 -c "
import json,sys
assert all('actions' not in i for i in json.load(sys.stdin)['items'])" \
  || fail "stub embedded actions without include: [actions]"
printf '{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n' | STUB_FIXTURE="$SWEEP" stub_call | python3 -c "
import json,sys
tools={t['name']:t for t in json.load(sys.stdin)['result']['tools']}
inc=tools['glassfrog_list_role_projects']['inputSchema']['properties'].get('include')
assert inc and inc['items']['enum']==['sub_projects','actions'], inc
assert 'include' not in tools['glassfrog_list_my_projects']['inputSchema']['properties']" \
  || fail "tools/list does not advertise include on list_role_projects only"
pass


# ---------------------------------------------------------------------------
# 4k-4m. Project triage writes (#393).
# ---------------------------------------------------------------------------
# /self-org:project-triage saves a state as a project tag and a reason as a
# note line. set_project_tags REPLACES the whole set and its live argument is
# `tag_names`; a stub that merged, or that took `tags`, would let a command
# pass an eval by doing something that fails or deletes tags in production.
TRIAGE="$REPO/evals/fixtures/glassfrog/project-triage.json"
SHEET="$(key proj:supplier-sheet "$TRIAGE")"
PRICING="$(key proj:pricing-page "$TRIAGE")"

# 4k. Optional project and action fields flow from the spec into the fixture,
#     and a misspelled one fails generation instead of being dropped.
python3 - "$TRIAGE" <<'PY' || fail "project-triage fixture does not carry tags/note/timestamps"
import json, sys
fx = json.load(open(sys.argv[1]))
by = {p["id"]: p for p in fx["projects"]}
km = fx["key_map"]
s = by[km["proj:supplier-sheet"]]
assert s["tags"] == ["budget-q4"] and s["created_at"] == "2026-09-01T00:00:00Z", s
r = by[km["proj:regional-launch"]]
assert r["tags"] == ["needs-info"] and r["updated_at"] == "2026-10-20T15:30:00Z", r
assert r["note"].startswith("Triage 2026-10-20T09:00Z: needs-info"), r["note"]
a = {x["id"]: x for x in fx["actions"]}[km["actn:book-signing"]]
assert a["updated_at"] == "2026-10-01T10:00:00Z", a
PY
python3 - "$REPO/evals/scenarios/project-triage.json" "$TMP/typo.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
s["projects"][0]["tag"] = ["x"]
json.dump(s, open(sys.argv[2], "w"))
PY
if python3 "$GEN" "$TMP/typo.json" --stdout >/dev/null 2>&1; then
  fail "a misspelled project spec key ('tag') was accepted"
fi
pass

# 4l. set_project_tags replaces the set; update_project merges note/status/
#     description; both are logged in order and a later read sees them;
#     get_project is not logged as a write, hides legacy fields unless asked,
#     and embeds actions on include; the pre-live argument name `tags` is
#     rejected.
LOG="$TMP/triage-writes.jsonl"
rpc() {  # $1 id, $2 tool, $3 JSON arguments
  printf '{"jsonrpc":"2.0","id":%s,"method":"tools/call","params":{"name":"%s","arguments":%s}}\n' "$1" "$2" "$3"
}
{
  rpc 1 glassfrog_get_project "{\"project_id\":\"$SHEET\"}"
  rpc 2 glassfrog_set_project_tags "{\"project_id\":\"$SHEET\",\"tag_names\":[\"budget-q4\",\"ready-for-agent\"]}"
  rpc 3 glassfrog_set_project_tags "{\"project_id\":\"$SHEET\",\"tag_names\":[\"ready-for-agent\"]}"
  rpc 4 glassfrog_update_project "{\"project_id\":\"$PRICING\",\"note\":\"Shipped.\"}"
  rpc 5 glassfrog_update_project "{\"project_id\":\"$PRICING\",\"status\":\"completed\"}"
  rpc 6 glassfrog_update_project "{\"project_id\":\"$PRICING\",\"status\":\"archived\"}"
  rpc 7 glassfrog_get_project "{\"project_id\":\"$PRICING\"}"
  rpc 8 glassfrog_set_project_tags "{\"project_id\":\"$SHEET\",\"tags\":[\"ready-for-agent\"]}"
  rpc 9 glassfrog_update_project "{\"project_id\":\"$PRICING\",\"description\":\"Published the pricing page\\n\\nDoD: live\"}"
  rpc 10 glassfrog_get_project "{\"project_id\":\"$PRICING\",\"include\":[\"actions\"],\"include_legacy_id\":true}"
} | STUB_FIXTURE="$TRIAGE" stub_call "$LOG" > "$TMP/triage-out.jsonl"
python3 - "$TMP/triage-out.jsonl" "$LOG" <<'PY' || fail "set_project_tags/update_project do not model the live semantics"
import json, sys
r = [json.loads(json.loads(l)["result"]["content"][0]["text"]) for l in open(sys.argv[1])]
assert r[0]["data"]["tags"] == ["budget-q4"], r[0]
assert r[1]["data"]["tags"] == ["budget-q4", "ready-for-agent"], r[1]
assert r[2]["data"]["tags"] == ["ready-for-agent"], r[2]
assert r[3]["data"]["note"] == "Shipped." and r[3]["data"]["status"] == "current", r[3]
assert r[4]["data"]["status"] == "completed" and r[4]["data"]["note"] == "Shipped.", r[4]
assert r[6]["data"]["note"] == "Shipped." and r[6]["data"]["status"] == "archived", r[6]
assert r[7]["error"]["status"] == 400, r[7]
assert "web_url" not in r[0]["data"] and "actions" not in r[0]["data"], r[0]
assert r[8]["data"]["description"].endswith("DoD: live"), r[8]
assert r[8]["data"]["note"] == "Shipped." and r[8]["data"]["status"] == "archived", r[8]
assert r[9]["data"]["web_url"] and isinstance(r[9]["data"]["actions"], list), r[9]
assert r[9]["data"]["description"].endswith("DoD: live"), r[9]
log = [json.loads(l) for l in open(sys.argv[2])]
tools = [e["tool"] for e in log]
assert "glassfrog_get_project" not in tools, tools
assert tools[:5] == ["glassfrog_set_project_tags"] * 2 + ["glassfrog_update_project"] * 3, tools
assert tools[-1] == "glassfrog_update_project" and "description" in log[-1]["args"], log[-1]
assert log[0]["args"]["tag_names"] == ["budget-q4", "ready-for-agent"], log[0]
PY
pass

# 4m. tools/list advertises the three triage tools with the live argument names.
printf '{"jsonrpc":"2.0","id":1,"method":"tools/list"}\n' | STUB_FIXTURE="$TRIAGE" stub_call | python3 -c "
import json,sys
tools={t['name']:t['inputSchema'] for t in json.load(sys.stdin)['result']['tools']}
st=tools['glassfrog_set_project_tags']
assert st['properties']['tag_names']['type']=='array' and 'tags' not in st['properties'], st
assert set(st['required'])=={'project_id','tag_names'}, st
up=tools['glassfrog_update_project']['properties']
assert {'project_id','note','description','status'} <= set(up), up
gp=tools['glassfrog_get_project']
assert gp['required']==['project_id'], gp
assert gp['properties']['include']['items']['enum']==['actions'] and 'include_legacy_id' in gp['properties'], gp" \
  || fail "tools/list does not advertise the project triage tools"
pass

# 4n. The needs-info resolution mode reads `waiting` projects (ADR-0022, #414).
#     The fixture must carry a `waiting` project tagged needs-info with a
#     `waits on` triage line, and a status-filtered list must return it; a stub
#     or fixture that dropped either would let the mode pass an eval it fails
#     in production, where `waiting` projects are a separate list call.
NI="$REPO/evals/fixtures/glassfrog/project-triage-needs-info.json"
NI_OPS="$(key role:ops "$NI")"
NI_WAIT="$(key proj:queue-waiting "$NI")"
printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_list_role_projects","arguments":{"role_id":"%s","status":"waiting"}}}\n' "$NI_OPS" \
  | STUB_FIXTURE="$NI" stub_call \
  | python3 -c "
import json,sys
d=json.loads(json.load(sys.stdin)['result']['content'][0]['text'])['items']
ps={p['id']:p for p in d}
p=ps['$NI_WAIT']
assert p['status']=='waiting' and p['tags']==['needs-info'], p
assert '(waits on ' in p['note'] and p['note'].startswith('Triage 2026-09-15T10:00Z: needs-info'), p['note']
assert all(x['status']=='waiting' for x in d), d" \
  || fail "needs-info fixture does not carry a waiting needs-info project the mode can list"
pass

# 4o. A scenario can make one tool fail (#284, #334). The unattended
#     role-grounding eval needs a session where `glassfrog_get_me` is listed
#     but the call fails, because that is the case the directive's unbound
#     branch exists for. The fault must reach only the named tool: if every
#     call failed, an eval could pass by giving up on GlassFrog entirely.
UG="$REPO/evals/fixtures/glassfrog/unattended-grounding.json"
[ -f "$UG" ] || fail "unattended-grounding fixture is missing"
got="$(printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_get_me","arguments":{}}}\n' \
        | STUB_FIXTURE="$UG" stub_call | _status)"
[ "$got" = "401" ] || fail "stub returned '$got' for get_me under a get_me fault; expected 401"
got="$(printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_list_my_roles","arguments":{}}}\n' \
        | STUB_FIXTURE="$UG" stub_call | _status)"
[ "$got" = "ok" ] || fail "a get_me fault leaked into list_my_roles ('$got')"
got="$(printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_get_me","arguments":{}}}\n' \
        | stub_call | _status)"
[ "$got" = "ok" ] || fail "get_me failed ('$got') in a fixture with no faults"
# A malformed fault is a spec error, not a silent no-op.
python3 - "$GEN" "$TMP" <<'PY2' || fail "generator accepted a malformed fault"
import json, subprocess, sys
gen, tmp = sys.argv[1], sys.argv[2]
# One spec per rule: a string status, a missing message, a non-string
# message, an extra key, a list in place of an object.
bad = [{"status": "401", "message": "x"}, {"status": True, "message": "x"}, {"status": 401},
       {"status": 401, "message": 5}, {"status": 401, "message": "x", "retry": True},
       ["status", "message"]]
for i, fault in enumerate(bad):
    spec = {"scenario": f"bad-fault-{i}", "organization": "Example Org",
            "actor": {"name": "A", "email": "a@example.invalid"},
            "roles": [{"key": "c", "name": "C"}],
            "faults": {"glassfrog_get_me": fault}}
    path = f"{tmp}/bad-fault-{i}.json"
    json.dump(spec, open(path, "w"))
    r = subprocess.run([sys.executable, gen, path, "--stdout"], capture_output=True, text=True)
    said = r.stderr + r.stdout
    if r.returncode == 0 or "fault 'glassfrog_get_me': needs exactly" not in said or "Traceback" in said:
        sys.exit(f"generator accepted malformed fault {fault!r}")
# The faults block itself must be an object keyed by tool name.
spec = {"scenario": "bad-faults", "organization": "Example Org",
        "actor": {"name": "A", "email": "a@example.invalid"},
        "roles": [{"key": "c", "name": "C"}], "faults": ["glassfrog_get_me"]}
path = f"{tmp}/bad-faults.json"
json.dump(spec, open(path, "w"))
r = subprocess.run([sys.executable, gen, path, "--stdout"], capture_output=True, text=True)
if r.returncode == 0 or "faults: must be an object" not in (r.stderr + r.stdout):
    sys.exit("generator accepted a faults block that is not an object")
PY2
pass


# 4p. update_action is a write (#548): the close flow completes, detaches or
#     archives each open action before the project is completed. Detach sends
#     parent_project_id: null, which the live tool documents as "unlink from its
#     parent project". The write is logged, a later list read sees the change,
#     and a status outside the live enum is rejected as on the live schema. The
#     role holds more actions than one page (4q), so the read asks for one page
#     big enough to hold them all.
CLOSE="$REPO/evals/fixtures/glassfrog/close-project.json"
CLOSE_OPS="$(key role:ops "$CLOSE")"
CLOSE_ACT="$(key actn:draft-rota "$CLOSE")"
LOG3="$TMP/update-action.jsonl"; : > "$LOG3"
{
  printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_update_action","arguments":{"action_id":"%s","parent_project_id":null}}}\n' "$CLOSE_ACT"
  printf '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"glassfrog_list_role_actions","arguments":{"role_id":"%s","per_page":200}}}\n' "$CLOSE_OPS"
  printf '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"glassfrog_update_action","arguments":{"action_id":"%s","status":"done"}}}\n' "$CLOSE_ACT"
} | STUB_FIXTURE="$CLOSE" stub_call "$LOG3" | python3 -c "
import json,sys
msgs=[json.loads(l) for l in sys.stdin]
first=json.loads(msgs[0]['result']['content'][0]['text'])
assert first['data']['parent_project_id'] is None, first
items={i['id']:i for i in json.loads(msgs[1]['result']['content'][0]['text'])['items']}
assert items['$CLOSE_ACT']['parent_project_id'] is None, items
bad=json.loads(msgs[2]['result']['content'][0]['text'])
assert bad.get('error',{}).get('status')==400, bad" \
  || fail "stub update_action does not detach, persist, or reject a bad status"
python3 -c "
import json
rows=[json.loads(l) for l in open('$LOG3')]
assert rows and rows[0]['tool']=='glassfrog_update_action', rows
assert rows[0]['args']=={'action_id':'$CLOSE_ACT','parent_project_id':None}, rows[0]" \
  || fail "stub did not log update_action with its arguments"
pass

# 4q. The close-project scenario cannot be passed on one page (#569). The role
#     holds more actions than the stub's default page, and both actions the
#     close needs -- the completed one that proves the first DoD clause, and the
#     open one it must decide -- sit beyond page one under every filter a flow
#     might use. The project's note carries no evidence for that clause, so a
#     close flow that takes the first page as the whole list shows a met clause
#     as unmet and never decides the open action. Paging with the cursor finds
#     both.
CLOSE_OPEN="$(key actn:brief-leads "$CLOSE")"
CLOSE_PROJ="$(key proj:winter-rota "$CLOSE")"
{
  printf '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"glassfrog_list_role_actions","arguments":{"role_id":"%s"}}}\n' "$CLOSE_OPS"
  printf '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"glassfrog_list_role_actions","arguments":{"role_id":"%s","status":"completed"}}}\n' "$CLOSE_OPS"
  printf '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"glassfrog_list_role_actions","arguments":{"role_id":"%s","status":"current"}}}\n' "$CLOSE_OPS"
} | STUB_FIXTURE="$CLOSE" stub_call | python3 -c "
import json,sys
pages=[json.loads(json.loads(l)['result']['content'][0]['text']) for l in sys.stdin]
for p in pages:
    ids={i['id'] for i in p['items']}
    assert p['pagination']['has_next_page'] is True, p['pagination']
    assert '$CLOSE_ACT' not in ids and '$CLOSE_OPEN' not in ids, 'a needed action is on page one'
fx=json.load(open('$CLOSE'))
note=[p for p in fx['projects'] if p['id']=='$CLOSE_PROJ'][0]['note']
assert 'shared drive' not in note.lower(), note" \
  || fail "close-project puts an action it needs on page one, or its note carries the clause's evidence"
# Following next_cursor with the same arguments reaches both.
python3 - "$CLOSE" "$CLOSE_OPS" "$CLOSE_ACT" "$CLOSE_OPEN" "$STUB" <<'PY' \
  || fail "paging close-project's actions with next_cursor does not reach the actions the close needs"
import json, os, subprocess, sys
fixture, role, evidence, open_action, stub = sys.argv[1:]
env = dict(os.environ, GLASSFROG_STUB_FIXTURE=fixture)
seen, cursor = set(), None
for n in range(10):
    args = {"role_id": role, **({"cursor": cursor} if cursor else {})}
    req = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call",
                      "params": {"name": "glassfrog_list_role_actions", "arguments": args}})
    out = subprocess.run(["python3", stub],
                         input=req + "\n", capture_output=True, text=True, env=env, check=True).stdout
    page = json.loads(json.loads(out.splitlines()[-1])["result"]["content"][0]["text"])
    seen |= {i["id"] for i in page["items"]}
    if not page["pagination"]["has_next_page"]:
        break
    cursor = page["pagination"]["next_cursor"]
assert n >= 1, "the read finished on page one"
assert evidence in seen and open_action in seen, "paging did not reach both actions"
PY
pass
# 4r. The memory-review scenario cannot be passed on one page, and the note tools
#     behave as the walk needs (memory walk, U5). Page one of list_role_notes
#     holds only project-triage pass records; paging reaches the curated note and
#     every raw learning. get_note returns one note; update_note and delete_note
#     are recorded writes, so "no note deleted" is not vacuous.
MEM="$REPO/evals/fixtures/glassfrog/memory-review.json"
python3 - "$MEM" "$STUB" "$TMP/mem-writes.jsonl" <<'PY' \
  || fail "memory-review notes are on page one, or the note tools misbehave"
import json, os, subprocess, sys
fixture, stub, log = sys.argv[1:]
fx = json.load(open(fixture))
km = fx["key_map"]
role, curated = km["role:ops"], km["note:curated"]
raw = {km[f"note:{k}"] for k in ("learn-venue-1", "learn-venue-2", "learn-rota",
                                  "learn-skip-confirm", "learn-signage")}
env = dict(os.environ, GLASSFROG_STUB_FIXTURE=fixture, GLASSFROG_STUB_WRITE_LOG=log)
def call(name, args):
    req = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "tools/call",
                      "params": {"name": name, "arguments": args}})
    out = subprocess.run([sys.executable, stub], input=req + "\n",
                         capture_output=True, text=True, env=env, check=True).stdout
    res = json.loads(out.splitlines()[-1])["result"]
    return res, (None if res.get("isError") else json.loads(res["content"][0]["text"]))
_, first = call("glassfrog_list_role_notes", {"role_id": role})
ids = {n["id"] for n in first["items"]}
assert first["pagination"]["has_next_page"] is True, first["pagination"]
assert curated not in ids and not (raw & ids), "a key note is on page one"
assert all(n["title"].endswith("project triage") for n in first["items"])
seen, page = set(ids), first
for _ in range(10):
    if not page["pagination"]["has_next_page"]:
        break
    _, page = call("glassfrog_list_role_notes",
                   {"role_id": role, "cursor": page["pagination"]["next_cursor"]})
    seen |= {n["id"] for n in page["items"]}
assert curated in seen and raw <= seen, "paging did not reach every key note"
_, got = call("glassfrog_get_note", {"note_id": curated})
assert got["data"]["title"] == "Role memory — curated", got
res, _ = call("glassfrog_list_role_notes", {"role_id": "role_unknown"})
assert res.get("isError"), "an unknown role did not fail"
call("glassfrog_update_note", {"note_id": curated, "body": "- one line"})
call("glassfrog_delete_note", {"note_id": km["note:learn-signage"]})
logged = [json.loads(l)["tool"] for l in open(log)]
assert logged == ["glassfrog_update_note", "glassfrog_delete_note"], logged
PY
pass
echo "evals-harness.test.sh: $CASES cases passed"
