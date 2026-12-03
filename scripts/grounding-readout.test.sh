#!/usr/bin/env bash
# Regression tests for scripts/grounding-readout.sh.
#
# Run: bash scripts/grounding-readout.test.sh
# No framework -- plain asserts. Exits non-zero on first failure.
#
# Builds a synthetic transcript directory and checks the signal counts, the
# rate math, the --since window filter, and the --json shape. Sections 6+ pin
# the issue #123 repairs: each of the three defects gets a fixture that must
# NOT score, plus one genuine announcement that must.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/grounding-readout.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; exit 1; }

PROJ="$TMP/projects"
mkdir -p "$PROJ"

# A stand-in for hooks-handlers/session-start.sh. The readout derives its
# directive marker from this file at run time rather than hard-coding a copy,
# so the tests supply their own source via --hook. The heredoc name and the
# leading header line are what the derivation depends on.
HOOK="$TMP/session-start.sh"
cat > "$HOOK" <<'HOOK_SRC'
#!/usr/bin/env bash
grounding=$(cat <<'DIRECTIVE'
**Test plugin: role-grounding directive**

Resolve and announce the active role/circle, e.g. "Operating as **Role of Circle**".

This grounding has NOT yet been performed -- this directive only requests it.
DIRECTIVE
)
HOOK_SRC

run() { CLAUDE_PROJECTS_DIR="$PROJ" bash "$SCRIPT" --hook "$HOOK" "$@"; }

# Session A: genuine announcement + a chapter mark (no remit language).
cat > "$PROJ/a.jsonl" <<'JSONL'
{"type":"assistant","text":"Operating as **Secretary of Operations Circle**. Pulling the checklist now."}
{"type":"tool_use","name":"mcp__ccd_session__mark_chapter"}
JSONL

# Session B: names a remit boundary; its "operating as" is unbolded prose, so
# it is not an announcement.
cat > "$PROJ/b.jsonl" <<'JSONL'
{"type":"assistant","text":"operating as Lead Link of Product. This crosses into the Secretary's remit, so naming the boundary."}
JSONL

# Session C: no grounding signals at all.
cat > "$PROJ/c.jsonl" <<'JSONL'
{"type":"assistant","text":"Sure, here is the code you asked for."}
JSONL

# 1. Default scan: 3 sessions, 1 genuine announce, 1 remit, 1 chapter.
out="$(run)"
echo "$out" | grep -Eq 'scanned: 3 session' || fail "expected 3 sessions scanned; got: $out"
echo "$out" | grep -Eq 'resolve\+announce +1 +33%' || fail "expected resolve+announce 1 / 33%; got: $out"
echo "$out" | grep -Eq 'remit-crossing flag +1 +33%' || fail "expected remit 1 / 33%; got: $out"
echo "$out" | grep -Eq 'chapter-mark +1 +33%' || fail "expected chapter-mark 1 / 33%; got: $out"

# 2. --json shape carries counts and both denominators.
js="$(run --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==3, d
assert d["resolve_announce"]["count"]==1, d
assert d["remit_crossing"]["count"]==1, d
assert d["chapter_mark"]["count"]==1, d
assert abs(d["resolve_announce"]["rate_of_sessions"]-0.3333)<0.01, d
assert d["directive_fired"]["count"]==0, d
assert d["resolve_announce"]["rate_of_directive_fired"] is None, d
assert d["directive_marker"].startswith("**Test plugin"), d
# Signals here occur in sessions the directive never reached, so the
# treated-population counts must be 0 -- not the global counts carried over.
for k in ("resolve_announce","remit_crossing","chapter_mark"):
    assert d[k]["count_when_directive_fired"]==0, (k, d[k])
' || fail "--json shape/counts wrong: $js"

# 2b. No rate may exceed 100%. "of directive-fired" is compliance among the
#     treated, so dividing a global count by the smaller fired count -- which
#     yielded chapter-mark 1550% on the real corpus -- is a bug, not a rate.
mixed="$TMP/mixed"; mkdir -p "$mixed"
cp "$PROJ/a.jsonl" "$mixed/untreated.jsonl"        # chapter mark, no directive
cat > "$mixed/treated.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\"}"}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Nothing to report."}]}}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$mixed" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["directive_fired"]["count"]==1, d
assert d["chapter_mark"]["count"]==1, d
assert d["chapter_mark"]["count_when_directive_fired"]==0, d
for k in ("resolve_announce","remit_crossing","chapter_mark"):
    r=d[k]["rate_of_directive_fired"]
    assert r is None or 0.0 <= r <= 1.0, (k, r, d[k])
' || fail "rate_of_directive_fired must stay within 0..1: $js"

# 3. --project narrows to a subdir slug.
mkdir -p "$PROJ/only"
cp "$PROJ/c.jsonl" "$PROJ/only/x.jsonl"
out="$(run --project only)"
echo "$out" | grep -Eq 'scanned: 1 session' || fail "expected 1 session under --project only; got: $out"
echo "$out" | grep -Eq 'resolve\+announce +0 +0%' || fail "expected 0 announce under --project only; got: $out"

# 4. --since filters by mtime. Backdate a.jsonl to last year; a later --since
#    should exclude it.
touch -t "202601010000" "$PROJ/a.jsonl"
out="$(run --since 2026-06-01)"
echo "$out" | grep -Eq 'resolve\+announce +0 ' || fail "expected --since to exclude backdated announce; got: $out"
touch "$PROJ/a.jsonl"

