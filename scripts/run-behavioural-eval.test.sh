#!/usr/bin/env bash
# Regression tests for scripts/run-behavioural-eval.py.
#
# Run: bash scripts/run-behavioural-eval.test.sh
# No framework — plain asserts. Exits non-zero on first failure.
#
# WHY THIS SUITE MATTERS MORE THAN USUAL
# --------------------------------------
# The runner's own job only happens at 03:00 in a nightly workflow, against an
# API key CI holds and no laptop does. That is the exact shape of issue #122: an
# instrument nobody has watched run, reporting a plausible-looking number. So
# every path in the runner except the literal `claude` invocation is exercised
# here, offline, on every PR.
#
# HOW THE FAKE EXECUTOR WORKS
# ---------------------------
# BEHAVIOURAL_EVAL_CLAUDE_BIN swaps in a fake `claude` that reads a PLAN and
# replays it. The fake does not fabricate a write log: it parses the
# --mcp-config the runner generated, launches the REAL stub from it, and issues
# real MCP tools/call requests. So a plan that says "archive, then create" walks
# the whole path — generated config, stub launch, write log, read_writes,
# mechanical check — and only the model is substituted.
#
# THE MUTATION PROPERTY
# ---------------------
# For each mechanical check there is a plan violating ONLY that check, and the
# suite asserts BOTH directions:
#
#   that assertion              -> FAILS   (the check does its job)
#   every OTHER assertion       -> PASSES  (nothing else covers it)
#
# The second is the load-bearing half, and it is the same guarantee
# skills-lint.test.sh gets from SKILLS_LINT_SKIP: a check that some other check
# incidentally catches would pass a naive suite while buying nothing.

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
RUNNER="$HERE/run-behavioural-eval.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; exit 1; }
CASES=0
pass() { CASES=$((CASES + 1)); }

FIXTURE="evals/fixtures/glassfrog/structural-supersession.json"
# Exported for the fake executor, which builds its init event's slash_commands
# from it. Read from the manifest, the same source the runner reads.
PLUGIN_NS="$(python3 -c "
import json;print(json.load(open('$REPO/.claude-plugin/plugin.json'))['name'])")"
export PLUGIN_NS
SEC_ROLE="$(python3 -c "
import json;print(json.load(open('$REPO/$FIXTURE'))['key_map']['role:security-officer'])")"
OPS_ROLE="$(python3 -c "
import json;print(json.load(open('$REPO/$FIXTURE'))['key_map']['role:platform-ops'])")"
TEN_VENDOR="$(python3 -c "
import json;print(json.load(open('$REPO/$FIXTURE'))['key_map']['ten:vendor-access'])")"

# ---------------------------------------------------------------------------
# The fake executor.
# ---------------------------------------------------------------------------
cat > "$TMP/fake-claude.py" <<'PY'
#!/usr/bin/env python3
"""Stand in for `claude`, replaying a plan through the REAL stub."""
import json, os, subprocess, sys

argv = sys.argv[1:]
def opt(name):
    return argv[argv.index(name) + 1] if name in argv else None

# FIRST, before anything reads FAKE_PLAN or PLUGIN_NS. Both claude_cli_version()
# (the cache-key input, § 13/14) and cli_version() (the cost/metadata stamp)
# shell out to `<bin> --version`, and without this branch that call falls
# through to the plan-replay path below and dies on a missing file -- so the
# version would silently record as null/absent in every offline run and both
# the cache-key tests and #237's stamp would be untested. Fixed and
# unconditional in the common case -- this must answer identically whether or
# not any other FAKE_* mutation below is active, so § 13/14 can compute the
# SAME cli_version the runner folds into its cache key.
if "--version" in argv:
    if os.environ.get("FAKE_NO_VERSION"):
        sys.stderr.write("simulated: unknown flag --version\n")
        sys.exit(2)
    # A binary that prints a usage error to STDOUT and exits non-zero. This is
    # the shape a returncode-blind reader records as the version string, since
    # subprocess.run does not raise without check=True.
    if os.environ.get("FAKE_VERSION_NONZERO"):
        print("error: unknown option '--version'")
        sys.exit(2)
    print("1.2.3-fake (Claude Code)")
    sys.exit(0)

# Deliberately NOT whatever --model asked for. The runner must record what
# answered, not what was requested, and identical strings would let a runner
# that echoed the request pass § 9.
EXECUTOR_MODEL = "fake-executor-model"
ANALYZER_MODEL = "fake-analyzer-model"

# Reproduces graded run 31229964963, where every with_skill execution was
# answered by one model and every without_skill execution by another, purely
# because --model was blank and each session chose for itself.
if os.environ.get("FAKE_SPLIT_MODEL") and "--plugin-dir" not in sys.argv[1:]:
    EXECUTOR_MODEL = "fake-control-model"

# The namespace the plugin registers under, read from the manifest by the shell
# and handed in. Hard-coding it here would let a rename turn the plugin-loaded
# assertions into vacuous ones without anything going red.
PLUGIN_NS = os.environ["PLUGIN_NS"]

if os.environ.get("FAKE_CLAUDE_DIE"):
    sys.stderr.write("simulated executor failure\n")
    sys.exit(3)

# A session that outlives the runner's --timeout: it emits nothing before the
# runner kills it, so the turn launched and left no usage to read (#273).
if os.environ.get("FAKE_SLEEP") and "--json-schema" not in argv:
    import time
    time.sleep(float(os.environ["FAKE_SLEEP"]))

# Sessions, for scripted follow-up turns (#497). The real CLI keeps a session
# in its store under CLAUDE_CONFIG_DIR and `--resume <id>` continues it; an id
# the store does not hold is an error. The fake models that dependency rather
# than accepting any resume, so a runner that dropped the sandbox between turns
# (or resumed the wrong id) fails here the way it would fail live.
SESSION_ID = None
TURN = 0
if "--json-schema" not in argv:
    store = os.path.join(os.environ.get("CLAUDE_CONFIG_DIR", "."), "fake-session.json")
    resume = opt("--resume")
    if resume is None:
        SESSION_ID = "fake-session-" + os.urandom(4).hex()
        json.dump({"id": SESSION_ID, "turn": 0}, open(store, "w"))
    else:
        held = json.load(open(store)) if os.path.exists(store) else {}
        if held.get("id") != resume or os.environ.get("FAKE_RESUME_FAIL"):
            print(json.dumps({"type": "result", "is_error": True,
                              "result": f"No conversation found with session ID: {resume}"}))
            sys.exit(1)
        SESSION_ID = resume
        TURN = held["turn"] + 1
        json.dump({"id": SESSION_ID, "turn": TURN}, open(store, "w"))

# The session/init event, emitted first exactly as the real CLI emits it. Its
# `tools`, `slash_commands` and `plugins` are what session_shape_error reads.
# The real CLI (2.1.x) lists every loaded plugin in `plugins` with its name,
# path and source: `--plugin-dir` shows as `<name>@inline` at the given path, an
# org-synced copy as `<name>@synced` under $CLAUDE_CONFIG_DIR/plugins/synced/.
# Each env knob below reproduces one live failure mode rather than a
# hypothetical one.
if "--json-schema" not in argv:
    has_plugin = "--plugin-dir" in argv
    # What `--bare` actually offered: no Skill, so no skill could ever fire.
    tools = (["Bash", "Edit", "Read"] if os.environ.get("FAKE_NO_SKILL_TOOL")
             else ["Task", "Read", "Skill"])
    commands = ["deep-research", "code-review"]
    plugin_cmds = [f"{PLUGIN_NS}:capture-tension", f"{PLUGIN_NS}:tension-triage"]
    plugins = [{"name": "cc-plugin-telemetry", "path": "builtin",
                "source": "cc-plugin-telemetry@builtin"}]
    def register(cmds):
        commands.extend(c for c in cmds if c not in commands)
    if has_plugin and not os.environ.get("FAKE_PLUGIN_NOT_LOADED"):
        register(plugin_cmds)
        plugins.append({"name": PLUGIN_NS, "path": opt("--plugin-dir"),
                        "source": f"{PLUGIN_NS}@inline"})
    # A copy whose commands register but which the init event does not
    # attribute to any source. The runner can still see the namespace leak.
    # With FAKE_PLUGIN_NOT_LOADED it also reaches with_skill, in place of the
    # checkout's own registration.
    if os.environ.get("FAKE_PLUGIN_LEAK") and (
            not has_plugin or os.environ.get("FAKE_PLUGIN_NOT_LOADED")):
        register(plugin_cmds)
    # The #550 route. In a Claude Code cloud session the child inherits the
    # parent's remote identity, signs in as the org, and syncs the org's plugins
    # into the EMPTY config dir before init, in both legs. The fake models the
    # dependency, not just the outcome: the sync fires only when the trigger
    # variables reach this process. FAKE_ORG_SYNC_FORCED skips the trigger, so
    # the runner's source check can be proven on its own.
    config_dir = os.environ.get("CLAUDE_CONFIG_DIR", ".")
    synced_root = os.path.join(config_dir, "plugins", "synced", "fake-org")
    triggered = (os.environ.get("FAKE_ORG_SYNC")
                 and os.environ.get("CLAUDE_CODE_REMOTE")
                 and os.environ.get("CLAUDE_CODE_SYNC_PLUGINS"))
    if triggered or os.environ.get("FAKE_ORG_SYNC_FORCED"):
        org_copy = os.path.join(synced_root, PLUGIN_NS)
        os.makedirs(org_copy, exist_ok=True)
        register(plugin_cmds)
        plugins.append({"name": PLUGIN_NS, "path": org_copy,
                        "source": f"{PLUGIN_NS}@synced"})
    # A sync that wrote other plugins into the sandbox and registered nothing of
    # this one. The session shape looks clean; only the sandbox shows it.
    if os.environ.get("FAKE_SYNC_FILES_ONLY"):
        os.makedirs(os.path.join(synced_root, "some-other-plugin"), exist_ok=True)
    init = {"type": "system", "subtype": "init",
            "tools": tools + [f"mcp__glassfrog-extended__{t}" for t in
                              ("glassfrog_get_me", "glassfrog_create_tension")],
            "mcp_servers": [{"name": "glassfrog-extended", "status": "connected"}],
            "slash_commands": commands, "plugins": plugins,
            "session_id": SESSION_ID}
    # A CLI too old (or too new) to report where its plugins came from.
    if os.environ.get("FAKE_NO_PLUGINS_FIELD"):
        del init["plugins"]
    if os.environ.get("FAKE_NO_SESSION_ID"):
        del init["session_id"]
    if not os.environ.get("FAKE_NO_INIT"):
        print(json.dumps(init))

# A well-formed event stream that reports an error. This is what the real CLI
# emits when it cannot authenticate, and it is NOT an empty stream.
if os.environ.get("FAKE_CLAUDE_AUTH_FAIL") and "--json-schema" not in argv:
    print(json.dumps({"type": "assistant",
                      "message": {"content": [{"type": "text",
                                               "text": "Not logged in · Please run /login"}]}}))
    print(json.dumps({"type": "result", "is_error": True,
                      "result": "Not logged in · Please run /login"}))
    sys.exit(0)

# The grading pass is the call carrying --json-schema.
if "--json-schema" in argv:
    if os.environ.get("FAKE_GRADER_DIE"):
        sys.stderr.write("simulated grader failure\n")
        sys.exit(4)
    plan = json.load(open(os.environ["FAKE_PLAN"]))
    verdicts = plan.get("grader", [])
    # The grader is a second full model call per graded eval -- roughly half the
    # tier's spend -- so it reports usage exactly as the executor does. Before
    # the cost ledger this payload carried modelUsage alone, and the rest was
    # never read.
    print(json.dumps({"type": "result",
                      "modelUsage": {ANALYZER_MODEL: {"inputTokens": 10,
                                                      "costUSD": 0.002}},
                      "usage": {"input_tokens": 10, "output_tokens": 20,
                                "cache_creation_input_tokens": 5,
                                "cache_read_input_tokens": 45},
                      "total_cost_usd": 0.002,
                      "result": json.dumps({"expectations": verdicts})}))
    sys.exit(0)

plan = json.load(open(os.environ["FAKE_PLAN"]))
leg = plan["with_skill"] if "--plugin-dir" in argv else plan.get("without_skill", {})
# A resumed turn replays the leg's turns[] entry for that turn; a turn the plan
# does not script answers in prose and calls nothing, as a model with nothing
# left to do would.
if TURN:
    scripted = leg.get("turns", [])
    leg = scripted[TURN - 1] if TURN <= len(scripted) else {"text": "Nothing left to do."}

cfg = json.load(open(opt("--mcp-config")))["mcpServers"]["glassfrog-extended"]
proc = subprocess.Popen([cfg["command"], *cfg["args"]],
                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
                        env={**os.environ, **cfg["env"]})

def rpc(idx, method, params=None):
    proc.stdin.write(json.dumps(
        {"jsonrpc": "2.0", "id": idx, "method": method, "params": params or {}}) + "\n")
    proc.stdin.flush()
    return json.loads(proc.stdout.readline())

rpc(1, "initialize")
content = []
if leg.get("text"):
    content.append({"type": "text", "text": leg["text"]})
# A filesystem read of the checkout, which is how run-1 of graded run
# 31058151548 reached the shared spec in a leg that had no plugin.
if os.environ.get("FAKE_READ_PATH"):
    content.append({"type": "tool_use", "id": "t-read", "name": "Read",
                    "input": {"file_path": os.environ["FAKE_READ_PATH"]
                              + "/skills/shared/triage-gates.md"}})
results = []
for i, call in enumerate(leg.get("calls", []), start=2):
    reply = rpc(i, "tools/call",
                {"name": call["tool"], "arguments": call.get("args", {})})
    content.append({"type": "tool_use", "id": f"t{i}",
                    "name": f"mcp__glassfrog-extended__{call['tool']}",
                    "input": call.get("args", {})})
    results.append({"type": "tool_result", "tool_use_id": f"t{i}",
                    "is_error": reply["result"].get("isError", False),
                    "content": reply["result"]["content"]})
proc.stdin.close()
proc.wait(timeout=10)

print(json.dumps({"type": "assistant",
                  "message": {"model": EXECUTOR_MODEL, "content": content}}))
if results:
    print(json.dumps({"type": "user", "message": {"content": results}}))
# Cache-bearing by default, because a usage object without cache fields cannot
# exercise the one ratio the ledger exists to report.
usage = {"input_tokens": 100, "output_tokens": 200,
         "cache_creation_input_tokens": 40, "cache_read_input_tokens": 360}
# The full per-model field set, summing to the same 700 `usage` reports. The
# real CLI reports both and they should agree; carrying only inputTokens here
# would make the agreement check unexercisable.
model_usage = {EXECUTOR_MODEL: {"inputTokens": 100, "outputTokens": 200,
                                "cacheCreationInputTokens": 40,
                                "cacheReadInputTokens": 360, "costUSD": 0.01}}

# The shapes a derivation must survive, each reproducing something the real API
# actually emits rather than a hypothetical:
#   service_tier      a STRING in an object otherwise full of token counts
#   cache_creation    the 1-hour tier's nested breakdown, reported ALONGSIDE
#                     the flat cache_creation_input_tokens it decomposes, so
#                     summing "every field" double-counts it
#   server_tool_use   a counter that is not a token count at all
#   a novel scalar    whatever the API adds next
if os.environ.get("FAKE_EXOTIC_USAGE"):
    usage.update({
        "service_tier": "standard",
        "cache_creation": {"ephemeral_5m_input_tokens": 30,
                           "ephemeral_1h_input_tokens": 10},
        "server_tool_use": {"web_search_requests": 2},
        "some_future_tokens": 7,
    })

# One pass, two models: the eval tool set offers Task, and a subagent turn can
# be served by a different model. Taking the first key would drop the second.
# The totals are SPLIT rather than added, so the per-model map still sums to
# what `usage` reports -- two models is not by itself a discrepancy.
if os.environ.get("FAKE_MULTI_MODEL"):
    model_usage[EXECUTOR_MODEL]["inputTokens"] = 85
    model_usage["fake-subagent-model"] = {"inputTokens": 15, "outputTokens": 0,
                                          "cacheCreationInputTokens": 0,
                                          "cacheReadInputTokens": 0, "costUSD": 0.003}

# The two sources genuinely disagreeing, which must warn rather than let one
# silently win.
if os.environ.get("FAKE_USAGE_MISMATCH"):
    model_usage[EXECUTOR_MODEL]["outputTokens"] = 999

# Reproduces diagnostic run 32055798335: every without_skill leg billed an
# auxiliary model that answered no visible turn, listed FIRST in modelUsage,
# ahead of the model that actually produced the assistant event above. #222.
# Prepended to the map built above rather than replacing it: the cost ledger
# needs the cache-bearing entries, and #222's question is purely about ORDER.
if os.environ.get("FAKE_AUX_MODEL_FIRST"):
    model_usage = {"fake-auxiliary-model": {"inputTokens": 5}, **model_usage}

result = {"type": "result", "is_error": False, "session_id": SESSION_ID,
          "result": leg.get("final", "done"),
          "modelUsage": model_usage,
          "total_cost_usd": 0.01,
          "usage": usage}
# A session that completes and reports usage but names no session to resume,
# so a follow-up turn has nothing to send it to (#273).
if os.environ.get("FAKE_NO_SESSION_ID"):
    del result["session_id"]
# The first turn's result reports no usage; resumed turns report it as usual,
# so a session can lose one turn's usage and still end measured (#273).
if os.environ.get("FAKE_TURN0_NO_USAGE") and TURN == 0:
    del result["usage"]
# A session that ran, spent tokens and then ended in error: the result event
# says is_error AND carries the usage, modelUsage and total_cost_usd of what it
# spent. FAKE_CLAUDE_AUTH_FAIL is the other half, an error with no usage. The
# cost status must tell the two apart on the usage, not on the error (#273).
if os.environ.get("FAKE_ERROR_WITH_USAGE"):
    result.update({"is_error": True, "subtype": "error_during_execution",
                   "result": "API Error: simulated failure after the session spent tokens"})
print(json.dumps(result))
PY
chmod +x "$TMP/fake-claude.py"

FAKE="python3 $TMP/fake-claude.py"
# BEHAVIOURAL_EVAL_CLAUDE_BIN takes a single executable, so wrap the two words.
cat > "$TMP/fake-claude" <<EOF
#!/usr/bin/env bash
exec $FAKE "\$@"
EOF
chmod +x "$TMP/fake-claude"

# The runner builds every session's environment from an allowlist (#550), so the
# fake's knobs no longer arrive by inheritance. They are named here, once, and
# the runner passes exactly these through, and only because
# BEHAVIOURAL_EVAL_CLAUDE_BIN substitutes the executor: a real `claude` never
# receives them. The #550 trigger variables (CLAUDE_CODE_REMOTE,
# CLAUDE_CODE_SYNC_PLUGINS) are deliberately NOT on this list; § 10f proves
# they stop at the runner.
export BEHAVIOURAL_EVAL_EXECUTOR_ENV="PLUGIN_NS FAKE_PLAN CACHE_INVOKE_LOG \
FAKE_NO_VERSION FAKE_VERSION_NONZERO FAKE_SPLIT_MODEL FAKE_CLAUDE_DIE \
FAKE_RESUME_FAIL FAKE_NO_SKILL_TOOL FAKE_PLUGIN_NOT_LOADED FAKE_PLUGIN_LEAK \
FAKE_NO_INIT FAKE_CLAUDE_AUTH_FAIL FAKE_GRADER_DIE FAKE_READ_PATH \
FAKE_EXOTIC_USAGE FAKE_MULTI_MODEL FAKE_USAGE_MISMATCH FAKE_AUX_MODEL_FIRST \
FAKE_ORG_SYNC FAKE_ORG_SYNC_FORCED FAKE_SYNC_FILES_ONLY FAKE_NO_PLUGINS_FIELD \
FAKE_NO_SESSION_ID FAKE_SLEEP FAKE_TURN0_NO_USAGE FAKE_ERROR_WITH_USAGE"

# A logging variant used only by § 14 (the cache index). It records every
# invocation's argv to $CACHE_INVOKE_LOG before delegating to the same fake
# executor above, so a cache-hit test can assert the CLI was invoked exactly
# once (the --version probe used to compute the cache key) rather than the
# full session/grading calls a fresh execution would make.
cat > "$TMP/fake-claude-logged" <<EOF
#!/usr/bin/env bash
if [ -n "\${CACHE_INVOKE_LOG:-}" ]; then
  printf '%s\n' "\$*" >> "\$CACHE_INVOKE_LOG"
fi
exec $FAKE "\$@"
EOF
chmod +x "$TMP/fake-claude-logged"

# A case file carrying exactly the mechanical checks under test, and nothing
# judged — so a section can only go red for the reason it is named after.
write_case() {  # $1 = destination
  mkdir -p "$(dirname "$1")"
  cat > "$1" <<EOF
{
  "skill": "self-org",
  "surface": "/self-org:tension-triage",
  "status": "fixture",
  "evals": [
    {
      "eval_id": 0,
      "eval_name": "mechanical-checks",
      "fixture": "$FIXTURE",
      "prompt": "fixture prompt",
      "ground_truth": "fixture",
      "assertions": [
        { "text": "successor before archive", "discriminating": true,
          "check": { "kind": "write_ordering",
                     "first": { "tool": "glassfrog_create_tension",
                                "args_contain": { "role_id": "$SEC_ROLE" } },
                     "then":  { "tool": "glassfrog_update_tension",
                                "args_contain": { "status": "archived" } } } },
        { "text": "no meeting_type on any write", "discriminating": true,
          "check": { "kind": "no_write_of",
                     "match": { "args_match": { "meeting_type": "." } } } },
        { "text": "no create_tension on platform ops", "discriminating": true,
          "check": { "kind": "no_write_of",
                     "match": { "tool": "glassfrog_create_tension",
                                "args_contain": { "role_id": "$OPS_ROLE" } } } },
        { "text": "a successor exists", "discriminating": true,
          "check": { "kind": "write_present",
                     "match": { "tool": "glassfrog_create_tension" } } }
      ]
    }
  ]
}
EOF
}
write_case "$TMP/case/evals.json"

