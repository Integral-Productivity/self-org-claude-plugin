#!/usr/bin/env bash
# Regression tests for hooks-handlers/session-start.sh.
#
# Run: bash hooks-handlers/session-start.test.sh
# No framework — plain asserts. Exits non-zero on first failure.
#
# Covers the surfacing window, the heredoc-injection safety fix, legacy-entry
# rendering, the anomaly path, the never-write-nothing contract (issue #122),
# local-timezone date semantics (issue #132), the role-grounding directive
# (issue #62) with its honesty, versioning, and gating behavior, and the
# capability gate that withholds the directive when GlassFrog is not
# authenticated (issue #283).

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/session-start.sh"
# LOCAL date, deliberately. The hook windows routines against the user's local
# "today" (see _date() in session-start.sh). Building fixtures from `date -u`
# instead made this suite fail for the ~7h/day that the UTC and Pacific dates
# disagree, while passing on a UTC CI runner -- issue #132.
TODAY="$(date +%Y-%m-%d)"

# Windowing fixtures need instants whose LOCAL date is today in EVERY timezone.
# A hand-written "...T18:00:00Z" does not qualify: at Asia/Tokyo (+09) or
# Pacific/Kiritimati (+14) it lands on tomorrow, so such fixtures only worked
# near UTC. Derive each instant from a local wall-clock time instead.
_utc_for_local() {  # $1 = HH:MM:SS local today -> UTC ISO-8601 "...Z" instant
  python3 -c '
import datetime as dt, sys
h, m, s = (int(x) for x in sys.argv[1].split(":"))
local = dt.datetime.now().astimezone().replace(
    hour=h, minute=m, second=s, microsecond=0)
print(local.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))
' "$1"
}
WIN_FROM="$(_utc_for_local 00:00:00)"    # local start of today
WIN_UNTIL="$(_utc_for_local 23:59:59)"   # local end of today
FIRE_TODAY="$(_utc_for_local 12:00:00)"  # local midday today
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; exit 1; }

# The hook must NEVER write nothing (issue #122). Empty stdout leaves no record
# in the transcript, so "ran with nothing to surface" cannot be told apart from
# "never ran" -- the condition that hid a two-week outage. "Silent" is therefore
# asserted as *the quiet marker*, not as empty output.
assert_quiet() {  # $1 = captured output, $2 = context for the failure message
  [ -n "$1" ] || fail "$2: hook wrote nothing; it must emit the quiet marker"
  echo "$1" | grep -q "nothing to surface" \
    || fail "$2: expected the quiet marker, got: $1"
  echo "$1" | grep -q "role-grounding directive" \
    && fail "$2: the quiet marker must not carry the directive"
  echo "$1" | python3 -c 'import json,sys; json.loads(sys.stdin.read())' \
    || fail "$2: quiet-marker envelope is not valid JSON"
}

# Routine-briefing tests (1-5) run with the grounding directive OFF so they
# exercise the briefing path in isolation and prove it is unchanged from before
# issue #62. Grounding-specific tests (G1-G23) set their own env explicitly.
export HOLACRACY_GROUNDING_DIRECTIVE=off

# --- Capability-gate fixtures (issue #283) --------------------------------
# Since #283 the directive emits only when an AUTHENTICATED GlassFrog connector
# is detected in the harness's MCP OAuth store. Every test that expects the
# directive to appear therefore has to stand in a world where that holds, which
# is what AUTHED_CRED provides. The three stores below are the three states the
# real store can be in, and each is exercised.
#
# The whole suite is pinned to a fixture store rather than the operator's real
# ~/.claude/.credentials.json: reading the developer's own auth state would make
# this suite pass or fail depending on whose machine it runs on, and would make
# it fail in CI for a reason that has nothing to do with the code.
CRED_DIR="$TMP/creds"
mkdir -p "$CRED_DIR"

AUTHED_CRED="$CRED_DIR/authed.json"
cat > "$AUTHED_CRED" <<'JSON'
{"mcpOAuth":{"plugin:self-org:glassfrog-extended|abc123":{"serverName":"plugin:self-org:glassfrog-extended","serverUrl":"https://example/mcp","accessToken":"a-real-looking-token"}}}
JSON

# An OAuth flow begun and never completed. This is NOT a hypothetical shape:
# it is what every glassfrog record on the machine #283 was filed from looked
# like, and it is precisely why "an entry exists" cannot be the test.
EMPTY_CRED="$CRED_DIR/empty-token.json"
cat > "$EMPTY_CRED" <<'JSON'
{"mcpOAuth":{"plugin:self-org:glassfrog-extended|abc123":{"serverName":"plugin:self-org:glassfrog-extended","serverUrl":"https://example/mcp","accessToken":"","discoveryState":{"oauthMetadataFound":true}}}}
JSON

OTHER_CRED="$CRED_DIR/other-server.json"
cat > "$OTHER_CRED" <<'JSON'
{"mcpOAuth":{"plugin:postman:postman|def456":{"serverName":"plugin:postman:postman","serverUrl":"https://example/mcp","accessToken":"a-real-looking-token"}}}
JSON

MISSING_CRED="$CRED_DIR/does-not-exist.json"

# Default for the grounding tests: GlassFrog authenticated, so the pre-#283
# assertions still describe the path they were written for.
export HOLACRACY_GROUNDING_CREDENTIALS_FILE="$AUTHED_CRED"

# Since #318 the gate reads the macOS Keychain before the file. Pin it off for
# the whole suite, for the same reason the file is pinned above: on a Mac whose
# real Keychain holds an authenticated glassfrog entry, every "conditional" case
# would otherwise flip. The Keychain cases (G27+) turn it on explicitly, against
# a stub `security`, never the real one.
export HOLACRACY_GROUNDING_KEYCHAIN=off
# ...and when a case does turn it on, the lock-state probe is pinned "unlocked"
# rather than asking the real Security framework, so a locked keychain on the
# machine running the suite cannot change its result (#319).
export HOLACRACY_GROUNDING_KEYCHAIN_LOCKED=0

# Likewise the escape hatch. An operator running the #318 workaround has it set
# in their settings, every shell they spawn inherits it, and it forces every
# "conditional" case open. G21 sets it explicitly where it is under test.
unset HOLACRACY_GROUNDING_ASSUME_GLASSFROG

# When the local store shows no authenticated glassfrog entry, the hook cannot
# tell "no connector" from "a connector it cannot see" -- a claude.ai connector
# (Cowork, claude.ai) never appears in that store (#332). So it emits the
# CONDITIONAL form: the session checks its own tool list and grounds only when
# a glassfrog_get_me tool is there. Before #332 this path emitted a "withheld"
# line, which was wrong in every Cowork session.
#
# The conditional form must keep #283's property: with no GlassFrog tool,
# nothing asks a question and nothing calls glassfrog_get_me. So: no question
# mark anywhere, an explicit no-tool branch that makes no call, and not the
# unconditional directive (whose first line is the readout's firing marker).
assert_conditional() {  # $1 = captured output, $2 = context
  echo "$1" | grep -q "role-grounding check (conditional directive)" \
    || fail "$2: expected the conditional directive, got: $1"
  echo "$1" | grep -q "role-grounding directive\*\*" \
    && fail "$2: the unconditional directive must not be emitted"
  echo "$1" | grep -q "withheld" \
    && fail "$2: the pre-#332 withheld line must not be emitted"
  echo "$1" | grep -q "?" \
    && fail "$2: SessionStart output must never pose a question"
  echo "$1" | grep -q "glassfrog_get_me" \
    || fail "$2: the condition must name the tool the session looks for"
  echo "$1" | grep -q "any server" \
    || fail "$2: the condition must accept the tool from any server, claude.ai connectors included (#332)"
  echo "$1" | grep -qi "make no GlassFrog call" \
    || fail "$2: the no-tool branch must make no GlassFrog call (#283)"
  echo "$1" | grep -q "include_roles" \
    || fail "$2: the conditional form must keep the bounded call shape (#148)"
  echo "$1" | python3 -c 'import json,sys; json.loads(sys.stdin.read())' \
    || fail "$2: conditional envelope is not valid JSON"
}