# 5. Empty scan dir -> 0 sessions, rates n/a, exit 0.
empty="$TMP/empty"; mkdir -p "$empty"
out="$(CLAUDE_PROJECTS_DIR="$empty" bash "$SCRIPT" --hook "$HOOK")"; rc=$?
[ "$rc" -eq 0 ] || fail "empty scan should exit 0"
echo "$out" | grep -Eq 'scanned: 0 session' || fail "empty scan should report 0 sessions; got: $out"
echo "$out" | grep -Eq 'resolve\+announce +0 +n/a' || fail "empty scan rate should be n/a; got: $out"

# ---------------------------------------------------------------------------
# Issue #123 repairs. Fresh corpus: one fixture per defect, plus one genuine
# announcement. Only the genuine one may score resolve+announce.
# ---------------------------------------------------------------------------

D="$TMP/defects"
mkdir -p "$D"
runD() { CLAUDE_PROJECTS_DIR="$D" bash "$SCRIPT" --hook "$HOOK" "$@"; }

# 6a. Defect 1 -- the plugin's own documentation being READ. The doc text
#     arrives as a tool result, not as assistant-emitted text, and carries a
#     perfectly real-looking role and circle.
cat > "$D/doc-quote.jsonl" <<'JSONL'
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"| Actor fills the target role in exactly one circle | Announce: \"Operating as **Secretary of Operations Circle**.\" |\n- \"Operating as **Lead Link of Product Circle (Advisor)**\""}]}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Read the resolution doc; the announcement convention is documented there."}]}}
JSONL

# 6b. Defect 1 -- plain English that is not a Holacratic announcement at all.
#     The real 2026-07-20 false positive, from productboard-mcp-server.
cat > "$D/plain-english.jsonl" <<'JSONL'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"You are a specialist document reviewer operating as the COHERENCE persona for this pass."}]}}
JSONL

# 6c. Defect 1 -- template placeholders echoed by the assistant. Both of the
#     window's assistant-emitted bold announcements were exactly this.
cat > "$D/placeholder.jsonl" <<'JSONL'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"The directive tells the session to say Operating as **Role of Circle**, or Operating as **Lead Link of X**, or Operating as **<role> of <circle>**, or Operating as **Secretary of [Circle Name]**."}]}}
JSONL

# 6d. Defect 1 -- the directive fired and the assistant quoted it back, but
#     never announced a real role. This is the treatment, not compliance.
cat > "$D/directive-echo.jsonl" <<'JSONL'
{"type":"attachment","hookName":"SessionStart","stdout":"{\"hookSpecificOutput\":{\"additionalContext\":\"**Test plugin: role-grounding directive**\\n\\nResolve and announce the active role/circle, e.g. \\\"Operating as **Role of Circle**\\\".\"}}"}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"I see the **Test plugin: role-grounding directive** asking me to announce Operating as **Role of Circle**. GlassFrog is not connected, so I cannot resolve a role."}]}}
JSONL

# 6e. Defect 2 -- a subagent transcript. Announces genuinely, but is not a
#     session and must not enter the denominator or any numerator.
mkdir -p "$D/subagents"
cat > "$D/subagents/sub.jsonl" <<'JSONL'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Operating as **Facilitator of Engineering Circle**. Starting the sweep."}]}}
JSONL

# 6f. The one genuine announcement: directive fired, and the assistant then
#     announced a real role and circle in its own voice.
cat > "$D/genuine.jsonl" <<'JSONL'
{"type":"attachment","hookName":"SessionStart","stdout":"{\"hookSpecificOutput\":{\"additionalContext\":\"**Test plugin: role-grounding directive**\\n\\nResolve and announce the active role/circle.\"}}"}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Operating as **Rep Link of Engineering Circle to General Company Circle**. Checking the agenda."}]}}
JSONL

js="$(runD --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
# 5 top-level transcripts; the subagent file is not one of them.
assert d["sessions"]==5, d
assert d["excluded"]["subagent_files"]==1, d
# Two sessions saw the directive: the echo and the genuine one.
assert d["directive_fired"]["count"]==2, d
# Exactly one genuine announcement, and the denominator that matters is
# directive-fired, not all sessions.
assert d["resolve_announce"]["count"]==1, d
assert abs(d["resolve_announce"]["rate_of_directive_fired"]-0.5)<0.001, d
assert abs(d["resolve_announce"]["rate_of_sessions"]-0.2)<0.001, d
' || fail "issue #123 fixtures scored wrong: $js"

# 6h. The directive-echo guard, isolated. The placeholder rule catches today's
#     directive because its example is literally "Role of Circle". If #122
#     rewords the example to a realistic role, only this guard stops an
#     assistant quoting the directive back from scoring. Same corpus, a hook
#     whose example looks real.
HOOK2="$TMP/session-start-realistic.sh"
cat > "$HOOK2" <<'HOOK_SRC2'
grounding=$(cat <<'DIRECTIVE'
**Test plugin: role-grounding directive (realistic example)**

Announce it in your opening lines, e.g. "Operating as **Secretary of Operations Circle**".
DIRECTIVE
)
HOOK_SRC2
E="$TMP/echo-realistic"; mkdir -p "$E"
# The hook record is deliberately present: this fixture is "the directive
# genuinely fired AND the assistant quoted it back", which is the case the echo
# guard exists for. Before #149 this file had no hook record and still scored
# directive_fired==1, because firing was a bare text match -- the assertion
# encoded the defect it was meant to guard against.
cat > "$E/t.jsonl" <<'JSONL'
{"type":"attachment","hookName":"SessionStart","stdout":"{\"hookSpecificOutput\":{\"additionalContext\":\"**Test plugin: role-grounding directive (realistic example)**\\n\\nAnnounce it in your opening lines.\"}}"}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"The **Test plugin: role-grounding directive (realistic example)** says to announce it in my opening lines, e.g. \"Operating as **Secretary of Operations Circle**\" -- but GlassFrog is not connected, so I cannot resolve a role."}]}}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$E" bash "$SCRIPT" --hook "$HOOK2" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["directive_fired"]["count"]==1, d
assert d["resolve_announce"]["count"]==0, d
' || fail "an assistant quoting the directive back must not score: $js"