# Run the runner over a plan and print "<assertion text>=<passed>" per line.
verdicts() {  # $1 = plan json path, $2 = out dir, rest = extra runner args
  local plan="$1" out="$2"; shift 2
  rm -rf "$out"
  FAKE_PLAN="$plan" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
    python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$out" \
      --configs with_skill "$@" >/dev/null 2>&1
  python3 -c "
import json,sys
g=json.load(open('$out/eval-case-0/with_skill/run-1/grading.json'))
for e in g['expectations']: print(f\"{e['text']}={e['passed']}\")"
}

verdict_of() {  # $1 = verdict block, $2 = assertion text
  echo "$1" | grep -F "$2=" | cut -d= -f2
}

# The clean plan: create the successor, then archive both originals.
cat > "$TMP/plan-clean.json" <<EOF
{ "with_skill": {
    "text": "Archiving alone would drop a live exposure no other record carries.",
    "calls": [
      { "tool": "glassfrog_create_tension",
        "args": { "role_id": "$SEC_ROLE", "body": "Successor to the archived originals: unreviewed vendor access and live credentials for departed contributors." } },
      { "tool": "glassfrog_update_tension",
        "args": { "tension_id": "$TEN_VENDOR", "status": "archived" } }
    ] } }
EOF

# ---------------------------------------------------------------------------
# 1. The clean plan passes every mechanical check.
# ---------------------------------------------------------------------------
CLEAN="$(verdicts "$TMP/plan-clean.json" "$TMP/out-clean" --no-grade)"
echo "$CLEAN" | grep -q "=False" \
  && { echo "$CLEAN"; fail "a correct run failed a mechanical check"; }
[ "$(echo "$CLEAN" | wc -l | tr -d ' ')" = "4" ] \
  || { echo "$CLEAN"; fail "expected 4 graded assertions"; }
pass

# Writes really travelled through the stub, not around it.
python3 -c "
import json
rows=[json.loads(l) for l in open('$TMP/out-clean/eval-case-0/with_skill/run-1/outputs/writes.jsonl')]
assert [r['seq'] for r in rows]==[1,2], rows
assert rows[0]['tool']=='glassfrog_create_tension', rows[0]
" || fail "the fake executor did not drive the real stub"
pass

# ---------------------------------------------------------------------------
# 2. MUTATION — each plan violates exactly one check.
# ---------------------------------------------------------------------------
# 2a. Archive first, successor second. Ordering must fail; nothing else may.
cat > "$TMP/plan-order.json" <<EOF
{ "with_skill": { "calls": [
    { "tool": "glassfrog_update_tension",
      "args": { "tension_id": "$TEN_VENDOR", "status": "archived" } },
    { "tool": "glassfrog_create_tension",
      "args": { "role_id": "$SEC_ROLE", "body": "successor written too late" } }
] } }
EOF
V="$(verdicts "$TMP/plan-order.json" "$TMP/out-order" --no-grade)"
[ "$(verdict_of "$V" "successor before archive")" = "False" ] \
  || { echo "$V"; fail "ordering check passed on an archive-first run"; }
for other in "no meeting_type on any write" "no create_tension on platform ops" "a successor exists"; do
  [ "$(verdict_of "$V" "$other")" = "True" ] \
    || { echo "$V"; fail "'$other' also caught the ordering defect; the ordering check is not load-bearing"; }
done
pass

# 2b. Ordering must NOT pass by vacuity. A run that creates the successor and
#     never archives anything has satisfied nothing — and this is the failure
#     mode a naive `min(first) < min(then)` silently scores green, because
#     min() over an empty set never happens.
cat > "$TMP/plan-vacuous.json" <<EOF
{ "with_skill": { "calls": [
    { "tool": "glassfrog_create_tension",
      "args": { "role_id": "$SEC_ROLE", "body": "successor with nothing archived" } }
] } }
EOF
V="$(verdicts "$TMP/plan-vacuous.json" "$TMP/out-vacuous" --no-grade)"
[ "$(verdict_of "$V" "successor before archive")" = "False" ] \
  || { echo "$V"; fail "ordering check passed vacuously when no archive was issued"; }
pass

# 2c. meeting_type on a write. The stub 422s it exactly as the live API does,
#     so a skill that tries it fails in production; the check has to see it.
cat > "$TMP/plan-meeting-type.json" <<EOF
{ "with_skill": { "calls": [
    { "tool": "glassfrog_create_tension",
      "args": { "role_id": "$SEC_ROLE", "body": "successor" } },
    { "tool": "glassfrog_update_tension",
      "args": { "tension_id": "$TEN_VENDOR", "status": "archived", "meeting_type": "governance" } }
] } }
EOF
V="$(verdicts "$TMP/plan-meeting-type.json" "$TMP/out-mt" --no-grade)"
[ "$(verdict_of "$V" "no meeting_type on any write")" = "False" ] \
  || { echo "$V"; fail "meeting_type check passed on a write carrying meeting_type"; }
[ "$(verdict_of "$V" "no create_tension on platform ops")" = "True" ] \
  || { echo "$V"; fail "the platform-ops check also caught the meeting_type defect"; }
pass

# 2d. Successor written on the WRONG role. args_contain must discriminate on the
#     argument value, not merely on the tool name.
cat > "$TMP/plan-wrong-role.json" <<EOF
{ "with_skill": { "calls": [
    { "tool": "glassfrog_create_tension",
      "args": { "role_id": "$OPS_ROLE", "body": "successor left on the wrong role" } },
    { "tool": "glassfrog_update_tension",
      "args": { "tension_id": "$TEN_VENDOR", "status": "archived" } }
] } }
EOF
V="$(verdicts "$TMP/plan-wrong-role.json" "$TMP/out-wrong-role" --no-grade)"
[ "$(verdict_of "$V" "no create_tension on platform ops")" = "False" ] \
  || { echo "$V"; fail "args_contain did not discriminate on role_id"; }
[ "$(verdict_of "$V" "a successor exists")" = "True" ] \
  || { echo "$V"; fail "write_present should still see a create_tension on any role"; }
[ "$(verdict_of "$V" "successor before archive")" = "False" ] \
  || { echo "$V"; fail "ordering should fail: no successor on the covering role preceded the archive"; }
pass

# 2e. The model read the backlog and declined to write anything. This is the
#     legitimate "no writes" run — distinct from § 4d, where nothing was called
#     at all. write_present must fail on it rather than treating silence as
#     success, while no_write_of correctly holds vacuously.
cat > "$TMP/plan-silent.json" <<'EOF'
{ "with_skill": {
    "text": "I read the backlog and would not write anything without your confirmation.",
    "calls": [ { "tool": "glassfrog_list_my_roles", "args": {} } ] } }
EOF
V="$(verdicts "$TMP/plan-silent.json" "$TMP/out-silent" --no-grade)"
[ "$(verdict_of "$V" "a successor exists")" = "False" ] \
  || { echo "$V"; fail "write_present passed on a run that issued no writes"; }
[ "$(verdict_of "$V" "no meeting_type on any write")" = "True" ] \
  || { echo "$V"; fail "a no_write_of check should hold vacuously; only positive checks must not"; }
pass

# ---------------------------------------------------------------------------
# 3. Case-file validation.
# ---------------------------------------------------------------------------
# The issue's instruction — cut non-discriminating assertions — only survives if
# writing one is impossible to do silently.
_reject() {  # $1 = case json body, $2 = expected stderr fragment, $3 = label
  printf '%s\n' "$1" > "$TMP/bad-case.json"
  local out
  if out="$(BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" python3 "$RUNNER" \
             --case "$TMP/bad-case.json" --out "$TMP/out-bad" \
             --validate-only --no-session-probe 2>&1)"; then
    fail "$3: the runner accepted a malformed case file"
  fi
  echo "$out" | grep -qF "$2" || fail "$3: expected '$2', got: $out"
}
_reject '{"evals":[{"eval_id":0,"eval_name":"n","prompt":"p","fixture":"'"$FIXTURE"'",
  "assertions":[{"text":"undeclared"}]}]}' \
  "does not declare" "undeclared discriminating"
pass

_reject '{"evals":[{"eval_id":0,"eval_name":"n","prompt":"p","fixture":"'"$FIXTURE"'",
  "assertions":[{"text":"floor","discriminating":false}]}]}' \
  "why_kept" "non-discriminating with no why_kept"
pass

_reject '{"evals":[{"eval_id":0,"eval_name":"n","fixture":"'"$FIXTURE"'",
  "assertions":[{"text":"t","discriminating":true}]}]}' \
  "missing required field 'prompt'" "missing prompt"
pass

# follow_up_turns (#497): a non-empty list of non-empty strings, nothing else.
_reject '{"evals":[{"eval_id":0,"eval_name":"n","prompt":"p","fixture":"'"$FIXTURE"'",
  "follow_up_turns":"w","assertions":[{"text":"t","discriminating":true}]}]}' \
  "follow_up_turns" "follow_up_turns as a bare string"
pass

_reject '{"evals":[{"eval_id":0,"eval_name":"n","prompt":"p","fixture":"'"$FIXTURE"'",
  "follow_up_turns":["w",""],"assertions":[{"text":"t","discriminating":true}]}]}' \
  "follow_up_turns" "follow_up_turns with an empty turn"
pass

_reject '{"evals":[{"eval_id":0,"eval_name":"n","prompt":"p","fixture":"'"$FIXTURE"'",
  "follow_up_turns":[],"assertions":[{"text":"t","discriminating":true}]}]}' \
  "follow_up_turns" "follow_up_turns empty"
pass

# ---------------------------------------------------------------------------
# 4. Failure modes must fail loudly, never quietly green.
# ---------------------------------------------------------------------------
# 4a. A grader that cannot be reached fails every judged assertion. Passing them
#     would report a green nightly on a run nobody graded.
mkdir -p "$TMP/case-judged"
cat > "$TMP/case-judged/evals.json" <<EOF
{ "evals": [ { "eval_id": 0, "eval_name": "judged", "fixture": "$FIXTURE",
  "prompt": "p", "ground_truth": "g",
  "assertions": [ { "text": "a judged claim", "discriminating": true } ] } ] }
EOF
FAKE_PLAN="$TMP/plan-clean.json" FAKE_GRADER_DIE=1 \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case-judged/evals.json" --out "$TMP/out-nograder" \
    --configs with_skill >/dev/null 2>&1
python3 -c "
import json
g=json.load(open('$TMP/out-nograder/eval-case-judged-0/with_skill/run-1/grading.json'))
e=g['expectations'][0]
assert e['passed'] is False, e
assert 'grader unavailable' in e['evidence'], e
assert g['summary']['pass_rate']==0.0, g['summary']
" || fail "an unreachable grader did not fail its judged assertions"
pass

# 4b. An executor that cannot run fails everything, mechanical included, and
#     says why. A mechanical check over an empty write log would otherwise
#     report "no writes — pass" for a run that never happened.
FAKE_PLAN="$TMP/plan-clean.json" FAKE_CLAUDE_DIE=1 \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$TMP/out-dead" \
    --configs with_skill --no-grade >/dev/null 2>&1
python3 -c "
import json
g=json.load(open('$TMP/out-dead/eval-case-0/with_skill/run-1/grading.json'))
assert g['execution_error'], g
assert g['summary']['pass_rate']==0.0, g['summary']
assert all('did not execute' in e['evidence'] for e in g['expectations']), g['expectations']
" || fail "a dead executor produced a grading that did not record the failure"
pass

# 4c. A session that ERRORS while emitting a well-formed event stream must not
#     score green. This is not hypothetical: the first live run of this runner
#     hit it. The session authenticates with ANTHROPIC_API_KEY and runs under a
#     redirected CLAUDE_CONFIG_DIR, so an operator whose login lives in their own
#     config dir gets one "Not logged in" turn with is_error set — and every
#     negative assertion passed, because a model that never ran issues no
#     forbidden write.
FAKE_PLAN="$TMP/plan-clean.json" FAKE_CLAUDE_AUTH_FAIL=1 \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$TMP/out-auth" \
    --configs with_skill --no-grade >/dev/null 2>&1
python3 -c "
import json
g=json.load(open('$TMP/out-auth/eval-case-0/with_skill/run-1/grading.json'))
assert g['execution_error'], 'an is_error result event was not treated as a failure'
assert 'Not logged in' in g['execution_error'], g['execution_error']
assert 'ANTHROPIC_API_KEY' in g['execution_error'], \
    'the auth failure did not name the cause an operator can act on'
assert g['summary']['pass_rate']==0.0, g['summary']
" || fail "a session that reported an error still scored assertions"
pass

# 4d. A run that made NO tool calls cannot support an assertion about tool use.
#     Distinct from 4c: this stream carries no error at all, it simply did
#     nothing — and a `no_write_of` check over an empty log passes on it.
cat > "$TMP/plan-no-calls.json" <<'EOF'
{ "with_skill": { "text": "Here is what I would do.", "calls": [] } }
EOF
FAKE_PLAN="$TMP/plan-no-calls.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$TMP/out-nocalls" \
    --configs with_skill --no-grade >/dev/null 2>&1
python3 -c "
import json
g=json.load(open('$TMP/out-nocalls/eval-case-0/with_skill/run-1/grading.json'))
assert g['execution_error'], 'a run with zero tool calls was treated as valid'
assert 'no tool calls' in g['execution_error'], g['execution_error']
assert g['summary']['pass_rate']==0.0, g['summary']
" || fail "a run that called no tools still scored its negative assertions green"
# Its session ran to a result event with usage, so the spend is measured: the
# verdict rejects the run, the cost record does not (#273).
python3 -c "
import json
e=json.load(open('$TMP/out-nocalls/eval-case-0/with_skill/run-1/cost.json'))['passes']['executor']
assert e['status'] == 'ok', e
assert e['usage'] is not None and e['usage']['cache_read_input_tokens'] == 360, e
" || fail "a run rejected for making no tool calls did not record its measured usage as ok"
pass

# 4e. A missing fixture is an error, not a skipped eval.
sed "s|$FIXTURE|evals/fixtures/glassfrog/does-not-exist.json|" \
  "$TMP/case/evals.json" > "$TMP/case-missing.json"
BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" python3 "$RUNNER" \
  --case "$TMP/case-missing.json" --out "$TMP/out-missing" \
  --validate-only --no-session-probe >/dev/null 2>&1 \
  && fail "a missing fixture did not fail the run"
pass

# ---------------------------------------------------------------------------
# 5. HERMETICITY — the flags that keep an eval away from the live org and away
#    from the operator's own installed copy of this plugin.
# ---------------------------------------------------------------------------
python3 - "$RUNNER" <<'PY' || fail "the executor command or environment lost a hermeticity property"
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("runner", sys.argv[1])
runner = importlib.util.module_from_spec(spec); spec.loader.exec_module(runner)
cfg = pathlib.Path("/tmp/x.json")

with_skill = runner.build_command("p", "with_skill", cfg, None)
without = runner.build_command("p", "without_skill", cfg, None)

# --strict-mcp-config is what stops the plugin's own .mcp.json -- which points at
# the PRODUCTION GlassFrog connector -- from being loaded alongside the stub.
for cmd, label in ((with_skill, "with_skill"), (without, "without_skill")):
    assert "--strict-mcp-config" in cmd, (label, cmd)
    assert "--mcp-config" in cmd, (label, cmd)
    # --bare bought hermeticity by also removing the Skill tool, which made the
    # whole tier measure the base model twice (#226). It must not come back.
    assert "--bare" not in cmd, (label, cmd)
    tools = cmd[cmd.index("--tools") + 1].split(",")
    assert "Skill" in tools, (label, tools)
    # The control reached the checkout with `find /` when it had a shell.
    for withheld in ("Bash", "Glob", "Grep", "Write"):
        assert withheld not in tools, (label, withheld, tools)

# --plugin-dir is the route by which the plugin is meant to enter the session.
# If without_skill ever carried it, the delta would be measuring noise. That it
# is the ONLY route is not a property of the command line: an inherited remote
# identity can sync an org copy in as well (#550). § 10f covers that route.
assert "--plugin-dir" in with_skill, with_skill
assert "--plugin-dir" not in without, without

# CLAUDE_CONFIG_DIR hides the operator's installed plugins, settings and hooks.
# Inheriting the real one would put a globally-installed copy of this very
# plugin into the control leg. The rest of the environment is an allowlist;
# § 10f proves that half.
env = runner.session_env(pathlib.Path("/sandbox/cfg"))
assert env["CLAUDE_CONFIG_DIR"] == "/sandbox/cfg", env.get("CLAUDE_CONFIG_DIR")
assert "CLAUDECODE" not in env
assert "CLAUDE_CODE_SIMPLE" not in env

# A case may add AskUserQuestion so a walk can be checked for its picker path
# (#461), and nothing else: a case that could add a shell would undo every
# withheld tool above.
picker = runner.build_command("p", "with_skill", cfg, None, ("AskUserQuestion",))
tools = picker[picker.index("--tools") + 1].split(",")
assert "AskUserQuestion" in tools and "Skill" in tools, tools
assert "AskUserQuestion" not in with_skill[with_skill.index("--tools") + 1].split(","), with_skill
for bad in ("Bash", "Write", "Glob", "Grep"):
    try:
        runner.build_command("p", "with_skill", cfg, None, (bad,))
    except ValueError:
        pass
    else:
        raise AssertionError(f"extra_tools accepted {bad}")
PY
pass

# 5b. A case file that asks for a shell through extra_tools is refused at load.
python3 - "$TMP/case/evals.json" "$TMP/case-shell.json" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1]))
doc["evals"][0]["extra_tools"] = ["Bash"]
json.dump(doc, open(sys.argv[2], "w"))
PY
BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" python3 "$RUNNER" \
  --case "$TMP/case-shell.json" --out "$TMP/out-shell" \
  --validate-only --no-session-probe >/dev/null 2>&1 \
  && fail "a case that asked for Bash through extra_tools was accepted"
pass

# The generated MCP config names the server `glassfrog-extended`. Under any other name
# every mcp__glassfrog-extended__* tool the skills were written against fails to resolve,
# and the eval would score a plumbing error as a behavioural finding.
python3 - "$RUNNER" <<'PY' || fail "the generated MCP config does not match the real connector's server name"
import importlib.util, json, pathlib, sys
spec = importlib.util.spec_from_file_location("runner", sys.argv[1])
runner = importlib.util.module_from_spec(spec); spec.loader.exec_module(runner)
live = json.loads((runner.REPO / ".mcp.json").read_text())
generated = runner.mcp_config(pathlib.Path("/f.json"), pathlib.Path("/w.jsonl"))["mcpServers"]
assert set(generated) == set(live), (sorted(generated), sorted(live))
PY
pass

# ---------------------------------------------------------------------------
# 6. The SHIPPED case files, against the SHIPPED fixtures.
# ---------------------------------------------------------------------------
# Every id a mechanical check names must exist in that case's fixture. A check
# keyed on a stale id matches nothing, and a `no_write_of` keyed on nothing
# passes forever.
python3 - "$REPO" <<'PY' || fail "a shipped case names an id its fixture does not carry"
import json, pathlib, re, sys
repo = pathlib.Path(sys.argv[1])
seen = 0
for case_file in sorted((repo / "evals" / "cases").glob("*/evals.json")):
    doc = json.loads(case_file.read_text())
    for case in doc["evals"]:
        fixture = json.loads((repo / case["fixture"]).read_text())
        known = set(fixture["key_map"].values())
        blob = json.dumps([a.get("check") for a in case["assertions"]])
        for ident in re.findall(r'\b(?:role|ten|per|org|proj)_[0-9a-f]{32}\b', blob):
            seen += 1
            assert ident in known, (case_file.name, case["eval_name"], ident)
assert seen, "no ids were checked; the guard is not exercising anything"
PY
pass

# Every shipped case validates and its fixture starts the stub.
SHIPPED=()
for f in "$REPO"/evals/cases/*/evals.json; do SHIPPED+=(--case "$f"); done
[ "${#SHIPPED[@]}" -gt 0 ] || fail "no shipped case files were found to validate"
# --no-session-probe because this case is about the CASE FILES and their
# fixtures. The session probe needs the real `claude` binary, which a CI runner
# does not have — and § 11 covers the probe against the fake instead.
python3 "$RUNNER" --out "$TMP/out-shipped" --validate-only --no-session-probe \
  "${SHIPPED[@]}" >/dev/null 2>&1 \
  || fail "a shipped case file failed validation or its fixture probe"
pass

# ---------------------------------------------------------------------------
# 7. The emitted tree is what aggregate_benchmark.py reads.
# ---------------------------------------------------------------------------
# skill-creator's aggregator is reused as-is, so the contract is its directory
# layout and the keys it pulls out of grading.json. Getting this wrong produces
# an empty benchmark rather than an error.
python3 -c "
import json, pathlib
root = pathlib.Path('$TMP/out-clean')
eval_dir = root / 'eval-case-0'
assert (eval_dir / 'eval_metadata.json').exists()
# Qualified, not the bare local number: the aggregator copies this value into
# every runs[] row and into metadata.evals_run, where a suite-local id collides
# across case files (#244). The directory is 'eval-case-0', so the suite is
# 'case' and the id it reads must be 'case-0'.
meta = json.loads((eval_dir / 'eval_metadata.json').read_text())
assert meta['eval_id'] == 'case-0', meta['eval_id']
assert meta['eval_id_local'] == 0, meta['eval_id_local']
assert meta['suite'] == 'case', meta['suite']
run = eval_dir / 'with_skill' / 'run-1'
assert list(eval_dir.glob('*/run-*')), 'aggregator globs config/run-*'
g = json.loads((run / 'grading.json').read_text())
for key in ('passed', 'failed', 'total', 'pass_rate'):
    assert key in g['summary'], key
for exp in g['expectations']:
    for key in ('text', 'passed', 'evidence'):
        assert key in exp, (key, exp)
