---
title: "The launch surface, not the worktree, decides which plugin copy a session loads"
date: 2026-12-02
category: workflow-issues
module: session-start-hook
problem_type: workflow_issue
component: tooling
symptoms:
  - "Some sessions show SessionStart hook output from other plugins but nothing from self-org"
  - "The missing sessions looked like git worktree sessions, so worktrees were blamed"
  - "A session ran an older plugin version than the one just installed"
root_cause: wrong_attribution
resolution_type: code_change
severity: medium
related_components:
  - grounding-readout
  - plugin-version-skew-check
tags:
  - plugin-install
  - version-skew
  - desktop-app
  - diagnosis
  - provenance
---

# The launch surface, not the worktree, decides which plugin copy a session loads

## Context

Two grounding misses on one morning (issue #152) were first read as "worktree
sessions do not load the plugin". The sample was small and the worktree pattern
looked clean. A read-only survey of the operator's computer showed that the
pattern was a correlation. Of the four desktop-app sessions in that window, two
were worktrees and two were not, and all four had SessionStart output with
nothing from self-org.

Each launch surface loads its own copy of the plugin:

| Launch surface | Copy it loads | Known failure |
| --- | --- | --- |
| Claude Code CLI, main checkout or worktree | the plugin cache, `~/.claude/plugins/cache/<marketplace>/self-org/<version>/` | none seen |
| Desktop app (Code tab) | the app's own copy under `.../local-agent-mode-sessions/.../rpm/plugin_*` | lags the install: one version behind 20 minutes after an update |
| Cloud session | the cache copy made when the environment was set up | stale until the environment is rebuilt |
| `--plugin-dir` (evals, development) | a git checkout | none |

So "is the plugin current?" has no single answer. Each surface needs its own
answer.

## Guidance

1. **Classify a miss by launch surface first.** Do not start from worktree,
   repository or time of day. Read the plugin root that the hook ran from.
2. **Read the channel stamp, not the path.** Since #152 the hook stamps a
   channel class next to the version in every payload, for example
   `self-org plugin v1.15.0 (desktop-app)`. The classes are `cache`,
   `desktop-app`, `checkout`, `other` and `unknown`. The case statement in
   `hooks-handlers/session-start.sh` computes `PLUGIN_CHANNEL` and tests the
   desktop-app pattern before the cache pattern, so a desktop copy whose path
   also looks cache-like is still classed as `desktop-app`. The stamp never
   holds a raw path, because transcripts can be shared and this repository is
   public.
3. **Use the readout, not grep.** `scripts/grounding-readout.sh` counts
   channels only from hook-output records (`CHANNEL_RE`) and reports
   `plugin channels seen` next to `plugin versions seen`, with JSON keys
   `plugin_channels_seen` and `sessions_without_plugin_channel`. A large
   `no channel stamp` count means copies older than #152.
4. **When you add a field to a tuple that a scanner returns, update every
   return path.** During this change, the early return in `scan()` for an
   unreadable file kept the old tuple length after the channel field was
   added. The main path was tested; the error path was not.

## Why This Matters

A wrong attribution sends the fix to the wrong place. Worktree handling would
have changed nothing, and the desktop app would have kept loading a lagging
copy. The version-skew alarm reads per channel for the same reason: a single
"installed version" hides the desktop copy that is behind it.

## When to Apply

- A session is missing hook output from this plugin.
- The readout shows an old or mixed set of versions.
- You change how the plugin is installed, or add a launch surface.

## Examples

Before #152, the payload said only `_Directive emitted by self-org plugin
v1.14.0._`. Nothing told the reader whether that copy was the cache or the
desktop app's own copy, so the lag looked like a failed install.

After #152, the same session stamps `v1.14.0 (desktop-app)` while a CLI
session at the same time stamps `v1.15.0 (cache)`. The readout shows both
channels, and the lag points at the desktop surface.

Follow-up for the fail-loud alarms in #122: the skew and fire-rate checks do
not read the channel yet.