# 6g. Name the offender if the count is wrong: scan each fixture alone and
#     assert per-file, so a regression says which defect came back.
for f in doc-quote plain-english placeholder directive-echo; do
  one="$TMP/one-$f"; mkdir -p "$one"
  cp "$D/$f.jsonl" "$one/t.jsonl"
  j="$(CLAUDE_PROJECTS_DIR="$one" bash "$SCRIPT" --hook "$HOOK" --json)"
  echo "$j" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["resolve_announce"]["count"]==0, d
' || fail "$f.jsonl scored an announcement it must not: $j"
done

# 7. Self-exclusion. A project dir named after this repo (and its worktrees)
#    is skipped by default, and counted with --include-self.
SELF_SLUG="$(cd "$HERE/.." && git rev-parse --path-format=absolute --git-common-dir 2>/dev/null | xargs dirname | sed 's/[^A-Za-z0-9]/-/g')"
[ -n "$SELF_SLUG" ] || fail "could not derive this repo's project slug"
S="$TMP/selftest"
mkdir -p "$S/$SELF_SLUG" "$S/${SELF_SLUG}--claude-worktrees-somewhere" "$S/other-project"
cp "$D/genuine.jsonl" "$S/$SELF_SLUG/t.jsonl"
cp "$D/genuine.jsonl" "$S/${SELF_SLUG}--claude-worktrees-somewhere/t.jsonl"
cp "$D/genuine.jsonl" "$S/other-project/t.jsonl"

js="$(CLAUDE_PROJECTS_DIR="$S" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==1, d
assert d["excluded"]["self_sessions"]==2, d
' || fail "self-exclusion should drop this repo and its worktrees: $js"

js="$(CLAUDE_PROJECTS_DIR="$S" bash "$SCRIPT" --hook "$HOOK" --include-self --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==3, d
assert d["excluded"]["self_sessions"]==0, d
' || fail "--include-self should count this repo's sessions: $js"

# 7b. In-repo sessions are REPORTED, not silently dropped (issue #149). Held
#     out of every headline figure, but present on their own line -- otherwise a
#     window in which every treated session happened to be in this repo reads as
#     a flat zero, which is exactly what happened after the 2026-08-03 delivery
#     fix: the readout said 0 announcements where the transcripts showed 2.
js="$(CLAUDE_PROJECTS_DIR="$S" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==1, d                      # headline stays cross-repo only
assert d["resolve_announce"]["count"]==1, d
assert d["in_repo"]["sessions"]==2, d           # and the held-out cohort is visible
assert d["in_repo"]["resolve_announce"]==2, d
' || fail "in-repo sessions must be reported on their own line, not dropped: $js"

# 7c. Reading the hook source is not receiving its output (issue #149).
#     `directive-fired` used to be a bare text match on any line, so a session
#     that merely READ hooks-handlers/session-start.sh, or quoted the directive
#     in a prompt, scored as having been treated -- the identical mistake that
#     produced the false 2.2% in #122. #123 repaired that for the announce
#     signal but left it in place for this one, and slug self-exclusion hid it,
#     because the sessions most likely to read the hook source are this repo's.
#     Surfacing the in-repo cohort made it visible: 9 reported vs 4 real.
R="$TMP/read-not-fired"; mkdir -p "$R"
cat > "$R/t.jsonl" <<'JSONL'
{"type":"user","message":{"role":"user","content":"here is the hook source: **Test plugin: role-grounding directive**"}}
{"type":"attachment","attachment":{"type":"file_read","path":"hooks-handlers/session-start.sh"},"content":"**Test plugin: role-grounding directive**"}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"I can see the **Test plugin: role-grounding directive** header in that file."}]}}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$R" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==1, d
assert d["directive_fired"]["count"]==0, d
' || fail "reading or quoting the hook source must not count as directive-fired: $js"

# 7d. --since-start buckets by when the session STARTED, not by file mtime
#     (issue #151). Both fixtures below have a current mtime, so --since would
#     keep both; only the start timestamp separates them. This is the axis that
#     matters for "did the directive fire after <fix>?" -- a session that began
#     before the cutoff and was merely appended to afterwards must not land in
#     the window. Five did in the 2026-08-03 window.
W="$TMP/window"; mkdir -p "$W"
cat > "$W/old.jsonl" <<'JSONL'
{"type":"attachment","hookName":"SessionStart","timestamp":"2026-01-01T00:00:00Z","stdout":"{\"hookSpecificOutput\":{\"additionalContext\":\"**Test plugin: role-grounding directive**\"}}"}
JSONL
cat > "$W/new.jsonl" <<'JSONL'
{"type":"attachment","hookName":"SessionStart","timestamp":"2026-06-01T00:00:00Z","stdout":"{\"hookSpecificOutput\":{\"additionalContext\":\"**Test plugin: role-grounding directive**\"}}"}
JSONL

