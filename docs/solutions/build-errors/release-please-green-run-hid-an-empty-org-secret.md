---
title: "release-please ran green for seven days while the 1Password token it read was empty"
date: 2026-12-01
category: build-errors
module: release-tooling
problem_type: build_error
component: tooling
symptoms:
  - "No release PR opened for about seven days although releasable commits were on main"
  - "Every release-please run on main was green"
  - "The run's only signal was a generic annotation: missing vault item, expired token, or 1Password outage"
  - "The release-latency alarm filed a no-release-pr stall issue (#540)"
root_cause: missing_validation
resolution_type: code_fix
severity: high
related_components:
  - release-please
  - ip-releaser
  - release-latency-alarm
tags:
  - github-actions
  - release
  - 1password
  - org-secrets
  - soft-failure
---

# release-please ran green for seven days while the 1Password token it read was empty

## Problem

Four releasable commits sat on `main` with no release PR from about 2026-11-24 to 2026-12-01. `release-please.yml` ran on every push and every run was green. The release-latency alarm filed #540 on 2026-11-25 with cause **no-release-pr** and pointed at the run's annotations. The annotations did not name the real cause.

## Symptoms

- `stable` and the latest tag stayed on the previous version while `main` gained four `feat:`/`fix:` commits.
- Each `release-please.yml` run finished green. The PEM step showed one annotation: "Failed to read PEM from 1P (missing vault item …, expired token, or 1P outage)".
- Nothing in the job said that the token was empty.

## What Didn't Work

- **Reading the annotation as written.** It listed three causes: a missing vault item, an expired token, and an outage. None of them was true. The vault item existed and the token was valid. The token simply did not reach this repository.
- **Treating the green run as health.** The workflow has a soft-failure contract (see its header comment): when credentials are absent or the PEM read fails, the step emits an annotation, and `continue-on-error` lets the job exit 0. That contract is deliberate, so that release tooling never blocks `main`. It also means a green run says nothing about whether a release PR was opened.

## Solution

The root cause was outside the repository. The org secret `OP_SERVICE_ACCOUNT_TOKEN` had its repository access narrowed to one other repository. In this repository the expression `${{ secrets.OP_SERVICE_ACCOUNT_TOKEN }}` therefore resolved to an empty string, `op read` failed, and the step fell into the generic message.

PR #552 made two changes in `.github/workflows/release-please.yml`, in the PEM step:

1. Check the precondition before using it, with an error that names the secret and the setting to check:

   ```bash
   if [ -z "$OP_SERVICE_ACCOUNT_TOKEN" ]; then
     echo "::error::secrets.OP_RELEASER_PUBLIC_TOKEN is empty in this job. Check that the org secret exists and that its repository access includes this repo (#540)."
     exit 1
   fi
   ```

2. Read the PEM with the scoped `OP_RELEASER_PUBLIC_TOKEN` from the public-only vault, not the whole-vault token. See [an org secret's repository access is a silent dependency](../workflow-issues/narrowing-a-shared-org-secret-silently-breaks-unlisted-repos.md) for that half of the lesson.

The step keeps `continue-on-error`, so the run is still green on failure. The release-latency alarm remains the thing that turns a green-but-idle run into an open issue. What changed is that the annotation the alarm points to now names the cause.

## Why This Works

GitHub Actions does not fail a job when a referenced secret is missing or not shared with the repository. The expression evaluates to an empty string. Any later tool that needs the value fails with its own error, which describes the tool's view ("cannot authenticate") and not the cause ("this secret is not shared with this repository"). An explicit empty check moves the failure to the first place where the cause is still known.

## Prevention

- **Check every secret-derived env var for emptiness before its first use**, and name the secret and its repository-access setting in the error. This applies most to steps with `continue-on-error` or a soft-failure contract, where the annotation is the only evidence.
- **An alarm that says "read the annotations" is only as good as the annotations.** When you add a soft-failure path, write its message for the person who arrives from the alarm.
- **Act on the stall issue the day it opens.** The alarm (`scripts/release-pr-age-check.sh`, cause no-release-pr) fired about one day into the stall. The remaining six days were time with an open issue and no action.
- A possible check, not built: a lint over `.github/workflows/*.yml` that fails when a step passes `secrets.*` into `env` and runs a command that needs it without an empty test first. The repo has no workflow lint setup for this today, so this stays a proposal.
- A sibling stall on the same workflow, with a different cause: [release-please fails when the release App lacks the workflows permission](release-please-fails-when-release-app-lacks-workflows-permission.md).
