---
title: "Narrowing a shared org secret's repository access silently breaks every repo not on the list"
date: 2026-12-01
category: workflow-issues
module: release-tooling
problem_type: workflow_issue
component: tooling
applies_when:
  - "A workflow reads an organization secret that many repositories share"
  - "Someone changes that secret's repository access in the org settings"
  - "A public repository needs a credential from a 1Password vault"
root_cause: config_error
related_components:
  - release-please
  - promote-stable
  - org-secrets
tags:
  - github-actions
  - org-secrets
  - 1password
  - public-repo
  - adr-045
---

# Narrowing a shared org secret's repository access silently breaks every repo not on the list

## Context

The org secret `OP_SERVICE_ACCOUNT_TOKEN` is a whole-vault 1Password service-account token. Per this session's search, about 85 organization repositories reference it. Its repository access was changed to a single repository. Every other repository then received an empty string in its place, with no error from GitHub. In this repository that stopped releases for about seven days (#540); see [release-please ran green while the token it read was empty](../build-errors/release-please-green-run-hid-an-empty-org-secret.md).

This repository is public. Under ADR-045 (organization ADR, cited in this repo's [ADR-0013](../../adr/0013-github-secrets-for-single-consumer-credentials-1password-for-shared-ones.md)) a public repository must never receive the whole-vault token at all, so the narrowed access was correct for it. The defect was that this repository still depended on that token.

## Guidance

1. **A public repository reads 1Password through a scoped token only.** The scoped token reaches one item in the `ip-automation-public` vault. For the release key that token is `OP_RELEASER_PUBLIC_TOKEN`, and `release-please.yml` and `promote-stable.yml` both use it (PR #552).
2. **Pass the scoped token under the name `op` expects.** The 1Password CLI reads its token from the environment variable `OP_SERVICE_ACCOUNT_TOKEN`. Map the scoped secret to that name in the step's `env`, and the rest of the step does not change:

   ```yaml
   env:
     OP_SERVICE_ACCOUNT_TOKEN: ${{ secrets.OP_RELEASER_PUBLIC_TOKEN }}
   run: |
     op read "op://ip-automation-public/ip-releaser/private_key"
   ```

   The env name stays the same; only the secret on the right side and the vault in the path change. Review the right side, not the left.
3. **Treat a change to a shared secret's repository access as a change to every consumer.** Before narrowing access, list the repositories whose workflows reference the secret (code search for `secrets.<NAME>`). After the change, check the next run of each consumer job. The org-wide follow-up for this change is tracked in #557.
4. **Prefer "Private repositories" over a hand-kept list** for a secret that only private repositories may use. A list must be updated for every new consumer; the category cannot fall out of date, and it still keeps public repositories out.

## Why This Matters

GitHub does not report a secret that exists but is not shared with a repository. The workflow sees an empty value, and the first error comes from the tool that needed it, far from the cause. One settings change in the org UI can therefore stop releases, deployments or syncs in many repositories at once, each failing in its own words. When those jobs use a soft-failure design, as `release-please.yml` does, they also stay green.

## When to Apply

- When you add a workflow step that reads any org secret: check for an empty value first, and name the secret in the error.
- When you add a 1Password read to a public repository: use a scoped token on the public vault from the start.
- When you change an org secret's repository access: do the consumer check in step 3.

## Examples

Before PR #552, in `.github/workflows/release-please.yml`:

```yaml
env:
  OP_SERVICE_ACCOUNT_TOKEN: ${{ secrets.OP_SERVICE_ACCOUNT_TOKEN }}
run: |
  PEM=$(op read "op://ip-automation/ip-releaser/private_key" 2>/dev/null)
```

After PR #552:

```yaml
env:
  OP_SERVICE_ACCOUNT_TOKEN: ${{ secrets.OP_RELEASER_PUBLIC_TOKEN }}
run: |
  if [ -z "$OP_SERVICE_ACCOUNT_TOKEN" ]; then
    echo "::error::secrets.OP_RELEASER_PUBLIC_TOKEN is empty in this job. ..."
    exit 1
  fi
  PEM=$(op read "op://ip-automation-public/ip-releaser/private_key" 2>/dev/null)
```