js="$(CLAUDE_PROJECTS_DIR="$W" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==2, d
assert d["directive_fired"]["count"]==2, d
' || fail "both window fixtures should count with no --since-start: $js"

js="$(CLAUDE_PROJECTS_DIR="$W" bash "$SCRIPT" --hook "$HOOK" --since-start 2026-03-01 --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==1, d
assert d["directive_fired"]["count"]==1, d
' || fail "--since-start must exclude the session that STARTED before the cutoff: $js"

# 7e. A transcript with no readable start timestamp is dropped under
#     --since-start rather than guessed into the window. An unknown start must
#     never be counted as "after the fix" -- that is how a delivery claim gets
#     inflated by exactly the sessions it cannot account for.
cp "$D/genuine.jsonl" "$W/nostamp.jsonl"
js="$(CLAUDE_PROJECTS_DIR="$W" bash "$SCRIPT" --hook "$HOOK" --since-start 2026-03-01 --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==1, d
' || fail "a transcript with no readable start time must not enter the window: $js"

# 8. Fail loudly when the marker cannot be derived, rather than reporting a
#    zero it cannot justify. This is the guard against #122 rewording or
#    restructuring the directive without this instrument noticing.
missing="$TMP/nope.sh"
out="$(runD --hook "$missing" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] || fail "missing hook source should exit 2, got $rc: $out"
echo "$out" | grep -q 'directive source not found' || fail "expected a clear missing-source message; got: $out"

noheredoc="$TMP/noheredoc.sh"
printf '#!/usr/bin/env bash\necho hello\n' > "$noheredoc"
out="$(runD --hook "$noheredoc" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] || fail "hook without a DIRECTIVE heredoc should exit 2, got $rc: $out"
# shellcheck disable=SC2016  # matching a literal backtick-quoted message
echo "$out" | grep -q 'no quoted `DIRECTIVE` heredoc' || fail "expected a clear heredoc message; got: $out"

shortmarker="$TMP/short.sh"
cat > "$shortmarker" <<'SHORT'
x=$(cat <<'DIRECTIVE'
Hi.
DIRECTIVE
)
SHORT
out="$(runD --hook "$shortmarker" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] || fail "too-short marker should exit 2, got $rc: $out"
echo "$out" | grep -q 'too short to be distinctive' || fail "expected a clear short-marker message; got: $out"

# 9. The real hook still yields a usable marker. This is the live wiring: if
#    #122 reshapes hooks-handlers/session-start.sh, this test fails here
#    instead of the readout silently reporting zero directives.
js="$(CLAUDE_PROJECTS_DIR="$D" bash "$SCRIPT" --json)"; rc=$?
[ "$rc" -eq 0 ] || fail "readout against the real hook should exit 0, got $rc"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
m=d["directive_marker"]
assert len(m)>=20, m
assert "grounding" in m.lower() or "self-org" in m.lower(), m
' || fail "marker derived from the real hook looks wrong: $js"

# 10. plugin_versions_seen -- which version actually RAN, read from the stamp
#     the hook writes into every payload (#122 mechanism 1, given its first
#     consumer here). The whole point is that #122's root cause -- a v0.6.0
#     copy loading while 0.10.2 was recorded as installed -- was invisible in
#     the data. Every sub-case below is a way that could go wrong again.
V="$TMP/versions"; mkdir -p "$V"

# 10a. Directive fired, stamped: the version is attributed to that session.
cat > "$V/stamped.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\\n\\n_Directive emitted by holacracy-claude-plugin v0.12.0._\"}"}
JSONL

# 10b. The hook stayed quiet. This session did NOT receive the directive, but
#      it still tells us which version ran -- that is the entire reason the
#      quiet marker exists. Counting the version only on directive-carrying
#      records would blind the instrument to exactly the sessions where a
#      stale copy has nothing to say, which is the #122 shape.
cat > "$V/quiet.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"_holacracy-claude-plugin v0.11.1: session-start hook ran; nothing to surface._\"}"}
JSONL

# 10c. An assistant QUOTING a version stamp must not score it. Same provenance
#      rule as every other signal here: reading or repeating the text is not
#      running that version. A whole-file grep would report v9.9.9 as loaded.
cat > "$V/quoted.jsonl" <<'JSONL'
{"type":"assistant","text":"The docs show _Directive emitted by holacracy-claude-plugin v9.9.9._ as the stamp format."}
JSONL

# 10d. A hook record with no stamp at all -- what a copy predating the stamp
#      looks like. Must be counted as unknown, never silently omitted.
cat > "$V/unstamped.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\"}"}
JSONL

js="$(CLAUDE_PROJECTS_DIR="$V" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
seen=d["plugin_versions_seen"]
assert d["sessions"]==4, d
assert seen.get("0.12.0")==1, seen          # 10a
assert seen.get("0.11.1")==1, seen          # 10b: quiet marker still reports
assert "9.9.9" not in seen, seen            # 10c: quoting is not running
assert d["sessions_without_plugin_version"]==2, d   # 10c + 10d
# The quiet session must not be miscounted as a firing: the quiet marker
# deliberately omits the directive header line.
assert d["directive_fired"]["count"]==2, d
' || fail "plugin_versions_seen wrong: $js"