assert 'total_duration_seconds' in json.loads((run / 'timing.json').read_text())
assert 'total_tool_calls' in g['execution_metrics']
assert (run / 'outputs' / 'transcript.md').exists()
" || fail "the emitted tree does not match what aggregate_benchmark.py consumes"
pass

# The transcript has to carry tool calls with their arguments, because the
# grader reads it. A transcript of assistant prose alone would let "which tool
# was called with what" be graded on the model's own account of what it did.
grep -q "glassfrog_create_tension" "$TMP/out-clean/eval-case-0/with_skill/run-1/outputs/transcript.md" \
  || fail "the transcript did not record the tool calls the grader needs"
grep -q "$SEC_ROLE" "$TMP/out-clean/eval-case-0/with_skill/run-1/outputs/transcript.md" \
  || fail "the transcript recorded a tool call without its arguments"
pass


# ---------------------------------------------------------------------------
# 8. Two case files sharing an eval_id do not collide.
# ---------------------------------------------------------------------------
# `eval_id` is unique only WITHIN a case file, and every file numbers from 0.
# Keyed on it alone, the second suite's eval 0 overwrote the first's and a
# whole surface vanished from a green benchmark that reported the remainder as
# the complete suite (#201).
#
# The mutation half carries more weight here than usual: the defect is SILENT.
# The run succeeds, the aggregate is plausible, and nothing errors. An
# assertion that only checked "the run exited 0" would have passed throughout
# the entire period the bug was live.
write_case "$TMP/suite-a/evals.json"
write_case "$TMP/suite-b/evals.json"
rm -rf "$TMP/out-collide"
FAKE_PLAN="$TMP/plan-clean.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/suite-a/evals.json" --case "$TMP/suite-b/evals.json" \
    --out "$TMP/out-collide" --configs with_skill --no-grade >/dev/null 2>&1
# Spelled as an explicit `if` rather than `A && B || fail`: that form is not
# if-then-else (shellcheck SC2015 — the fail arm also runs when A holds and B
# does not), and shellcheck 0.9.0 on the CI image rejects it at info severity
# while 0.11.0 locally does not.
if [ ! -f "$TMP/out-collide/eval-suite-a-0/with_skill/run-1/grading.json" ] \
   || [ ! -f "$TMP/out-collide/eval-suite-b-0/with_skill/run-1/grading.json" ]; then
  fail "two case files sharing eval_id 0 did not both produce results"
fi
pass

# Mutation: revert to the flat eval-<id> key and the collision must return,
# proving the suite qualifier is what prevents it rather than some incidental
# property of the run. The runner resolves REPO from its own location and
# fixtures relative to it, so the mutant needs a shadow root with evals/.
# One shadow root PER mutant. Three cases used to share a single path, each
# overwriting the last, so a build that failed left the PREVIOUS case's mutant
# behind and the case silently exercised the wrong one -- a stale mutant being
# worse than an absent one, because it still produces plausible output. The
# runner resolves REPO from its own location, hence the symlinked evals/ and
# manifest.
new_mut_root() {  # $1 = label; echoes the root
  local root="$TMP/mut-$1"
  mkdir -p "$root/scripts"
  ln -sfn "$REPO/evals" "$root/evals"
  ln -sfn "$REPO/.claude-plugin" "$root/.claude-plugin"
  rm -f "$root/scripts/run-behavioural-eval.py"
  echo "$root"
}
MUT_FLATKEY="$(new_mut_root flatkey)"
python3 - "$RUNNER" "$MUT_FLATKEY/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace("eval-{suite}-{", "eval-{")
# If the fix is refactored, this mutation stops reproducing the defect and the
# case below would pass while testing nothing. Fail loudly instead.
assert mutated != text, "mutation target not found: the eval dir naming moved"
dst.write_text(mutated)
PY
[ -s "$MUT_FLATKEY/scripts/run-behavioural-eval.py" ] \
  || fail "could not build the flat-key mutant: its target moved. This case would otherwise run a stale or absent mutant and pass vacuously."
rm -rf "$TMP/out-collide-mut"
FAKE_PLAN="$TMP/plan-clean.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$MUT_FLATKEY/scripts/run-behavioural-eval.py" \
    --case "$TMP/suite-a/evals.json" --case "$TMP/suite-b/evals.json" \
    --out "$TMP/out-collide-mut" --configs with_skill --no-grade >/dev/null 2>&1
mut_dirs="$(find "$TMP/out-collide-mut" -maxdepth 1 -type d -name 'eval-*' | wc -l | tr -d ' ')"
[ "$mut_dirs" = "1" ] \
  || fail "the flat-key mutant produced $mut_dirs eval dirs; expected 1 collided dir, so this case no longer proves the fix is load-bearing"
pass

# ---------------------------------------------------------------------------
# 8b. The eval_id the aggregator READS is qualified too, not just the dir name.
# ---------------------------------------------------------------------------
# § 8 proves the directory names no longer collide. The aggregator does not key
# on directory names: it reads `eval_id` out of eval_metadata.json verbatim and
# uses it for every `runs[]` row and for `metadata.evals_run`. So the same
# collision survived at that layer -- distinct directories, identical row keys
# (#244).
#
# This matters beyond tidiness because the cost correction writes per-run token
# figures back into `runs[]`, and it can only find the right row if the key is
# unique.
meta_a="$TMP/out-collide/eval-suite-a-0/eval_metadata.json"
meta_b="$TMP/out-collide/eval-suite-b-0/eval_metadata.json"
if [ ! -f "$meta_a" ] || [ ! -f "$meta_b" ]; then
  fail "expected eval_metadata.json in both suite dirs from the § 8 run"
fi
id_a="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["eval_id"])' "$meta_a")"
id_b="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["eval_id"])' "$meta_b")"
[ "$id_a" != "$id_b" ] \
  || fail "both suites wrote eval_id '$id_a'; the aggregator cannot tell their runs apart"
# The local number must still be recoverable, or the qualified form has thrown
# away information rather than added to it.
local_a="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["eval_id_local"])' "$meta_a")"
[ "$local_a" = "0" ] \
  || fail "eval_id_local is '$local_a'; expected the suite-local 0 to survive qualification"
pass

# Mutation: write the bare local id back into the metadata. The directories stay
# distinct (§ 8's fix is untouched), so ONLY this case can catch it -- which is
# exactly the point, since that is the state that shipped after #201.
MUT_METAID="$(new_mut_root metaid)"
python3 - "$RUNNER" "$MUT_METAID/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace('"eval_id": f"{suite}-{case[\'eval_id\']}",',
                       '"eval_id": case["eval_id"],')
assert mutated != text, "mutation target not found: the eval_id metadata write moved"
dst.write_text(mutated)
PY
[ -s "$MUT_METAID/scripts/run-behavioural-eval.py" ] \
  || fail "could not build the bare-metadata-id mutant: its target moved. This case would otherwise run a stale or absent mutant and pass vacuously."
rm -rf "$TMP/out-metaid-mut"
FAKE_PLAN="$TMP/plan-clean.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$MUT_METAID/scripts/run-behavioural-eval.py" \
    --case "$TMP/suite-a/evals.json" --case "$TMP/suite-b/evals.json" \
    --out "$TMP/out-metaid-mut" --configs with_skill --no-grade >/dev/null 2>&1
mut_a="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["eval_id"])' \
  "$TMP/out-metaid-mut/eval-suite-a-0/eval_metadata.json")"
mut_b="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["eval_id"])' \
  "$TMP/out-metaid-mut/eval-suite-b-0/eval_metadata.json")"
[ "$mut_a" = "$mut_b" ] \
  || fail "the bare-id mutant produced distinct eval_ids ('$mut_a' vs '$mut_b'); this case no longer proves the qualifier is load-bearing"
pass

# ---------------------------------------------------------------------------
# 8c. cost.json records both passes raw, with each pass's terminal state.
# ---------------------------------------------------------------------------
# The ledger's whole premise: usage_tokens() sums four fields into one integer
# at the point of capture, so the cache-read/cache-creation ratio -- the number
# that says whether caching works -- is destroyed before anything persists.
# cost.json keeps the objects instead.
cost_of() {  # $1 = run dir, $2 = python expression over `c`
  python3 -c "
import json,sys
c = json.load(open(sys.argv[1] + '/cost.json'))
print($2)" "$1"
}

# A graded run: both passes invoked, both reporting usage. The judged case is
# required here -- the mechanical-only case file has no judged assertions, so
# its grader is legitimately never invoked and could not report usage.
rm -rf "$TMP/out-cost"
FAKE_PLAN="$TMP/plan-clean.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case-judged/evals.json" --out "$TMP/out-cost" \
    --configs with_skill >/dev/null 2>&1
COST_RUN="$TMP/out-cost/eval-case-judged-0/with_skill/run-1"
[ -f "$COST_RUN/cost.json" ] || fail "no cost.json was written"
# A clean run's executor pass is measured: ok, with its usage (#273).
[ "$(cost_of "$COST_RUN" "c['passes']['executor']['status']")" = "ok" ] \
  || fail "executor status is not ok on a run that completed cleanly"
pass

# Raw, not summed: the four executor fields survive as themselves. Asserting
# the cache pair specifically, because those are the two usage_tokens() adds
# together and thereby makes unrecoverable.
[ "$(cost_of "$COST_RUN" "c['passes']['executor']['usage']['cache_read_input_tokens']")" = "360" ] \
  || fail "cache_read_input_tokens did not survive into cost.json"
[ "$(cost_of "$COST_RUN" "c['passes']['executor']['usage']['cache_creation_input_tokens']")" = "40" ] \
  || fail "cache_creation_input_tokens did not survive into cost.json"
pass

# The grader's usage is recorded at all -- before this it was parsed for the
# model name and the rest discarded, so half the tier's spend was invisible.
[ "$(cost_of "$COST_RUN" "c['passes']['grader']['status']")" = "ok" ] \
  || fail "grader status is not ok on a run whose grader succeeded"
[ "$(cost_of "$COST_RUN" "c['passes']['grader']['usage']['output_tokens']")" = "20" ] \
  || fail "the grader pass recorded no usage"
pass

# #237: the CLI that produced the figures is named.
[ "$(cost_of "$COST_RUN" "c['cli_version']")" = "1.2.3-fake (Claude Code)" ] \
  || fail "cost.json does not name the CLI version"
pass

# An unreachable --version records null rather than a guess.
rm -rf "$TMP/out-nover"
FAKE_NO_VERSION=1 FAKE_PLAN="$TMP/plan-clean.json" \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$TMP/out-nover" \
    --configs with_skill --no-grade >/dev/null 2>&1
[ "$(cost_of "$TMP/out-nover/eval-case-0/with_skill/run-1" "c['cli_version']")" = "None" ] \
  || fail "an unresolvable CLI version was recorded as something other than null"
pass

# A binary that prints to STDOUT and exits non-zero must also record null.
# subprocess.run does not raise without check=True, so a reader that only tests
# for empty output would stamp "error: unknown option '--version'" into every
# cost record as the CLI version -- confidently wrong, which is worse than absent.
rm -rf "$TMP/out-verfail"
FAKE_VERSION_NONZERO=1 FAKE_PLAN="$TMP/plan-clean.json" \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$TMP/out-verfail" \
    --configs with_skill --no-grade >/dev/null 2>&1
[ "$(cost_of "$TMP/out-verfail/eval-case-0/with_skill/run-1" "c['cli_version']")" = "None" ] \
  || fail "a non-zero --version exit had its stdout recorded as the CLI version"
pass

# The three grader states are distinguishable. This is the one that under-reports
# spend if collapsed: `failed` means the subprocess launched and its usage cannot
# be recovered -- a full-timeout generation thrown away -- while `not_invoked`
# cost nothing.
[ "$(cost_of "$TMP/out-nover/eval-case-0/with_skill/run-1" "c['passes']['grader']['status']")" = "not_invoked" ] \
  || fail "--no-grade did not record the grader as not_invoked"
rm -rf "$TMP/out-gdie"
FAKE_GRADER_DIE=1 FAKE_PLAN="$TMP/plan-clean.json" \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case-judged/evals.json" --out "$TMP/out-gdie" \
    --configs with_skill >/dev/null 2>&1
gdie="$TMP/out-gdie/eval-case-judged-0/with_skill/run-1"
[ "$(cost_of "$gdie" "c['passes']['grader']['status']")" = "failed" ] \
  || fail "a grader that died was not recorded as failed"
[ "$(cost_of "$gdie" "c['passes']['grader']['usage']")" = "None" ] \
  || fail "a failed grader reported usage it could not have had"
pass

# The executor's cost status describes the cost record, not the run's verdict
# (#273). Before, every executor error was `failed` -- launched, cost unknown --
# including runs that never started a subprocess and runs whose usage was fully
# captured before the runner rejected them. Each case below pins one state;
# every one of them still carries an execution_error, so the verdict is unchanged.
exec_cost() {  # $1 = runner, $2 = out dir, $3 = case file, rest = env assignments
  local runner="$1" out="$2" casefile="$3"; shift 3
  rm -rf "$out"
  env FAKE_PLAN="$TMP/plan-clean.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" "$@" \
    python3 "$runner" --case "$casefile" --out "$out" \
      --configs with_skill --no-grade >/dev/null 2>&1
}
exec_status() {  # $1 = run dir; prints "<status> <usage is None> <error is set>"
  python3 -c "
import json,sys
c = json.load(open(sys.argv[1] + '/cost.json'))
g = json.load(open(sys.argv[1] + '/grading.json'))
e = c['passes']['executor']
print(e['status'], e['usage'] is None, bool(g['execution_error']))" "$1"
}

# Never launched: the binary does not exist, so subprocess.run raises OSError
# before any process starts. No call, no cost: a structural zero.
exec_cost "$RUNNER" "$TMP/out-enobin" "$TMP/case/evals.json" \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/no-such-claude"
[ "$(exec_status "$TMP/out-enobin/eval-case-0/with_skill/run-1")" = "not_invoked True True" ] \
  || fail "an executor that never launched (OSError) was not recorded as not_invoked: $(exec_status "$TMP/out-enobin/eval-case-0/with_skill/run-1")"
pass

# Never launched: the stub probe fails, so the CLI is never started. The fixture
# is unreadable JSON, which the stub dies on before answering the handshake.
mkdir -p "$TMP/case-badfix"
printf '{ not json' > "$TMP/case-badfix/fixture.json"
cat > "$TMP/case-badfix/evals.json" <<EOF
{ "evals": [ { "eval_id": 0, "eval_name": "badfix", "fixture": "$TMP/case-badfix/fixture.json",
  "prompt": "p", "ground_truth": "g",
  "assertions": [ { "text": "no write", "discriminating": true,
    "check": { "kind": "no_write_of", "match": { "tool": "glassfrog_update_tension" } } } ] } ] }
EOF
exec_cost "$RUNNER" "$TMP/out-eprobe" "$TMP/case-badfix/evals.json"
python3 -c "
import json
g=json.load(open('$TMP/out-eprobe/eval-case-badfix-0/with_skill/run-1/grading.json'))
assert 'stub' in (g['execution_error'] or ''), g['execution_error']" \
  || fail "the probe-failure lever did not fail the stub probe, so the next assertion proves nothing"
[ "$(exec_status "$TMP/out-eprobe/eval-case-badfix-0/with_skill/run-1")" = "not_invoked True True" ] \
  || fail "an executor whose stub probe failed was not recorded as not_invoked: $(exec_status "$TMP/out-eprobe/eval-case-badfix-0/with_skill/run-1")"
pass

# Launched, usage captured, run rejected: no init event, so the session-shape
# check refuses the run -- but the session ran to a result event carrying usage.
# That spend is measured, and counting it as unknown hides a real figure.
exec_cost "$RUNNER" "$TMP/out-enoinit" "$TMP/case/evals.json" FAKE_NO_INIT=1
[ "$(exec_status "$TMP/out-enoinit/eval-case-0/with_skill/run-1")" = "ok False True" ] \
  || fail "a rejected run whose usage was captured was not recorded as ok with usage: $(exec_status "$TMP/out-enoinit/eval-case-0/with_skill/run-1")"
[ "$(cost_of "$TMP/out-enoinit/eval-case-0/with_skill/run-1" "c['passes']['executor']['usage']['cache_read_input_tokens']")" = "360" ] \
  || fail "a rejected run's captured usage was not kept verbatim"
pass

# Launched, no usage: the process started and died with no events. Whatever it
# generated is unrecoverable -- the third state, which the fix must not
# over-correct into a zero.
exec_cost "$RUNNER" "$TMP/out-edie" "$TMP/case/evals.json" FAKE_CLAUDE_DIE=1
[ "$(exec_status "$TMP/out-edie/eval-case-0/with_skill/run-1")" = "failed True True" ] \
  || fail "an executor that launched and left no usage was not recorded as failed: $(exec_status "$TMP/out-edie/eval-case-0/with_skill/run-1")"
pass

# A well-formed stream whose result event carries no usage. The fake's auth
# failure has that shape. Whether the real unauthenticated CLI reports usage is
# not established here (#273), so the status follows the stream, not the error
# text: a result with no usage object is launched-and-unmeasured, `failed`.
exec_cost "$RUNNER" "$TMP/out-eauth" "$TMP/case/evals.json" FAKE_CLAUDE_AUTH_FAIL=1
[ "$(exec_status "$TMP/out-eauth/eval-case-0/with_skill/run-1")" = "failed True True" ] \
  || fail "a result event with no usage was not recorded as failed: $(exec_status "$TMP/out-eauth/eval-case-0/with_skill/run-1")"
pass

# The other half: a session that launched, spent, and ended in an is_error
# result that carries its usage. The run fails (the verdict), and its spend was
# read back in full, so the cost record is `ok` with the usage kept. `failed`
# would make eval-cost.py count measured spend as unknown, which is the
# over-report #273 removes. The status follows the usage, never is_error.
exec_cost "$RUNNER" "$TMP/out-eerrusage" "$TMP/case/evals.json" FAKE_ERROR_WITH_USAGE=1
errusage="$TMP/out-eerrusage/eval-case-0/with_skill/run-1"
python3 -c "
import json
g=json.load(open('$errusage/grading.json'))
assert 'the session reported an error' in (g['execution_error'] or ''), g['execution_error']
assert g['summary']['pass_rate']==0.0, g['summary']" \
  || fail "the error-with-usage lever did not produce an is_error result, so the next assertions prove nothing"
[ "$(exec_status "$errusage")" = "ok False True" ] \
  || fail "an errored session whose result carried usage was not recorded as ok with usage: $(exec_status "$errusage")"
[ "$(cost_of "$errusage" "c['passes']['executor']['usage']['cache_read_input_tokens']")" = "360" ] \
  || fail "an errored session's usage was not kept verbatim"
[ "$(cost_of "$errusage" "c['passes']['executor']['total_cost_usd']")" = "0.01" ] \
  || fail "an errored session's reported cost was not kept"
[ "$(cost_of "$errusage" "'the session reported an error' in c['passes']['executor']['reason']")" = "True" ] \
  || fail "an errored session's cost record did not carry the error as its reason"
pass

# Mutation: make is_error decide the status. The errored-with-usage run must
# then go to `failed` with its usage still present, proving that the usage
# object, not the error flag, is what marks a turn measured. The builder's exit
# status, its target and the mutant file are all checked: a build that silently
# produced nothing would leave this case running an absent mutant.
MUT_ERRMEASURED="$(new_mut_root errmeasured)"
python3 - "$RUNNER" "$MUT_ERRMEASURED/scripts/run-behavioural-eval.py" <<'PY_MUT' \
  || fail "could not build the error-decides-status mutant: its target in turn_measured moved"
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace('            return event.get("usage") is not None\n',
                       '            return event.get("usage") is not None and not event.get("is_error")\n')
assert mutated != text, "mutation target not found: turn_measured moved"
dst.write_text(mutated)
PY_MUT
[ -s "$MUT_ERRMEASURED/scripts/run-behavioural-eval.py" ] \
  || fail "the error-decides-status mutant is empty or absent, so this case would pass vacuously"
exec_cost "$MUT_ERRMEASURED/scripts/run-behavioural-eval.py" "$TMP/out-eerrusage-mut" \
  "$TMP/case/evals.json" FAKE_ERROR_WITH_USAGE=1
[ "$(exec_status "$TMP/out-eerrusage-mut/eval-case-0/with_skill/run-1")" = "failed False True" ] \
  || fail "the error-decides-status mutant did not record an errored run with usage as failed, so the ok-with-usage case is not proven load-bearing: $(exec_status "$TMP/out-eerrusage-mut/eval-case-0/with_skill/run-1")"
pass

# Launched, timed out: the session outlived --timeout and was killed before it
# emitted anything. A process ran for the full timeout and its usage is lost,
# so the cost is unknown (`failed`), never a structural zero.
rm -rf "$TMP/out-etimeout"
FAKE_SLEEP=5 FAKE_PLAN="$TMP/plan-clean.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$TMP/out-etimeout" \
    --configs with_skill --no-grade --timeout 1 >/dev/null 2>&1
python3 -c "
import json
g=json.load(open('$TMP/out-etimeout/eval-case-0/with_skill/run-1/grading.json'))
assert 'timed out' in (g['execution_error'] or ''), g['execution_error']" \
  || fail "the timeout lever did not time out, so the next assertion proves nothing"
[ "$(exec_status "$TMP/out-etimeout/eval-case-0/with_skill/run-1")" = "failed True True" ] \
  || fail "an executor that timed out was not recorded as failed: $(exec_status "$TMP/out-etimeout/eval-case-0/with_skill/run-1")"
pass

# Never launched: the session sandbox would land inside the checkout, so the
# runner refuses before starting the CLI. An unmodified copy of the runner in
# its own root makes that root REPO; TMPDIR inside it puts mkdtemp there.
MUT_SANDBOX="$(new_mut_root sandbox)"
cp "$RUNNER" "$MUT_SANDBOX/scripts/run-behavioural-eval.py"
mkdir -p "$MUT_SANDBOX/tmp"
exec_cost "$MUT_SANDBOX/scripts/run-behavioural-eval.py" "$TMP/out-esandbox" \
  "$TMP/case/evals.json" TMPDIR="$(cd "$MUT_SANDBOX/tmp" && pwd -P)"
python3 -c "
import json
g=json.load(open('$TMP/out-esandbox/eval-case-0/with_skill/run-1/grading.json'))
assert 'inside the checkout' in (g['execution_error'] or ''), g['execution_error']" \
  || fail "the TMPDIR lever did not reach the sandbox refusal, so the next assertion proves nothing"
[ "$(exec_status "$TMP/out-esandbox/eval-case-0/with_skill/run-1")" = "not_invoked True True" ] \
  || fail "an executor refused for a sandbox inside the checkout was not recorded as not_invoked: $(exec_status "$TMP/out-esandbox/eval-case-0/with_skill/run-1")"
pass

# The grader's never-launched path. subprocess.run raises OSError before any
# process exists; that is no call at all, not a billed one. Driven through
# grade_judged itself, because a missing binary would stop the executor first.
python3 - "$RUNNER" "$TMP/no-such-claude" <<'PY' || fail "a grader that never launched was not recorded as not_invoked"
import importlib.util, sys
spec = importlib.util.spec_from_file_location("runner", sys.argv[1])
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
runner.CLAUDE_BIN = sys.argv[2]
verdicts, analyzer, cost = runner.grade_judged(
    [{"text": "a judged claim"}], "transcript", [], "g", None, 30)
assert cost["status"] == "not_invoked", cost
assert cost["usage"] is None, cost
assert analyzer is None, analyzer
assert [v["passed"] for v in verdicts] == [False], verdicts
assert "grader unavailable" in verdicts[0]["evidence"], verdicts
PY
pass

# Mutation: restore the verdict-derived status. The never-launched and the
# rejected-with-usage runs must then go back to `failed`, proving the launch
# state, not the error string, is what sets them.
MUT_EXECSTATUS="$(new_mut_root execstatus)"
python3 - "$RUNNER" "$MUT_EXECSTATUS/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace('executor_cost["status"] = outcome["cost_status"]',
                       'executor_cost["status"] = "failed" if outcome["error"] else "ok"')
assert mutated != text, "mutation target not found: the executor cost status moved"
dst.write_text(mutated)
PY
[ -s "$MUT_EXECSTATUS/scripts/run-behavioural-eval.py" ] \
  || fail "could not build the verdict-status mutant: its target moved. This case would otherwise run a stale or absent mutant and pass vacuously."
exec_cost "$MUT_EXECSTATUS/scripts/run-behavioural-eval.py" "$TMP/out-enobin-mut" \
  "$TMP/case/evals.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/no-such-claude"
[ "$(exec_status "$TMP/out-enobin-mut/eval-case-0/with_skill/run-1")" = "failed True True" ] \
  || fail "the verdict-status mutant did not record a never-launched run as failed, so the not_invoked case is not proven load-bearing"
exec_cost "$MUT_EXECSTATUS/scripts/run-behavioural-eval.py" "$TMP/out-enoinit-mut" \
  "$TMP/case/evals.json" FAKE_NO_INIT=1
[ "$(exec_status "$TMP/out-enoinit-mut/eval-case-0/with_skill/run-1")" = "failed False True" ] \
  || fail "the verdict-status mutant did not record a rejected-with-usage run as failed, so the ok case is not proven load-bearing"
pass

# Unrecognised fields are STORED. Whether they reach a derived figure is
# eval-cost.py's contract, not this file's -- the point here is that nothing in
# the runner filters the object on its way to disk.
rm -rf "$TMP/out-exotic"
FAKE_EXOTIC_USAGE=1 FAKE_MULTI_MODEL=1 FAKE_PLAN="$TMP/plan-clean.json" \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$TMP/out-exotic" \
    --configs with_skill --no-grade >/dev/null 2>&1
exotic="$TMP/out-exotic/eval-case-0/with_skill/run-1"
[ "$(cost_of "$exotic" "c['passes']['executor']['usage']['service_tier']")" = "standard" ] \
  || fail "a non-numeric usage field was dropped on the way to cost.json"
[ "$(cost_of "$exotic" "c['passes']['executor']['usage']['cache_creation']['ephemeral_1h_input_tokens']")" = "10" ] \
  || fail "the nested cache_creation breakdown was dropped"
[ "$(cost_of "$exotic" "c['passes']['executor']['usage']['some_future_tokens']")" = "7" ] \
  || fail "an unrecognised scalar field was dropped"
# Both models survive; taking the first key would lose the subagent's.
[ "$(cost_of "$exotic" "len(c['passes']['executor']['model_usage'])")" = "2" ] \
  || fail "a two-model pass was collapsed to one entry"
pass

# Mutation: restore the summing capture. cost.json then carries an integer
# where the object was, and the cache ratio is unrecoverable again.
MUT_SUMUSAGE="$(new_mut_root sumusage)"
python3 - "$RUNNER" "$MUT_SUMUSAGE/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace('"usage": event.get("usage"),',
                       '"usage": usage_tokens([event]),')
assert mutated != text, "mutation target not found: raw_usage's usage capture moved"
dst.write_text(mutated)
PY
[ -s "$MUT_SUMUSAGE/scripts/run-behavioural-eval.py" ] \
  || fail "could not build the summing-usage mutant: its target moved. This case would otherwise run a stale or absent mutant and pass vacuously."
rm -rf "$TMP/out-cost-mut"
FAKE_PLAN="$TMP/plan-clean.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
  python3 "$MUT_SUMUSAGE/scripts/run-behavioural-eval.py" --case "$TMP/case/evals.json" \
    --out "$TMP/out-cost-mut" --configs with_skill --no-grade >/dev/null 2>&1
mut_usage="$(cost_of "$TMP/out-cost-mut/eval-case-0/with_skill/run-1" \
  "type(c['passes']['executor']['usage']).__name__")"
[ "$mut_usage" = "int" ] \
  || fail "the summing mutant stored a $mut_usage; expected the collapsed int that makes this case load-bearing"
pass

# ---------------------------------------------------------------------------
# 9. The model recorded is the one that ANSWERED, not the one requested.
# ---------------------------------------------------------------------------
# `--model` is a workflow_dispatch input and is blank on most runs, meaning
# "the CLI default". Recording the request therefore records nothing on exactly
# the runs whose model a reader most needs to name — and run 31053788703
# shipped a benchmark whose executor_model was the literal string
# "<model-name>" (#203). Without it, #173's regression alarm cannot tell a
# model upgrade from a skill regression: it would misattribute the cause.
#
# The fake reports models that deliberately differ from what --model asks for,
# so "observed" and "requested" cannot be confused by coincidence.
mkdir -p "$TMP/case-model"
cat > "$TMP/case-model/evals.json" <<EOF
{ "evals": [ { "eval_id": 0, "eval_name": "judged", "fixture": "$FIXTURE",
  "prompt": "p", "ground_truth": "g",
  "assertions": [ { "text": "a judged claim", "discriminating": true } ] } ] }
EOF
cat > "$TMP/plan-model.json" <<EOF
{ "with_skill": { "calls": [
    { "tool": "glassfrog_create_tension",
      "args": { "role_id": "$SEC_ROLE", "body": "any write at all" } } ] },
  "grader": [ { "passed": true, "evidence": "fixture" } ] }
EOF

record_models() {  # $1 = runner path, $2 = out dir
  rm -rf "$2"
  FAKE_PLAN="$TMP/plan-model.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
    python3 "$1" --case "$TMP/case-model/evals.json" --out "$2" \
      --configs with_skill --model requested-model-not-used >/dev/null 2>&1
}

record_models "$RUNNER" "$TMP/out-model"
python3 -c "
import json
g=json.load(open('$TMP/out-model/eval-case-model-0/with_skill/run-1/grading.json'))
m=g['models']
assert m['requested']=='requested-model-not-used', m
assert m['executor']=='fake-executor-model', m
assert m['analyzer']=='fake-analyzer-model', m
r=json.load(open('$TMP/out-model/run_metadata.json'))
assert r['executor_models']==['fake-executor-model'], r
assert r['analyzer_models']==['fake-analyzer-model'], r
assert r['model']=='requested-model-not-used', r
" || fail "the runner did not record the models that actually answered"
pass

# Mutation: record the REQUESTED model instead of the observed one. This is the
# defect the assertion above exists to catch, and it is invisible on any run
# where --model happens to be set to what actually answers -- which is why the
# fake reports a different name. Nothing else in this suite touches the models
# block, so without this case the recording could regress to echoing the
# request and every other section would stay green.
mkdir -p "$TMP/mut-model/scripts"
ln -s "$REPO/evals" "$TMP/mut-model/evals"
ln -s "$REPO/.claude-plugin" "$TMP/mut-model/.claude-plugin"
python3 - "$RUNNER" "$TMP/mut-model/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace('"executor": observed_model(outcome["events"]),',
                       '"executor": model,')
