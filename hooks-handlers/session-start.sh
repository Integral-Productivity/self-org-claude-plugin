#!/usr/bin/env bash
# self-org plugin -- SessionStart hook handler.
#
# Emits (via the Claude Code hook JSON envelope's
# `hookSpecificOutput.additionalContext`) up to two things, in order:
#
#   1. A role-grounding directive (issue #62, Track A PDCA-1) that DEMANDS
#      the session resolve + announce its active Holacratic role/circle before
#      its first substantive action -- emitted as-is when an authenticated
#      GlassFrog connector is detected in the local store (issue #283), and
#      gate-able besides. When none is detected, a CONDITIONAL form is emitted
#      instead: the session grounds only if its own tool list has a
#      glassfrog_get_me tool, because the local store cannot see a claude.ai
#      connector (issue #332).
#   2. A routine briefing: scheduled-task routines tagged with the `self-org/`
#      prefix that fire today or have anomalies (e.g., last fire failed).
#
# NEVER POSES A QUESTION. Nothing this hook emits may require an answer before
# work can start: a SessionStart payload reaches unattended sessions as readily
# as interactive ones, and a blocking question there has nobody to answer it
# (issue #283).
#
# NEVER writes nothing: when there is nothing to surface it emits a one-line
# quiet marker carrying the plugin version, so a transcript can always tell
# "ran with nothing to say" from "never ran" (issue #122 -- a stale copy that
# emitted nothing left no trace and went undetected for two weeks). Still
# fail-silent on *error*, so a broken hook never blocks the user's session.
#
# Routine discovery relies on the user's scheduled tasks being tagged with
# titles that start with `self-org/<role>/<routine>/<scope>` -- a convention
# set by the agentic-routines mechanism in v0.3+. In v0.2, before any routines
# exist, the routine half is effectively always silent (the right default);
# it becomes useful once routines are created in v0.3.
#
# The hook output format is the Claude Code hook JSON envelope with
# `hookSpecificOutput.additionalContext` (per the SessionStart convention
# demonstrated by learning-output-style).

set -uo pipefail

# ---------------------------------------------------------------------------
# Which version is actually running (issue #122).
#
# The outage #122 documents was a v0.6.0 copy being loaded while 0.10.2 was
# recorded as installed. It stayed invisible for two weeks precisely because
# nothing the hook emitted said which version produced it -- diagnosing it took
# archaeology across three install channels. Stamping the version into every
# payload turns that into a grep over transcripts.
#
# "unknown" when version.txt cannot be read, never blank: a missing version must
# read as missing, not as an empty string that looks like an absent field.
_hook_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || _hook_dir=""
PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-${_hook_dir%/hooks-handlers}}"
PLUGIN_VERSION="unknown"
# The directive cites the resolution procedure by path. The session's working
# directory is usually another repository, where a repo-relative path names
# nothing (#524), so cite it under the plugin root when the file is there.
RESOLUTION_DOC="skills/shared/actor-and-role-resolution.md"
if [[ -n "$PLUGIN_ROOT" && -r "$PLUGIN_ROOT/$RESOLUTION_DOC" ]]; then
  RESOLUTION_DOC="$PLUGIN_ROOT/$RESOLUTION_DOC"
fi
# Each heredoc holds @RESOLUTION_DOC@ once. It is spliced in by prefix and
# suffix removal, not ${var//pat/rep}: bash 4.2 and earlier (a stock Mac's
# /bin/bash 3.2) keep quotes in a quoted replacement, and bash 5.2 reads an
# unquoted `&` in one as the matched text.
if [[ -r "$PLUGIN_ROOT/version.txt" ]]; then
  PLUGIN_VERSION="$(tr -d '[:space:]' < "$PLUGIN_ROOT/version.txt")"
  [[ -n "$PLUGIN_VERSION" ]] || PLUGIN_VERSION="unknown"
fi