# 10e. The same facts appear in the default human output, so an operator
#      reading the table sees a stale deployment without reaching for --json.
out="$(CLAUDE_PROJECTS_DIR="$V" bash "$SCRIPT" --hook "$HOOK")"
echo "$out" | grep -q 'plugin versions seen:' || fail "expected a versions line in the table; got: $out"
echo "$out" | grep -q '0.12.0 (1)' || fail "expected 0.12.0 (1) in the versions line; got: $out"
echo "$out" | grep -q 'no version stamp (2)' || fail "expected the unknown count in the versions line; got: $out"

# 10f. "unknown" is what the hook emits when version.txt is unreadable. It is a
#      real answer and must be reported as such, not folded into the
#      no-stamp bucket where it would be indistinguishable from an old copy.
U="$TMP/unknownver"; mkdir -p "$U"
cat > "$U/u.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"_holacracy-claude-plugin vunknown: session-start hook ran; nothing to surface._\"}"}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$U" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["plugin_versions_seen"].get("unknown")==1, d
assert d["sessions_without_plugin_version"]==0, d
' || fail "an explicit 'unknown' stamp must be reported distinctly: $js"

# 10g. Since the self-org rename (ADR-0020) the hook stamps "self-org plugin
#      vX.Y.Z". Both the new stamp and the old one in older transcripts must
#      be read, or every post-rename session would land in the no-stamp bucket.
R="$TMP/renamedver"; mkdir -p "$R"
cat > "$R/directive.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\\n\\n_Directive emitted by self-org plugin v1.1.1._\"}"}
JSONL
cat > "$R/quiet.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"_self-org plugin v1.1.1: session-start hook ran; nothing to surface._\"}"}
JSONL
cat > "$R/old.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"_holacracy-claude-plugin v0.29.0: session-start hook ran; nothing to surface._\"}"}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$R" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
seen=d["plugin_versions_seen"]
assert seen.get("1.1.1")==2, seen
assert seen.get("0.29.0")==1, seen
assert d["sessions_without_plugin_version"]==0, d
' || fail "the self-org stamp and the old stamp must both be read: $js"

# 10h. plugin_channels_seen -- which COPY ran, read from the channel class the
#      hook writes after the version (#152). Desktop-app sessions load the
#      app's own copy, which lags the install; CLI and cloud load the cache.
#      The version alone cannot tell those apart. Old stamps have no channel
#      and must be counted as such, and an assistant quoting a stamp must not
#      score, the same provenance rule as 10c.
C="$TMP/channels"; mkdir -p "$C"
cat > "$C/cache.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\\n\\n_Directive emitted by self-org plugin v1.16.0 (cache)._\"}"}
JSONL
cat > "$C/desktop.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"_self-org plugin v1.15.0 (desktop-app): session-start hook ran; nothing to surface._\"}"}
JSONL
cat > "$C/old.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"_self-org plugin v1.12.0: session-start hook ran; nothing to surface._\"}"}
JSONL
cat > "$C/quoted.jsonl" <<'JSONL'
{"type":"assistant","text":"The stamp looks like _Directive emitted by self-org plugin v9.9.9 (checkout)._ in a transcript."}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$C" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
ch=d["plugin_channels_seen"]
assert ch=={"cache":1,"desktop-app":1}, ch           # new stamps, per channel
assert d["sessions_without_plugin_channel"]==2, d    # old stamp + quoted
v=d["plugin_versions_seen"]                         # the version still reads
assert v.get("1.16.0")==1 and v.get("1.15.0")==1 and v.get("1.12.0")==1, v
assert "9.9.9" not in v, v
' || fail "plugin_channels_seen wrong: $js"
out="$(CLAUDE_PROJECTS_DIR="$C" bash "$SCRIPT" --hook "$HOOK")"
echo "$out" | grep -q 'plugin channels seen:' || fail "expected a channels line in the table; got: $out"
echo "$out" | grep -q 'desktop-app (1)' || fail "expected desktop-app (1) in the channels line; got: $out"
echo "$out" | grep -q 'no channel stamp (2)' || fail "expected the no-channel count in the channels line; got: $out"

# 10h-2. per_channel -- the same sessions split by channel, so each alarm can
#        judge one copy at a time (#577). A drop in the desktop-app copy must
#        not hide inside a healthy total. Sessions with no channel stamp keep
#        their own bucket, `no-stamp`; they are never folded into a channel.
js="$(CLAUDE_PROJECTS_DIR="$C" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
pc=d["per_channel"]
assert set(pc)=={"cache","desktop-app","no-stamp"}, pc
assert pc["cache"]["sessions"]==1 and pc["cache"]["fired"]==1, pc
assert pc["cache"]["versions"]=={"1.16.0":1}, pc
assert pc["desktop-app"]["sessions"]==1 and pc["desktop-app"]["fired"]==0, pc
assert pc["desktop-app"]["versions"]=={"1.15.0":1}, pc
assert pc["no-stamp"]["sessions"]==2, pc
assert pc["no-stamp"]["versions"]=={"1.12.0":1}, pc
assert pc["no-stamp"]["no_version"]==1, pc
for c in pc.values():
    assert c["conditional"]==0, pc
assert sum(c["sessions"] for c in pc.values())==d["sessions"], pc
assert "per_channel" in d["in_repo"], d["in_repo"]
' || fail "per_channel wrong: $js"