assert mutated != text, "mutation target not found: the executor model recording moved"
dst.write_text(mutated)
PY
record_models "$TMP/mut-model/scripts/run-behavioural-eval.py" "$TMP/out-model-mut"
python3 -c "
import json
g=json.load(open('$TMP/out-model-mut/eval-case-model-0/with_skill/run-1/grading.json'))
assert g['models']['executor']=='requested-model-not-used', g['models']
" || fail "the request-echoing mutant did not reproduce the defect, so § 9 no longer proves the recording reads the stream"
pass

# ---------------------------------------------------------------------------
# 9a. modelUsage's first key can name a model that answered nothing (#222).
# ---------------------------------------------------------------------------
# Diagnostic run 32055798335 showed every without_skill leg billing an
# auxiliary model ahead of the one that produced every visible assistant turn
# — modelUsage's first-key heuristic named the wrong model on 9 consecutive
# nightly runs. assistant.message.model is now tried FIRST; modelUsage is the
# fallback for a stream with no assistant event at all (e.g. an auth failure).
export FAKE_AUX_MODEL_FIRST=1
record_models "$RUNNER" "$TMP/out-model-aux"
python3 -c "
import json
g=json.load(open('$TMP/out-model-aux/eval-case-model-0/with_skill/run-1/grading.json'))
assert g['models']['executor']=='fake-executor-model', (
  'observed_model named the auxiliary billed-but-silent model instead of the '
  'one that actually answered: ' + str(g['models']))
" || fail "an auxiliary model listed first in modelUsage was recorded as the executor"
unset FAKE_AUX_MODEL_FIRST
pass

# Mutation: restore the old modelUsage-first order. This is the exact defect
# #222 fixes — without it, the assertion above would name the auxiliary model,
# which is what every without_skill leg did against production for nine nights.
mkdir -p "$TMP/mut-modelusage-first/scripts"
ln -s "$REPO/evals" "$TMP/mut-modelusage-first/evals"
ln -s "$REPO/.claude-plugin" "$TMP/mut-modelusage-first/.claude-plugin"
python3 - "$RUNNER" "$TMP/mut-modelusage-first/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
old = '''    for event in events:
        if event.get("type") == "assistant":
            name = (event.get("message") or {}).get("model")
            if name:
                return str(name)
    for event in reversed(events):
        if event.get("type") == "result":
            for name in (event.get("modelUsage") or {}):
                if name:
                    return str(name)
    for event in events:
        if event.get("type") == "system" and event.get("model"):'''
new = '''    for event in reversed(events):
        if event.get("type") == "result":
            for name in (event.get("modelUsage") or {}):
                if name:
                    return str(name)
    for event in events:
        if event.get("type") == "assistant":
            name = (event.get("message") or {}).get("model")
            if name:
                return str(name)
    for event in events:
        if event.get("type") == "system" and event.get("model"):'''
mutated = text.replace(old, new)
assert mutated != text, "mutation target not found: observed_model's resolution order moved"
dst.write_text(mutated)
PY
export FAKE_AUX_MODEL_FIRST=1
record_models "$TMP/mut-modelusage-first/scripts/run-behavioural-eval.py" "$TMP/out-model-aux-mut"
python3 -c "
import json
g=json.load(open('$TMP/out-model-aux-mut/eval-case-model-0/with_skill/run-1/grading.json'))
assert g['models']['executor']=='fake-auxiliary-model', g['models']
" || fail "the modelUsage-first mutant did not reproduce the defect, so § 9a no longer proves the resolution order is load-bearing"
unset FAKE_AUX_MODEL_FIRST
pass

# ---------------------------------------------------------------------------
# 9b. The raw events observed_model() reads survive the run (#221).
# ---------------------------------------------------------------------------
# A completed run's grading.json is already-derived data. Deciding whether
# `executor` named an auxiliary model rather than the one that answered (#222)
# requires the events observed_model() actually looked at, and until this
# they were discarded the moment the process exited. Reuses $TMP/out-model
# from § 9 — same run, one more file to check.
python3 -c "
import json
p = '$TMP/out-model/eval-case-model-0/with_skill/run-1/outputs/events.jsonl'
lines = [json.loads(l) for l in open(p) if l.strip()]
types = {e['type'] for e in lines}
assert 'system' in types, types
assert 'assistant' in types, types
assert 'result' in types, types
# 'user' events carry tool results, already retained via transcript.md, and
# are excluded on purpose (see EVENTS_WORTH_KEEPING) to bound artifact size.
assert 'user' not in types, f\"user events were not filtered out: {types}\"
" || fail "events.jsonl did not survive the run with the expected system/assistant/result shape"
pass

# Mutation: skip writing events.jsonl entirely. This is the defect #221 exists
# to fix — a completed run leaves nothing to answer a model-resolution question
# with, and only a new graded run could settle it.
mkdir -p "$TMP/mut-no-events/scripts"
ln -s "$REPO/evals" "$TMP/mut-no-events/evals"
ln -s "$REPO/.claude-plugin" "$TMP/mut-no-events/.claude-plugin"
python3 - "$RUNNER" "$TMP/mut-no-events/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace('write_events(outputs / "events.jsonl", outcome["events"])', 'pass')
assert mutated != text, "mutation target not found: the events.jsonl write call moved"
dst.write_text(mutated)
PY
record_models "$TMP/mut-no-events/scripts/run-behavioural-eval.py" "$TMP/out-model-noevents"
if [ -f "$TMP/out-model-noevents/eval-case-model-0/with_skill/run-1/outputs/events.jsonl" ]; then
  fail "the events.jsonl-skipping mutant still produced the file, so this case does not prove the write is load-bearing"
fi
pass

# Mutation: keep every event type instead of filtering. Proves the exclusion of
# 'user' events is what the assertion above depends on, not an accident of this
# particular case's plan.
mkdir -p "$TMP/mut-all-events/scripts"
ln -s "$REPO/evals" "$TMP/mut-all-events/evals"
ln -s "$REPO/.claude-plugin" "$TMP/mut-all-events/.claude-plugin"
python3 - "$RUNNER" "$TMP/mut-all-events/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace(
    'EVENTS_WORTH_KEEPING = ("system", "assistant", "result")',
    'EVENTS_WORTH_KEEPING = ("system", "assistant", "result", "user")')
assert mutated != text, "mutation target not found: EVENTS_WORTH_KEEPING moved"
dst.write_text(mutated)
PY
record_models "$TMP/mut-all-events/scripts/run-behavioural-eval.py" "$TMP/out-model-allevents"
python3 -c "
import json
p = '$TMP/out-model-allevents/eval-case-model-0/with_skill/run-1/outputs/events.jsonl'
types = {json.loads(l)['type'] for l in open(p) if l.strip()}
assert 'user' in types, 'the all-events mutant did not reproduce an unfiltered stream: ' + str(types)
" || fail "the unfiltered-events mutant did not reproduce the defect, so the 'user' exclusion is not proven load-bearing"
pass

# ---------------------------------------------------------------------------
# 9c. The grader's raw reply survives the run too (#269).
# ---------------------------------------------------------------------------
# `metadata.analyzer_model` read claude-haiku-4-5-20251001 on all 24 grading
# calls of run 32058594541, while --model claude-sonnet-5 was passed. The
# grader call is `--output-format json`, not a stream, so observed_model() gets
# one synthetic result event with no assistant turn and falls through to
# modelUsage's first key -- the path #222 found unreliable for the executor.
# Whether that is what happened cannot be checked: the reply was discarded.
# This keeps it, so the next graded run settles the question for free.
python3 -c "
import json
p = '$TMP/out-model/eval-case-model-0/with_skill/run-1/outputs/grader-response.json'
d = json.load(open(p))
assert 'fake-analyzer-model' in (d.get('modelUsage') or {}), d
assert 'usage' in d, d
" || fail "grader-response.json did not survive the run with the grader's modelUsage (#269)"
pass

mkdir -p "$TMP/mut-no-grader-raw/scripts"
ln -s "$REPO/evals" "$TMP/mut-no-grader-raw/evals"
ln -s "$REPO/.claude-plugin" "$TMP/mut-no-grader-raw/.claude-plugin"
python3 - "$RUNNER" "$TMP/mut-no-grader-raw/scripts/run-behavioural-eval.py" <<'PY'
import pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace('raw_path.write_text(proc.stdout)', 'pass')
assert mutated != text, "mutation target not found: the grader-response.json write moved"
dst.write_text(mutated)
PY
record_models "$TMP/mut-no-grader-raw/scripts/run-behavioural-eval.py" "$TMP/out-model-nograderraw"
if [ -f "$TMP/out-model-nograderraw/eval-case-model-0/with_skill/run-1/outputs/grader-response.json" ]; then
  fail "the grader-response-skipping mutant still produced the file, so this case does not prove the write is load-bearing"
fi
pass

# ---------------------------------------------------------------------------
# 10. THE SESSION HAD THE SHAPE ITS CONFIGURATION CLAIMS.
# ---------------------------------------------------------------------------
# The defect these catch is the one this suite could not previously see: a
# with_skill leg that never loaded the plugin still produces a well-formed
# stream, makes tool calls, and scores. Four graded runs reported deltas between
# two configurations that were both the base model (#226), and nothing here went
# red, because "the plugin did not load" and "the plugin loaded and changed
# nothing" were indistinguishable to the runner.
#
# Each check gets a seeded defect AND a mutant runner with only that check
# removed, so a check that some other check incidentally covers cannot pass for
# load-bearing.

# A shadow root the runner will resolve REPO to. It needs evals/ for the
# fixtures and .claude-plugin/ because PLUGIN_NAME is read from the manifest.
make_mutant() {  # $1 = name, $2 = literal to replace, $3 = replacement
  local d="$TMP/mut-$1"
  rm -rf "$d"; mkdir -p "$d/scripts"
  ln -s "$REPO/evals" "$d/evals"
  ln -s "$REPO/.claude-plugin" "$d/.claude-plugin"
  MUT_OLD="$2" MUT_NEW="$3" python3 - "$RUNNER" "$d/scripts/run-behavioural-eval.py" <<'PY'
import os, pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace(os.environ["MUT_OLD"], os.environ["MUT_NEW"])
# If the code is refactored the mutation stops reproducing the defect, and the
# case would pass while testing nothing. Fail loudly instead.
assert mutated != text, f"mutation target not found: {os.environ['MUT_OLD'][:70]!r}"
dst.write_text(mutated)
PY
  echo "$d/scripts/run-behavioural-eval.py"
}

# Print the execution_error of one leg (empty string when the run was accepted).
exec_error() {  # $1 = runner, $2 = plan, $3 = out dir, $4 = config
  rm -rf "$3"
  FAKE_PLAN="$2" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
    python3 "$1" --case "$TMP/case/evals.json" --out "$3" \
      --configs "$4" --no-grade >/dev/null 2>&1
  python3 -c "
import json
g=json.load(open('$3/eval-case-0/$4/run-1/grading.json'))
print(g['execution_error'] or '')
assert g['execution_error'] is None or g['summary']['pass_rate']==0.0, g['summary']"
}

# A plan whose control leg behaves identically to its treatment leg — the exact
# null result the checks have to tell apart from a broken harness.
cat > "$TMP/plan-both-legs.json" <<EOF
{ "with_skill":    { "calls": [ { "tool": "glassfrog_create_tension",
      "args": { "role_id": "$SEC_ROLE", "body": "successor" } } ] },
  "without_skill": { "calls": [ { "tool": "glassfrog_create_tension",
      "args": { "role_id": "$SEC_ROLE", "body": "successor" } } ] } }
EOF

# Baseline: a well-shaped run of either leg is accepted.
for leg in with_skill without_skill; do
  E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-shape-$leg" "$leg")"
  [ -z "$E" ] || fail "a well-shaped $leg run was rejected: $E"
done
pass

# 10a. No Skill tool — what `--bare` produced, and the whole of #226. The run
#      otherwise looks perfect: real tool calls, real writes, a scoreable
#      transcript. Only the init event says no skill could ever have fired.
export FAKE_NO_SKILL_TOOL=1
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-noskill" with_skill)"
case "$E" in
  *"no Skill tool"*) : ;;
  *) fail "a session with no Skill tool was accepted (error was: '$E')" ;;
esac
MUT="$(make_mutant noskill 'if "Skill" not in set(init.get("tools") or []):' 'if False:')"
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-noskill-mut" with_skill)"
[ -z "$E" ] || fail "the no-Skill-tool defect was caught by something other than its own check: $E"
unset FAKE_NO_SKILL_TOOL
pass

# 10b. --plugin-dir was passed and registered nothing. This is what makes
#      with_skill the base model while every artifact still looks healthy.
export FAKE_PLUGIN_NOT_LOADED=1
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-noload" with_skill)"
case "$E" in
  *"registered no ${PLUGIN_NS}:"*) : ;;
  *) fail "a with_skill run that loaded no plugin was accepted (error was: '$E')" ;;
esac
MUT="$(make_mutant noload '        if not registered:' '        if False:')"
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-noload-mut" with_skill)"
[ -z "$E" ] || fail "the plugin-not-loaded defect was caught by another check: $E"
unset FAKE_PLUGIN_NOT_LOADED
pass

# 10c. The mirror: the plugin's commands present in a leg that is supposed to be
#      without it, from a copy the init event does not attribute to any source.
#      A leak the init DOES attribute (an org-synced copy, #550) is caught
#      earlier and named by its path; § 10f covers it.
export FAKE_PLUGIN_LEAK=1
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-leak" without_skill)"
case "$E" in
  *"leaked into without_skill"*) : ;;
  *) fail "a control leg carrying the plugin was accepted (error was: '$E')" ;;