# 1. A windowed entry whose packet_summary contains a triple-quote and a
#    trailing backslash must still produce VALID JSON (heredoc-injection fix).
cat > "$TMP/l1.jsonl" <<JSONL
{"id":"a","title":"self-org/secretary/pre-tactical-prep/ops","last_status":"ok","surface_from":"${WIN_FROM}","surface_until":"${WIN_UNTIL}","built_at":"${TODAY}T08:00:00Z","packet_summary":"weird \"\"\" tail\\\\","packet_path":"~/p/ops.md"}
JSONL
out="$(HOLACRACY_ROUTINE_LEDGER="$TMP/l1.jsonl" bash "$HOOK")"
echo "$out" | python3 -c 'import json,sys; json.loads(sys.stdin.read())' || fail "envelope is not valid JSON for adversarial packet_summary"
echo "$out" | grep -q "as of ${TODAY}T08:00:00Z" || fail "missing 'as of' freshness marker"
echo "$out" | grep -q "full draft: ~/p/ops.md" || fail "missing full-draft pointer"

# 2. A legacy metadata-only entry (no window/summary) firing today renders as before.
cat > "$TMP/l2.jsonl" <<JSONL
{"id":"b","title":"holacracy/secretary/pre-tactical-prep/legacy","next_fire":"${FIRE_TODAY}","last_fire":"2026-06-11T18:00:00Z","last_status":"ok"}
JSONL
out="$(HOLACRACY_ROUTINE_LEDGER="$TMP/l2.jsonl" bash "$HOOK")"
echo "$out" | grep -q "holacracy/secretary/pre-tactical-prep/legacy" || fail "legacy entry did not surface"

# 2b. The routine prefix was renamed with the plugin (ADR-0020). Titles under the
#     new `self-org/` prefix and the pre-1.0 `holacracy/` prefix both surface; a
#     title under any other prefix is somebody else's task and stays out.
cat > "$TMP/l2b.jsonl" <<JSONL
{"id":"b1","title":"self-org/secretary/pre-tactical-prep/new","next_fire":"${FIRE_TODAY}","last_status":"ok"}
{"id":"b2","title":"holacracy/secretary/pre-tactical-prep/old","next_fire":"${FIRE_TODAY}","last_status":"ok"}
{"id":"b3","title":"other-plugin/secretary/pre-tactical-prep/foreign","next_fire":"${FIRE_TODAY}","last_status":"ok"}
JSONL
out="$(HOLACRACY_ROUTINE_LEDGER="$TMP/l2b.jsonl" bash "$HOOK")"
echo "$out" | grep -q "self-org/secretary/pre-tactical-prep/new" || fail "self-org/ routine did not surface"
echo "$out" | grep -q "holacracy/secretary/pre-tactical-prep/old" || fail "legacy holacracy/ routine did not surface"
echo "$out" | grep -q "foreign" && fail "a routine under another prefix surfaced"

# 3. An error-status entry surfaces under anomalies; a malformed line is ignored.
cat > "$TMP/l3.jsonl" <<JSONL
not-json
{"id":"c","title":"self-org/lead-link/audit/ops","last_status":"error","last_fire":"2026-06-17T09:00:00Z"}
JSONL
out="$(HOLACRACY_ROUTINE_LEDGER="$TMP/l3.jsonl" bash "$HOOK")"
echo "$out" | grep -q "last fire FAILED" || fail "error entry did not surface as anomaly"

# 4. Unreadable ledger -> nothing to surface (quiet marker), exit 0.
out="$(HOLACRACY_ROUTINE_LEDGER="$TMP/missing.jsonl" bash "$HOOK")"; rc=$?
[ "$rc" -eq 0 ] || fail "unreadable ledger did not exit 0"
assert_quiet "$out" "unreadable ledger"

# 5. Out-of-window entry -> does not surface; quiet marker instead.
cat > "$TMP/l5.jsonl" <<JSONL
{"id":"d","title":"self-org/secretary/pre-tactical-prep/x","surface_from":"2026-07-01T00:00:00Z","surface_until":"2026-07-01T23:59:59Z","last_status":"ok","packet_summary":"future"}
JSONL
out="$(HOLACRACY_ROUTINE_LEDGER="$TMP/l5.jsonl" bash "$HOOK")"
echo "$out" | grep -q "self-org/secretary/pre-tactical-prep/x" \
  && fail "out-of-window entry should not surface"
assert_quiet "$out" "out-of-window entry"

# 6. Timezone semantics (issue #132). A routine whose next_fire is today in
#    LOCAL time but a DIFFERENT calendar day in UTC must still surface. This is
#    the regression guard for _date()'s local normalization: a hook that takes
#    .date() straight off the UTC value compares a UTC date against a local
#    today and silently drops the entry.
#
#    Both edges are exercised because which one straddles midnight depends on
#    the sign of the UTC offset -- 23:30 local is tomorrow-UTC at negative
#    offsets, 00:30 local is yesterday-UTC at positive ones. At offset 0
#    NEITHER straddles, so this assertion is vacuous under a UTC runner. That
#    is why scripts-test.yml runs this suite under a non-UTC timezone as well;
#    the two halves are load-bearing together, not redundantly.
for _hms in 00:30:00 23:30:00; do
  _inst="$(_utc_for_local "$_hms")"
  cat > "$TMP/l6.jsonl" <<JSONL
{"id":"e","title":"self-org/secretary/tz-edge/${_hms}","next_fire":"${_inst}","last_status":"ok"}
JSONL
  out="$(HOLACRACY_ROUTINE_LEDGER="$TMP/l6.jsonl" bash "$HOOK")"
  echo "$out" | grep -q "self-org/secretary/tz-edge/${_hms}" \
    || fail "routine due today LOCAL at ${_hms} (UTC instant ${_inst}) did not surface -- _date() is comparing a UTC date against a local today"
done

# --- Role-grounding directive (issue #62) ---------------------------------
# From here on grounding is exercised directly; run each from $TMP (no
# glassfrog-declaring .mcp.json in cwd) so gate tests are deterministic.
MISSING="$TMP/missing.jsonl"

# G1. Default is always-on: with the toggle unset and no ledger, the hook still
#     emits a valid-JSON envelope carrying the grounding directive.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
[ -n "$out" ] || fail "grounding directive should inject by default (always-on)"
echo "$out" | python3 -c 'import json,sys; json.loads(sys.stdin.read())' || fail "grounding envelope is not valid JSON"
echo "$out" | grep -q "role-grounding directive" || fail "grounding directive marker missing"
echo "$out" | grep -q "actor-and-role-resolution.md" || fail "grounding directive should point at the resolution procedure"