# 10i. The real hook's stamp must parse. 10h checks the reader against
#      hand-written stamps and the hook suite checks the writer against literal
#      text; neither alone fails if the two formats drift apart.
REAL_HOOK="$HERE/../hooks-handlers/session-start.sh"
RH="$TMP/realhook"; RROOT="$RH/home/.claude/plugins/cache/labs/self-org/7.7.7"
mkdir -p "$RROOT" "$RH/projects" && echo "7.7.7" > "$RROOT/version.txt"
for kind in directive quiet; do
  if [ "$kind" = quiet ]; then toggle=off; else toggle=on; fi
  echo '{}' | CLAUDE_PLUGIN_ROOT="$RROOT" HOLACRACY_GROUNDING_DIRECTIVE="$toggle" bash "$REAL_HOOK" \
    | python3 -c 'import json,sys; print(json.dumps({"type":"attachment","stdout":sys.stdin.read()}))' \
    > "$RH/projects/$kind.jsonl"
done
js="$(CLAUDE_PROJECTS_DIR="$RH/projects" bash "$SCRIPT" --hook "$REAL_HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["plugin_channels_seen"]=={"cache":2}, d["plugin_channels_seen"]
assert d["sessions_without_plugin_channel"]==0, d
assert d["plugin_versions_seen"]=={"7.7.7":2}, d["plugin_versions_seen"]
' || fail "the real hook's channel stamp must parse in the readout: $js"

# 11. A transcript whose FIRST record carries no timestamp must still be dated
#     from a later record, not dropped. Claude Code transcripts routinely open
#     with a summary/meta record that has none.
#
#     Measured on 2026-08-04: a 2-hour window holding seven sessions reported
#     ONE, and the six it dropped were exactly the sessions carrying the
#     v0.12.0 stamp that proved a delivery fix had landed. The readout printed
#     `plugin versions seen: no version stamp` while the fix was working --
#     absence of evidence rendered as evidence of absence, which is the #122
#     failure shape occurring in the instrument rather than the hook.
LATE="$TMP/latestamp"; mkdir -p "$LATE"
cat > "$LATE/meta-first.jsonl" <<'JSONL'
{"type":"summary","summary":"Prior session context","leafUuid":"abc-123"}
{"type":"attachment","timestamp":"2026-08-04T21:43:08.405Z","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\\n\\n_Directive emitted by holacracy-claude-plugin v0.12.0._\"}"}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$LATE" bash "$SCRIPT" --hook "$HOOK" --since-start 2026-08-04 --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==1, ("a session dated by a later record must be counted", d)
assert d["plugin_versions_seen"].get("0.12.0")==1, d
' || fail "a leading record without a timestamp must not drop the session: $js"

# 11b. Still dropped when NO record in the opening window carries a timestamp.
#      An undatable session must not be guessed into the window -- that is the
#      defense #123 added and it stays.
cat > "$LATE/never.jsonl" <<'JSONL'
{"type":"summary","summary":"no timestamps anywhere"}
{"type":"assistant","text":"Operating as **Secretary of Operations Circle**."}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$LATE" bash "$SCRIPT" --hook "$HOOK" --since-start 2026-08-04 --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==1, ("an undatable session must stay out of the window", d)
' || fail "an undatable session must not enter the window: $js"

# 11c. A malformed line before the first dated record is skipped, not fatal.
#      One unparseable record must not disqualify a session from counting.
cat > "$LATE/garbled.jsonl" <<'JSONL'
{not valid json
{"type":"attachment","timestamp":"2026-08-04T21:57:42.980Z","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\\n\\n_Directive emitted by holacracy-claude-plugin v0.12.0._\"}"}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$LATE" bash "$SCRIPT" --hook "$HOOK" --since-start 2026-08-04 --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==2, ("a malformed leading line must not drop the session", d)
assert d["plugin_versions_seen"].get("0.12.0")==2, d
' || fail "a malformed leading line must not drop the session: $js"

# 12. Reported exclusions are WINDOWED, like every other figure in the report.
#     They used to be counted while gathering files, before --since-start was
#     applied, so a 2-hour run announced "excluded: 705 subagent file(s), 27
#     self session(s)" for a window containing none of them. That reads as "27
#     in-repo sessions we are not showing you" when the true figure is zero.
W12="$TMP/windowedexcl"; mkdir -p "$W12/subagents"
cat > "$W12/in-window.jsonl" <<'JSONL'
{"type":"assistant","timestamp":"2026-08-04T21:00:00Z","text":"hello"}
JSONL
cat > "$W12/subagents/old-sub.jsonl" <<'JSONL'
{"type":"assistant","timestamp":"2020-01-01T00:00:00Z","text":"old subagent"}
JSONL
cat > "$W12/subagents/new-sub.jsonl" <<'JSONL'
{"type":"assistant","timestamp":"2026-08-04T21:00:00Z","text":"new subagent"}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$W12" bash "$SCRIPT" --hook "$HOOK" --since-start 2026-08-04 --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==1, d
# Two subagent files exist; only one starts inside the window.
assert d["excluded"]["subagent_files"]==1, ("subagent exclusions must be windowed", d)
' || fail "exclusion counts must respect --since-start: $js"

# 12b. With no window, the exclusion counts cover the whole corpus.
js="$(CLAUDE_PROJECTS_DIR="$W12" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["excluded"]["subagent_files"]==2, ("unwindowed runs count the whole corpus", d)
' || fail "unwindowed exclusion counts should cover the corpus: $js"

# 13. The plugin was renamed from `holacracy` to `self-org` (ADR-0020). Sessions
#     that ran the pre-rename hook carry the old headers, which no longer
#     appear in any hook source. The old directive header still counts as a
#     firing, or every pre-rename session would read as one the directive never
#     reached. The old CONDITIONAL header is not a firing: ADR-0008 A7 counts
#     the conditional form as not fired, and the rename had briefly listed it
#     as one (#285). It lands in the conditional bucket instead.
L="$TMP/legacy"; mkdir -p "$L"
cat > "$L/old-directive.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Holacracy plugin: role-grounding directive**\"}"}
JSONL
cat > "$L/old-check.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Holacracy plugin: role-grounding check (conditional directive)**\"}"}
JSONL
cat > "$L/quoted.jsonl" <<'JSONL'
{"type":"assistant","text":"The old hook printed **Holacracy plugin: role-grounding directive** at the top."}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$L" bash "$SCRIPT" --hook "$HOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==3, d
# The legacy directive fires; the legacy conditional does not, and an
# assistant quoting either does not count.
assert d["directive_fired"]["count"]==1, d
assert d["directive_conditional"]["count"]==1, d
' || fail "legacy directive must fire and legacy conditional must not: $js"