# Which copy of the plugin ran, as a class, never a raw path (#152). Desktop-app
# sessions load the app's own rpm copy, which lags each install; CLI and cloud
# sessions load the plugin cache. A worktree is not the discriminator: the
# launch surface is. The class goes in the stamp next to the version, so a
# transcript says both which version ran and which copy it came from. A raw
# path would put a home directory into every transcript, so only the class is
# written. The desktop-app test comes first: its copy can sit under a cache dir.
case "$PLUGIN_ROOT" in
  "")                                         PLUGIN_CHANNEL="unknown" ;;
  */local-agent-mode-sessions/*/rpm/plugin_*) PLUGIN_CHANNEL="desktop-app" ;;
  */.claude/plugins/cache/*)                  PLUGIN_CHANNEL="cache" ;;
  *)
    if [[ -e "$PLUGIN_ROOT/.git" ]]; then PLUGIN_CHANNEL="checkout"
    else PLUGIN_CHANNEL="other"; fi ;;
esac

# ---------------------------------------------------------------------------
# Part 1 -- Role-grounding directive (issue #62, Track A PDCA-1).
#
# The plugin *documents* the grounding standard (skills/shared/actor-and-role-
# resolution.md: resolve + announce the active role/circle, re-validate on
# pivot) but has no system mechanism that makes it hold. This injects a
# one-line, system-fired directive so grounding no longer depends on operator
# vigilance.
#
# HONEST BY CONSTRUCTION: a hook has NO MCP access at fire time (same scar as
# the routine half below -- see the note before LEDGER_FILE, and ADR-0004's
# "Strategy on file says..." narration scar). This directive therefore *demands
# the load*; it never *claims* grounding already happened. The wording says so
# explicitly.
#
# CONFIG (all optional). The default is on wherever the directive CAN be
# satisfied -- see the capability gate below, which is not optional and is the
# one condition #283 made non-negotiable:
#   HOLACRACY_GROUNDING_DIRECTIVE          on|off  (default on)  master toggle
#   HOLACRACY_GROUNDING_REQUIRE_GLASSFROG  on|off  (default off) only inject
#       when a GlassFrog connector is declared (a `.mcp.json` naming glassfrog
#       in the plugin root or cwd). This is a shell-detectable proxy for "the
#       connector is wired" -- it does not, and cannot, assert a live session.
#   HOLACRACY_GROUNDING_REQUIRE_PATH       <regex> (default unset) only inject
#       when $PWD matches this extended-regex (e.g. a governed-work worktree).
#   HOLACRACY_GROUNDING_EXCLUDE            <regex> (default unset) do NOT inject
#       when $PWD matches this extended-regex.
# When several gates are set they AND together, and EXCLUDE always wins.
#
# Why the scoping knob is an exclusion and not a positive gate (issue #122):
# every opt-in form shares one property -- a misconfiguration makes the
# directive silently absent, which is byte-for-byte the two-week outage this
# hook is recovering from. An opt-out inverts the failure mode: forgetting to
# configure it means the directive shows up somewhere unwanted, which is
# visible, mildly annoying, and one edit to fix. Given that this whole effort
# exists because a silent zero went undetected, the default belongs to the
# option whose failure announces itself.

# Portable lowercase (avoids ${var,,} for older bash).
_lc() { printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]'; }

# Truthy test for on|1|true|yes.
_truthy() {
  case "$(_lc "${1:-}")" in
    on|1|true|yes) return 0 ;;
    *) return 1 ;;
  esac
}

# ---------------------------------------------------------------------------
# Capability gate: is the GlassFrog connector actually AUTHENTICATED? (#283)
#
# The directive tells the session to call `glassfrog_get_me` before its first
# substantive action. When the connector is unauthenticated -- which includes
# EVERY non-interactive session, because the OAuth flow cannot run there -- that
# instruction cannot be carried out. What the session got instead was a failed
# tool call and, from the directive's own fallback, a question with nobody
# present to answer it. An Administration-tier control placed on a path where
# compliance is impossible reads as governance and functions as noise.
#
# WHAT SIGNAL, AND WHY THIS ONE
#
# A SessionStart hook is on the hot path of every session in every repo, so the
# check has to be local and fast. Four candidates were evaluated:
#
#   * The hook's own stdin/env. Carries session_id, transcript_path, cwd,
#     permission_mode, hook_event_name, source -- and no MCP state at all. The
#     harness documents no field and no environment variable that exposes MCP
#     connection or authentication status to a hook.
#   * `claude mcp list`, or any probe of the server URL. Both are network round
#     trips on the hot path. Disqualified on speed, not on accuracy.
#   * `~/.claude/mcp-needs-auth-cache.json`. Negative-only, and observably
#     stale: on the machine this was written on, glassfrog was unauthenticated
#     and absent from that cache. Absence there proves nothing.
#   * The harness's own MCP OAuth store. Local, small, and the very record the
#     harness consults to attach a bearer token to the server. This one.
#
# WHERE THAT STORE LIVES (#318). On macOS the harness keeps it in the login
# Keychain, as the generic password "Claude Code-credentials", and NOT in
# `.credentials.json`. A `.credentials.json` found on a Mac is a leftover: on
# the machine #318 was filed from it was two weeks stale, every token in it was
# empty, and the gate read it and withheld the directive in a session where
# GlassFrog answered 83 roles. So the Keychain item, when it can be read, IS
# the store, and the file is consulted only when it cannot be. The file is not
# a second opinion: letting a stale file vote would turn the false negative
# #318 reports into a false positive on the day someone logs out.
#
# The Keychain read is one local `security` call, no network. When it fails --
# no item, no `security` binary, not macOS -- the gate falls through to the
# file exactly as before, so Linux and every pre-#318 path is unchanged. A
# LOCKED keychain is not read at all: reading it raises the macOS unlock
# dialog (#319; see _glassfrog_authenticated).
#
# So: an entry under `mcpOAuth` whose server name contains "glassfrog" AND whose
# `accessToken` is a non-empty string. The empty-string case is not theoretical
# -- it is exactly what an OAuth flow that was started and never completed
# leaves behind, and it is why "an entry exists" is not the test.
#
# A FAILED GATE IS NOT A "NO" (#332). If the store is missing, unreadable, or
# holds no authenticated glassfrog entry, the hook does not know there is no
# connector -- only that it cannot see one. A claude.ai connector is never in
# this store, so until #332 this gate withheld the directive in every Cowork
# session. It now emits the conditional form instead, and the session decides
# from its own tool list. A2's objection to a gate that misfires into a silent
# absence (the #122 outage) still stands, and two things still answer it:
#   1. The failed-gate path always emits something: the conditional directive,
#      never nothing.
#   2. HOLACRACY_GROUNDING_ASSUME_GLASSFROG=on forces the gate open, for any
#      deployment whose token lives somewhere this check cannot see (a managed
#      enterprise store, a keychain item under a service name it does not
#      know). A false negative is then one environment variable from fixed
#      rather than an unfixable silent zero.
#
# CONFIG:
#   HOLACRACY_GROUNDING_ASSUME_GLASSFROG   on|off  (default off) treat the
#       connector as authenticated without consulting the store.
#   HOLACRACY_GROUNDING_KEYCHAIN           auto|on|off (default auto) consult
#       the macOS Keychain first. `auto` means "on macOS". `on` forces the
#       attempt anywhere a `security` command is on PATH, which is how the
#       Keychain path is exercised in tests on a Linux runner; `off` reads only
#       the file, which is how the rest of the suite stays independent of the
#       Keychain of whoever runs it.
#   HOLACRACY_GROUNDING_KEYCHAIN_SERVICE   <name>  (default derived from
#       CLAUDE_CONFIG_DIR, see _keychain_service) the generic-password service
#       to read.
#   HOLACRACY_GROUNDING_CREDENTIALS_FILE   <path>  (default
#       ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json) the file store,
#       read when the Keychain is off or yields nothing. Exists so both sides
#       of this gate are exercisable in tests.
_keychain_enabled() {
  case "$(_lc "${HOLACRACY_GROUNDING_KEYCHAIN:-auto}")" in
    on|1|true|yes) return 0 ;;
    off|0|false|no) return 1 ;;
    # $OSTYPE is set by bash itself at start-up, which also means a test cannot
    # set it from outside; HOLACRACY_GROUNDING_OSTYPE exists only so the suite
    # can exercise both sides of `auto`.
    *) [[ "${HOLACRACY_GROUNDING_OSTYPE:-${OSTYPE:-}}" == darwin* ]] ;;
  esac
}

# The Keychain service name for the ACTIVE profile (#319). Claude Code names
# the item per config dir: unset CLAUDE_CONFIG_DIR -> "Claude Code-credentials";
# set -> "Claude Code-credentials-" + the first 8 hex of sha256(<the literal
# CLAUDE_CONFIG_DIR string>). Observed live 2026-10-06 (/tmp/claude-alt ->
# ...-04923786), not documented, so HOLACRACY_GROUNDING_KEYCHAIN_SERVICE stays
# an override that wins outright. Reading the default item under another
# profile would let one profile's login vouch for another's.
#
# The hash costs one exec, and only when CLAUDE_CONFIG_DIR is set. sha256sum
# where it exists (8 ms measured), else shasum (18 ms, perl, on every macOS).
# Returns 1 when no hash tool exists: the caller then skips the Keychain and
# reads that profile's file, rather than guess at the default item.
_keychain_service() {
  if [[ -n "${HOLACRACY_GROUNDING_KEYCHAIN_SERVICE:-}" ]]; then
    printf '%s' "$HOLACRACY_GROUNDING_KEYCHAIN_SERVICE"
    return 0
  fi
  if [[ -z "${CLAUDE_CONFIG_DIR:-}" ]]; then
    printf '%s' "Claude Code-credentials"
    return 0
  fi
  local digest=""
  if command -v sha256sum >/dev/null 2>&1; then
    digest="$(printf '%s' "$CLAUDE_CONFIG_DIR" | sha256sum 2>/dev/null)"
  elif command -v shasum >/dev/null 2>&1; then
    digest="$(printf '%s' "$CLAUDE_CONFIG_DIR" | shasum -a 256 2>/dev/null)"
  fi
  [[ "$digest" =~ ^[0-9a-f]{8} ]] || return 1
  printf 'Claude Code-credentials-%s' "${digest:0:8}"
}

# Is the harness's MCP OAuth store holding an authenticated glassfrog entry?
#
# ONE python3 process does the Keychain step and the parse (#319). Live, a
# `security` read against a LOCKED login keychain raised the macOS unlock
# dialog and blocked until it was answered: 8.5 s and a password prompt at
# session start. So the Keychain step is two layers:
#   1. The lock state is asked first, through SecKeychainGetStatus on the
#      default keychain. That is a status query, not an item read; measured
#      against a locked keychain it returned "locked" without waiting on any
#      dialog. Locked, or unknowable on macOS -> the Keychain is skipped.
#   2. The read itself runs under a time limit and is killed with its process
#      group when it expires. Measured: killing `security` mid-dialog dismisses
#      the dialog. This catches whatever layer 1 cannot predict.
# Either way the gate falls back to the file, and on a Mac that usually means
# the conditional directive: announced, not silent, and not a prompt.
#
# Doing both in the parser's python3 keeps the cost where it was: the gate
# always started one python3 on macOS, since the Keychain item always names
# glassfrog. A separate python3 for the lock check would have added ~30-50 ms
# to every session start.
#
# Without the Keychain step (Linux, KEYCHAIN=off, no `security`, no hash tool)
# the shell pre-filter still spares the python3 start when the file cannot
# contain an authenticated entry, exactly as before.
#
# Test-only:
#   HOLACRACY_GROUNDING_KEYCHAIN_LOCKED   1|0  answer the lock question instead
#       of the Security framework, so the suite does not depend on the state of
#       the keychain of whoever runs it.
#   HOLACRACY_GROUNDING_KEYCHAIN_TIMEOUT  <seconds> (default 1) the read's
#       limit. A healthy read takes ~40 ms.
_glassfrog_authenticated() {
  _truthy "${HOLACRACY_GROUNDING_ASSUME_GLASSFROG:-off}" && return 0
  command -v python3 >/dev/null 2>&1 || return 1

  local service=""
  if _keychain_enabled && command -v security >/dev/null 2>&1; then
    service="$(_keychain_service)" || service=""
  fi

  local cred="${HOLACRACY_GROUNDING_CREDENTIALS_FILE:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json}"
  local file=""
  [[ -r "$cred" ]] && file="$(cat "$cred" 2>/dev/null)"

  if [[ -z "$service" ]]; then
    # Cheap pre-filter before paying for a python3 start-up: a store that does
    # not contain the string at all cannot contain an authenticated entry.
    # Matched in the shell, not with `grep <<<`: bash 3.2 (macOS /bin/bash)
    # backs a here-string with a temp file, which would put every token in the
    # store on disk.
    [[ "$file" == *[Gg][Ll][Aa][Ss][Ss][Ff][Rr][Oo][Gg]* ]] || return 1
  fi

  # Tokens travel on pipes only, never argv, the environment, or disk: the file
  # store on stdin, the Keychain item on `security`'s stdout into this process.
  # argv carries only the service NAME. The program is a single-quoted string,
  # so it must never contain a single quote: one would end the string early,
  # and the gate would fail closed on every run.
  printf '%s' "$file" | python3 -c '
import json, os, select, signal, sys, time


def keychain_locked():
    forced = os.environ.get("HOLACRACY_GROUNDING_KEYCHAIN_LOCKED", "").strip().lower()
    if forced in ("1", "on", "true", "yes"):
        return True
    if forced in ("0", "off", "false", "no"):
        return False
    if sys.platform != "darwin":
        # Not macOS, so there is no unlock dialog to raise. This is the Linux
        # runner exercising a stub.
        return False
    try:
        # Loaded by its fixed path: ctypes.util.find_library costs ~8 ms of
        # imports on the hot path to discover the same string.
        import ctypes
        sec = ctypes.cdll.LoadLibrary("/System/Library/Frameworks/Security.framework/Security")
        status = ctypes.c_uint32()
        if sec.SecKeychainGetStatus(None, ctypes.byref(status)) != 0:
            return True
        return not (status.value & 1)
    except Exception:
        # On macOS and unable to tell: do not risk the prompt.
        return True


def keychain_item(service):
    if not service or keychain_locked():
        return ""
    try:
        limit = float(os.environ.get("HOLACRACY_GROUNDING_KEYCHAIN_TIMEOUT") or 1)
    except ValueError:
        limit = 1.0
    # posix_spawnp, select and killpg rather than subprocess: the subprocess
    # import and its fork cost ~7 ms more on the hot path (measured, #319).
    r, w = os.pipe()
    null = os.open(os.devnull, os.O_RDWR)
    argv = ["security", "find-generic-password", "-s", service, "-w"]
    actions = [(os.POSIX_SPAWN_DUP2, null, 0), (os.POSIX_SPAWN_DUP2, w, 1),
               (os.POSIX_SPAWN_DUP2, null, 2), (os.POSIX_SPAWN_CLOSE, r)]
    # The child must lead its own process group so a timeout can kill all of
    # it. setsid does that, but some Python builds have no posix_spawn setsid
    # and raise NotImplementedError (#525); setpgroup=0 gives the same group.
    # A spawn that still fails means the Keychain cannot be read: return ""
    # so the caller falls back to the file, never let the error escape.
    try:
        try:
            pid = os.posix_spawnp("security", argv, os.environ,
                                  file_actions=actions, setsid=True)
        except NotImplementedError:
            pid = os.posix_spawnp("security", argv, os.environ,
                                  file_actions=actions, setpgroup=0)
    except (OSError, NotImplementedError):
        for fd in (r, w, null):
            os.close(fd)
        return ""
    os.close(w)
    os.close(null)
    chunks, expired = [], False
    deadline = time.monotonic() + limit
    while True:
        left = deadline - time.monotonic()
        if left <= 0 or not select.select([r], [], [], left)[0]:
            expired = True
            break
        chunk = os.read(r, 65536)
        if not chunk:
            break
        chunks.append(chunk)
    os.close(r)
    if expired:
        # The child leads its own process group (setsid or setpgroup): kill all of it.
        try:
            os.killpg(pid, signal.SIGKILL)
        except OSError:
            pass
    _, status = os.waitpid(pid, 0)
    if expired or not os.WIFEXITED(status) or os.WEXITSTATUS(status) != 0:
        return ""
    return b"".join(chunks).decode("utf-8", "replace")


# When the Keychain item can be read it IS the store; the file is consulted
# only when it cannot be (ADR-0008 A6).
raw = keychain_item(sys.argv[1] if len(sys.argv) > 1 else "")
if not raw.strip():
    raw = sys.stdin.read()
if "glassfrog" not in raw.lower():
    sys.exit(1)

try:
    store = json.loads(raw)
except Exception:
    sys.exit(1)

entries = store.get("mcpOAuth") if isinstance(store, dict) else None
if not isinstance(entries, dict):
    sys.exit(1)

for key, entry in entries.items():
    if not isinstance(entry, dict):
        continue
    # serverName is authoritative; the map key ("<server>|<hash>") is the
    # fallback for any record written without one.
    name = entry.get("serverName") or str(key).split("|", 1)[0]
    if "glassfrog" not in str(name).lower():
        continue

    token = entry.get("accessToken")
    if not isinstance(token, str) or not token.strip():
        # A discovery record with an empty token is an OAuth flow that was
        # begun and never finished. That is the unauthenticated state.
        continue

    # An expiry, when present, is only disqualifying with no refresh token --
    # otherwise the harness refreshes on first use. Epoch seconds and
    # milliseconds are both accepted; the threshold separates them.
    exp = entry.get("expiresAt")
    if isinstance(exp, (int, float)) and not entry.get("refreshToken"):
        seconds = exp / 1000.0 if exp > 1e11 else float(exp)
        if seconds <= time.time():
            continue

    sys.exit(0)

sys.exit(1)
' "$service" 2>/dev/null
}

# Honest proxy for "a GlassFrog connector is declared in the WORKING TREE": a
# readable .mcp.json naming glassfrog at $PWD, at $PWD/.claude, or anywhere up
# to and including the enclosing git root.
#
# This deliberately does NOT consult $CLAUDE_PLUGIN_ROOT. The plugin ships its
# own .mcp.json naming glassfrog, so probing there made the gate return true in
# every directory on the machine -- dead configuration that read as a working
# check (issue #122). The old form appeared to behave in the test suite only
# because CLAUDE_PLUGIN_ROOT is unset there; in production it is always set, so
# the gate was true everywhere it mattered. See G9.
#
# The walk to the git root fixes a second defect: the old check tested the exact
# $PWD only, so a session started in a subdirectory of a connector-declaring
# repo did not match.
_glassfrog_declared() {
  local dir="${PWD:-}" f
  [[ -n "$dir" ]] || return 1
  while [[ -n "$dir" ]]; do
    for f in "$dir/.mcp.json" "$dir/.claude/.mcp.json"; do
      [[ -r "$f" ]] && grep -qi 'glassfrog' "$f" 2>/dev/null && return 0
    done
    # Stop at the repo root (.git is a dir in a normal clone, a file in a
    # worktree) and at the filesystem root.
    [[ -e "$dir/.git" || "$dir" == "/" ]] && break
    dir="$(dirname "$dir")"
  done
  return 1
}

grounding=""
conditional=""
if _truthy "${HOLACRACY_GROUNDING_DIRECTIVE:-on}"; then
  inject=1
  if _truthy "${HOLACRACY_GROUNDING_REQUIRE_GLASSFROG:-off}"; then
    _glassfrog_declared || inject=0
  fi
  if [[ -n "${HOLACRACY_GROUNDING_REQUIRE_PATH:-}" ]]; then
    printf '%s' "${PWD:-}" | grep -Eq -- "${HOLACRACY_GROUNDING_REQUIRE_PATH}" 2>/dev/null || inject=0
  fi
  # Exclusion is evaluated last and wins over every positive gate.
  if [[ -n "${HOLACRACY_GROUNDING_EXCLUDE:-}" ]]; then
    printf '%s' "${PWD:-}" | grep -Eq -- "${HOLACRACY_GROUNDING_EXCLUDE}" 2>/dev/null && inject=0
  fi
  # The capability gate (#283) is evaluated last of all, and only for a
  # directive the operator's own configuration would otherwise have allowed
  # through. The ordering carries meaning in the output: operator-configured
  # suppression stays quiet, because the operator already knows they set it;
  # capability suppression ANNOUNCES ITSELF, because a missing connector is a
  # diagnosable condition the operator may not know about, and an absence
  # nobody can see is the #122 failure shape.
  #
  # A failed gate no longer means "withhold" (#332). The local store cannot see
  # a claude.ai connector -- its OAuth lives on claude.ai's side -- so in Cowork,
  # which delivers GlassFrog only that way, the gate failed in every session
  # while the connector answered tool calls. The hook cannot tell "no
  # connector" from "a connector it cannot see", but the session can: it reads
  # its own tool list. So the decision moves there. An unauthenticated local
  # server exposes only an `authenticate` tool, not `glassfrog_get_me`, so the
  # condition still keeps #283's property: no tool, no call, no question.
  #
  # The conditional form has its own first line, deliberately NOT the
  # directive's. scripts/grounding-readout.sh counts a firing by that line, and
  # a session with no GlassFrog tool must not be counted as one (ADR-0008 A7).
  if [[ "$inject" -eq 1 ]] && ! _glassfrog_authenticated; then
    inject=0
    conditional=$(cat <<'CONDITIONAL'
**self-org plugin: role-grounding check (conditional directive)**

This hook found no authenticated GlassFrog connector in the local MCP OAuth store. That store cannot see a claude.ai connector (Cowork, claude.ai), so the hook cannot tell whether GlassFrog is connected. Your own tool list can. Check it, including deferred tools listed by name only:

- If a tool whose name ends in `glassfrog_get_me` is available, from any server, this is the role-grounding directive. Before your first substantive action, resolve and announce the active Holacratic role/circle per `@RESOLUTION_DOC@`, following its bounded Step 2 call shape: do NOT pass `include_roles: true` to `glassfrog_get_me`, and do NOT call `glassfrog_list_my_roles` unpaged. Announce the result in your opening lines (e.g. "Operating as **Role of Circle**"). Grounding has NOT yet been performed; this only requests it. If the `glassfrog_get_me` call fails, or a step would need an answer nobody in this session can give: one line, no retry, no question. Write `Operating **unbound**:` and name the gap, then carry on with the work, per "Unattended Sessions and the Unbound State" in that file.
- If no such tool is available, make no GlassFrog call and do not ask about a role. Proceed with the work.
CONDITIONAL
)
    conditional="${conditional%%@RESOLUTION_DOC@*}${RESOLUTION_DOC}${conditional#*@RESOLUTION_DOC@}"
    # Version stamp outside the heredoc, as for the directive below.
    conditional="${conditional}"$'\n\n'"_Conditional directive emitted by self-org plugin v${PLUGIN_VERSION} (${PLUGIN_CHANNEL})._"
  fi
  if [[ "$inject" -eq 1 ]]; then
    grounding=$(cat <<'DIRECTIVE'
**self-org plugin: role-grounding directive**

Before your first substantive action this session, resolve and announce the active Holacratic role/circle per the procedure in `@RESOLUTION_DOC@` -- follow its Step 2 call shape, which is bounded: do NOT pass `include_roles: true` to `glassfrog_get_me`, and do NOT call `glassfrog_list_my_roles` unpaged. For a Partner who fills many roles both overflow the tool-result limit and cost you the turn. Then announce the result in your opening lines (e.g. "Operating as **Role of Circle**").

If the `glassfrog_get_me` call fails, or a step would need an answer nobody in this session can give: one line, no retry, no question. Write `Operating **unbound**:` and name the gap, then carry on with the work, per "Unattended Sessions and the Unbound State" in that file.

This grounding has NOT yet been performed -- this directive only requests it and does not assert it happened (the hook has no GlassFrog access at fire time). If work crosses into another role's remit, name the boundary and mark a chapter.
DIRECTIVE
)
    grounding="${grounding%%@RESOLUTION_DOC@*}${RESOLUTION_DOC}${grounding#*@RESOLUTION_DOC@}"
    # Stamp the running version. Appended AFTER the heredoc and never inside it:
    # scripts/grounding-readout.sh derives its detection marker from the first
    # non-empty line of this `DIRECTIVE` heredoc at run time, and its header
    # warns that windows are only comparable within one directive revision. A
    # version string inside the block would change every release and silently
    # break that comparison.
    grounding="${grounding}"$'\n\n'"_Directive emitted by self-org plugin v${PLUGIN_VERSION} (${PLUGIN_CHANNEL})._"
  fi
fi

# Discover today's self-org routines (and legacy holacracy/ ones).
#
# Why not call `mcp__scheduled-tasks__list_scheduled_tasks` from the hook?
# Hooks run as plain shell commands without access to MCP tooling at
# session-start time. The honest answer for v0.2 is: there's no shell-level
# way to query the scheduled-tasks MCP from a hook script. The agentic-
# routines mechanism in v0.3 will write a per-actor routine ledger file
# (e.g., `${HOME}/.claude/holacracy/routines.jsonl`) that the hook can read
# without needing MCP at hook time.
#
# Until that ledger exists, we exit silently. This is the documented
# "silent when nothing to report" behaviour.

LEDGER_FILE="${HOLACRACY_ROUTINE_LEDGER:-${HOME}/.claude/holacracy/routines.jsonl}"

# The routine briefing (Part 2) is optional. If there's no readable ledger
# (expected in v0.2) or no python3 for JSON parsing, leave the briefing empty
# and fall through to the combine step -- the grounding directive (Part 1) may
# still need to emit. We must NOT exit the whole hook here.
#
# Ledger line shape. Each line is a JSON object with at least:
#   { "id": "...", "title": "self-org/secretary/pre-tactical-prep/operations",
#     "next_fire": "2026-05-23T18:00:00Z",
#     "last_fire": "2026-05-16T18:00:00Z",
#     "last_status": "ok" | "error" | "skipped" }
# We surface routines whose next_fire is today, or whose last_status is
# "error". Anything else is omitted.
briefing=""
if [[ -r "$LEDGER_FILE" ]] && command -v python3 >/dev/null 2>&1; then
briefing=$(python3 - <<'PY' "$LEDGER_FILE" 2>/dev/null || true
import datetime as dt
import json
import os
import sys

ledger_path = sys.argv[1]
today = dt.date.today()


def _date(s):
    """Local calendar date for an ISO-8601 instant.

    Ledger timestamps are UTC (`...Z`), but a routine's "today" means today in
    the user's timezone -- so tz-aware values are converted to local before the
    date is taken. Taking .date() straight off the UTC value and comparing it
    against dt.date.today() (which is local) mixes timezones: for the hours the
    two calendar dates disagree -- ~7h/day in Pacific -- a routine genuinely due
    today does not surface, and windows are off by one. Issue #132; that
    mismatch also made the test suite pass under a UTC CI runner while failing
    locally, so it would have been wired in green and stayed broken.
    """
    try:
        d = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
    except Exception:
        return None
    if d.tzinfo is not None:
        d = d.astimezone()
    return d.date()


due = []
anomalies = []

try:
    with open(ledger_path, "r") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
            except json.JSONDecodeError:
                continue

            title = entry.get("title", "")
            # `holacracy/` is the pre-1.0 prefix; still accepted so routines
            # scheduled before the rename keep surfacing (ADR-0020).
            if not title.startswith(("self-org/", "holacracy/")):
                continue

            # Anomaly check
            if entry.get("last_status") == "error":
                anomalies.append(
                    f"- {title}: last fire FAILED ({entry.get('last_fire', 'unknown time')})"
                )

            # Surfacing window. Prefer surface_from/surface_until; fall back to
            # next_fire's day for legacy entries that carry no window. A window
            # match (not exact day) is correct because a routine may fire late
            # -- on next app launch -- so the packet should show across the
            # prep-to-meeting window.
            sf = _date(entry["surface_from"]) if entry.get("surface_from") else None
            su = _date(entry["surface_until"]) if entry.get("surface_until") else None
            if sf or su:
                in_window = (sf or today) <= today <= (su or today)
            else:
                nxt = _date(entry["next_fire"]) if entry.get("next_fire") else None
                in_window = (nxt == today)

            if not in_window:
                continue

            summary = entry.get("packet_summary")
            if summary:
                # New-style entry with a built packet: surface the sanitized
                # summary, the freshness marker, and a pointer to the full draft.
                item = f"- {title}\n  {summary}\n  (as of {entry.get('built_at', 'unknown')}"
                if entry.get("packet_path"):
                    item += f"; full draft: {entry['packet_path']}"
                item += ")"
                due.append(item)
            else:
                # Legacy / metadata-only entry: render exactly as before.
                nxt = entry.get("next_fire")
                when = ""
                if nxt:
                    try:
                        when = dt.datetime.fromisoformat(nxt.replace("Z", "+00:00")).strftime("%H:%M %Z").strip()
                    except ValueError:
                        when = ""
                due.append(f"- {title}" + (f" (fires {when})" if when else ""))
except Exception:
    # Fail-silent.
    sys.exit(0)

if not due and not anomalies:
    sys.exit(0)

lines = ["**self-org plugin: routine briefing**", ""]
if due:
    lines.append("Routines ready / firing today:")
    lines.extend(due)
    lines.append("")
if anomalies:
    lines.append("Anomalies (review needed):")
    lines.extend(anomalies)
    lines.append("")
lines.append("Run `/self-org:routines` for full inventory.")

print("\n".join(lines))
PY
)
fi

# Combine the grounding directive (Part 1) and the routine briefing (Part 2)
# into a single additionalContext payload. Either may be empty; if both are,
# exit silent. When both are present the grounding directive leads, separated
# by a horizontal rule.
#
# `$conditional` stands in for `$grounding` when the capability gate could not
# confirm a connector (#283, #332). It asks nothing and requires no answer: its
# no-tool branch tells the session to make no call and proceed. That is the
# whole contract -- a SessionStart payload has no guarantee of a human at the
# other end, so it must never pose a question.
lead="${grounding:-$conditional}"
if [[ -n "$lead" && -n "$briefing" ]]; then
  additional_context="${lead}"$'\n\n---\n\n'"${briefing}"
elif [[ -n "$lead" ]]; then
  additional_context="$lead"
elif [[ -n "$briefing" ]]; then
  additional_context="$briefing"
else
  # NEVER exit silent (issue #122).
  #
  # A hook that writes nothing to stdout leaves no record in the transcript at
  # all, so "ran and had nothing to surface" is indistinguishable from "never
  # ran" -- which is exactly how a stale copy emitting nothing went undetected
  # for two weeks. This marker is the smallest thing that makes the difference
  # observable, and it carries the version for the same reason.
  #
  # It deliberately does NOT contain the directive's marker line, so
  # scripts/grounding-readout.sh will not miscount a quiet session as a
  # directive firing.
  additional_context="_self-org plugin v${PLUGIN_VERSION} (${PLUGIN_CHANNEL}): session-start hook ran; nothing to surface._"
fi

# Emit the SessionStart envelope.
#
# Pass the payload as an argv argument (not interpolated into the Python
# source) so arbitrary packet-summary text -- including triple-quotes or a
# trailing backslash from GlassFrog data -- cannot break the heredoc and
# silently drop the envelope. The quoted heredoc delimiter prevents shell
# expansion inside the script. Fail-silent.
python3 - "$additional_context" <<'PY' 2>/dev/null
import json, sys
additional_context = sys.argv[1]
print(json.dumps({
    "hookSpecificOutput": {
        "hookEventName": "SessionStart",
        "additionalContext": additional_context
    }
}))
PY

exit 0