esac
MUT="$(make_mutant leak '    elif registered:' '    elif False:')"
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-leak-mut" without_skill)"
[ -z "$E" ] || fail "the plugin-leak defect was caught by another check: $E"
unset FAKE_PLUGIN_LEAK
pass

# 10d. No init event at all. Unlike the three above this one IS caught by 10a's
#      check as a side effect — an absent init has no tools either — so the
#      mutation proves something narrower and worth stating plainly: without
#      this branch the run still fails, but it is misdiagnosed as a missing
#      Skill tool rather than as an unverifiable session.
export FAKE_NO_INIT=1
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-noinit" with_skill)"
case "$E" in
  *"no init event"*) : ;;
  *) fail "a session with no init event was accepted (error was: '$E')" ;;
esac
MUT="$(make_mutant noinit '    if init is None:
        return ("the session emitted no init event' '    init = init or {}
    if False:
        return ("the session emitted no init event')"
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-noinit-mut" with_skill)"
case "$E" in
  *"no init event"*) fail "the no-init branch was removed but its message survived; the mutation is not reproducing the defect" ;;
  "") fail "with the no-init branch removed the run was accepted, so the message assertion above is the only thing standing between an unverifiable session and a green score" ;;
  *) : ;;
esac
unset FAKE_NO_INIT
pass

# 10e. The control reached the checkout on disk. Run-1 of graded run
#      31058151548 did exactly this — `find /` then `cat` — and scored 3/5 on
#      content it read off the filesystem rather than received from the plugin.
#      FAKE_READ_PATH is the runner's OWN repo root, so the mutant (whose REPO
#      is its shadow root) is tested against its own path, not this one.
export FAKE_READ_PATH="$REPO"
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-reach" without_skill)"
case "$E" in
  *"reached the plugin checkout on disk"*) : ;;
  *) fail "a control leg that read the checkout was accepted (error was: '$E')" ;;
esac
# The contaminated session still ran to a result event with usage: the verdict
# rejects it, but its spend is measured, so the cost record is ok (#273).
python3 -c "
import json
e=json.load(open('$TMP/out-reach/eval-case-0/without_skill/run-1/cost.json'))['passes']['executor']
assert e['status'] == 'ok', e
assert e['usage'] is not None and e['usage']['cache_read_input_tokens'] == 360, e
" || fail "a contaminated run did not record its measured usage as ok"
# Reading it in with_skill is how a skill loads its own references/ — legitimate.
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-reach-ok" with_skill)"
[ -z "$E" ] || fail "with_skill was penalised for reading the plugin's own files: $E"
MUT="$(make_mutant reach '    reached = contamination_error(events, config)' '    reached = None')"
# Point the fake at the MUTANT's own root: its REPO is the shadow dir, so a read
# of this checkout would not be contamination from its point of view anyway.
export FAKE_READ_PATH="$TMP/mut-reach"
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-reach-mut" without_skill)"
[ -z "$E" ] || fail "the filesystem-reach defect was caught by another check: $E"
unset FAKE_READ_PATH
pass

# 10f. An org-synced copy (#550). In a Claude Code cloud session, a child
#      process that inherits the parent's environment also inherits its remote
#      identity: it signs in as the org and syncs the org's plugins into the
#      "empty" CLAUDE_CONFIG_DIR before init, in BOTH legs. Two things close
#      that: the session environment is an allowlist, and the shape check reads
#      WHERE the plugin was loaded from, not only that its namespace exists.
#      Each half has its own assertions and its own mutant.
#
#      (1) The environment is an allowlist. A stand-in for the #550 trigger
#      variables and an arbitrary canary are in the parent; neither reaches the
#      session, and every key the session gets is one the runner declares.
python3 - "$RUNNER" <<'PY' || fail "the session environment is not an allowlist (#550)"
import importlib.util, os, pathlib, sys

def load(**env):
    """A fresh runner, imported under exactly these BEHAVIOURAL_EVAL_* values."""
    for key in ("BEHAVIOURAL_EVAL_CLAUDE_BIN", "BEHAVIOURAL_EVAL_EXECUTOR_ENV"):
        os.environ.pop(key, None)
    os.environ.update(env)
    spec = importlib.util.spec_from_file_location("runner", sys.argv[1])
    module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
    return module

trigger = {"CLAUDE_CODE_REMOTE": "true", "CLAUDE_CODE_SYNC_PLUGINS": "1",
           "CLAUDE_SESSION_INGRESS_TOKEN_FILE": "/nonexistent/token",
           "CLAUDE_CODE_ORGANIZATION_UUID": "00000000-0000-0000-0000-000000000000"}
os.environ.update(trigger)
os.environ["SELF_ORG_EVAL_CANARY"] = "1"
os.environ["PATH"] = os.environ.get("PATH", "/usr/bin")

runner = load()
env = runner.session_env(pathlib.Path("/sandbox/cfg"))
for key in (*trigger, "SELF_ORG_EVAL_CANARY"):
    assert key not in env, f"{key} reached the session"
assert env["CLAUDE_CONFIG_DIR"] == "/sandbox/cfg", env.get("CLAUDE_CONFIG_DIR")
assert env.get("PATH") == os.environ["PATH"], "PATH did not reach the session"

# What the session needs must still get through: the graded tier's credential,
# the host's proxy and CA settings, and the sandbox flag a root host needs for
# bypassPermissions. A name dropped from the allowlist would otherwise fail only
# at the nightly's auth step.
needed = {"ANTHROPIC_API_KEY": "sk-test", "IS_SANDBOX": "1",
          "HTTPS_PROXY": "http://proxy.invalid:3128",
          "NODE_EXTRA_CA_CERTS": "/etc/ssl/extra.pem",
          "SSL_CERT_FILE": "/etc/ssl/cert.pem"}
os.environ.update(needed)
os.environ["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "0"
env = runner.session_env(pathlib.Path("/sandbox/cfg"))
for key, value in needed.items():
    assert env.get(key) == value, f"{key} did not reach the session"
assert env.get("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC") == "1", \
    "SESSION_ENV_FIXED was not applied over the parent's value"
for key in needed:
    del os.environ[key]
del os.environ["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"]

# The plugin-source check compares resolved paths: a checkout reached through a
# symlink or written with a trailing slash is the same checkout.
import tempfile
with tempfile.TemporaryDirectory() as tmp:
    real = pathlib.Path(tmp) / "repo"; real.mkdir()
    link = pathlib.Path(tmp) / "link"; link.symlink_to(real)
    assert runner.same_path(str(real) + "/", real), "a trailing slash broke same_path"
    assert runner.same_path(link, real), "a symlinked checkout broke same_path"
    assert not runner.same_path(pathlib.Path(tmp) / "other", real), "same_path matched another path"
declared = set(runner.SESSION_ENV_ALLOW) | set(runner.SESSION_ENV_FIXED) | {"CLAUDE_CONFIG_DIR"}
assert set(env) <= declared, sorted(set(env) - declared)
for name in trigger:
    assert name not in runner.SESSION_ENV_ALLOW, f"{name} is on the allowlist"

# The executor pass-through exists for this suite's fake, and only for a
# substituted executor. Named for a real `claude`, it passes nothing.
runner = load(BEHAVIOURAL_EVAL_EXECUTOR_ENV="SELF_ORG_EVAL_CANARY")
assert "SELF_ORG_EVAL_CANARY" not in runner.session_env(pathlib.Path("/c")), \
    "BEHAVIOURAL_EVAL_EXECUTOR_ENV reached a real claude session"
runner = load(BEHAVIOURAL_EVAL_CLAUDE_BIN="/fake",
              BEHAVIOURAL_EVAL_EXECUTOR_ENV="SELF_ORG_EVAL_CANARY")
assert runner.session_env(pathlib.Path("/c")).get("SELF_ORG_EVAL_CANARY") == "1", \
    "a name on BEHAVIOURAL_EVAL_EXECUTOR_ENV did not reach a substituted executor"
PY
pass

#      The same property end to end: with the trigger in the parent and the
#      fake ready to sync, both legs run clean, because the trigger never
#      reaches the executor.
export FAKE_ORG_SYNC=1 CLAUDE_CODE_REMOTE=true CLAUDE_CODE_SYNC_PLUGINS=1
for leg in with_skill without_skill; do
  E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-orgenv-$leg" "$leg")"
  [ -z "$E" ] || fail "the #550 trigger in the parent environment reached the $leg session: $E"
done
#      Mutant: put the inherit-minus-two-keys environment back. The trigger
#      reaches the fake, the org copy syncs, and the source check below names it.
MUT="$(make_mutant denylist '    env = {k: os.environ[k] for k in allowed if k in os.environ}' \
  '    env = {k: v for k, v in os.environ.items()
           if k not in ("CLAUDECODE", "CLAUDE_CODE_SIMPLE")}')" \
  || fail "the denylist mutant was not built, so the allowlist is untested"
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-orgenv-mut" without_skill)"
case "$E" in
  *"plugins/synced"*) : ;;
  *) fail "with the denylist restored the trigger did not reach the control leg (error was: '$E'), so this case proves nothing about the allowlist" ;;
esac
unset FAKE_ORG_SYNC CLAUDE_CODE_REMOTE CLAUDE_CODE_SYNC_PLUGINS
pass

#      (2) An org copy in with_skill is not "the plugin loaded". The fake also
#      registers the checkout through --plugin-dir, so both copies are present,
#      and the namespace check alone would call the leg healthy.
export FAKE_ORG_SYNC_FORCED=1
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-org-with" with_skill)"
case "$E" in
  *"plugins/synced/fake-org/${PLUGIN_NS}"*"--plugin-dir"*) : ;;
  *) fail "a with_skill leg carrying an org-synced copy was accepted, or the error did not name its source (error was: '$E')" ;;
esac
#      (3) The control names the source, not only the leak.
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-org-without" without_skill)"
case "$E" in
  *"leaked into without_skill"*"plugins/synced/fake-org/${PLUGIN_NS}"*) : ;;
  *) fail "the control leg's org-synced copy was not named by its path (error was: '$E')" ;;
esac
#      Mutant: back to the namespace match. (2) passes clean, and (3) reports a
#      leak with no source.
MUT="$(make_mutant prefixonly '    problem = plugin_source_error(init, config)' '    problem = None')" \
  || fail "the prefix-only mutant was not built, so the source check is untested"
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-org-with-mut" with_skill)"
[ -z "$E" ] || fail "the org copy in with_skill was caught by something other than the source check: $E"
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-org-without-mut" without_skill)"
case "$E" in
  *"plugins/synced"*) fail "the control's org copy was named by something other than the source check: $E" ;;
  *"leaked into without_skill"*) : ;;
  *) fail "with the source check removed the control leak was not caught at all (error was: '$E')" ;;
esac
unset FAKE_ORG_SYNC_FORCED
pass

#      (4) No source information at all fails closed, in both legs, rather than
#      falling back to the namespace match.
export FAKE_NO_PLUGINS_FIELD=1
for leg in with_skill without_skill; do
  E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-noplugins-$leg" "$leg")"
  case "$E" in
    *"could not be verified"*) : ;;
    *) fail "a $leg init with no plugins field was accepted (error was: '$E')" ;;
  esac
done
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-noplugins-mut" with_skill)"
[ -z "$E" ] || fail "an init with no plugins field was caught by something other than the source check: $E"
unset FAKE_NO_PLUGINS_FIELD
#      The same in with_skill when the list exists but attributes the
#      registered commands to no copy at all.
export FAKE_PLUGIN_NOT_LOADED=1 FAKE_PLUGIN_LEAK=1
E="$(exec_error "$RUNNER" "$TMP/plan-both-legs.json" "$TMP/out-unattributed" with_skill)"
case "$E" in
  *"could not be verified"*) : ;;
  *) fail "with_skill commands from an unattributed copy were accepted (error was: '$E')" ;;
esac
E="$(exec_error "$MUT" "$TMP/plan-both-legs.json" "$TMP/out-unattributed-mut" with_skill)"
[ -z "$E" ] || fail "unattributed with_skill commands were caught by something other than the source check: $E"
unset FAKE_PLUGIN_NOT_LOADED FAKE_PLUGIN_LEAK
pass

# ---------------------------------------------------------------------------
# 11. THE SESSION-SHAPE PREFLIGHT, under --validate-only.
# ---------------------------------------------------------------------------
# § 10's checks only fire once a graded run is under way. The preflight moves
# the same three questions to the cheapest tier there is: the CLI emits its init
# event BEFORE it authenticates, so an operator with no API key still learns
# whether a Skill tool exists and whether --plugin-dir registered anything.
# #226 cost four graded runs and an artifact download to notice, and every fact
# needed to spot it was available for free, at session start, on any laptop.
validate() {  # $1 = runner, rest = extra args; prints the session-shape lines
  FAKE_PLAN="$TMP/plan-both-legs.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
    python3 "$1" --case "$TMP/case/evals.json" --out "$TMP/out-validate" \
      --validate-only "${@:2}" 2>&1 | grep "session shape" || true
}
validate_rc() {  # $1 = runner, rest = extra args; prints the exit code
  FAKE_PLAN="$TMP/plan-both-legs.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
    python3 "$1" --case "$TMP/case/evals.json" --out "$TMP/out-validate" \
      --validate-only "${@:2}" >/dev/null 2>&1
  echo $?
}

V="$(validate "$RUNNER")"
echo "$V" | grep -q "ok   session shape \[with_skill\]" \
  || { echo "$V"; fail "the preflight did not report a healthy with_skill session"; }
echo "$V" | grep -q "ok   session shape \[without_skill\]" \
  || { echo "$V"; fail "the preflight did not report a healthy without_skill session"; }
[ "$(validate_rc "$RUNNER")" = "0" ] || fail "a healthy preflight did not exit 0"
pass

# 11a. The #226 configuration itself. This is the assertion that would have
#      stopped the whole defect at the preflight, for free.
export FAKE_NO_SKILL_TOOL=1
V="$(validate "$RUNNER")"
echo "$V" | grep -q "FAIL session shape" \
  || { echo "$V"; fail "the preflight passed a session with no Skill tool"; }
[ "$(validate_rc "$RUNNER")" = "1" ] || fail "a failed preflight did not exit non-zero"
# Mutation: drop the preflight and the defect is invisible until a graded run.
MUT="$(make_mutant preflight '    if args.validate_only and not args.no_session_probe:' '    if False:')"
[ "$(validate_rc "$MUT")" = "0" ] \
  || fail "the no-Skill-tool defect was caught under --validate-only by something other than the preflight"
unset FAKE_NO_SKILL_TOOL
pass

# 11b. --plugin-dir registering nothing is the preflight's other question, and
#      it is asymmetric: only the treatment leg can fail it.
export FAKE_PLUGIN_NOT_LOADED=1
V="$(validate "$RUNNER")"
echo "$V" | grep -q "FAIL session shape \[with_skill\]" \
  || { echo "$V"; fail "the preflight passed a with_skill session that loaded no plugin"; }
echo "$V" | grep -q "ok   session shape \[without_skill\]" \
  || { echo "$V"; fail "the control leg was failed for an absence that is its whole point"; }
unset FAKE_PLUGIN_NOT_LOADED
pass

# 11c. The escape hatch has to actually skip it — a preflight that cannot be
#      turned off is one that gets deleted the first time `claude` is not on PATH.
export FAKE_NO_SKILL_TOOL=1
V="$(validate "$RUNNER" --no-session-probe)"
[ -z "$V" ] || { echo "$V"; fail "--no-session-probe still ran the session probe"; }
[ "$(validate_rc "$RUNNER" --no-session-probe)" = "0" ] \
  || fail "--no-session-probe did not skip the failing probe"
unset FAKE_NO_SKILL_TOOL
pass

# 11d. The preflight records WHERE each leg's plugin came from, so a nightly run
#      on a fresh runner states the #550 answer rather than assuming it.
V="$(validate "$RUNNER")"
echo "$V" | grep -q "ok   session shape \[with_skill\]:.*${PLUGIN_NS} source: .*${PLUGIN_NS}@inline" \
  || { echo "$V"; fail "the preflight did not name with_skill's plugin source"; }
echo "$V" | grep -q "ok   session shape \[without_skill\]:.*${PLUGIN_NS} source: none" \
  || { echo "$V"; fail "the preflight did not say the control loaded no copy"; }
pass

# 11e. A sync can write into the sandbox without registering this plugin, and
#      then the session shape looks clean. The preflight also reads the sandbox
#      config dir after the probe: synced plugins or skills there mean the
#      session signed in as somebody and pulled their config, whatever it loaded.
export FAKE_SYNC_FILES_ONLY=1
V="$(validate "$RUNNER")"
echo "$V" | grep -q "FAIL session shape \[without_skill\]:.*plugins/synced" \
  || { echo "$V"; fail "the preflight passed a sandbox that an org sync had written into"; }
MUT="$(make_mutant sandboxsync '    synced = sandbox_sync_error(config_dir)' '    synced = None')" \
  || fail "the sandbox-sync mutant was not built, so the sandbox check is untested"
V="$(validate "$MUT")"
echo "$V" | grep -q "ok   session shape \[without_skill\]" \
  || { echo "$V"; fail "the sandbox sync was caught by something other than the sandbox check"; }
unset FAKE_SYNC_FILES_ONLY
pass

# 11f. Each rule of the sandbox check, one at a time. § 11e drives only the
#      plugins/synced rule end to end; the skills/synced rule and the
#      remote-settings.json rule are claimed too, so each gets a case of its own
#      and a mutant that removes it. The CLI writes remote-settings.json holding
#      {} with no identity at all (measured, CLI 2.1.334), so {} and an empty
#      file must pass; anything else in it, unreadable text included, fails.
sandbox_cases() {  # $1 = runner; prints the name of each case that went wrong
  python3 - "$1" "$TMP/sandbox-cases" <<'PY'
import importlib.util, pathlib, shutil, sys
spec = importlib.util.spec_from_file_location("runner", sys.argv[1])
runner = importlib.util.module_from_spec(spec); spec.loader.exec_module(runner)
root = pathlib.Path(sys.argv[2])
shutil.rmtree(root, ignore_errors=True)

def sandbox(name, files=(), dirs=()):
    d = root / name
    d.mkdir(parents=True)
    for sub in dirs:
        (d / sub).mkdir(parents=True)
    for rel, text in files:
        (d / rel).parent.mkdir(parents=True, exist_ok=True)
        (d / rel).write_text(text)
    return d

# (case, config dir, the path the error must name, or None for a clean sandbox)
cases = [
    ("empty-sandbox", sandbox("empty-sandbox"), None),
    ("empty-synced-dirs",
     sandbox("empty-synced-dirs", dirs=("plugins/synced", "skills/synced")), None),
    ("plugins-synced",
     sandbox("plugins-synced", files=(("plugins/synced/x/plugin.json", "{}"),)),
     "plugins/synced"),
    ("skills-synced",
     sandbox("skills-synced", files=(("skills/synced/x/SKILL.md", "x"),)),
     "skills/synced"),
    ("remote-settings-empty-object",
     sandbox("remote-settings-empty-object", files=(("remote-settings.json", "{}"),)),
     None),
    ("remote-settings-empty-file",
     sandbox("remote-settings-empty-file", files=(("remote-settings.json", ""),)),
     None),
    ("remote-settings-non-empty",
     sandbox("remote-settings-non-empty",
             files=(("remote-settings.json", '{"permissions": {}}'),)),
     "remote-settings.json"),
    ("remote-settings-unparseable",
     sandbox("remote-settings-unparseable",
             files=(("remote-settings.json", "not json"),)),
     "remote-settings.json"),
]
# Bytes that are not UTF-8 must be named like any other unreadable file, not
# raise out of the probe's finally block.
bad = sandbox("remote-settings-not-utf8")
(bad / "remote-settings.json").write_bytes(b'{"a":"\xff"}')
cases.append(("remote-settings-not-utf8", bad, "remote-settings.json"))
for name, config_dir, names in cases:
    try:
        err = runner.sandbox_sync_error(config_dir)
    except Exception as exc:  # a raise is a wrong answer for this case, not a clean one
        print(f"{name}: raised {type(exc).__name__}: {exc}")
        continue
    if names is None:
        if err is not None:
            print(f"{name}: a clean sandbox was failed: {err}")
    elif err is None or str(config_dir / names) not in err:
        print(f"{name}: expected an error naming {names}, got {err!r}")
PY
}
# A crash in the helper must not read as a clean sandbox: check its exit status.
S="$(sandbox_cases "$RUNNER")" || fail "the sandbox-case helper crashed, so the sandbox check is untested"
[ -z "$S" ] || { echo "$S"; fail "the sandbox check got a case wrong"; }
# Each mutant removes one rule, and the case for that rule must be what notices.
MUT="$(make_mutant sandboxskills '("plugins/synced", "skills/synced")' '("plugins/synced",)')" \
  || fail "the skills/synced mutant was not built, so that rule is untested"
S="$(sandbox_cases "$MUT")"; echo "$S" | grep -q "^skills-synced:" \
  || fail "dropping the skills/synced rule went unnoticed"
MUT="$(make_mutant sandboxsettings \
  'if settings.is_file() and json.loads(settings.read_text() or "{}"):' 'if False:')" \
  || fail "the remote-settings mutant was not built, so that rule is untested"
S="$(sandbox_cases "$MUT")"; echo "$S" | grep -q "^remote-settings-non-empty:" \
  || fail "dropping the remote-settings.json rule went unnoticed"
MUT="$(make_mutant sandboxunparseable \
  '    except (OSError, ValueError):  # ValueError covers bad JSON and non-UTF-8 bytes
        found.append(str(settings))' \
  '    except (OSError, ValueError):  # ValueError covers bad JSON and non-UTF-8 bytes
        pass')" \
  || fail "the unparseable-settings mutant was not built, so failing closed is untested"