# 14. The conditional bucket (#285). Since #283/#332 a session whose hook could
#     not confirm a GlassFrog connector gets the CONDITIONAL form instead of the
#     directive. It is not a firing, but it is not a miss either: the fire-rate
#     check must take it out of its denominator. The marker is DERIVED from the
#     hook's `CONDITIONAL` heredoc, never hard-coded, for the same reason the
#     directive marker is.
C="$TMP/cond"; mkdir -p "$C"
CHOOK="$TMP/session-start-cond.sh"
cat > "$CHOOK" <<'HOOK_SRC'
#!/usr/bin/env bash
conditional=$(cat <<'CONDITIONAL'
**Test plugin: role-grounding check (conditional directive)**

If a glassfrog_get_me tool is available, ground; otherwise proceed.
CONDITIONAL
)
grounding=$(cat <<'DIRECTIVE'
**Test plugin: role-grounding directive**

Resolve and announce the active role/circle.
DIRECTIVE
)
HOOK_SRC
cat > "$C/fired.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\"}"}
JSONL
cat > "$C/cond.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding check (conditional directive)**\"}"}
JSONL
cat > "$C/old-withheld.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"_holacracy-claude-plugin v0.15.0: role-grounding directive withheld -- no authenticated GlassFrog connector detected, so role resolution is unavailable this session._\"}"}
JSONL
cat > "$C/quoted-cond.jsonl" <<'JSONL'
{"type":"assistant","text":"The hook printed **Test plugin: role-grounding check (conditional directive)** first."}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$C" bash "$SCRIPT" --hook "$CHOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==4, d
assert d["directive_fired"]["count"]==1, d
# The derived conditional form and the pre-#332 withheld line both count;
# an assistant quoting the conditional header does not.
assert d["directive_conditional"]["count"]==2, d
assert d["directive_conditional_marker"].startswith("**Test plugin: role-grounding check"), d
assert d["in_repo"]["directive_conditional"]==0, d
' || fail "conditional sessions must be counted from hook records, apart from firings: $js"
out="$(CLAUDE_PROJECTS_DIR="$C" bash "$SCRIPT" --hook "$CHOOK")"
echo "$out" | grep -q 'conditional form in: 2 session' \
  || fail "the human output must show the conditional count; got: $out"

# 14b. The real hook's CONDITIONAL heredoc yields a marker distinct from the
#      directive's. If the heredoc is renamed this fails, instead of the
#      conditional bucket reporting a confident zero.
js="$(CLAUDE_PROJECTS_DIR="$C" bash "$SCRIPT" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
m=d["directive_conditional_marker"]
assert m and "conditional" in m.lower(), d
assert m != d["directive_marker"], d
' || fail "the real hook must yield a distinct conditional marker: $js"

