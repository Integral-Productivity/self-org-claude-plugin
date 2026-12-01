---
title: "A check that compares two readings needs a must-pass case, or a one-sided mutant survives"
date: 2026-11-30
category: test-failures
module: skills-lint
problem_type: best_practice
component: tooling
severity: medium
applies_when:
  - "A lint check or test compares two readings of the same input, such as a base copy and a working copy"
  - "Adding mutation cases for such a check in scripts/skills-lint.test.sh"
tags:
  - mutation-testing
  - skills-lint
  - false-positive
  - diff-check
  - test-design
---

# A check that compares two readings needs a must-pass case, or a one-sided mutant survives

## Context

Check 4 in `scripts/skills-lint.sh` asks whether a skill's body changed since the base. It reads the base copy and the working copy through the same `_body` helper and diffs the two results. PR #539 (#528, #536) moved both call sites from a re-opening `sed '/^---$/,/^---$/d'` range to `_body`, and added mutation cases 4e and 4f.

During #538, each call site was reverted alone to the old `sed` range in a scratch copy. Both one-sided mutants passed all 81 cases. The suite did not pin either call site.

## Guidance

When a check compares two readings, give it at least one **must-pass** case whose input differs between the readers. Must-fail cases alone cannot pin one side.

The reason: if only one side changes its reader, the two readings of an unchanged body differ. The check then over-detects. Every check-4 case before #538 asserted "lint must fail", and an over-detecting check still fails, so every case stayed green.

Case 4g in `scripts/skills-lint.test.sh` is the must-pass twin. A skill whose body holds two `---` horizontal rules gets a frontmatter-only edit with no version bump, and the lint must pass. A one-sided reader strips the rule block on one side only, sees a body change, and fails 4g.

## Why This Matters

A mutation case that cannot fail is the failure that `CLAUDE.md` warns about ("A mutation harness that cannot fail is worse than no mutation harness"). Here each case could fail, but only in one direction, so it measured nothing about one-sided reverts. The gap was invisible until each call site was mutated on its own.

## When to Apply

- Any check that diffs, counts or compares two readings of one source.
- Before you claim a call site is pinned: revert that site alone in a scratch copy, run the suite, and see a case fail.

## Examples

- Must-fail case (4e): a body edit between two rules, no bump. Lint must fail. A one-sided mutant also fails it, so 4e does not catch that mutant.
- Must-pass case (4g): a frontmatter-only edit, no bump. Lint must pass. A one-sided mutant reports a false body change, so 4g catches it.

## Related

- Issues #528, #536, #538; PR #539.
- `scripts/skills-lint.test.sh` cases 4e, 4f, 4g.