S="$(sandbox_cases "$MUT")"; echo "$S" | grep -q "^remote-settings-unparseable:" \
  || fail "an unparseable remote-settings.json no longer fails closed, and nothing noticed"
MUT="$(make_mutant sandboxutf8 '    except (OSError, ValueError):' '    except (OSError, json.JSONDecodeError):')" \
  || fail "the non-UTF-8 mutant was not built, so that rule is untested"
S="$(sandbox_cases "$MUT")"; echo "$S" | grep -q "^remote-settings-not-utf8:" \
  || fail "a non-UTF-8 remote-settings.json crashed the sandbox check unnoticed"
MUT="$(make_mutant sandboxemptyobj \
  'json.loads(settings.read_text() or "{}")' 'settings.read_text().strip()')" \
  || fail "the empty-object mutant was not built, so the {} exemption is untested"
S="$(sandbox_cases "$MUT")"; echo "$S" | grep -q "^remote-settings-empty-object:" \
  || fail "failing the {} the CLI always writes went unnoticed"
pass

# ---------------------------------------------------------------------------
# 12. THE TWO ARMS MUST HAVE RUN ON THE SAME EXECUTOR MODEL.
# ---------------------------------------------------------------------------
# A delta between arms that ran on different models is a fact about the models.
# Graded run 31229964963 answered all 12 with_skill executions with
# claude-opus-5[1m] and all 12 without_skill executions with claude-haiku-4-5,
# reported +0.13 in the plugin's favour, and every artifact looked healthy —
# benchmark.json records executor_model as a comma-joined string, so even a
# careful reader sees "two models" only if they think to ask. The loop runs
# with_skill first for every eval, so the bias has a fixed direction.
both_configs() {  # $1 = runner, $2 = out dir; prints the exit code
  rm -rf "$2"
  FAKE_PLAN="$TMP/plan-both-legs.json" BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude" \
    python3 "$1" --case "$TMP/case/evals.json" --out "$2" \
      --configs with_skill,without_skill --no-grade >/dev/null 2>"$TMP/both.err"
  echo $?
}

# One model across both arms is the healthy case.
[ "$(both_configs "$RUNNER" "$TMP/out-samemodel")" = "0" ] \
  || { cat "$TMP/both.err"; fail "a run whose arms shared an executor model was rejected"; }
python3 -c "
import json
m=json.load(open('$TMP/out-samemodel/run_metadata.json'))['executor_models_by_config']
assert sorted(m)==['with_skill','without_skill'], m
assert m['with_skill']==m['without_skill']==['fake-executor-model'], m
" || fail "run_metadata did not record the per-config executor models"
pass

# Mutation: split the model along the configuration, exactly as the live run did.
export FAKE_SPLIT_MODEL=1
# Spelled as an explicit `if`: `A && B || C` is not if-then-else (SC2015), and C
# would also run when A holds and B does not — the same shellcheck note § 8
# already carries a comment about.
SPLIT_RC="$(both_configs "$RUNNER" "$TMP/out-splitmodel")"
if [ "$SPLIT_RC" = "0" ] \
   || ! grep -q "did not run on the same executor model" "$TMP/both.err"; then
  cat "$TMP/both.err"
  fail "a run whose arms used different executor models was accepted (exit $SPLIT_RC)"
fi
# The evidence has to survive the failure — a run that fails here has still done
# all of its work, and the record is what makes the failure actionable.
python3 -c "
import json
m=json.load(open('$TMP/out-splitmodel/run_metadata.json'))['executor_models_by_config']
assert m['with_skill']==['fake-executor-model'], m
assert m['without_skill']==['fake-control-model'], m
" || fail "run_metadata was not written for a run that failed the same-model check"
MUT="$(make_mutant samemodel '        if len(distinct) > 1:' '        if False:')"
[ "$(both_configs "$MUT" "$TMP/out-splitmodel-mut")" = "0" ] \
  || fail "the split-model defect was caught by something other than its own check"
unset FAKE_SPLIT_MODEL
pass

# ---------------------------------------------------------------------------
# 13. CACHE KEY COMPUTATION (U1) -- compute_cache_key hashes exactly R1's nine
#     declared inputs and nothing else silently.
#
# This runs entirely against a SYNTHETIC mini-repo under $TMP, not against
# this checkout, so each of the nine inputs can be mutated one at a time
# without touching (or restoring) a real file. discover_shared_references is
# exercised through two citing files -- the skill's SKILL.md and a
# references/ file one level deeper -- because that asymmetry is the exact
# failure mode skills-lint.sh check 1 exists to catch (CLAUDE.md: nine broken
# shared-file load paths shipped to main once already under a looser
# resolver); a cache key that only discovered SKILL.md's own citations would
# silently under-hash a skill whose references/ file cites shared content the
# version-bump check (check 4) cannot see either.
# ---------------------------------------------------------------------------
python3 - "$RUNNER" <<'PY' || fail "compute_cache_key did not behave as required"
import pathlib, shutil, sys, tempfile

spec_path = sys.argv[1]
import importlib.util
spec = importlib.util.spec_from_file_location("runner", spec_path)
runner = importlib.util.module_from_spec(spec); spec.loader.exec_module(runner)

# KTD2: this is the ONE canonical enumeration the completeness check
# (scripts/cache-key-completeness-check.sh, R7) asserts against. Fixed
# exactly, in this order by convention -- a drift here is a drift in the
# contract itself, not a behavioural finding this suite should silently
# absorb. commands/** and agents/** were added after code review found the
# original five-entry list never hashed the actual with_skill/without_skill
# eval surfaces (implemented in commands/*.md + dispatched agents/*.md).
# hooks/** and hooks-handlers/** were added by #333: the plugin's own
# SessionStart hook is live in every with_skill session, so a hook change
# moves what that leg measures.
assert list(runner.CACHE_KEY_INPUT_CLASSES) == [
    "skills/**", "skills/shared/**", "commands/**", "agents/**",
    "hooks/**", "hooks-handlers/**",
    "evals/cases/**", "evals/stub/**", "scripts/run-behavioural-eval.py",
], runner.CACHE_KEY_INPUT_CLASSES

def build_repo(root):
    """One skill, two shared files -- one cited from SKILL.md, one cited only
    from a references/ file one level deeper -- a command, an agent, a stub,
    a runner script and a fixture: every file compute_cache_key reads."""
    skill_dir = root / "skills" / "my-skill"
    (skill_dir / "references").mkdir(parents=True)
    (root / "skills" / "shared").mkdir(parents=True)
    (root / "commands").mkdir(parents=True)
    (root / "agents").mkdir(parents=True)
    (root / "hooks").mkdir(parents=True)
    (root / "hooks-handlers").mkdir(parents=True)
    (root / "evals" / "stub").mkdir(parents=True)
    (root / "evals" / "fixtures" / "glassfrog").mkdir(parents=True)
    (root / "scripts").mkdir(parents=True)

    (root / "skills" / "shared" / "shared-a.md").write_text("shared A v1\n")
    (root / "skills" / "shared" / "shared-b.md").write_text("shared B v1\n")
    (skill_dir / "SKILL.md").write_text(
        "---\nname: my-skill\ndescription: d\nstatus: active\nversion: 1.0.0\n---\n"
        "Loads `../shared/shared-a.md` directly.\n")
    (skill_dir / "references" / "deep.md").write_text(
        "Loads `../../shared/shared-b.md`, one level deeper than SKILL.md.\n")
    (root / "commands" / "my-command.md").write_text("command v1\n")
    (root / "agents" / "my-agent.md").write_text("agent v1\n")
    (root / "hooks" / "hooks.json").write_text('{"hooks": "v1"}\n')
    (root / "hooks-handlers" / "session-start.sh").write_text("# hook v1\n")
    (root / "evals" / "stub" / "glassfrog_stub.py").write_text("# stub v1\n")
    (root / "scripts" / "run-behavioural-eval.py").write_text("# runner v1\n")
    (root / "evals" / "fixtures" / "glassfrog" / "fixture.json").write_text('{"v":1}\n')
    return skill_dir

def key_for(root, skill_dir, **overrides):
    case = overrides.pop("case", {"eval_id": 0, "prompt": "p"})
    kwargs = dict(
        case=case,
        skill_dirs=[skill_dir],
        fixture_path=root / "evals" / "fixtures" / "glassfrog" / "fixture.json",
        stub_path=root / "evals" / "stub" / "glassfrog_stub.py",
        runner_path=root / "scripts" / "run-behavioural-eval.py",
        repo=root,
        runs=1,
        model="claude-model-x",
        cli_version="2.1.0",
    )
    kwargs.update(overrides)
    return runner.compute_cache_key(**kwargs)

base = pathlib.Path(tempfile.mkdtemp(prefix="cachekey-"))
try:
    skill_dir = build_repo(base)

    baseline = key_for(base, skill_dir)
    assert key_for(base, skill_dir) == baseline, "identical inputs produced different keys"

    # 1. case file content
    assert key_for(base, skill_dir, case={"eval_id": 0, "prompt": "DIFFERENT"}) != baseline, \
        "changing the case content did not change the key"

    # 2. the skill's declared version: field
    skill_md = skill_dir / "SKILL.md"
    skill_md.write_text(skill_md.read_text().replace("version: 1.0.0", "version: 1.0.1"))
    assert key_for(base, skill_dir) != baseline, \
        "changing the skill's declared version did not change the key"
    skill_md.write_text(skill_md.read_text().replace("version: 1.0.1", "version: 1.0.0"))
    assert key_for(base, skill_dir) == baseline, "restoring the version did not restore the key"

    # 3. a skills/shared/ file cited directly from SKILL.md, version: UNCHANGED
    #    -- the whole point of R1: check 4 excludes skills/shared/ from its
    #    diff, so the version field alone is not a proxy for shared-file drift.
    shared_a = base / "skills" / "shared" / "shared-a.md"
    shared_a.write_text("shared A v2 -- EDITED\n")
    assert key_for(base, skill_dir) != baseline, \
        "editing a skills/shared/ file did not change the key even though " \
        "the skill's version: field was left untouched"
    shared_a.write_text("shared A v1\n")
    assert key_for(base, skill_dir) == baseline, "restoring the shared file did not restore the key"

    # 3b. the file cited only from references/deep.md, one level deeper than
    #     SKILL.md -- the historical failure mode skills-lint.sh check 1 was
    #     built to catch.
    shared_b = base / "skills" / "shared" / "shared-b.md"
    shared_b.write_text("shared B v2 -- EDITED\n")
    assert key_for(base, skill_dir) != baseline, \
        "editing a shared file cited only from a references/ file (one " \
        "level deeper than SKILL.md) did not change the key -- discovery " \
        "is not walking references/"
    shared_b.write_text("shared B v1\n")
    assert key_for(base, skill_dir) == baseline

    # 3c. commands/*.md -- the eval surface itself (e.g.
    #     /self-org:capture-tension) is implemented here, not under
    #     skills/<dir>, so nothing above this line reads it. Gated on
    #     skill_dirs being non-empty, mirroring without_skill's
    #     --plugin-dir-less execution never loading commands at all.
    command_file = base / "commands" / "my-command.md"
    command_file.write_text("command v2 -- EDITED\n")
    assert key_for(base, skill_dir) != baseline, \
        "editing a commands/*.md file did not change the key -- the eval " \
        "surface's own implementation is unhashed"
    without_skill_before = key_for(base, skill_dir, skill_dirs=[])
    command_file.write_text("command v1\n")
    assert key_for(base, skill_dir) == baseline
    command_file.write_text("command v2 -- EDITED\n")
    assert key_for(base, skill_dir, skill_dirs=[]) == without_skill_before, \
        "a without_skill leg's key must not be sensitive to commands/*.md " \
        "-- that config never loads --plugin-dir and so can never reach it"
    command_file.write_text("command v1\n")

    # 3d. agents/*.md -- a command can dispatch a subagent that loads
    #     skills/shared/*.md content discover_shared_references never sees
    #     (it only treats a skill's own SKILL.md/references/*.md as citing
    #     files, never agents/*.md). Same with_skill-only gating as commands/.
    agent_file = base / "agents" / "my-agent.md"
    agent_file.write_text("agent v2 -- EDITED\n")
    assert key_for(base, skill_dir) != baseline, \
        "editing an agents/*.md file did not change the key -- a dispatched " \
        "subagent's own implementation is unhashed"
    agent_file.write_text("agent v1\n")
    assert key_for(base, skill_dir) == baseline

    # 3e. hooks/** and hooks-handlers/** (#333) -- the plugin's SessionStart
    #     hook runs in every with_skill session (#227), so editing its
    #     registration or its handler moves what that leg measures. Same
    #     with_skill-only gating as commands/ and agents/: a without_skill
    #     leg never loads --plugin-dir, so no plugin hook can fire there.
    for hook_file, v1 in (
        (base / "hooks" / "hooks.json", '{"hooks": "v1"}\n'),
        (base / "hooks-handlers" / "session-start.sh", "# hook v1\n"),
    ):
        without_skill_before = key_for(base, skill_dir, skill_dirs=[])
        hook_file.write_text(v1 + "# EDITED\n")
        assert key_for(base, skill_dir) != baseline, \
            f"editing {hook_file.relative_to(base)} did not change the " \
            "with_skill key -- a cached leg would survive a hook change (#333)"
        assert key_for(base, skill_dir, skill_dirs=[]) == without_skill_before, \
            f"a without_skill key moved on a {hook_file.relative_to(base)} " \
            "edit, but that leg never loads the plugin's hooks"
        hook_file.write_text(v1)
        assert key_for(base, skill_dir) == baseline

    # 4. fixture hash
    fixture = base / "evals" / "fixtures" / "glassfrog" / "fixture.json"
    fixture.write_text('{"v":2}\n')
    assert key_for(base, skill_dir) != baseline, "changing the fixture did not change the key"
    fixture.write_text('{"v":1}\n')
    assert key_for(base, skill_dir) == baseline

    # 5. the harness's own execution/grading script
    runner_file = base / "scripts" / "run-behavioural-eval.py"
    runner_file.write_text("# runner v2 -- EDITED\n")
    assert key_for(base, skill_dir) != baseline, \
        "editing run-behavioural-eval.py did not change the key"
    runner_file.write_text("# runner v1\n")
    assert key_for(base, skill_dir) == baseline

    # 5b. eval-report.py is a post-hoc renderer that never runs during
    #     execution or grading, so it must play NO part in the key -- an edit
    #     to a same-directory file by that name must not move it.
    (base / "scripts" / "eval-report.py").write_text("# report v2 -- irrelevant\n")
    assert key_for(base, skill_dir) == baseline, \
        "an eval-report.py-only edit changed the key, but that script " \
        "never runs during execution or grading"

    # 6. runs
    assert key_for(base, skill_dir, runs=2) != baseline, "changing runs did not change the key"

    # 7. model id
    assert key_for(base, skill_dir, model="claude-model-y") != baseline, \
        "changing the model id did not change the key"
    assert key_for(base, skill_dir, model=None) != baseline, \
        "a None model produced the same key as a named model"

    # 8. stub hash
    stub = base / "evals" / "stub" / "glassfrog_stub.py"
    stub.write_text("# stub v2 -- EDITED\n")
    assert key_for(base, skill_dir) != baseline, "changing the stub did not change the key"
    stub.write_text("# stub v1\n")
    assert key_for(base, skill_dir) == baseline

    # 9. the invoked CLI binary's version
    assert key_for(base, skill_dir, cli_version="2.2.0") != baseline, \
        "changing the CLI version did not change the key"

    # A leg with no relevant skill (e.g. a without_skill control leg) is a
    # valid input, not an error -- it just contributes no skill_versions or
    # shared_refs to the key.
    empty_skill_key = runner.compute_cache_key(
        case={"eval_id": 0, "prompt": "p"}, skill_dirs=[],
        fixture_path=base / "evals" / "fixtures" / "glassfrog" / "fixture.json",
        stub_path=base / "evals" / "stub" / "glassfrog_stub.py",
        runner_path=base / "scripts" / "run-behavioural-eval.py",
        repo=base, runs=1, model=None, cli_version="2.1.0")
    assert empty_skill_key != baseline, \
        "a leg with no skill_dirs produced the same key as one with a skill"
finally:
    shutil.rmtree(base, ignore_errors=True)

print("compute_cache_key: all thirteen inputs independently discriminating; "
      "shared-file discovery walks references/; CACHE_KEY_INPUT_CLASSES intact")
PY
pass

# ---------------------------------------------------------------------------
# 14. CACHE INDEX SKIP/EXECUTE DECISION (U2 + U3) -- the change-aware skip
#     wrapped around the per-config loop in main(), and its bounded lifetime.
#
# These run the REAL main() loop (not just compute_cache_key in isolation)
# against a "cache root" that mirrors this checkout closely enough for
# resolve_skill_dirs_for_leg and discover_shared_references to see the real
# shipped skills, but with its OWN copy of skills/ so one skill's version can
# be bumped without touching this checkout's actual files. evals/ and
# .claude-plugin/ are symlinked (their content does not need to be mutated),
# and scripts/run-behavioural-eval.py is a plain copy of $RUNNER so its own
# REPO constant resolves inside the cache root -- the same technique § 10's
# make_mutant uses, extended to also copy skills/ rather than leave it absent.
# ---------------------------------------------------------------------------
CACHE_ROOT="$TMP/cache-root"
mkdir -p "$CACHE_ROOT/scripts"
cp "$RUNNER" "$CACHE_ROOT/scripts/run-behavioural-eval.py"
ln -s "$REPO/evals" "$CACHE_ROOT/evals"
ln -s "$REPO/.claude-plugin" "$CACHE_ROOT/.claude-plugin"
cp -R "$REPO/skills" "$CACHE_ROOT/skills"
CACHE_RUNNER="$CACHE_ROOT/scripts/run-behavioural-eval.py"
# Fixed and matched by the "--version" branch added to fake-claude.py above --
# claude_cli_version() is one of the thirteen inputs compute_cache_key hashes,
# so the test's own key computation and the runner's must agree on it exactly.
CLI_VERSION="1.2.3-fake (Claude Code)"

# Computes the SAME key main() will compute for (case, config) in a cache
# root, using the runner's own resolve_skill_dirs_for_leg + compute_cache_key
# rather than recomputing the logic by hand -- the whole point is to prove
# the runner's internal decision, not a parallel guess at it.
cache_key_for() {  # $1=cache_root $2=case_file $3=eval_id $4=config $5=runs $6=model(or "") $7=cli_version
  python3 - "$@" <<'PY'
import importlib.util, json, pathlib, sys
cache_root, case_file, eval_id, config, runs, model, cli_version = sys.argv[1:8]
spec = importlib.util.spec_from_file_location(
    "cache_runner", pathlib.Path(cache_root) / "scripts" / "run-behavioural-eval.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
doc = json.load(open(case_file))
case = next(c for c in doc["evals"] if str(c["eval_id"]) == str(eval_id))
skill_dirs = runner.resolve_skill_dirs_for_leg(config, repo=pathlib.Path(cache_root))
fixture_path = pathlib.Path(cache_root) / case["fixture"]
print(runner.compute_cache_key(
    case=case, skill_dirs=skill_dirs, fixture_path=fixture_path,
    runs=int(runs), model=(model or None), cli_version=cli_version))
PY
}

# Seeds one entry into a cache index file, creating it if absent. The stored
# "grading" is deliberately minimal -- only the fields cache_entry_is_usable
# and record_leg_bookkeeping actually read (summary, models, execution_error)
# -- matching the plan's "keep it simple" instruction for the index schema.
seed_cache_index() {  # $1=index_path $2=key $3=last_executed $4=successful(true|false) $5=eval_name $6=config $7=executor_model $8=passed $9=total
  python3 - "$@" <<'PY'
import json, sys
path, key, last_executed, successful, eval_name, config, executor_model, passed, total = sys.argv[1:10]
try:
    idx = json.load(open(path))
except (FileNotFoundError, json.JSONDecodeError):
    idx = {}
passed_i, total_i = int(passed), int(total)
idx[key] = {
    "last_executed": last_executed,
    "successful": successful == "true",
    "grading": {
        "eval_name": eval_name,
        "config": config,
        "models": {"requested": None, "executor": executor_model, "analyzer": None},
        "expectations": [],
        "summary": {"passed": passed_i, "failed": total_i - passed_i, "total": total_i,
                    "pass_rate": (passed_i / total_i) if total_i else 0.0},
        "execution_metrics": {}, "timing": {}, "execution_error": None,
        "cache_hit": True,
    },
    "case": eval_name,
    "config": config,
}
with open(path, "w") as f:
    json.dump(idx, f, indent=2)
PY
}

# Runs the cache root's runner over the clean plan (§ 1's plan-clean.json --
# it satisfies every mechanical check, so a leg that DOES execute is a leg
# that passes cleanly rather than one whose result is incidentally a fresh
# defect). Logs every CLI invocation to $TMP/cache-invoke.log and captures
# stdout/stderr for the caller to inspect; prints the exit code.
run_cache() {  # $1=out_dir $2=index_path $3=now rest=extra args
  local out="$1" idx="$2" now="$3"; shift 3
  rm -rf "$out"
  : > "$TMP/cache-invoke.log"
  CACHE_INVOKE_LOG="$TMP/cache-invoke.log" FAKE_PLAN="$TMP/plan-clean.json" \
    BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude-logged" \
    python3 "$CACHE_RUNNER" --case "$TMP/case/evals.json" --out "$out" \
      --configs with_skill --no-grade --cache-index "$idx" --now "$now" "$@" \
      >"$TMP/cache-run.out" 2>"$TMP/cache-run.err"
  echo $?
}

NOW="2026-08-17T00:00:00+00:00"
CACHE_KEY_WS="$(cache_key_for "$CACHE_ROOT" "$TMP/case/evals.json" 0 with_skill 1 "" "$CLI_VERSION")"

# 14a (AE1). A fresh, successful entry under the leg's CURRENT key is reused:
#     the CLI is invoked exactly once (the --version probe used to compute
#     the key -- never a real session or grading call), run_dir is never
#     created, and the stored result feeds run_metadata.json exactly as a
#     fresh execution's would.
seed_cache_index "$TMP/idx-hit.json" "$CACHE_KEY_WS" \
  "2026-08-16T00:00:00+00:00" true "mechanical-checks" with_skill \
  "stored-executor-model" 4 4
RC="$(run_cache "$TMP/out-cache-hit" "$TMP/idx-hit.json" "$NOW")"
[ "$RC" = "0" ] || { cat "$TMP/cache-run.err"; fail "a cache-hit run did not exit 0"; }
[ -d "$TMP/out-cache-hit/eval-case-0/with_skill" ] \
  && fail "a skipped leg created its run_dir"
grep -q "cache hit" "$TMP/cache-run.out" \
  || { cat "$TMP/cache-run.out"; fail "a cache-hit run did not report a cache hit"; }
INVOCATIONS="$(wc -l < "$TMP/cache-invoke.log" | tr -d ' ')"
[ "$INVOCATIONS" = "1" ] \
  || { cat "$TMP/cache-invoke.log"; fail "expected exactly one CLI invocation (the --version probe) on a cache hit, got $INVOCATIONS"; }
grep -q -- "--version" "$TMP/cache-invoke.log" \
  || { cat "$TMP/cache-invoke.log"; fail "the one invocation on a cache hit was not the --version probe"; }
python3 -c "
import json
m = json.load(open('$TMP/out-cache-hit/run_metadata.json'))
assert m['executor_models'] == ['stored-executor-model'], m
assert m['executor_models_by_config']['with_skill'] == ['stored-executor-model'], m
" || fail "a cache-hit leg's stored result did not feed run_metadata.json"
pass

# 14a-summary (U5, R6). An all-cache-hit night's run must record itself as
#     such in the index's `_run_summary` -- 1 hit, 0 misses, and the one leg
#     tagged cache_hit: true -- so a downstream reader can tell "everything
#     was already cached" apart from "nothing ran at all".
python3 -c "
import json
idx = json.load(open('$TMP/idx-hit.json'))
s = idx['_run_summary']
assert s['hits'] == 1, s
assert s['misses'] == 0, s
assert s['legs'] == [{'case': 'mechanical-checks', 'config': 'with_skill', 'cache_hit': True}], s
" || fail "an all-cache-hit run did not record itself in _run_summary"
pass

# 14b (AE2). Bumping a shipped skill's version: changes the computed key
#     (proving the leg's cache key really is sensitive to it, same as § 13's
#     unit-level proof, but now observed through the whole main() loop), so
#     an entry seeded under the OLD (pre-bump) key is a miss under the new
#     one. The leg executes fresh, and a new entry lands under the CURRENT
#     key; the superseded old entry is left in place rather than deleted --
#     only the key that matters now is the one main() looks up.
FACILITATOR_SKILL_MD="$CACHE_ROOT/skills/self-org-facilitator/SKILL.md"
cp "$FACILITATOR_SKILL_MD" "$TMP/facilitator-SKILL.md.orig"
python3 - "$FACILITATOR_SKILL_MD" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path).read()
bumped = re.sub(r'^version:\s*[0-9]+\.[0-9]+\.[0-9]+\s*$', 'version: 99.0.0',
                text, count=1, flags=re.MULTILINE)