# 15. The unbound bucket (#520). Since #519 a session that starts role
#     resolution and cannot finish it writes one `Operating **unbound**: <gap>`
#     line. That is not a grounded session (ADR-0008 A8) and it is not a silent
#     one either: the session said why it could not ground. Each session falls
#     in exactly one outcome -- grounded, unbound or silent -- split by how the
#     directive reached it. The fixtures reuse the conditional hook from 14.
U="$TMP/unbound"; mkdir -p "$U"
FIRED_REC='{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive**\"}"}'
COND_REC='{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding check (conditional directive)**\"}"}'
# 15a/15f. Fired, then one unbound line and no announcement.
{ echo "$FIRED_REC"; cat <<'JSONL'
{"type":"assistant","text":"Operating **unbound**: glassfrog_get_me failed (401), so no role is resolved."}
JSONL
} > "$U/fired-unbound.jsonl"
# 15b. Conditional record, then an unbound line.
{ echo "$COND_REC"; cat <<'JSONL'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Operating **unbound**: Alex fills 3 roles, and nothing in this session picks one."}]}}
JSONL
} > "$U/cond-unbound.jsonl"
# 15c. Conditional record, then nothing about grounding.
{ echo "$COND_REC"; cat <<'JSONL'
{"type":"assistant","text":"Here is the code you asked for."}
JSONL
} > "$U/cond-silent.jsonl"
# 15d. Unbound first, then a real announcement once get_me worked.
{ echo "$FIRED_REC"; cat <<'JSONL'
{"type":"assistant","text":"Operating **unbound**: glassfrog_get_me failed (timeout), so no role is resolved."}
{"type":"assistant","text":"Operating as **Secretary of Operations Circle**."}
JSONL
} > "$U/fired-both.jsonl"
# 15d2. Announcement first, with every other signal the scan stops on, then an
#       unbound line. The scan must still read far enough to see it.
cat > "$U/fired-announce-then-unbound.jsonl" <<'JSONL'
{"type":"attachment","stdout":"{\"additionalContext\":\"**Test plugin: role-grounding directive** _Directive emitted by self-org plugin v9.9.9._\"}"}
{"type":"assistant","text":"Operating as **Secretary of Operations Circle**. This crosses into the Lead Link's remit."}
{"type":"tool_use","name":"mcp__ccd_session__mark_chapter"}
{"type":"assistant","text":"Operating **unbound**: Sam does not fill Secretary in any circle."}
JSONL
# 15e. Read, inlined from a subagent, or echoed with the directive: never scores.
cat > "$U/none-read.jsonl" <<'JSONL'
{"type":"attachment","attachment":{"type":"file_read","path":"skills/shared/actor-and-role-resolution.md"},"content":"Operating **unbound**: glassfrog_get_me failed (401), so no role is resolved."}
{"type":"assistant","isSidechain":true,"text":"Operating **unbound**: glassfrog_get_me failed (401), so no role is resolved."}
{"type":"assistant","text":"The **Test plugin: role-grounding directive** says to write Operating **unbound**: glassfrog_get_me failed (401) when it fails."}
JSONL
# 15e2. A quoted template is not a stated gap, and neither is an empty one.
cat > "$U/none-template.jsonl" <<'JSONL'
{"type":"assistant","text":"The reference uses Operating **unbound**: <the gap, in one clause>. as its line."}
{"type":"assistant","text":"Operating **unbound**:   "}
JSONL
js="$(CLAUDE_PROJECTS_DIR="$U" bash "$SCRIPT" --hook "$CHOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==7, d
# An unbound line is never an announcement (15f): only the two real
# announcements score.
assert d["resolve_announce"]["count"]==2, d["resolve_announce"]
o=d["grounding_outcome"]
assert o["directive_fired"]=={"sessions":3,"grounded":2,"unbound":1,"silent":0}, o
assert o["directive_conditional"]=={"sessions":2,"grounded":0,"unbound":1,"silent":1}, o
assert o["no_directive_record"]=={"sessions":2,"grounded":0,"unbound":0,"silent":2}, o
# Every session with the line, whatever its outcome (15d, 15d2).
assert d["unbound_line"]["count"]==4, d["unbound_line"]
# Exclusivity (15i): each column sums to its sessions, the columns to the total.
for k,col in o.items():
    if not isinstance(col, dict): continue
    assert col["grounded"]+col["unbound"]+col["silent"]==col["sessions"], (k,col)
assert sum(c["sessions"] for c in o.values() if isinstance(c, dict))==d["sessions"], o
# The A8 limit is stated, not inferred away (15c).
lim=" ".join(d["limits"])
assert "conditional" in lim and "ADR-0008" in lim, d["limits"]
assert "unavailable" not in o["unbound_means"].lower(), o
# Existing fields keep their names.
for k in ("directive_fired","directive_conditional","resolve_announce","in_repo"):
    assert k in d, k
' || fail "unbound sessions must be their own exclusive bucket: $js"
# Each fixture alone, so a wrong count names its offender.
for f in "$U"/*.jsonl; do
  one="$TMP/unbound-one"; rm -rf "$one"; mkdir -p "$one"; cp "$f" "$one/"
  j="$(CLAUDE_PROJECTS_DIR="$one" bash "$SCRIPT" --hook "$CHOOK" --json)"
  case "$(basename "$f")" in
    none-*) want=0 ;; cond-silent.jsonl) want=0 ;; *) want=1 ;;
  esac
  got="$(echo "$j" | python3 -c 'import json,sys; print(json.load(sys.stdin)["unbound_line"]["count"])')"
  [ "$got" = "$want" ] || fail "$(basename "$f"): unbound_line.count $got, want $want"
done
out="$(CLAUDE_PROJECTS_DIR="$U" bash "$SCRIPT" --hook "$CHOOK")"
echo "$out" | grep -q 'grounding outcome' || fail "the table must show the grounding outcome block; got: $out"
echo "$out" | grep -Eq 'unbound \(stated a gap\) +1 +1 +0' \
  || fail "the table must show unbound per delivery path; got: $out"
echo "$out" | grep -q 'cannot separate' || fail "the table must state the A8 limit; got: $out"

# 15g. The baseline was taken on the old measure (announced or not), and says so.
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert "two-bucket" in d["baseline_note"], d["baseline_note"]
' || fail "the JSON baseline note must name the two-bucket measure: $js"
echo "$out" | grep -q 'two-bucket' || fail "the table baseline note must name the two-bucket measure; got: $out"

# 15h. The in-repo cohort reports its unbound sessions too.
UI="$TMP/unbound-self"; mkdir -p "$UI/$SELF_SLUG"
cp "$U/fired-unbound.jsonl" "$U/cond-unbound.jsonl" "$U/cond-silent.jsonl" "$UI/$SELF_SLUG/"
js="$(CLAUDE_PROJECTS_DIR="$UI" bash "$SCRIPT" --hook "$CHOOK" --json)"
echo "$js" | python3 -c '
import json,sys
d=json.load(sys.stdin)
assert d["sessions"]==0, d
assert d["in_repo"]["unbound"]==2, d["in_repo"]
' || fail "the in-repo cohort must report its unbound count: $js"
out="$(CLAUDE_PROJECTS_DIR="$UI" bash "$SCRIPT" --hook "$CHOOK")"
echo "$out" | grep -q 'unbound 2' || fail "the in-repo line must show the unbound count; got: $out"

echo "PASS: all grounding-readout tests"