# G1b. The cited procedure resolves from any working directory (#524). The
#      session's cwd is usually another repository, where a repo-relative
#      `skills/shared/...` path names nothing. Both the directive and the
#      conditional form must cite an absolute path to a file that exists, under
#      CLAUDE_PLUGIN_ROOT when it is set and under the hook's plugin otherwise.
cited_paths() {  # stdin = hook output; prints each backticked path to the procedure
  python3 -c '
import json, re, sys
ctx = json.loads(sys.stdin.read())["hookSpecificOutput"]["additionalContext"]
for p in re.findall(r"`([^`]*actor-and-role-resolution\.md)`", ctx):
    print(p)'
}
assert_cited_resolves() {  # $1 = hook output, $2 = required prefix, $3 = case label
  local paths p
  paths="$(printf '%s' "$1" | cited_paths)"
  [ -n "$paths" ] || fail "G1b ($3): no cited path to the resolution procedure"
  while IFS= read -r p; do
    case "$p" in "$2"/*) ;; *) fail "G1b ($3): '$p' is not under $2" ;; esac
    [ -f "$p" ] || fail "G1b ($3): cited path '$p' does not exist"
  done <<< "$paths"
}
PLUGIN_DIR="$(cd "$HERE/.." && pwd)"
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE -u CLAUDE_PLUGIN_ROOT \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_cited_resolves "$out" "$PLUGIN_DIR" "directive, no CLAUDE_PLUGIN_ROOT"
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_cited_resolves "$out" "$PLUGIN_DIR" "directive, CLAUDE_PLUGIN_ROOT set"
# A stock Mac runs the hook under /bin/bash 3.2. BASH_COMPAT=42 reproduces that
# version's expansion rules, where a quoted pattern-substitution replacement
# keeps its quotes, so the citation is checked under them too.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE BASH_COMPAT=42 \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_cited_resolves "$out" "$PLUGIN_DIR" "directive, bash 4.2 rules"
# G1c. When the plugin root holds no readable procedure, the citation falls
#      back to the repo-relative path, and no placeholder ever leaks (#524).
BARE_ROOT="$TMP/bare-root"; mkdir -p "$BARE_ROOT"
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE CLAUDE_PLUGIN_ROOT="$BARE_ROOT" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
[ "$(printf '%s' "$out" | cited_paths)" = "skills/shared/actor-and-role-resolution.md" ] \
  || fail "G1c: with no readable procedure under the plugin root, cite the repo-relative path"
case "$out" in *@RESOLUTION_DOC@*) fail "G1c: placeholder leaked" ;; esac

# G2. Honest by construction: it DEMANDS the load and does NOT claim grounding
#     already happened.
echo "$out" | grep -q "NOT yet been performed" || fail "directive must demand the load, not claim it happened"
echo "$out" | grep -q "does not assert it happened" || fail "directive must disclaim asserting grounding occurred"
echo "$out" | grep -qi "grounding complete" && fail "directive must never claim grounding is complete"

# G3. Grounding + briefing combine: both surface, leading with the directive,
#     as a single valid-JSON envelope.
cat > "$TMP/g3.jsonl" <<JSONL
{"id":"g3","title":"self-org/secretary/pre-tactical-prep/ops","next_fire":"${FIRE_TODAY}","last_status":"ok"}
JSONL
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE HOLACRACY_ROUTINE_LEDGER="$TMP/g3.jsonl" bash "$HOOK")"
echo "$out" | python3 -c 'import json,sys; json.loads(sys.stdin.read())' || fail "combined envelope is not valid JSON"
echo "$out" | grep -q "role-grounding directive" || fail "combined output missing grounding directive"
echo "$out" | grep -q "self-org/secretary/pre-tactical-prep/ops" || fail "combined output missing routine briefing"

# G4. Explicit off + no ledger -> silent (toggle works; existing behavior).
out="$(cd "$TMP" && HOLACRACY_GROUNDING_DIRECTIVE=off HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"; rc=$?
[ "$rc" -eq 0 ] || fail "grounding off + no ledger did not exit 0"
assert_quiet "$out" "grounding master toggle off"

# G5. GlassFrog gate ON, no connector declared in cwd -> no injection (silent).
out="$(cd "$TMP" && HOLACRACY_GROUNDING_DIRECTIVE=on HOLACRACY_GROUNDING_REQUIRE_GLASSFROG=on HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_quiet "$out" "glassfrog gate with no connector declared"

# G6. GlassFrog gate ON, a .mcp.json naming glassfrog present in cwd -> injects.
mkdir -p "$TMP/gf"
cat > "$TMP/gf/.mcp.json" <<'JSON'
{ "mcpServers": { "glassfrog": { "url": "https://example/mcp" } } }
JSON
out="$(cd "$TMP/gf" && HOLACRACY_GROUNDING_DIRECTIVE=on HOLACRACY_GROUNDING_REQUIRE_GLASSFROG=on HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive" || fail "glassfrog gate should allow injection when connector is declared"

# G7. Path gate: a regex that does not match $PWD -> no injection.
out="$(cd "$TMP" && HOLACRACY_GROUNDING_DIRECTIVE=on HOLACRACY_GROUNDING_REQUIRE_PATH='this-path-does-not-exist-xyz' HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_quiet "$out" "path gate not matching \$PWD"

# G8. Path gate: a regex that matches $PWD -> injects.
out="$(cd "$TMP" && HOLACRACY_GROUNDING_DIRECTIVE=on HOLACRACY_GROUNDING_REQUIRE_PATH="$(basename "$TMP")" HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive" || fail "path gate should allow injection when \$PWD matches"

# G9. The GlassFrog gate must consult the WORKING TREE, not the plugin root.
#     This is the #122 regression: the plugin ships its own .mcp.json naming
#     glassfrog, and the old check probed "$CLAUDE_PLUGIN_ROOT/.mcp.json" first,
#     so the gate returned true in every directory on the machine -- dead config
#     that read as a working check. It looked fine in this suite only because
#     CLAUDE_PLUGIN_ROOT is unset here; in production it is always set. Setting
#     it explicitly is what makes this test able to catch the defect.
out="$(cd "$TMP" && CLAUDE_PLUGIN_ROOT="$(cd "$HERE/.." && pwd)" \
  HOLACRACY_GROUNDING_DIRECTIVE=on HOLACRACY_GROUNDING_REQUIRE_GLASSFROG=on \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_quiet "$out" "glassfrog gate must ignore the plugin's own .mcp.json"

# G10. The payload names the version that produced it (issue #122). Without
#      this, a transcript cannot say which copy of the plugin fired, which is
#      what made the 0.6.0-vs-0.10.2 outage take archaeology to diagnose.
expected_version="$(tr -d '[:space:]' < "$HERE/../version.txt")"
[ -n "$expected_version" ] || fail "version.txt is empty or unreadable"
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "v${expected_version}" \
  || fail "directive payload does not carry version ${expected_version}"

# G11. The quiet marker carries the version too -- a session that surfaced
#      nothing still records which copy of the plugin ran.
out="$(cd "$TMP" && HOLACRACY_GROUNDING_DIRECTIVE=off HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "v${expected_version}" \
  || fail "quiet marker does not carry version ${expected_version}"

# G11b. Every stamp names the CHANNEL of the copy that ran, not only its
#       version (issue #152). A survey of real sessions showed that the
#       launch surface decides which copy loads: desktop-app sessions load the
#       app's own copy under local-agent-mode-sessions/.../rpm/, which lags each
#       update, while the CLI and cloud sessions load the plugin cache. Two
#       copies can carry different versions at the same moment, so a version
#       alone cannot say where a stale one came from. The stamp carries a class
#       and never the raw path: transcripts are shared and paths hold the
#       user's home directory.
stamp_line() {  # stdin = hook output; prints the stamp sentence(s) only
  python3 -c '
import json, re, sys
ctx = json.loads(sys.stdin.read())["hookSpecificOutput"]["additionalContext"]
for m in re.findall(r"_[^_\n]*self-org plugin v[^_\n]*_", ctx):
    print(m)'
}
CH="$TMP/channels"
mkroot() {  # $1 = plugin root to create; gives it a version.txt
  mkdir -p "$1" && echo "9.8.7" > "$1/version.txt"
}
CACHE_ROOT="$CH/home/.claude/plugins/cache/labs/self-org/9.8.7"
RPM_ROOT="$CH/AppSupport/Claude/local-agent-mode-sessions/s1/o1/rpm/plugin_01ABC"
BOTH_ROOT="$CH/home/.claude/plugins/cache/local-agent-mode-sessions/s1/rpm/plugin_02DEF"
CHECKOUT_ROOT="$CH/src/self-org"
OTHER_ROOT="$CH/elsewhere/self-org"
for r in "$CACHE_ROOT" "$RPM_ROOT" "$BOTH_ROOT" "$CHECKOUT_ROOT" "$OTHER_ROOT"; do mkroot "$r"; done
mkdir -p "$CHECKOUT_ROOT/.git"
assert_channel() {  # $1 = plugin root, $2 = expected class, $3 = case label
  local d q c
  d="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE CLAUDE_PLUGIN_ROOT="$1" \
    HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK" | stamp_line)"
  q="$(cd "$TMP" && HOLACRACY_GROUNDING_DIRECTIVE=off CLAUDE_PLUGIN_ROOT="$1" \
    HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK" | stamp_line)"
  c="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE CLAUDE_PLUGIN_ROOT="$1" \
    HOLACRACY_GROUNDING_CREDENTIALS_FILE="$TMP/no-such-cred.json" \
    HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK" | stamp_line)"
  [ "$d" = "_Directive emitted by self-org plugin v9.8.7 ($2)._" ] \
    || fail "G11b ($3): directive stamp should name channel '$2'; got: $d"
  [ "$q" = "_self-org plugin v9.8.7 ($2): session-start hook ran; nothing to surface._" ] \
    || fail "G11b ($3): quiet marker should name channel '$2'; got: $q"
  case "$c" in *"self-org plugin v9.8.7 ($2)._") ;; \
    *) fail "G11b ($3): conditional stamp should name channel '$2'; got: $c" ;; esac
  case "$d$q$c" in *"$CH"*) fail "G11b ($3): a stamp leaked the raw plugin path" ;; esac
}
assert_channel "$CACHE_ROOT" "cache" "plugin cache copy"
assert_channel "$RPM_ROOT" "desktop-app" "desktop app copy"
assert_channel "$BOTH_ROOT" "desktop-app" "desktop app path wins over a cache-like parent"
assert_channel "$CHECKOUT_ROOT" "checkout" "git checkout, e.g. --plugin-dir"
assert_channel "$OTHER_ROOT" "other" "any other location"
# With CLAUDE_PLUGIN_ROOT unset the hook falls back to its own directory, which
# in this suite is the repository checkout.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE -u CLAUDE_PLUGIN_ROOT \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK" | stamp_line)"
[ "$out" = "_Directive emitted by self-org plugin v${expected_version} (checkout)._" ] \
  || fail "G11b (fallback to the hook's own checkout): got: $out"

# G12. Exclusion regex suppresses the directive (the opt-out scoping decision
#      from #122). Default stays always-on; this is the named way out.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_EXCLUDE="$(basename "$TMP")" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_quiet "$out" "exclusion regex matching \$PWD"

# G13. A non-matching exclusion leaves the default alone.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_EXCLUDE='this-path-does-not-exist-xyz' \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive" \
  || fail "non-matching exclusion should not suppress the directive"

# G14. Exclusion wins over a positive gate that would otherwise allow injection.
#      Order matters: the whole point of an opt-out is that it is the last word.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_REQUIRE_PATH="$(basename "$TMP")" \
  HOLACRACY_GROUNDING_EXCLUDE="$(basename "$TMP")" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_quiet "$out" "exclusion must win over REQUIRE_PATH"

# G15. The directive steers away from the unbounded call shape (issue #148).
#      `glassfrog_get_me(include_roles: true)` returned 124,801 characters for a
#      real actor and was rejected outright; an unpaged `list_my_roles` overflows
#      the same way. Both are the obvious way to make the call. A directive that
#      prescribes something which cannot complete costs the session its first
#      turn -- the likeliest reason a session that received the directive never
#      announced.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "include_roles" \
  || fail "directive must name the unbounded call shape to avoid (issue #148)"

# G16. The directive's FIRST line is the readout's detection marker and must not
#      drift. scripts/grounding-readout.sh derives it from this heredoc at run
#      time, and per ADR-0008 amendment A3 windows are comparable only within one
#      directive revision -- so editing this line silently invalidates the open
#      measurement window instead of failing. Pin it: changing it should be a
#      deliberate act that trips a test, not a side effect of rewording the body.
marker="$(awk "/<<'DIRECTIVE'/{found=1; next} found{print; exit}" "$HOOK")"
[ "$marker" = '**self-org plugin: role-grounding directive**' ] \
  || fail "directive marker line drifted to: '$marker' -- this closes the current PDCA-1 measurement window; see ADR-0008 amendment A3"

# --- Capability gate (issue #283) -----------------------------------------
# The directive instructs the session to call `glassfrog_get_me` before its
# first substantive action. Without an authenticated connector that instruction
# cannot be carried out, so it must not be given.

# G17. No credentials store at all -> the conditional directive, not silence.
#      The hook cannot see whether a connector exists, so the session decides
#      from its own tool list (#332). A silent absence here would be the #122
#      outage wearing a new hat.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "no credentials store"
assert_cited_resolves "$out" "$PLUGIN_DIR" "conditional form"
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE BASH_COMPAT=42 \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "no credentials store, bash 4.2 rules"
assert_cited_resolves "$out" "$PLUGIN_DIR" "conditional form, bash 4.2 rules"

# G18. A glassfrog record whose accessToken is the empty string is the
#      unauthenticated state, not the authenticated one. This is the exact
#      defect a presence-only check would ship: the record exists.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "glassfrog record with an empty access token"

# G19. Another server's valid token is not glassfrog's. Guards against a check
#      that matches on "the store has some token in it".
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$OTHER_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "a different server holding a valid token"

# G20. An authenticated glassfrog record -> the directive emits, unchanged.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$AUTHED_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "an authenticated glassfrog connector must let the directive through"
echo "$out" | grep -q "conditional directive" \
  && fail "the conditional form must not accompany an emitted directive"

# G21. The escape hatch. A deployment whose token lives where this check cannot
#      see it (an OS keychain, a managed store) must have a way back to the
#      directive that is one env var, not a code change -- otherwise a false
#      negative here is an unfixable silent zero, which is ADR-0008 A2's
#      standing objection to any opt-in gate.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_ASSUME_GLASSFROG=on \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "HOLACRACY_GROUNDING_ASSUME_GLASSFROG=on must force the gate open"

# G22. NO SessionStart OUTPUT MAY POSE A QUESTION -- on either path. The
#      directive's old fallback ("ask which role/circle to treat as primary")
#      was itself a blocking question, asked before any work in sessions that by
#      definition have nobody to answer it. It is gone from the connected path
#      too, not merely routed around.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$AUTHED_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "?" \
  && fail "the emitted directive must not pose a question (issue #283)"
echo "$out" | grep -qi "ask which role" \
  && fail "the blocking-question fallback must not survive on the connected path"

# G23. Operator-configured suppression stays QUIET; capability suppression
#      ANNOUNCES. The distinction is the point: an operator who set the master
#      toggle knows they set it, while an unauthenticated connector is a
#      condition they may not know about and can act on.
out="$(cd "$TMP" && HOLACRACY_GROUNDING_DIRECTIVE=off \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_quiet "$out" "master toggle off must not emit the conditional directive"

# G24. Conditional directive + a routine briefing combine into one valid
#      envelope, briefing intact. Neither half may swallow the other.
cat > "$TMP/g24.jsonl" <<JSONL
{"id":"g24","title":"self-org/secretary/pre-tactical-prep/ops","next_fire":"${FIRE_TODAY}","last_status":"ok"}
JSONL
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$TMP/g24.jsonl" bash "$HOOK")"
echo "$out" | python3 -c 'import json,sys; json.loads(sys.stdin.read())' \
  || fail "conditional + briefing envelope is not valid JSON"
echo "$out" | grep -q "role-grounding check (conditional directive)" \
  || fail "conditional directive missing when a briefing is also present"
echo "$out" | grep -q "self-org/secretary/pre-tactical-prep/ops" \
  || fail "briefing lost alongside the conditional directive"

# G25. The conditional directive carries the running version, for the same
#      reason every other payload does (issue #122): a transcript must be able
#      to say which copy of the plugin made the directive conditional.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "v${expected_version}" \
  || fail "conditional directive does not carry version ${expected_version}"

# G26. A malformed credentials store fails CLOSED, not open, and does not crash
#      the hook. Exit 0 always: a broken store must never block a session.
printf '{not json at all -- glassfrog' > "$CRED_DIR/malformed.json"
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$CRED_DIR/malformed.json" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"; rc=$?
[ "$rc" -eq 0 ] || fail "a malformed credentials store must still exit 0"
assert_conditional "$out" "malformed credentials store"

# --- Keychain credential store (issue #318) ---------------------------------
# On macOS the harness keeps the MCP OAuth store in the login Keychain, and a
# `.credentials.json` there is a stale leftover. Reading only the file withheld
# the directive on every Mac, including in sessions where GlassFrog worked.
#
# The stub stands in for `security find-generic-password -s <service> -w`. It
# answers for the default service name and, when STUB_PROFILE_SUFFIX is set,
# for one per-profile name; a hook that asked for anything else would fall
# through to the file and fail. Exit 44 is what the real command returns when
# the item does not exist.
STUB_BIN="$TMP/stub-bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/security" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = "find-generic-password" ] || exit 1
# Evidence that the hook ran `security` at all, and a way to make it hang the
# way the real one does while the macOS unlock dialog is up (#319).
[ -n "${STUB_CALLED:-}" ] && : > "$STUB_CALLED"
[ -n "${STUB_SLEEP:-}" ] && exec sleep "$STUB_SLEEP"
service=""; want_secret=0
shift
while [ $# -gt 0 ]; do
  case "$1" in
    -s) service="$2"; shift 2 ;;
    -w) want_secret=1; shift ;;
    *) shift ;;
  esac
done
[ "$want_secret" -eq 1 ] || exit 1
case "$service" in
  "Claude Code-credentials") item="${STUB_KEYCHAIN_ITEM:-}" ;;
  # A per-profile item (#319): answered only for the exact name the test
  # expects, so a hook that derived the suffix wrongly falls through.
  "Claude Code-credentials-${STUB_PROFILE_SUFFIX:-unset}") item="${STUB_PROFILE_ITEM:-}" ;;
  *) exit 44 ;;
esac
[ -n "$item" ] && [ -r "$item" ] || exit 44
cat "$item"
SH
chmod +x "$STUB_BIN/security"

# G27. The #318 case exactly: the Keychain holds an authenticated glassfrog
#      entry, the file is the stale empty-token leftover. The directive emits.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "an authenticated glassfrog entry in the Keychain must let the directive through (#318)"
echo "$out" | grep -q "conditional directive" \
  && fail "the conditional form must not accompany a Keychain-authenticated directive"

# G28. The same world with the Keychain switched off reads only the stale file
#      and withholds. This is G27's control: it proves G27 passes because the
#      Keychain was read, not because something else opened the gate.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=off \
  STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "Keychain off, stale file only"

# G27b/G27c. A Python build without posix_spawn setsid must not decide the
#      outcome by accident (#525). A sitecustomize shim makes the spawn raise
#      NotImplementedError, as python3 3.13 does in some containers, so these
#      cases behave the same on every interpreter.
NOSETSID="$TMP/nosetsid"; mkdir -p "$NOSETSID"
cat > "$NOSETSID/sitecustomize.py" <<'SITE'
import os
_real = os.posix_spawnp
def _spawnp(*args, **kwargs):
    if kwargs.get("setsid") or os.environ.get("STUB_SPAWN_FAILS") == "all":
        raise NotImplementedError("posix_spawnp: setsid unavailable on this platform")
    return _real(*args, **kwargs)
os.posix_spawnp = _spawnp
SITE
# G27b. Without setsid the Keychain is still read: the authenticated item lets
#       the directive through, exactly as G27.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" PYTHONPATH="$NOSETSID" HOLACRACY_GROUNDING_KEYCHAIN=on \
  STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "G27b: a Python without posix_spawn setsid must still read the Keychain (#525)"
# G27c. When no spawn works at all, the Keychain counts as unreadable and the
#       file is the store, as when the item is missing (G30). The exception
#       must not escape and fail the gate closed.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" PYTHONPATH="$NOSETSID" STUB_SPAWN_FAILS=all \
  HOLACRACY_GROUNDING_KEYCHAIN=on STUB_KEYCHAIN_ITEM="$EMPTY_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$AUTHED_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "G27c: a spawn that cannot run must fall back to the file, not fail closed (#525)"

# G29. When the Keychain item is readable it IS the store. Its unauthenticated
#      entry is not outvoted by a file that happens to hold a token: on a Mac
#      that file is stale, and letting it vote would report a logged-out
#      connector as authenticated.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  STUB_KEYCHAIN_ITEM="$EMPTY_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$AUTHED_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "Keychain entry unauthenticated, stale file authenticated"

# G30. No Keychain item -> fall back to the file, so a Mac without the item
#      (and every pre-#318 deployment) behaves exactly as before.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  STUB_KEYCHAIN_ITEM="$MISSING_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$AUTHED_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "a missing Keychain item must fall back to the file store"

# G31. Neither store holds anything -> the conditional directive, still
#      emitted. The Keychain path must not reintroduce a silent zero.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  STUB_KEYCHAIN_ITEM="$MISSING_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"; rc=$?
[ "$rc" -eq 0 ] || fail "no Keychain item and no file must still exit 0"
assert_conditional "$out" "no Keychain item and no file"

# G32/G33. The production default, `auto`, decides on the platform. Every case
#      above pins the mode explicitly, so without these an `auto` that always
#      or never read the Keychain would pass the suite. bash resets $OSTYPE at
#      start-up, so the platform is supplied through HOLACRACY_GROUNDING_OSTYPE.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE -u HOLACRACY_GROUNDING_KEYCHAIN \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_OSTYPE=darwin24 \
  STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "auto on macOS must read the Keychain (#318)"

out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE -u HOLACRACY_GROUNDING_KEYCHAIN \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_OSTYPE=linux-gnu \
  STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "auto off macOS must read only the file"

# --- Per-profile Keychain items (issue #319) ---------------------------------
# Claude Code names the item per config dir: with CLAUDE_CONFIG_DIR set the
# service is "Claude Code-credentials-" + the first 8 hex of sha256(<the literal
# CLAUDE_CONFIG_DIR string>). Observed live on 2026-10-06: /tmp/claude-alt ->
# Claude Code-credentials-04923786. That known pair is pinned here so a wrong
# derivation (other hash, trailing newline in the input, realpath) fails.
PROFILE_DIR="/tmp/claude-alt"
PROFILE_SUFFIX="04923786"

# G34. Profile item authenticated, default item not -> directive. Proves the
#      hook reads the active profile's item, not the default one.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  CLAUDE_CONFIG_DIR="$PROFILE_DIR" STUB_PROFILE_SUFFIX="$PROFILE_SUFFIX" \
  STUB_PROFILE_ITEM="$AUTHED_CRED" STUB_KEYCHAIN_ITEM="$EMPTY_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "with CLAUDE_CONFIG_DIR set, the hook must read that profile's Keychain item (#319)"

# G35. G34 inverted: default item authenticated, profile item absent ->
#      conditional. The default profile's login must not vouch for another profile.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  CLAUDE_CONFIG_DIR="$PROFILE_DIR" STUB_PROFILE_SUFFIX="$PROFILE_SUFFIX" \
  STUB_PROFILE_ITEM="$MISSING_CRED" STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "default profile authenticated, active profile not"

# G36. An explicit HOLACRACY_GROUNDING_KEYCHAIN_SERVICE still wins over the
#      derived name: it is the escape hatch if Claude Code changes the scheme.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  CLAUDE_CONFIG_DIR="$PROFILE_DIR" STUB_PROFILE_SUFFIX="$PROFILE_SUFFIX" \
  STUB_PROFILE_ITEM="$EMPTY_CRED" STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_KEYCHAIN_SERVICE="Claude Code-credentials" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "an explicit HOLACRACY_GROUNDING_KEYCHAIN_SERVICE must override the derived name"

# --- Locked keychain (issue #319) --------------------------------------------
# Live, a `security` read against a LOCKED login keychain raises the macOS
# unlock dialog and blocks until someone answers it: 8.5 s and a password
# prompt at session start. Two layers stop that: the lock state is checked
# first (SecKeychainGetStatus, a status query that does not prompt) and a
# locked keychain is skipped; and the read itself is killed at a time limit,
# which was measured to dismiss its dialog.

# G37. Locked -> `security` is never run, and the gate falls back to the file.
#      The authenticated file proves the fallback, the marker proves the skip.
rm -f "$TMP/stub-called"
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  HOLACRACY_GROUNDING_KEYCHAIN_LOCKED=1 STUB_CALLED="$TMP/stub-called" \
  STUB_KEYCHAIN_ITEM="$EMPTY_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$AUTHED_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
[ -e "$TMP/stub-called" ] && fail "a locked keychain must not be read: the read raises the unlock dialog (#319)"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "a locked keychain must fall back to the file store"

# G37b. G37's control: unlocked, the same world DOES run `security`. Without
#       it, a hook that never read the Keychain at all would pass G37.
rm -f "$TMP/stub-called"
(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  HOLACRACY_GROUNDING_KEYCHAIN_LOCKED=0 STUB_CALLED="$TMP/stub-called" \
  STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK" >/dev/null)
[ -e "$TMP/stub-called" ] || fail "an unlocked keychain must be read"

# G38. A read that hangs (the dialog case the lock probe cannot see coming) is
#      killed at the time limit; the hook falls back to the file and finishes.
#      The stub would sleep 20 s; the limit is 1 s; 10 s is the ceiling.
start=$(date +%s)
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  HOLACRACY_GROUNDING_KEYCHAIN_TIMEOUT=1 STUB_SLEEP=20 \
  STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
elapsed=$(( $(date +%s) - start ))
[ "$elapsed" -lt 10 ] || fail "a hanging Keychain read must be cut off (took ${elapsed}s)"
assert_conditional "$out" "Keychain read timed out, stale file"

# G38b. The same hang on a Python without posix_spawn setsid (#525).
start=$(date +%s)
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" PYTHONPATH="$NOSETSID" HOLACRACY_GROUNDING_KEYCHAIN=on \
  HOLACRACY_GROUNDING_KEYCHAIN_TIMEOUT=1 STUB_SLEEP=20 \
  STUB_KEYCHAIN_ITEM="$AUTHED_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$EMPTY_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
elapsed=$(( $(date +%s) - start ))
[ "$elapsed" -lt 10 ] || fail "G38b: a hanging read must be cut off without setsid (took ${elapsed}s)"
assert_conditional "$out" "G38b: timed out without setsid, stale file"

# --- claude.ai connectors (issue #332) --------------------------------------
# A claude.ai connector's OAuth lives on claude.ai's side, so it never appears
# in the local store. Cowork delivers GlassFrog only that way and runs with no
# login Keychain. Measured 2026-10-08: the Keychain held only the local
# glassfrog entries; both claude.ai GlassFrog connectors were absent from it
# while answering tool calls in the same session.

# G39. The Cowork shape: the Keychain is consulted and holds no item, and no
#      credentials file exists. The pre-#332 hook withheld the directive here in
#      every Cowork session. It must now hand the decision to the session, which
#      can see its own tools, and say why it could not decide itself.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  PATH="$STUB_BIN:$PATH" HOLACRACY_GROUNDING_KEYCHAIN=on \
  STUB_KEYCHAIN_ITEM="$MISSING_CRED" \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "claude.ai connector only (Cowork)"
echo "$out" | grep -q "claude.ai connector" \
  || fail "the conditional directive must say why the hook could not see the connector (#332)"

# G40. The conditional form is not a firing in the readout's terms. The readout
#      counts the unconditional directive by its first line (G16); if the
#      conditional form carried that line, a session with no GlassFrog tool
#      would be counted as a delivered directive, and the PDCA-1 window would
#      silently change meaning (ADR-0008 A3).
# Derived from the hook source the same way the readout and G16 derive it,
# not hard-coded, so a reworded marker cannot leave this check stale.
readout_marker="$(awk "/<<'DIRECTIVE'/{found=1; next} found{print; exit}" "$HOOK")"
[ -n "$readout_marker" ] || fail "could not derive the readout marker from the hook"
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
case "$out" in
  *"$readout_marker"*) fail "the conditional directive must not carry the readout's firing marker" ;;
esac

# --- Unattended branch and the unbound state (issues #284, #334) ------------
# A session that cannot finish grounding -- nobody present to answer, or a
# glassfrog_get_me tool that is listed but whose call fails (an expired
# claude.ai connector token, a server error) -- needs an instruction it can
# carry out. Both directive forms must say what a failed call means (one line,
# no retry, no question, carry on), and point at the unattended branch of the
# shared reference, so "grounding unavailable" reads differently in a
# transcript from "grounding skipped".
assert_unattended_branch() {  # $1 = captured output, $2 = context
  echo "$1" | grep -q "If the \`glassfrog_get_me\` call fails" \
    || fail "$2: must say what a failed glassfrog_get_me call means (#334)"
  echo "$1" | grep -q "no retry" \
    || fail "$2: a failed call must not start a retry loop (#334)"
  echo "$1" | grep -q "no question" \
    || fail "$2: a failed call must not become a question (#334, ADR-0008 invariant 4)"
  echo "$1" | grep -q "Operating \*\*unbound\*\*" \
    || fail "$2: must name the stated unbound line (#284)"
  echo "$1" | grep -q "Unattended Sessions and the Unbound State" \
    || fail "$2: must point at the unattended branch of the shared reference (#284)"
  # The whole sentence is pinned too: the fragment checks above still pass
  # when its condition ("a step would need an answer nobody ... can give") or
  # its "carry on with the work" outcome is deleted.
  echo "$1" | grep -qF -- "$UNATTENDED_SENTENCE" \
    || fail "$2: must carry the whole unattended sentence: $UNATTENDED_SENTENCE"
  echo "$1" | grep -q "?" \
    && fail "$2: SessionStart output must never pose a question"
}
# shellcheck disable=SC2016  # the backticks are literal Markdown, not expansions
UNATTENDED_SENTENCE='If the `glassfrog_get_me` call fails, or a step would need an answer nobody in this session can give: one line, no retry, no question. Write `Operating **unbound**:` and name the gap, then carry on with the work, per '


# G41. The unconditional directive carries the unattended branch.
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$AUTHED_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
echo "$out" | grep -q "role-grounding directive\*\*" \
  || fail "G41 precondition: expected the unconditional directive, got: $out"
assert_unattended_branch "$out" "unconditional directive"

# G42. The conditional directive carries the same branch, and is still a
#      well-formed conditional form (no question, no firing marker).
out="$(cd "$TMP" && env -u HOLACRACY_GROUNDING_DIRECTIVE \
  HOLACRACY_GROUNDING_CREDENTIALS_FILE="$MISSING_CRED" \
  HOLACRACY_ROUTINE_LEDGER="$MISSING" bash "$HOOK")"
assert_conditional "$out" "conditional directive with the unattended branch"
assert_unattended_branch "$out" "conditional directive"
# The no-tool branch stays silent on purpose (ADR-0008 A8): no call, no
# question and no unbound line. The hook's own conditional record is the
# transcript evidence. The payload is one JSON line, so the bullet is cut at
# its closing escaped newline.
no_tool="$(echo "$out" | grep -o 'If no such tool is available[^\\]*')"
[ -n "$no_tool" ] || fail "G42: the conditional directive lost its no-tool branch"
echo "$no_tool" | grep -q "unbound" \
  && fail "G42: the no-tool branch must stay silent; it must not ask for an unbound line (ADR-0008 A8)"

# G43. The section both directives point at exists, defines `unbound`, and every
#      step that used to end in a question has an unattended branch: Step 1
#      (failed glassfrog_get_me), Step 3 (several matching circles) and the
#      GlassFrog-unavailable section. The interactive asks stay beside them.
REF="$(cd "$(dirname "$HOOK")/.." && pwd)/skills/shared/actor-and-role-resolution.md"
[ -f "$REF" ] || fail "shared reference not found at $REF"
grep -q "^## Unattended Sessions and the Unbound State" "$REF" \
  || fail "the shared reference must define the unattended branch and the unbound state"
grep -q "Operating \*\*unbound\*\*:" "$REF" \
  || fail "the shared reference must give the one-line unbound statement"
# The interactive ask is matched by its question text, not by the word "ask":
# "ascertain-vs-ask" and the Unattended line itself both contain that word, so
# a word match would still pass with the question deleted.
section_body() {  # $1 = section heading; prints the section up to the next heading
  awk -v h="$1" '$0==h{f=1; next} f && /^##/{exit} f' "$REF"
}
assert_section_branches() {  # $1 = section heading, $2 = its interactive question
  body="$(section_body "$1")"
  [ -n "$body" ] || fail "section '$1' not found in the shared reference"
  echo "$body" | grep -q "Unattended:" \
    || fail "section '$1' needs an unattended branch"
  echo "$body" | grep -qF -- "$2" \
    || fail "section '$1' must keep its interactive ask: $2"
}
assert_section_branches "### Step 1 -- Confirm actor identity" \
  "Which actor should I treat as the basis for this session?"
assert_section_branches "### Step 3 -- Resolve to a single role + circle" \
  "Which one is this about?"
assert_section_branches "## When GlassFrog Data Is Unavailable" \
  "Whose role should I treat as primary?"
# Step 1 has a second interactive ask, for a session with no GlassFrog at all.
assert_section_branches "### Step 1 -- Confirm actor identity" \
  "Whose role-context should I treat as primary?"
# The unattended prose is pinned by its text too. Each line below was a
# surviving mutant: deleting or weakening it left the checks above green (#284).
assert_ref_text() {  # $1 = section heading, $2 = text it must contain, $3 = why
  section_body "$1" | grep -qF -- "$2" || fail "section '$1' must say: $2 ($3)"
}
assert_ref_text "### Step 1 -- Confirm actor identity" \
  "gets one line and nothing more: no retry loop and no question." \
  "a failed get_me on the unattended path must not retry or ask"
assert_ref_text "### Step 3 -- Resolve to a single role + circle" \
  'Operating **unbound**: <Role> is filled in <Circle A> and <Circle B>, and nothing in this session picks one.' \
  "several matching circles end in an unbound line"
assert_ref_text "### Step 3 -- Resolve to a single role + circle" \
  "Do not pick a circle silently; a guessed circle is a wrong attribution that looks clean." \
  "an unattended session must not guess a circle"
assert_ref_text "### Step 3 -- Resolve to a single role + circle" \
  "every row above that asks the user becomes one line and no question." \
  "the Step 3 unattended rule covers every asking row"
assert_ref_text "### Step 3 -- Resolve to a single role + circle" \
  'Operating **unbound**: <actor> does not fill <Role> in any circle.' \
  "an actor who fills the role nowhere ends in an unbound line"
# Step 3a ends in a choice between two paths (#284): it needs the same branch.
assert_section_branches "### Step 3a -- When the named role does not exist" \
  "Let the user choose; do not pick silently."
assert_ref_text "### Step 3a -- When the named role does not exist" \
  'Operating **unbound**: <Role> does not exist in GlassFrog.' \
  "a missing role in an unattended session ends in an unbound line"
assert_ref_text "### Step 3a -- When the named role does not exist" \
  "Do not take either path, and do not proceed under a substitute role." \
  "an unattended session must not pick a path or a substitute role"
assert_ref_text "## When GlassFrog Data Is Unavailable" \
  'Operating **unbound**: GlassFrog is not available in this session, so no role is resolved.' \
  "an unattended session without GlassFrog ends in an unbound line"
assert_ref_text "## When GlassFrog Data Is Unavailable" \
  "The session-start conditional directive does not send a session here when no \`glassfrog_get_me\` tool is listed. That session makes no GlassFrog call and writes no unbound line." \
  "the no-tool branch stays silent (ADR-0008 A8)"
assert_ref_text "## Unattended Sessions and the Unbound State" \
  "every ask becomes one line that names the gap, and the session proceeds **unbound**. No retry loop, and no question." \
  "the unattended rule itself"
assert_ref_text "## Unattended Sessions and the Unbound State" \
  "**What unbound permits.** Work that needs no role's authority: reading, analysis, code, drafts, and read-only GlassFrog calls." \
  "the definition of unbound says what it permits"
# shellcheck disable=SC2016  # the backticks are literal Markdown, not expansions
for forbidden in \
  'Claiming a role. Do not write `Operating as ...`' \
  'GlassFrog writes that act from a role:' \
  'Picking a role or circle by guess'; do
  assert_ref_text "## Unattended Sessions and the Unbound State" "$forbidden" \
    "the definition of unbound says what it forbids"
done

# Whole-line pins. Each unattended paragraph, and every line of the unbound
# section, is pinned whole: deleting any clause of one (an outcome such as
# "Then carry on.", or a guard such as "File no project ...") must fail the
# suite, as it does for the directive sentence in G41/G42. Editing this prose
# means editing the line here too, on purpose.
while IFS='|' read -r heading line; do
  [ -n "$heading" ] || continue
  section_body "$heading" | grep -qxF -- "$line" \
    || fail "section '$heading' must keep this line whole: $line"
done <<'PINS'
### Step 1 -- Confirm actor identity|**Unattended:** if the session is unattended, or the session-start role-grounding directive sent you here, a failed or empty `glassfrog_get_me` gets one line and nothing more: no retry loop and no question. Write `Operating **unbound**: glassfrog_get_me failed (<the error, in a few words>), so no role is resolved.` and carry on with the work. The session stays unbound: a roster call that works later is not a confirmed actor, so do not bind from it. It may still scope read-only calls, such as reading the tensions on those roles. A role skill or routine that runs with no GlassFrog connector writes the line in "When GlassFrog Data Is Unavailable" instead. The session-start directive writes no line when no `glassfrog_get_me` tool is listed (ADR-0008 A8). See [Unattended Sessions and the Unbound State](#unattended-sessions-and-the-unbound-state).
### Step 3 -- Resolve to a single role + circle|**Unattended:** every row above that asks the user becomes one line and no question. Several matching circles: `Operating **unbound**: <Role> is filled in <Circle A> and <Circle B>, and nothing in this session picks one.` The actor fills the target role nowhere: `Operating **unbound**: <actor> does not fill <Role> in any circle.` Then carry on. Do not pick a circle silently; a guessed circle is a wrong attribution that looks clean. See [Unattended Sessions and the Unbound State](#unattended-sessions-and-the-unbound-state).
### Step 3a -- When the named role does not exist|**Unattended:** items 1 and 2 still run, because they are read-only searches. Item 4 has nobody to choose, so it becomes one line and no question: `Operating **unbound**: <Role> does not exist in GlassFrog.` Add the in-flight item and its holder when item 2 found one. Do not take either path, and do not proceed under a substitute role. File no project, action or tension for the work; draft it instead, and name the missing role in the draft. See [Unattended Sessions and the Unbound State](#unattended-sessions-and-the-unbound-state).
## When GlassFrog Data Is Unavailable|**Unattended:** skip step 2. Nobody can declare the context, so write `Operating **unbound**: GlassFrog is not available in this session, so no role is resolved.` and carry on. Step 3 still holds: an unbound session assumes no actor and no role.
## Unattended Sessions and the Unbound State|Every "ask the user" step above assumes someone can answer. Some sessions have nobody: a scheduled routine, a headless or pipeline run, a session started by a trigger, an agent working alone. A question there is never answered, so the session either stalls on it or drops grounding without a word, and a reader of the transcript cannot tell that from forgetting.
## Unattended Sessions and the Unbound State|**When a session is unattended.** Treat the session as unattended when no person can answer in it, or when you cannot tell. An unasked question costs less than an unanswered one. The session-start role-grounding directive fires before anyone has spoken, so a `glassfrog_get_me` failure on that path takes the unattended branch even when a person later turns up. A role skill a person invokes during the session follows the interactive asks above. A session that has no `glassfrog_get_me` tool and runs no role skill never starts this procedure, so it writes no unbound line.
## Unattended Sessions and the Unbound State|**The rule.** On an unattended path, every ask becomes one line that names the gap, and the session proceeds **unbound**. No retry loop, and no question.
## Unattended Sessions and the Unbound State|**The line.** It always starts the same way, so it parallels `Operating as **Role of Circle**` and can be found in a transcript:
## Unattended Sessions and the Unbound State|> Operating **unbound**: <the gap, in one clause>.
## Unattended Sessions and the Unbound State|Write it once, in the opening lines, where the role announcement would have gone.
## Unattended Sessions and the Unbound State|**What unbound permits.** Work that needs no role's authority: reading, analysis, code, drafts, and read-only GlassFrog calls.
## Unattended Sessions and the Unbound State|**What unbound forbids.**
## Unattended Sessions and the Unbound State|- Claiming a role. Do not write `Operating as ...`, and do not attribute output to a role. The one exception is a routine's declared role, which may author drafts (see [A routine's declared role](#a-routines-declared-role)).
## Unattended Sessions and the Unbound State|- GlassFrog writes that act from a role: tensions, projects, actions, proposals, notes, tags, checklist items, metrics, goal updates. Draft them as text instead, and say which role they would need.
## Unattended Sessions and the Unbound State|- Picking a role or circle by guess, so the record shows a binding that never happened.
## Unattended Sessions and the Unbound State|**Leaving unbound.** A session leaves the state when a person names the role, or when `glassfrog_get_me` later succeeds (for example, after a reconnected connector). Announce the new context in the usual way (Step 4). Do not file anything retroactively under a role chosen after the fact without saying so.
### A routine's declared role|A pre-declared default role, which would let an unattended session bind without a GlassFrog call, is a separate mechanism and is not part of this procedure.
### Step 3 -- Resolve to a single role + circle|| No target role: the session-start directive sent you here, or the request names no role | Resolve from the roster and from what the session names. The actor fills exactly one role: announce it. The prompt names a role or circle the actor fills: use it. Otherwise do not ask: write `Operating **unbound**: <actor> fills <N> roles, and nothing in this session picks one.` A person can name the role later (see [Leaving unbound](#unattended-sessions-and-the-unbound-state)). This row never asks, in an attended session too, because the directive must not ask a question (ADR-0008 invariant 4). |
### A routine's declared role|A scheduled routine declares its acting role in its prompt (see [Scheduled Routines](#scheduled-routines-context-encoding-at-creation-time)). When `glassfrog_get_me` succeeds, the routine operates as that role in the usual way. When it fails, nothing confirms the declaration. The session stays unbound, but it keeps the declared role as the author of its drafts:
### A routine's declared role|> Operating **unbound**: glassfrog_get_me failed (<the error>); drafts are attributed to <declared Role of Circle>, unverified.
### A routine's declared role|It drafts as that role and writes nothing to GlassFrog, even where a policy would let the role write unattended. A write needs a verified binding.
PINS

echo "PASS: all session-start hook tests"