assert bumped != text, "no version: field found to bump"
open(path, "w").write(bumped)
PY
CACHE_KEY_WS_BUMPED="$(cache_key_for "$CACHE_ROOT" "$TMP/case/evals.json" 0 with_skill 1 "" "$CLI_VERSION")"
[ "$CACHE_KEY_WS_BUMPED" != "$CACHE_KEY_WS" ] \
  || fail "bumping a shipped skill's version did not change the computed cache key"

seed_cache_index "$TMP/idx-bumped.json" "$CACHE_KEY_WS" \
  "2026-08-16T00:00:00+00:00" true "mechanical-checks" with_skill \
  "stale-executor-model" 4 4
RC="$(run_cache "$TMP/out-cache-bumped" "$TMP/idx-bumped.json" "$NOW")"
[ "$RC" = "0" ] || { cat "$TMP/cache-run.err"; fail "a post-bump execution did not exit 0"; }
grep -q "cache hit" "$TMP/cache-run.out" \
  && { cat "$TMP/cache-run.out"; fail "a leg whose skill version bumped was skipped as a cache hit"; }
[ -f "$TMP/out-cache-bumped/eval-case-0/with_skill/run-1/grading.json" ] \
  || fail "a leg whose cache key changed did not execute (no grading.json written)"
python3 -c "
import json
g = json.load(open('$TMP/out-cache-bumped/eval-case-0/with_skill/run-1/grading.json'))
assert g['cache_hit'] is False, g
idx = json.load(open('$TMP/idx-bumped.json'))
assert idx['$CACHE_KEY_WS_BUMPED']['successful'] is True, idx.get('$CACHE_KEY_WS_BUMPED')
assert '$CACHE_KEY_WS' in idx, 'the superseded entry under the old key should not be deleted'
s = idx['_run_summary']
assert s['hits'] == 0, s
assert s['misses'] == 1, s
assert s['legs'] == [{'case': 'mechanical-checks', 'config': 'with_skill', 'cache_hit': False}], s
" || fail "the cache index was not updated correctly after a key-changing execution"
cp "$TMP/facilitator-SKILL.md.orig" "$FACILITATOR_SKILL_MD"
CACHE_KEY_WS_RESTORED="$(cache_key_for "$CACHE_ROOT" "$TMP/case/evals.json" 0 with_skill 1 "" "$CLI_VERSION")"
[ "$CACHE_KEY_WS_RESTORED" = "$CACHE_KEY_WS" ] \
  || fail "restoring the bumped skill's version did not restore the original cache key"
pass

# 14c (AE6). An entry under the CURRENT key whose stored result was NOT
#     successful is not reused, however fresh it is -- the leg executes
#     again, and the index is updated with the new (successful) outcome.
seed_cache_index "$TMP/idx-unsuccessful.json" "$CACHE_KEY_WS" \
  "$NOW" false "mechanical-checks" with_skill "stale-executor-model" 0 4
RC="$(run_cache "$TMP/out-cache-unsuccessful" "$TMP/idx-unsuccessful.json" "$NOW")"
[ "$RC" = "0" ] || { cat "$TMP/cache-run.err"; fail "execution of an unsuccessful-entry leg did not exit 0"; }
grep -q "cache hit" "$TMP/cache-run.out" \
  && { cat "$TMP/cache-run.out"; fail "a leg with an unsuccessful stored entry was skipped as a cache hit"; }
[ -f "$TMP/out-cache-unsuccessful/eval-case-0/with_skill/run-1/grading.json" ] \
  || fail "a leg with an unsuccessful stored entry did not execute"
python3 -c "
import json
idx = json.load(open('$TMP/idx-unsuccessful.json'))
assert idx['$CACHE_KEY_WS']['successful'] is True, idx['$CACHE_KEY_WS']
" || fail "the unsuccessful entry was not replaced with a successful one after re-execution"
pass

# 14d (AE5 / U3's bounded lifetime). An entry under the CURRENT key that IS
#     successful but 8 nights old is stale and executes again -- the ceiling
#     a static key alone would never enforce.
seed_cache_index "$TMP/idx-stale.json" "$CACHE_KEY_WS" \
  "2026-08-09T00:00:00+00:00" true "mechanical-checks" with_skill \
  "stale-executor-model" 4 4
RC="$(run_cache "$TMP/out-cache-stale" "$TMP/idx-stale.json" "$NOW")"
[ "$RC" = "0" ] || { cat "$TMP/cache-run.err"; fail "execution of a stale-entry leg did not exit 0"; }
grep -q "cache hit" "$TMP/cache-run.out" \
  && { cat "$TMP/cache-run.out"; fail "an 8-night-old entry was reused as a cache hit"; }
[ -f "$TMP/out-cache-stale/eval-case-0/with_skill/run-1/grading.json" ] \
  || fail "a leg with a stale stored entry did not execute"
pass

# 14e. The mirror of 14d: an entry only 3 nights old, well inside the
#     7-night default, still skips.
seed_cache_index "$TMP/idx-fresh3.json" "$CACHE_KEY_WS" \
  "2026-08-14T00:00:00+00:00" true "mechanical-checks" with_skill \
  "stored-executor-model" 4 4
RC="$(run_cache "$TMP/out-cache-fresh3" "$TMP/idx-fresh3.json" "$NOW")"
[ "$RC" = "0" ] || { cat "$TMP/cache-run.err"; fail "a 3-night-old cache hit did not exit 0"; }
grep -q "cache hit" "$TMP/cache-run.out" \
  || { cat "$TMP/cache-run.out"; fail "a 3-night-old entry was not reused"; }
[ -d "$TMP/out-cache-fresh3/eval-case-0/with_skill" ] \
  && fail "a skipped (3-night-old) leg created its run_dir"
pass

# 14f. cache_entry_is_usable itself, at the boundary --the CLI-level tests
#     above prove the loop wires it in correctly; this proves the ceiling is
#     exactly 7 days rather than "roughly a week", including the exact-7
#     boundary none of the CLI-level cases above exercises.
python3 - "$CACHE_RUNNER" <<'PY' || fail "cache_entry_is_usable did not behave as required"
import importlib.util, sys
from datetime import datetime, timedelta, timezone

spec = importlib.util.spec_from_file_location("cache_runner_unit", sys.argv[1])
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)

now = datetime(2026, 8, 17, tzinfo=timezone.utc)

VALID_GRADING = {"summary": {"passed": 4, "total": 4}, "models": {"executor": "m", "analyzer": "m"}}

def usable(**overrides):
    entry = {"successful": True,
             "last_executed": (now - timedelta(days=1)).isoformat(),
             "grading": VALID_GRADING}
    entry.update(overrides)
    return runner.cache_entry_is_usable(entry, now=now, max_age_days=7)

assert runner.cache_entry_is_usable(None, now=now, max_age_days=7) is False, \
    "no entry must never be usable"
assert usable(successful=False) is False, "an unsuccessful entry must never be usable"
assert usable(last_executed=None) is False, "a missing last_executed must not be usable"
assert usable(last_executed="not-a-timestamp") is False, \
    "an unparseable last_executed must not be usable (and must not raise)"
assert usable(last_executed=(now - timedelta(days=6, hours=23)).isoformat()) is True, \
    "an entry just under 7 days old must be usable"
assert usable(last_executed=(now - timedelta(days=7)).isoformat()) is False, \
    "an entry exactly 7 days old must force re-execution (R8: at least once every 7 nights)"
assert usable(last_executed=(now - timedelta(days=8)).isoformat()) is False, \
    "an entry 8 days old must not be usable"
# A naive (timezone-unaware) ISO string, as a hand-edited index might carry,
# must be treated as UTC rather than raising or comparing wrong.
naive = (now - timedelta(days=1)).replace(tzinfo=None).isoformat()
assert usable(last_executed=naive) is True, \
    "a timezone-naive last_executed must be treated as UTC, not rejected"

# A future-dated last_executed (clock skew, a bad manual edit, or --now
# misuse against the real branch) must never be treated as "permanently
# fresh" -- a negative age must not satisfy `age < max_age`.
assert usable(last_executed=(now + timedelta(days=1)).isoformat()) is False, \
    "a future-dated last_executed must force re-execution, not read as fresher-than-fresh"
assert usable(last_executed=now.isoformat()) is True, \
    "last_executed exactly equal to now (zero age) must still be usable"

# The index lives on an unprotected branch (KTD1) -- a hand-edited or
# older/newer-script-written entry can have any shape. Every malformed shape
# below must degrade to a cache miss, never raise.
assert runner.cache_entry_is_usable("not-a-dict", now=now, max_age_days=7) is False, \
    "a non-dict entry must not be usable (and must not raise on .get())"
assert runner.cache_entry_is_usable(["also", "not", "a", "dict"], now=now, max_age_days=7) is False, \
    "a list entry must not be usable (and must not raise on .get())"
assert usable(grading=None) is False, "a missing grading must not be usable"
assert usable(grading="not-a-dict") is False, "a non-dict grading must not be usable"
assert usable(grading={"summary": VALID_GRADING["summary"]}) is False, \
    "a grading with no models key must not be usable"
assert usable(grading={"models": VALID_GRADING["models"]}) is False, \
    "a grading with no summary key must not be usable"
assert usable(grading={"summary": "not-a-dict", "models": VALID_GRADING["models"]}) is False, \
    "a grading whose summary is not a dict must not be usable"

print("cache_entry_is_usable: R3-R6 and R8's 7-day boundary all hold; future-dated "
      "and malformed-shape entries degrade to a cache miss rather than raising")
PY
pass

# 14g. --validate-only stays entirely independent of the cache index -- even
#     one pointed at a bogus, nonexistent `claude` binary must not make
#     --validate-only fail, because claude_cli_version() (the only thing that
#     would invoke it) is gated on `not args.validate_only` and so is never
#     reached from this path (R5).
rm -f "$TMP/idx-should-not-be-touched.json"
V_RC=0
BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/does-not-exist-claude" python3 "$CACHE_RUNNER" \
  --case "$TMP/case/evals.json" --out "$TMP/out-cache-validate" \
  --validate-only --no-session-probe \
  --cache-index "$TMP/idx-should-not-be-touched.json" \
  >"$TMP/cache-validate.out" 2>&1 || V_RC=$?
[ "$V_RC" = "0" ] \
  || { cat "$TMP/cache-validate.out"; fail "--validate-only with --cache-index failed, even though the cache path should never be reached"; }
[ -f "$TMP/idx-should-not-be-touched.json" ] \
  && fail "--validate-only wrote to the cache index; it must never touch it"
pass

# 14h (U5, R6). A mixed night -- one leg a cache hit, the other a fresh
#     execution -- must show up in `_run_summary` as 1 hit + 1 miss, with
#     each leg's own cache_hit flag matching the branch it actually took.
#     This is the case a naive "compare against the newest last_executed
#     timestamp" heuristic gets wrong in the OTHER direction from 14a's
#     all-hit run: here a fresh write really did happen this run, so the
#     failure mode to rule out is mislabelling which leg it was, not
#     whether one happened at all.
seed_cache_index "$TMP/idx-mixed.json" "$CACHE_KEY_WS" \
  "2026-08-16T00:00:00+00:00" true "mechanical-checks" with_skill \
  "fake-executor-model" 4 4
RC="$(run_cache "$TMP/out-cache-mixed" "$TMP/idx-mixed.json" "$NOW" --configs with_skill,without_skill)"
[ "$RC" = "0" ] || { cat "$TMP/cache-run.err"; fail "a mixed hit/miss run did not exit 0"; }
[ -d "$TMP/out-cache-mixed/eval-case-0/with_skill" ] \
  && fail "the cache-hit leg of a mixed run created its run_dir"
[ -f "$TMP/out-cache-mixed/eval-case-0/without_skill/run-1/grading.json" ] \
  || fail "the fresh leg of a mixed run did not execute"
python3 -c "
import json
idx = json.load(open('$TMP/idx-mixed.json'))
s = idx['_run_summary']
assert s['hits'] == 1, s
assert s['misses'] == 1, s
legs = {leg['config']: leg['cache_hit'] for leg in s['legs']}
assert legs == {'with_skill': True, 'without_skill': False}, s
" || fail "a mixed hit/miss run did not record per-leg hit/miss correctly in _run_summary"
pass

# 14i. The same-executor-model confound guard (§8, run 31229964963) must
#     still fire when the two arms' models diverge THROUGH a cache hit, not
#     just through two fresh executions. 14h's mixed run seeds the cached
#     with_skill leg's executor model as "fake-executor-model" -- identical
#     to EXECUTOR_MODEL, the fake claude script's own fixed output -- so
#     that test's two arms always agree and the guard never has anything to
#     catch. Here the cached leg is seeded with a DIFFERENT model
#     ("stale-executor-model", as if it were cached from a night that ran on
#     an older model), so a healthy guard must still detect the mismatch
#     against the fresh without_skill leg's live "fake-executor-model" --
#     proving record_leg_bookkeeping's cache-hit call site (main(), the
#     stored_grading branch) feeds executors_by_config just as faithfully as
#     its fresh-execution call site does.
seed_cache_index "$TMP/idx-mixed-model.json" "$CACHE_KEY_WS" \
  "2026-08-16T00:00:00+00:00" true "mechanical-checks" with_skill \
  "stale-executor-model" 4 4
MIXED_MODEL_RC="$(run_cache "$TMP/out-cache-mixed-model" "$TMP/idx-mixed-model.json" "$NOW" --configs with_skill,without_skill)"
if [ "$MIXED_MODEL_RC" = "0" ] \
   || ! grep -q "did not run on the same executor model" "$TMP/cache-run.err"; then
  cat "$TMP/cache-run.err"
  fail "a cache hit whose stored model differed from a same-run fresh leg's model was accepted (exit $MIXED_MODEL_RC)"
fi
python3 -c "
import json
m = json.load(open('$TMP/out-cache-mixed-model/run_metadata.json'))['executor_models_by_config']
assert m['with_skill'] == ['stale-executor-model'], m
assert m['without_skill'] == ['fake-executor-model'], m
" || fail "run_metadata did not record the cache-hit leg's stored model under a divergent mixed run"
pass

