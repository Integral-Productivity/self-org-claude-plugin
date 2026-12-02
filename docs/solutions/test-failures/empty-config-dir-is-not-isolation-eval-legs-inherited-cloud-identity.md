---
title: "An empty CLAUDE_CONFIG_DIR is not isolation: both eval legs inherited the cloud session's identity"
date: 2026-12-02
category: test-failures
module: behavioural-evals
problem_type: best_practice
component: tooling
severity: high
applies_when:
  - "A test harness starts a child Claude Code session and needs it isolated from the parent"
  - "Changing how scripts/run-behavioural-eval.py builds a session's environment or checks its shape"
  - "Running the eval runner inside a Claude Code cloud session or any session with a remote identity"
tags:
  - behavioural-evals
  - hermeticity
  - environment
  - session-shape
  - test-design
---

# An empty CLAUDE_CONFIG_DIR is not isolation: both eval legs inherited the cloud session's identity

## Context

`scripts/run-behavioural-eval.py` runs each case twice: `with_skill` loads the plugin from this checkout with `--plugin-dir`, and `without_skill` (the control leg) loads nothing. The runner pointed `CLAUDE_CONFIG_DIR` at an empty per-run directory and believed that made each session hermetic.

It built the child environment by copying the parent environment and removing two keys (`CLAUDECODE`, `CLAUDE_CODE_SIMPLE`). Inside a Claude Code cloud session the parent carries the remote session identity. The child inherited it, and at start-up it synced the organization's copy of `self-org` into the "empty" config directory. Both legs then had `self-org:` commands, so the control leg was not a control (#550).

The session-shape check did not catch it. It asked whether any `self-org:` command was registered, so it could not tell the `--plugin-dir` checkout from the synced org copy. Both answer to the same name.

## Guidance

Build a child session's isolation by **addition**, and verify it by **source**.

1. **Allowlist the environment.** Start from an empty mapping and copy only the keys the child needs (`SESSION_ENV_ALLOW`), then set fixed values (`SESSION_ENV_FIXED`, for example `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`). A denylist cannot know about keys a future host adds.
2. **Check where the plugin came from, not what it is called.** Read the `plugins` list on the `system/init` event and compare each entry's source path with the checkout (`same_path`, through `realpath`). `with_skill` must load `self-org` from this checkout only. The control leg must load no `self-org` from any source.
3. **Check the sandbox after the probe.** `--validate-only` now fails if the per-run config directory gained `plugins/`, synced `skills/`, or a non-empty `remote-settings.json`. That is direct evidence that something synced into it.
4. **Report on failure, too.** `skills-eval.yml` writes the step summary even when the probe fails, so a broken isolation is visible in the run, not only in the log.

The corrected belief: "an empty `CLAUDE_CONFIG_DIR` makes a session hermetic" was false. The config directory is one input. The environment, the remote identity, and start-up sync are others.

## Why This Matters

A control leg that is not a control produces a delta of zero between two copies of the same configuration, and the report still looks healthy. That is the #226 failure in a new form: the harness cannot tell "the plugin changed nothing" from "both legs had the plugin". Every graded number from such a run compares the plugin with itself.

Checking by name cannot find this, because the leak carries the right name. Only the source path tells the two copies apart.

## When to Apply

- Before you add an environment variable to the child session: add it to `SESSION_ENV_ALLOW` and state why the child needs it. Never switch back to copying the parent environment.
- Before you trust a graded run from a new host (a cloud session, a new CI runner): run `python3 scripts/run-behavioural-eval.py --out /tmp/probe --validate-only --case evals/cases/tension-triage/evals.json` and read the session-shape and sandbox lines.
- When you add any other isolation claim to `CLAUDE.md`, `evals/README.md` or ADR 0014: name the check that verifies it.

## Examples

Before (denylist, check by name):

```python
env = {k: v for k, v in os.environ.items()
       if k not in ("CLAUDECODE", "CLAUDE_CODE_SIMPLE")}   # everything else inherited
env["CLAUDE_CONFIG_DIR"] = str(config_dir)
# session shape: "is any self-org: command registered?"
```

After (allowlist, check by source):

```python
env = session_env(config_dir)          # SESSION_ENV_ALLOW keys + SESSION_ENV_FIXED only
err = plugin_source_error(init, config)  # reads the init "plugins" list by source path
err = sandbox_sync_error(config_dir)     # --validate-only: did anything sync in?
```

Cases 10f and 11f in `scripts/run-behavioural-eval.test.sh` pin both halves: what the allowlist must let through, and that a sandbox with synced content, or an unreadable `remote-settings.json`, fails the probe.

## Related

- #550 (this defect), #226 (the earlier session-shape defect), #350 (re-seed the benchmark)
- [ADR 0014](../../adr/0014-eval-hermeticity-by-config-dir-isolation-not-bare.md), amended for #550
- [A check that compares two readings needs a must-pass case](one-sided-reader-mutant-passes-every-must-fail-case.md)