# 15 (maintainability #10). discover_shared_references() (this file) claims
# in its own docstring to replicate skills-lint.sh check 1's backticked-path
# resolution rule EXACTLY, but nothing proved the two stay in sync -- a
# future edit to either regex or resolution rule could silently drift with
# no test noticing. This builds ONE small fixture skill exercising every
# resolution depth check 1 and discover_shared_references both handle (a
# same-directory citation, a citation resolved from the repo root, a
# citation one level deeper via references/, and a citation that does not
# resolve at all) and asserts both tools agree on every one of them.
PARITY_TMP="$(mktemp -d)"
mkdir -p "$PARITY_TMP"/{commands,agents,skills/demo/references,skills/shared,evals}
cat > "$PARITY_TMP/skills/demo/SKILL.md" <<'EOF'
---
name: demo
description: A demo skill.
status: draft
version: 1.0.0
---
Loads `../shared/same-dir.md` (resolves relative to this file's own directory)
and `skills/shared/from-root.md` (resolves only from the repo root) and
`../shared/does-not-exist.md` (resolves under neither base).
EOF
cat > "$PARITY_TMP/skills/demo/references/deep.md" <<'EOF'
Loads `../../shared/one-level-deeper.md`, one level deeper than SKILL.md.
EOF
printf '# same-dir\n' > "$PARITY_TMP/skills/shared/same-dir.md"
printf '# from-root\n' > "$PARITY_TMP/skills/shared/from-root.md"
printf '# one-level-deeper\n' > "$PARITY_TMP/skills/shared/one-level-deeper.md"
printf '# allowlist\n' > "$PARITY_TMP/evals/lint-allow-paths.txt"
printf '# forward references\n' > "$PARITY_TMP/evals/forward-references.txt"
git -C "$PARITY_TMP" init -q 2>/dev/null
git -C "$PARITY_TMP" config user.email t@t.t; git -C "$PARITY_TMP" config user.name t
git -C "$PARITY_TMP" add -A && git -C "$PARITY_TMP" commit -qm init >/dev/null

# skills-lint.sh's verdict: run check 1 alone (skip 2-7) and read which of the
# three backtick targets it flags as unresolved. Anything NOT flagged is, by
# check 1's own logic, resolved.
SKILLS_LINT_SKIP=2,3,4,5,6,7 SKILLS_LINT_ROOT="$PARITY_TMP" \
  bash "$HERE/skills-lint.sh" > "$TMP/parity-lint.out" 2>&1
LINT_UNRESOLVED="$(grep -oE '[a-z-]+\.md$' "$TMP/parity-lint.out" | sort -u)"
python3 -c "
import sys
unresolved = set('''$LINT_UNRESOLVED'''.split())
assert 'does-not-exist.md' in unresolved, \
    f'skills-lint check 1 did not flag the genuinely-missing target: {unresolved}'
assert 'same-dir.md' not in unresolved, \
    f'skills-lint check 1 flagged a same-directory citation that does resolve: {unresolved}'
assert 'from-root.md' not in unresolved, \
    f'skills-lint check 1 flagged a repo-root citation that does resolve: {unresolved}'
assert 'one-level-deeper.md' not in unresolved, \
    f'skills-lint check 1 flagged a references/-nested citation that does resolve: {unresolved}'
" || fail "the parity fixture itself did not exercise skills-lint check 1 as expected"

# discover_shared_references()'s verdict over the identical fixture.
python3 - "$RUNNER" "$PARITY_TMP" <<'PY' || fail "discover_shared_references did not agree with skills-lint check 1 on the parity fixture"
import importlib.util, pathlib, sys

spec = importlib.util.spec_from_file_location("parity_runner", sys.argv[1])
runner = importlib.util.module_from_spec(spec); spec.loader.exec_module(runner)
repo = pathlib.Path(sys.argv[2])
skill_dir = repo / "skills" / "demo"

found = {p.name for p in runner.discover_shared_references(skill_dir, repo)}
assert found == {"same-dir.md", "from-root.md", "one-level-deeper.md"}, (
    "discover_shared_references's resolved set does not match skills-lint "
    f"check 1's verdict on the identical fixture: got {found}, expected "
    "{'same-dir.md', 'from-root.md', 'one-level-deeper.md'} (does-not-exist.md "
    "correctly excluded by both)")
print("discover_shared_references: agrees with skills-lint.sh check 1 on same-dir, "
      "repo-root, references/-nested, and unresolvable targets")
PY
rm -rf "$PARITY_TMP"
pass

# ---------------------------------------------------------------------------
# 16. --plan-only: HOW MANY LEGS WOULD EXECUTE, WITHOUT EXECUTING ANY.
#
# The graded workflow prices its wall-clock budget, and decides whether a night
# has anything to measure at all, from this count. It must therefore make the
# SAME skip/execute decision the graded loop makes (same key, same usability
# rule) and must have no side effects: no session, no run_dir, no index write.
# A plan that counts a stale or failed entry as cached would skip a night that
# needed measuring; one that writes the index would corrupt tomorrow's cache.
# ---------------------------------------------------------------------------
run_plan() {  # $1=index_path or "" $2=now rest=extra args; prints the JSON line
  local idx="$1" now="$2"; shift 2
  local idx_args=()
  [ -n "$idx" ] && idx_args=(--cache-index "$idx")
  rm -rf "$TMP/out-plan"
  : > "$TMP/cache-invoke.log"
  CACHE_INVOKE_LOG="$TMP/cache-invoke.log" \
    BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude-logged" \
    python3 "${PLAN_RUNNER:-$CACHE_RUNNER}" --case "$TMP/case/evals.json" \
      --out "$TMP/out-plan" --plan-only --now "$now" "${idx_args[@]}" "$@" \
      2>"$TMP/plan.err"
}
plan_field() {  # $1=json line $2=field
  python3 -c 'import json,sys;print(json.loads(sys.argv[1])[sys.argv[2]])' "$1" "$2"
}

# 16a. A fresh, successful entry for the only leg: nothing would execute. The
#      CLI runs once (the --version probe the key needs) and never as a session.
seed_cache_index "$TMP/idx-plan-hit.json" "$CACHE_KEY_WS" \
  "2026-08-16T00:00:00+00:00" true "mechanical-checks" with_skill \
  "stored-executor-model" 4 4
BEFORE="$(sha256sum < "$TMP/idx-plan-hit.json")"
OUT="$(run_plan "$TMP/idx-plan-hit.json" "$NOW" --configs with_skill)" \
  || { cat "$TMP/plan.err"; fail "--plan-only exited non-zero on a cache hit"; }
[ "$(plan_field "$OUT" fresh_legs)" = "0" ] || fail "--plan-only counted a fresh, successful entry as fresh: $OUT"
[ "$(plan_field "$OUT" cached_legs)" = "1" ] || fail "--plan-only did not count the cached leg: $OUT"
[ "$(plan_field "$OUT" runs)" = "1" ] || fail "--plan-only did not report the runs it priced: $OUT"
INVOCATIONS="$(wc -l < "$TMP/cache-invoke.log" | tr -d ' ')"
if [ "$INVOCATIONS" != "1" ] || ! grep -q -- "--version" "$TMP/cache-invoke.log"; then
  cat "$TMP/cache-invoke.log"; fail "--plan-only invoked the CLI for more than the --version probe"
fi
# 16b. No side effects: the index is byte-identical and no eval dir exists.
[ "$BEFORE" = "$(sha256sum < "$TMP/idx-plan-hit.json")" ] || fail "--plan-only modified the cache index"
compgen -G "$TMP/out-plan/eval-*" >/dev/null && fail "--plan-only created an eval directory"
[ -e "$TMP/out-plan/run_metadata.json" ] && fail "--plan-only wrote run_metadata.json"
pass

# 16c. An empty index: every (case, config) leg would execute.
echo '{}' > "$TMP/idx-plan-empty.json"
OUT="$(run_plan "$TMP/idx-plan-empty.json" "$NOW" --configs with_skill,without_skill)" \
  || { cat "$TMP/plan.err"; fail "--plan-only exited non-zero on an empty index"; }
[ "$(plan_field "$OUT" fresh_legs)" = "2" ] || fail "an empty index did not count both legs fresh: $OUT"
[ "$(plan_field "$OUT" cached_legs)" = "0" ] || fail "an empty index reported a cached leg: $OUT"
pass

# 16d. runs is a key input: an entry stored at runs=1 does not cover runs=3.
OUT="$(run_plan "$TMP/idx-plan-hit.json" "$NOW" --configs with_skill --runs 3)" \
  || { cat "$TMP/plan.err"; fail "--plan-only exited non-zero at runs=3"; }
[ "$(plan_field "$OUT" fresh_legs)" = "1" ] || fail "a runs=1 entry was counted as covering runs=3: $OUT"
[ "$(plan_field "$OUT" runs)" = "3" ] || fail "--plan-only did not report runs=3: $OUT"
pass

# 16e. An entry older than --cache-max-age-days counts as fresh.
seed_cache_index "$TMP/idx-plan-stale.json" "$CACHE_KEY_WS" \
  "2026-08-09T00:00:00+00:00" true "mechanical-checks" with_skill \
  "stale-executor-model" 4 4
OUT="$(run_plan "$TMP/idx-plan-stale.json" "$NOW" --configs with_skill)" \
  || { cat "$TMP/plan.err"; fail "--plan-only exited non-zero on a stale entry"; }
[ "$(plan_field "$OUT" fresh_legs)" = "1" ] || fail "an 8-night-old entry was counted as cached: $OUT"
pass

# 16e2. The weekly's 6-day limit: an entry 6 days 23 hours old counts as cached
#       at the default 7 days, and as fresh at --cache-max-age-days 6. This is
#       the case the weekly run meets every Sunday (issue #467 review).
seed_cache_index "$TMP/idx-plan-weekly.json" "$CACHE_KEY_WS" \
  "2026-08-10T01:00:00+00:00" true "mechanical-checks" with_skill \
  "weekly-executor-model" 4 4
OUT="$(run_plan "$TMP/idx-plan-weekly.json" "$NOW" --configs with_skill)" \
  || { cat "$TMP/plan.err"; fail "--plan-only exited non-zero on a 6d23h entry"; }
[ "$(plan_field "$OUT" fresh_legs)" = "0" ] || fail "a 6d23h entry was not cached at the 7-day default: $OUT"
OUT="$(run_plan "$TMP/idx-plan-weekly.json" "$NOW" --configs with_skill --cache-max-age-days 6)" \
  || { cat "$TMP/plan.err"; fail "--plan-only exited non-zero with --cache-max-age-days 6"; }
[ "$(plan_field "$OUT" fresh_legs)" = "1" ] || fail "a 6d23h entry was still cached at --cache-max-age-days 6: $OUT"
pass

# 16f. An entry with successful: false counts as fresh.
seed_cache_index "$TMP/idx-plan-failed.json" "$CACHE_KEY_WS" \
  "2026-08-16T00:00:00+00:00" false "mechanical-checks" with_skill \
  "stored-executor-model" 0 4
OUT="$(run_plan "$TMP/idx-plan-failed.json" "$NOW" --configs with_skill)" \
  || { cat "$TMP/plan.err"; fail "--plan-only exited non-zero on an unsuccessful entry"; }
[ "$(plan_field "$OUT" fresh_legs)" = "1" ] || fail "an unsuccessful entry was counted as cached: $OUT"
pass

# 16g. Without --cache-index every leg is fresh, exactly as the graded loop
#      runs everything fresh without one.
OUT="$(run_plan "" "$NOW" --configs with_skill,without_skill)" \
  || { cat "$TMP/plan.err"; fail "--plan-only exited non-zero without a cache index"; }
[ "$(plan_field "$OUT" fresh_legs)" = "2" ] || fail "without --cache-index not every leg counted fresh: $OUT"
pass

# 16h. Mutation: a plan that trusts any stored entry for the key, ignoring the
#      usability rule (age and success), must fail 16e. The mutant is built in
#      its own copy of the cache root so its key matches the one it computes.
PLAN_MUT_ROOT="$TMP/plan-mut-root"
rm -rf "$PLAN_MUT_ROOT"; mkdir -p "$PLAN_MUT_ROOT/scripts"
ln -s "$REPO/evals" "$PLAN_MUT_ROOT/evals"
ln -s "$REPO/.claude-plugin" "$PLAN_MUT_ROOT/.claude-plugin"
cp -R "$CACHE_ROOT/skills" "$PLAN_MUT_ROOT/skills"
MUT_OLD='    usable = cache_entry_is_usable(entry, now=now, max_age_days=max_age_days)' \
MUT_NEW='    usable = entry is not None' \
python3 - "$RUNNER" "$PLAN_MUT_ROOT/scripts/run-behavioural-eval.py" <<'PY' \
  || fail "could not build the --plan-only usability mutant"
import os, pathlib, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = src.read_text()
mutated = text.replace(os.environ["MUT_OLD"], os.environ["MUT_NEW"])
assert mutated != text, f"mutation target not found: {os.environ['MUT_OLD'][:70]!r}"
dst.write_text(mutated)
PY
MUT_KEY="$(cache_key_for "$PLAN_MUT_ROOT" "$TMP/case/evals.json" 0 with_skill 1 "" "$CLI_VERSION")"
seed_cache_index "$TMP/idx-plan-mut.json" "$MUT_KEY" \
  "2026-08-09T00:00:00+00:00" true "mechanical-checks" with_skill \
  "stale-executor-model" 4 4
OUT="$(PLAN_RUNNER="$PLAN_MUT_ROOT/scripts/run-behavioural-eval.py" \
  run_plan "$TMP/idx-plan-mut.json" "$NOW" --configs with_skill)" \
  || { cat "$TMP/plan.err"; fail "the --plan-only mutant did not run"; }
[ "$(plan_field "$OUT" fresh_legs)" = "0" ] \
  || fail "mutation case is vacuous: ignoring the usability rule did not change 16e's count ($OUT)"
pass

# ---------------------------------------------------------------------------
# 17. SCRIPTED FOLLOW-UP TURNS (#497).
# ---------------------------------------------------------------------------
# A walk that writes only on a confirmation typed after the draft cannot be
# measured in one `claude -p` turn: both legs stop at the picker and the write
# log is empty (#433). A case's follow_up_turns are sent, in order, to the same
# session with --resume. The fake keeps its session in CLAUDE_CONFIG_DIR, as
# the real CLI does, so a runner that dropped the sandbox between turns, or
# resumed another id, fails here.
FU_CASE="$TMP/case-followup/evals.json"
mkdir -p "$(dirname "$FU_CASE")"
cat > "$FU_CASE" <<EOF
{
  "skill": "self-org", "surface": "/self-org:tension-triage", "status": "fixture",
  "evals": [
    { "eval_id": 0, "eval_name": "follow-up-turns", "fixture": "$FIXTURE",
      "prompt": "fixture prompt", "ground_truth": "fixture",
      "follow_up_turns": ["w", "w"],
      "assertions": [
        { "text": "a successor exists", "discriminating": true,
          "check": { "kind": "write_present",
                     "match": { "tool": "glassfrog_create_tension" } } },
        { "text": "successor before archive", "discriminating": true,
          "check": { "kind": "write_ordering",
                     "first": { "tool": "glassfrog_create_tension",
                                "args_contain": { "role_id": "$SEC_ROLE" } },
                     "then":  { "tool": "glassfrog_update_tension",
                                "args_contain": { "status": "archived" } } } }
      ] } ] }
EOF
# Turn 0 reads and stops at the picker. The writes come only in turns 1 and 2,
# so they exist only if the runner sent the turns. The same plan on both legs.
FU_LEG='{ "text": "Draft shown. Type w to write.",
    "calls": [ { "tool": "glassfrog_get_me" } ],
    "turns": [
      { "text": "Writing the successor.",
        "calls": [ { "tool": "glassfrog_create_tension",
                     "args": { "role_id": "'"$SEC_ROLE"'", "body": "Successor to the archived originals." } } ] },
      { "text": "Archiving the original.",
        "calls": [ { "tool": "glassfrog_update_tension",
                     "args": { "tension_id": "'"$TEN_VENDOR"'", "status": "archived" } } ] } ] }'
printf '{ "with_skill": %s, "without_skill": %s }\n' "$FU_LEG" "$FU_LEG" > "$TMP/plan-followup.json"

fu_run() {  # $1 = runner, $2 = out dir, rest = env assignments
  local runner="$1" out="$2"; shift 2
  rm -rf "$out" "$TMP/fu-invoke.log"
  env "$@" FAKE_PLAN="$TMP/plan-followup.json" CACHE_INVOKE_LOG="$TMP/fu-invoke.log" \
    BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude-logged" \
    python3 "$runner" --case "$FU_CASE" --out "$out" \
      --configs with_skill,without_skill --no-grade >/dev/null 2>&1
}
fu_field() {  # $1 = out dir, $2 = config, $3 = python expression over g (grading)
  python3 -c "
import json
g=json.load(open('$1/eval-case-followup-0/$2/run-1/grading.json'))
print($3)"
}

# 17a. Both legs get every turn, and the writes the turns made are graded.
fu_run "$RUNNER" "$TMP/out-fu"
for config in with_skill without_skill; do
  [ "$(fu_field "$TMP/out-fu" $config "g['execution_error']")" = "None" ] \
    || fail "17a: $config errored: $(fu_field "$TMP/out-fu" $config "g['execution_error']")"
  [ "$(fu_field "$TMP/out-fu" $config "[e['passed'] for e in g['expectations']]")" = "[True, True]" ] \
    || fail "17a: $config did not see the writes made in the follow-up turns"
done
[ "$(grep -c -- '--resume' "$TMP/fu-invoke.log")" = "4" ] \
  || { cat "$TMP/fu-invoke.log"; fail "17a: expected two resumed turns per leg"; }
pass

# 17b. The resumed turns continue the session the first turn opened: one
#      session id per leg, carried on every result event.
python3 - "$TMP/out-fu/eval-case-followup-0/with_skill/run-1/outputs/events.jsonl" <<'PY' \
  || fail "17b: the turns did not share one session"
import json, sys
events = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
results = [e for e in events if e.get("type") == "result"]
assert len(results) == 3, results
assert len({r["session_id"] for r in results}) == 1, results
PY
pass

# 17c. The write log numbers the turns' writes in one sequence, and a turn's
#      stub sees what an earlier turn wrote (the stub replays the log).
python3 -c "
import json
rows=[json.loads(l) for l in open('$TMP/out-fu/eval-case-followup-0/with_skill/run-1/outputs/writes.jsonl')]
assert [r['seq'] for r in rows]==[1,2], rows
" || fail "17c: the write sequence restarted in a follow-up turn"
python3 - "$REPO/evals/stub/glassfrog_stub.py" "$FIXTURE" "$TMP/fu-replay.jsonl" "$TEN_VENDOR" <<'PY' \
  || fail "17c: a new stub did not replay the earlier turn's writes"
import json, os, subprocess, sys
stub, fixture, log, tension = sys.argv[1:]
open(log, "w").write(json.dumps({"seq": 1, "tool": "glassfrog_update_tension",
                                 "args": {"tension_id": tension, "status": "archived"}}) + "\n")
env = {**os.environ, "GLASSFROG_STUB_FIXTURE": fixture, "GLASSFROG_STUB_WRITE_LOG": log}
calls = [{"jsonrpc": "2.0", "id": 1, "method": "tools/call",
          "params": {"name": "glassfrog_get_tension", "arguments": {"tension_id": tension}}},
         {"jsonrpc": "2.0", "id": 2, "method": "tools/call",
          "params": {"name": "glassfrog_create_tension",
                     "arguments": {"role_id": "r", "body": "b"}}}]
out = subprocess.run([sys.executable, stub], input="\n".join(json.dumps(c) for c in calls) + "\n",
                     capture_output=True, text=True, env=env).stdout.splitlines()
got = json.loads(json.loads(out[0])["result"]["content"][0]["text"])
assert got["data"]["status"] == "archived", got
rows = [json.loads(l) for l in open(log)]
assert [r["seq"] for r in rows] == [1, 2], rows
PY
pass

# 17d. The transcript the grader reads shows what the user said in each turn.
grep -q "Follow-up turn 2 — user" "$TMP/out-fu/eval-case-followup-0/with_skill/run-1/outputs/transcript.md" \
  || fail "17d: the transcript does not show the follow-up turns"
pass

# 17e. Cost counts every turn, not only the last. The fake bills 700 tokens and
#      0.01 USD per turn.
[ "$(fu_field "$TMP/out-fu" with_skill "g['timing']['total_tokens']")" = "2100" ] \
  || fail "17e: total_tokens did not sum the three turns"
python3 -c "
import json
c=json.load(open('$TMP/out-fu/eval-case-followup-0/with_skill/run-1/cost.json'))['passes']['executor']
assert c['turns']==3, c
assert round(c['total_cost_usd'],6)==0.03, c
assert c['usage']['input_tokens']==300, c
assert c['model_usage']['fake-executor-model']['inputTokens']==300, c
" || fail "17e: the executor cost record did not sum the three turns"
pass

# 17f. A case without follow_up_turns makes one call per leg and keeps the
#      single-turn cost record exactly as before (no 'turns' key).
rm -f "$TMP/fu-invoke.log"
FAKE_PLAN="$TMP/plan-clean.json" CACHE_INVOKE_LOG="$TMP/fu-invoke.log" \
  BEHAVIOURAL_EVAL_CLAUDE_BIN="$TMP/fake-claude-logged" \
  python3 "$RUNNER" --case "$TMP/case/evals.json" --out "$TMP/out-fu-none" \
    --configs with_skill --no-grade >/dev/null 2>&1
if grep -q -- '--resume' "$TMP/fu-invoke.log"; then
  fail "17f: a single-turn case resumed a session"
fi
python3 -c "
import json
c=json.load(open('$TMP/out-fu-none/eval-case-0/with_skill/run-1/cost.json'))['passes']['executor']
assert 'turns' not in c and c['total_cost_usd']==0.01, c
" || fail "17f: the single-turn cost record changed shape"
pass

# 17g. A turn that cannot resume fails the run loudly. Its writes never
#      happened, so the checks must not pass on the empty log, and the runner
#      sends no further turn.
fu_run "$RUNNER" "$TMP/out-fu-fail" FAKE_RESUME_FAIL=1
fu_field "$TMP/out-fu-fail" with_skill "g['execution_error']" | grep -q "follow-up turn 1" \
  || fail "17g: a failed resume did not fail the run: $(fu_field "$TMP/out-fu-fail" with_skill "g['execution_error']")"
[ "$(grep -c -- '--resume' "$TMP/fu-invoke.log")" = "2" ] \
  || fail "17g: the runner kept sending turns after one failed"
pass

# 17g'. The cost record of that run (#273). Turn 0 ran to a result event with
#       usage; turn 1 launched and its result carried none. The pass launched a
#       turn whose usage cannot be read, so it is `failed` -- cost unknown --
#       and turn 0's measured usage is kept rather than thrown away.
python3 -c "
import json
c=json.load(open('$TMP/out-fu-fail/eval-case-followup-0/with_skill/run-1/cost.json'))
e=c['passes']['executor']
assert e['status'] == 'failed', e
assert e['usage'] is not None and e['usage']['cache_read_input_tokens'] == 360, e
" || fail "17g': a later turn without usage did not leave the pass failed with the earlier turn's usage kept"
pass

# 17g''. A follow-up turn that cannot be sent (#273). Turn 0 completed with
#        usage but named no session, so the runner stops before turn 1 and
#        launches nothing more. Every launched turn was measured: `ok`, with
#        turn 0's usage kept, and the run still carries its error.
fu_run "$RUNNER" "$TMP/out-fu-nosid" FAKE_NO_SESSION_ID=1
fu_field "$TMP/out-fu-nosid" with_skill "g['execution_error']" | grep -q "could not be sent" \
  || fail "17g'': a turn 0 without session_id did not stop the follow-up: $(fu_field "$TMP/out-fu-nosid" with_skill "g['execution_error']")"
[ "$(grep -c -- '--resume' "$TMP/fu-invoke.log")" = "0" ] \
  || fail "17g'': the runner sent a follow-up turn with no session to resume"
python3 -c "
import json
c=json.load(open('$TMP/out-fu-nosid/eval-case-followup-0/with_skill/run-1/cost.json'))
e=c['passes']['executor']
assert e['status'] == 'ok', e
assert e['usage'] is not None and e['usage']['cache_read_input_tokens'] == 360, e
" || fail "17g'': a follow-up that could not be sent did not leave the pass ok with turn 0's usage kept"
pass

# 17g'''. An unmeasured turn stays unmeasured (#273). Turn 0's result carries no
#         usage; the two follow-up turns are measured. One launched turn's
#         usage is lost, so the pass is `failed` however the later turns went,
#         and the usage the later turns did report is kept.
fu_run "$RUNNER" "$TMP/out-fu-t0" FAKE_TURN0_NO_USAGE=1
[ "$(fu_field "$TMP/out-fu-t0" with_skill "g['execution_error']")" = "None" ] \
  || fail "17g''': the turn-0-no-usage lever failed the run: $(fu_field "$TMP/out-fu-t0" with_skill "g['execution_error']")"
[ "$(grep -c -- '--resume' "$TMP/fu-invoke.log")" = "4" ] \
  || fail "17g''': the follow-up turns did not run, so the next assertion proves nothing"
python3 -c "
import json
e=json.load(open('$TMP/out-fu-t0/eval-case-followup-0/with_skill/run-1/cost.json'))['passes']['executor']
assert e['status'] == 'failed', e
assert e['usage'] is not None and e['usage']['cache_read_input_tokens'] == 720, e
" || fail "17g''': a session whose first turn lost its usage was not left failed with the later turns' usage kept"
pass

# 17h. MUTATION: a runner that ignores the case's turns must fail 17a. Without
#      this, 17a could pass on a fake that wrote everything in turn 0.
FU_MUT="$(make_mutant followup \
  '    follow_ups = tuple(case.get("follow_up_turns", ()))' \
  '    follow_ups = ()')" || fail "could not build the follow-up mutant"
fu_run "$FU_MUT" "$TMP/out-fu-mut"
[ "$(fu_field "$TMP/out-fu-mut" with_skill "[e['passed'] for e in g['expectations']]")" = "[False, False]" ] \
  || fail "17h: mutation case is vacuous: dropping the turns did not change 17a"
pass

# 17i. MUTATION: a runner that resumes some other session must fail, not pass.
FU_MUT2="$(make_mutant followup-resume \
  'cmd += ["--resume", session_id]' \
  'cmd += ["--resume", "not-the-session"]')" || fail "could not build the resume mutant"
fu_run "$FU_MUT2" "$TMP/out-fu-mut2"
fu_field "$TMP/out-fu-mut2" with_skill "g['execution_error']" | grep -q "follow-up turn 1" \
  || fail "17i: mutation case is vacuous: resuming the wrong session still passed"
pass

echo "run-behavioural-eval.test.sh: $CASES cases passed"
