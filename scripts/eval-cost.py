#!/usr/bin/env python3
"""Derive eval cost figures from the per-run cost records, and correct the benchmark.

    scripts/eval-cost.py aggregate --run-tree "$RUNNER_TEMP/benchmark" \
                                   --out "$RUNNER_TEMP/benchmark/cost-summary.json"
    scripts/eval-cost.py correct --benchmark "$RUNNER_TEMP/benchmark/benchmark.json" \
                                 --cost "$RUNNER_TEMP/benchmark/cost-summary.json"

WHY THE DERIVATION LIVES HERE AND NOT IN THE RUNNER
---------------------------------------------------
`run-behavioural-eval.py` stores what the result event reported, verbatim, and
interprets none of it. That split is what makes an unrecognised usage field
harmless: it cannot reach an arithmetic path, because the only arithmetic is
here. It also means a change to the rules below is re-runnable over artifacts
CI already retained, instead of costing another graded run.

WHICH FIELDS ARE SUMMED, AND WHY IT IS A NAMED SET
--------------------------------------------------
"Every field the result event reports" cannot be implemented literally, and the
reasons are all live shapes rather than hypotheticals:

  service_tier      a STRING sitting in an object otherwise full of counts;
                    int() raises on it, in a path that runs after a 40-minute
                    paid run
  cache_creation    the 1-hour cache tier's nested breakdown, reported
                    ALONGSIDE the flat cache_creation_input_tokens it
                    decomposes -- summing both double-counts cache creation and
                    corrupts the hit-rate denominator with it
  server_tool_use   {"web_search_requests": N}, not a token count at all

So storage keeps everything and derivation sums TOKEN_FIELDS. A field outside
that set is retained in the record and contributes to nothing here. Cache
creation is counted from the flat field only, which is what makes the nested
breakdown's presence a no-op rather than a doubling.

WHY USD IS READ AND NEVER COMPUTED
----------------------------------
The result event carries `total_cost_usd`, and each `modelUsage` entry carries
`costUSD`. A price table kept in this repo would drift silently with every
pricing change and be wrong in a way nothing would detect. Cost is a field
read.

TWO SOURCES, ONE AUTHORITY (#279)
----------------------------------
`usage` on the terminal result event is NOT a reliable cumulative session
total. #279 found it undercounts in three concrete, reproducible ways: a
fixed-size auxiliary model call that never produces a visible turn (a
constant few hundred tokens on every `without_skill` executor pass, per eval
case, first characterised while settling #222); a `Task` subagent's own turns
(up to tens of times larger, only on `with_skill` executor passes that
actually dispatch a subagent); and, on every grader pass, whatever internal
call produces its schema-conformant JSON output. `modelUsage` is the complete
picture in all three cases -- it is a per-model roll-up of every API call the
process made, so a hidden or subagent call still lands in it even when
`usage` never saw it. The per-model sum is therefore the token authority
whenever the map carries the full field set on every entry (a partial map is
a reporting difference, not something to trust over `usage`); `usage` is the
fallback for a partial or absent map, and for the one direction a full map
still cannot explain -- summing to LESS than `usage`, which means the map
itself is untrustworthy rather than that a hidden call happened.

A PASS THAT FAILED IS NOT A PASS THAT COST NOTHING
--------------------------------------------------
`not_invoked` is a structural zero: no subprocess was started. `failed` means a
subprocess was launched -- a full-timeout generation thrown away, a process
that died without output -- and at least part of its usage is unrecoverable.
Both passes follow the same contract (the runner's COST STATES; #273 brought
the executor onto it, so a run the runner rejected after its session completed,
or a session whose result reported an error and carried usage, is `ok` with
its usage). Averaging `failed` into `not_invoked` as zero
under-reports spend on exactly the runs that wasted it, so unknown-cost passes
are counted and reported, never folded into a total as zeros. A `failed` pass
may still carry usage -- an earlier turn that was measured -- and that part is
summed; the pass is counted unknown for the part that is not.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import pathlib
import sys

# The flat token fields, and the only things summed anywhere in this file.
# `cache_creation_input_tokens` is the flat total; the nested `cache_creation`
# object that accompanies it on the 1-hour tier decomposes this same number and
# is deliberately absent from this list.
TOKEN_FIELDS = (
    "input_tokens",
    "output_tokens",
    "cache_creation_input_tokens",
    "cache_read_input_tokens",
)

# `modelUsage` is camelCase where `usage` is snake_case, because they come from
# different layers upstream. Neither is normalized at rest; the mapping lives
# here, at the one place both are read.
MODEL_FIELDS = {
    "input_tokens": "inputTokens",
    "output_tokens": "outputTokens",
    "cache_creation_input_tokens": "cacheCreationInputTokens",
    "cache_read_input_tokens": "cacheReadInputTokens",
}

PASSES = ("executor", "grader")

# The two configurations the aggregator computes its delta between. Named here
# rather than inline so the delta site and its guard cannot drift apart.
PRIMARY_CONFIG = "with_skill"
BASELINE_CONFIG = "without_skill"


def warn(message: str) -> None:
    """A GitHub Actions annotation that is still readable outside CI."""
    print(f"::warning::{message}", file=sys.stderr)


def count(value) -> int:
    """A token count, or zero for anything that is not one.

    Guards the three ways a usage object carries a non-count: a string
    (`service_tier`), a nested object (`cache_creation`, `server_tool_use`), and
    a bool -- which is an int in Python and would otherwise add 1.
    """
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return 0
    return int(value)


def sum_tokens(usage: dict | None) -> dict:
    """The named fields, each defaulting to zero, plus their total."""
    usage = usage or {}
    out = {field: count(usage.get(field)) for field in TOKEN_FIELDS}
    out["total"] = sum(out[field] for field in TOKEN_FIELDS)
    return out


def hit_rate(created: int, read: int) -> float | None:
    """Cache reads over cache reads plus cache creations.

    None rather than 0.0 when nothing was cached either way: a run with no cache
    activity has no hit rate, and reporting 0.0 would read as "caching is on and
    missing every time", which is a different and alarming claim.
    """
    denominator = created + read
    if denominator <= 0:
        return None
    return round(read / denominator, 4)


def model_totals(model_usage: dict | None) -> dict:
    """Per-model token counts and USD, keyed by the model that served them.

    Every entry is kept. Taking the first key -- which is how the executor model
    is resolved elsewhere -- would silently drop a subagent's model and its
    spend.
    """
    out = {}
    for name, entry in (model_usage or {}).items():
        if not isinstance(entry, dict):
            continue
        totals = {field: count(entry.get(camel)) for field, camel in MODEL_FIELDS.items()}
        totals["total"] = sum(totals.values())
        cost = entry.get("costUSD")
        totals["usd"] = float(cost) if isinstance(cost, (int, float)) and not isinstance(cost, bool) else None
        out[str(name)] = totals
    return out


def derive_pass(record: dict | None, label: str) -> dict:
    """One pass's derived figures, from its stored raw record."""
    record = record or {}
    status = record.get("status") or "unknown"
    tokens = sum_tokens(record.get("usage"))
    models = model_totals(record.get("model_usage"))
    usd = record.get("total_cost_usd")
    usd = float(usd) if isinstance(usd, (int, float)) and not isinstance(usd, bool) else None

    # Spend that happened but cannot be totalled. Flagged so a total can say how
    # much of itself is missing instead of implying zero.
    #
    # Two ways in, and keying only on `failed` missed the second. A pass can be
    # recorded `ok` and still carry no usage object: the grader's success path
    # takes whatever `payload.get("usage")` returns, and a record written by a
    # runner older than #273 marked the executor `ok` whenever no execution
    # error was set, result event or not. Treating that as a measured zero is
    # precisely the "unmeasured presented as measured" failure this ledger
    # exists to prevent -- and it is worse than a visible gap, because a zero
    # averages into a total and quietly drags it down.
    cost_unknown = status == "failed" or (status != "not_invoked"
                                          and record.get("usage") is None)
    if cost_unknown and status != "failed":
        warn(f"{label}: pass reported status {status!r} with no usage object; "
             "recording its cost as unknown rather than zero")

    # AE10 / #279: the per-model map is the token authority when it is full --
    # it is the only one of the two that reflects a hidden auxiliary call, a
    # Task subagent's turns, or the grader's own internal call, none of which
    # reach `usage`. Compared only when the map carries the full field set on
    # every entry -- a partial map is a reporting difference, not a
    # discrepancy, and warning on it would train readers to ignore the warning.
    #
    # "Full" means every field is a genuine count, not merely present: a key
    # that exists but holds null still leaves `full` False, because count()
    # silently reads a null as 0 -- treating that as complete would let a
    # partially-corrupted map promote a truncated model_total with no warning
    # at all, one field short of the exact silent undercount #279 exists to
    # catch.
    model_total = sum(m["total"] for m in models.values())
    entries = [e for e in (record.get("model_usage") or {}).values() if isinstance(e, dict)]
    full = bool(entries) and all(
        all(isinstance(entry.get(camel), (int, float)) and not isinstance(entry.get(camel), bool)
            for camel in MODEL_FIELDS.values())
        for entry in entries)
    usage_total = tokens["total"]
    if status == "ok" and full and model_total != usage_total:
        if model_total > usage_total:
            tokens = {field: sum(m[field] for m in models.values()) for field in TOKEN_FIELDS}
            tokens["total"] = model_total
        else:
            # The map is supposed to be the superset; summing to LESS than
            # `usage` means the map itself is broken, not that a hidden call
            # happened -- that direction still warns and keeps `usage`.
            warn(f"{label}: the per-model map sums to {model_total} tokens but "
                 f"usage reports {usage_total}; recording the usage figure")

    return {
        "status": status,
        "reason": record.get("reason"),
        "tokens": tokens,
        "cache_hit_rate": hit_rate(tokens["cache_creation_input_tokens"],
                                   tokens["cache_read_input_tokens"]),
        "usd": usd,
        "models": models,
        "cost_unknown": cost_unknown,
    }



def write_json_atomic(path: pathlib.Path, data) -> None:
    """Write `data` as JSON so `path` is never seen half-written (#270).

    The text goes to a sibling temp file first and then os.replace() swaps it
    in, which is atomic within one filesystem. A job killed mid-write leaves the
    previous file intact and a stray temp file, never a truncated target. The
    sibling location matters: a temp file on another filesystem would make the
    replace a copy, and a copy can be torn again.
    """
    tmp = path.with_name(f".{path.name}.tmp")
    try:
        tmp.write_text(json.dumps(data, indent=2))
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)

def read_json(path: pathlib.Path):
    """One unreadable record must not take the whole run tree with it.

    `UnicodeDecodeError` is in the list because a job killed mid-write leaves
    exactly that: a file with a truncated multi-byte sequence. It is a subclass
    of ValueError, not of OSError or JSONDecodeError, so catching only those two
    let a single corrupt record abort the aggregation of every other record --
    the opposite of what the skip-with-warning design promises, on the one
    occasion it is most needed.
    """
    try:
        return json.loads(path.read_text())
    except (OSError, UnicodeDecodeError, json.JSONDecodeError, ValueError) as exc:
        warn(f"{path}: unreadable ({exc}); skipping")
        return None


def collect(tree: pathlib.Path) -> dict:
    """Walk `eval-*/<config>/run-*/cost.json` into a per-run list.

    `eval_id` is read from eval_metadata.json rather than parsed out of the
    directory name, so it is byte-identical to the value the aggregator copied
    into its own rows. The correction joins on it, and a join key derived two
    different ways is a join waiting to break.
    """
    runs = []
    cli_versions = set()
    for eval_dir in sorted(tree.glob("eval-*")):
        if not eval_dir.is_dir():
            continue
        meta = read_json(eval_dir / "eval_metadata.json") or {}
        # The fallback has to produce a key that could actually JOIN. The
        # directory is `eval-<suite>-<id>` while the runner writes
        # `<suite>-<id>`, so falling back to the bare directory name yields an
        # id that matches nothing in the benchmark -- a guaranteed mis-join,
        # silently, exactly when the metadata could not be read.
        eval_id = meta.get("eval_id")
        if not eval_id:
            eval_id = eval_dir.name[len("eval-"):] if eval_dir.name.startswith("eval-") \
                else eval_dir.name
            warn(f"{eval_dir}: no eval_id in eval_metadata.json; "
                 f"deriving {eval_id!r} from the directory name")
        for run_dir in sorted(eval_dir.glob("*/run-*")):
            record = read_json(run_dir / "cost.json")
            if record is None:
                continue
            config = run_dir.parent.name
            label = f"{eval_id}/{config}/{run_dir.name}"
            if record.get("cli_version"):
                cli_versions.add(str(record["cli_version"]))
            passes = {p: derive_pass((record.get("passes") or {}).get(p), f"{label} {p}")
                      for p in PASSES}
            runs.append({
                "eval_id": eval_id,
                "config": config,
                "run_number": int(run_dir.name.split("-")[-1]) if run_dir.name.split("-")[-1].isdigit() else None,
                # The figure the correction writes: both passes, over the named
                # fields, which is exactly what R10 defines.
                "tokens_total": sum(passes[p]["tokens"]["total"] for p in PASSES),
                "passes": passes,
            })
    return {"runs": runs, "cli_versions": sorted(cli_versions)}


def summarize(runs: list) -> dict:
    """Per-config totals, kept split by pass and never blended."""
    configs: dict = {}
    for run in runs:
        bucket = configs.setdefault(run["config"], {
            "runs": 0,
            "tokens_total": 0,
            "usd": 0.0,
            "usd_known": False,
            "passes_with_unknown_cost": 0,
            "passes": {p: {"tokens": {f: 0 for f in (*TOKEN_FIELDS, "total")},
                           "usd": 0.0, "usd_known": False,
                           "unknown_cost": 0, "not_invoked": 0}
                       for p in PASSES},
            "models": {},
        })
        bucket["runs"] += 1
        bucket["tokens_total"] += run["tokens_total"]
        for name in PASSES:
            entry = run["passes"][name]
            target = bucket["passes"][name]
            for field in (*TOKEN_FIELDS, "total"):
                target["tokens"][field] += entry["tokens"][field]
            if entry["usd"] is not None:
                target["usd"] += entry["usd"]
                target["usd_known"] = True
                bucket["usd"] += entry["usd"]
                bucket["usd_known"] = True
            if entry["cost_unknown"]:
                target["unknown_cost"] += 1
                bucket["passes_with_unknown_cost"] += 1
            if entry["status"] == "not_invoked":
                target["not_invoked"] += 1
            for model, totals in entry["models"].items():
                agg = bucket["models"].setdefault(
                    model, {"tokens": 0, "usd": 0.0, "usd_known": False, "passes": 0})
                agg["tokens"] += totals["total"]
                agg["passes"] += 1
                if totals["usd"] is not None:
                    agg["usd"] += totals["usd"]
                    agg["usd_known"] = True

    for bucket in configs.values():
        for name in PASSES:
            tokens = bucket["passes"][name]["tokens"]
            bucket["passes"][name]["cache_hit_rate"] = hit_rate(
                tokens["cache_creation_input_tokens"], tokens["cache_read_input_tokens"])
            bucket["passes"][name]["usd"] = (round(bucket["passes"][name]["usd"], 6)
                                             if bucket["passes"][name]["usd_known"] else None)
        created = sum(bucket["passes"][p]["tokens"]["cache_creation_input_tokens"] for p in PASSES)
        read = sum(bucket["passes"][p]["tokens"]["cache_read_input_tokens"] for p in PASSES)
        bucket["cache_hit_rate"] = hit_rate(created, read)
        bucket["usd"] = round(bucket["usd"], 6) if bucket["usd_known"] else None
        for agg in bucket["models"].values():
            agg["usd"] = round(agg["usd"], 6) if agg["usd_known"] else None
    return configs


def cmd_aggregate(args) -> int:
    tree = pathlib.Path(args.run_tree)
    if not tree.is_dir():
        print(f"run tree not found: {tree}", file=sys.stderr)
        return 2
    collected = collect(tree)
    summary = {
        "schema": 1,
        "cli_versions": collected["cli_versions"],
        "configs": summarize(collected["runs"]),
        "runs": collected["runs"],
    }
    if not collected["runs"]:
        warn(f"{tree}: no cost.json records were found; the cost summary is empty")
    if len(collected["cli_versions"]) > 1:
        warn("this run spanned more than one CLI version: "
             + ", ".join(collected["cli_versions"]))
    out = pathlib.Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    write_json_atomic(out, summary)
    print(f"cost summary written to {out} ({len(collected['runs'])} runs)")
    return 0


def stats(values: list) -> dict:
    """The aggregator's own {mean, stddev, min, max} shape, recomputed.

    Matched to `calculate_stats` upstream rather than improved on: this
    overwrites a block the aggregator wrote, and a differently-shaped
    replacement would break every reader of it, including eval-report.py.
    """
    if not values:
        return {"mean": 0.0, "stddev": 0.0, "min": 0.0, "max": 0.0}
    n = len(values)
    mean = sum(values) / n
    # SAMPLE variance (n - 1), and 0.0 for a single value -- upstream's choice,
    # mirrored rather than corrected. Using the population form here would make
    # the corrected stddev differ from every other stddev in the same file for
    # no reason a reader could see.
    stddev = math.sqrt(sum((x - mean) ** 2 for x in values) / (n - 1)) if n > 1 else 0.0
    return {
        "mean": round(mean, 4),
        "stddev": round(stddev, 4),
        "min": round(min(values), 4),
        "max": round(max(values), 4),
    }


def cmd_correct(args) -> int:
    """Replace the aggregator's `tokens` figure with a real token count.

    WHY THIS IS NEEDED AT ALL
    -------------------------
    The aggregator reads run duration from grading.json and only falls back to
    timing.json -- the one place a token count lived -- when that duration is
    zero. The runner always writes a nonzero duration, so the fallback never
    fires, `tokens` is never assigned from a token count, and a later guard
    fills it from `output_chars`. The column labelled tokens holds a transcript
    character count.

    That guard is `if not result.get("tokens")`, a TRUTHINESS test, so a
    genuine zero falls through to output_chars too. Making the upstream
    fallback fire is therefore not an available shortcut -- there is no value
    the runner could write that survives it -- which is why the correction is
    structurally required rather than a preference.

    The defect is local plumbing, not an upstream mistake: the aggregator
    documents output_chars as a deliberate proxy for callers with no real usage
    data. This repo has it and simply never delivered it to the branch that
    would consume it.

    WHY IT IS UNCONDITIONAL
    -----------------------
    "Replace only when the figure is not already a token count" names a
    condition no code can test: a token count and a character count are both
    ints, with nothing distinguishing them. And an upstream figure that was
    correct but executor-only would be left alone while still failing to
    reconcile with an executor-plus-grader breakdown. Recomputing every time is
    idempotent, reconciles by construction, and turns "upstream already
    correct" into an assertion that the warning below stays silent.
    """
    bench_path = pathlib.Path(args.benchmark)
    cost_path = pathlib.Path(args.cost)
    benchmark = read_json(bench_path)
    cost = read_json(cost_path)
    if benchmark is None or cost is None:
        print("benchmark or cost summary could not be read", file=sys.stderr)
        return 2

    # Keyed exactly as the aggregator keys its rows. The suite qualifier in
    # eval_id is what makes this unambiguous; without it two case files' eval 0
    # produce the same key and the figures land on the wrong rows.
    by_key = {}
    for run in cost.get("runs", []):
        key = (run.get("eval_id"), run.get("config"), run.get("run_number"))
        by_key[key] = run["tokens_total"]

    changed, missed, disagreed = 0, 0, 0
    # Accumulated from the rows ACTUALLY corrected, not from the cost records.
    # Summarizing a different population than the rows produced a block whose
    # max sat below a row in the same file -- internally inconsistent output
    # that no reader could reconcile, which is exactly what the reconciliation
    # requirement forbids.
    corrected: dict = {}
    missed_by_config: dict = {}

    # Site 1 of 3: the per-run rows.
    for row in benchmark.get("runs", []):
        config = row.get("configuration")
        key = (row.get("eval_id"), config, row.get("run_number"))
        if key not in by_key:
            missed += 1
            missed_by_config[config] = missed_by_config.get(config, 0) + 1
            warn(f"no cost record for run {key}; leaving its tokens figure as reported")
            continue
        result = row.setdefault("result", {})
        # `is not None`, not truthiness: an upstream figure of 0 that disagrees
        # with a real count is still a disagreement worth naming.
        if result.get("tokens") is not None and result.get("tokens") != by_key[key]:
            disagreed += 1
        if result.get("tokens") != by_key[key]:
            result["tokens"] = by_key[key]
            changed += 1
        corrected.setdefault(config, []).append(by_key[key])

    # Site 2 of 3: the per-config statistics block, over the corrected rows.
    summary = benchmark.get("run_summary") or {}
    for config, totals in corrected.items():
        entry = summary.get(config)
        if not isinstance(entry, dict):
            warn(f"run_summary has no entry for config {config!r}; its tokens were not corrected")
            continue
        if missed_by_config.get(config):
            # A block summarizing only part of its config would mix units: some
            # rows in tokens, the statistics over a subset, and nothing saying so.
            warn(f"config {config!r}: {missed_by_config[config]} of "
                 f"{len(totals) + missed_by_config[config]} rows had no cost record; "
                 "its statistics summarize the corrected rows only")
        recomputed = stats(sorted(totals))
        if entry.get("tokens") != recomputed:
            entry["tokens"] = recomputed
            changed += 1

    # Site 3 of 3: the delta, which is a PREFORMATTED STRING and a sibling of
    # the config keys -- the shape that crashed a paid run in #199. Rewritten in
    # the aggregator's own f"{x:+.0f}" format so benchmark.md, which renders it
    # verbatim, cannot disagree on format rather than value.
    delta = summary.get("delta")
    if isinstance(delta, dict):
        # Both named configs must be present AND fully corrected. Writing a
        # delta between one config in tokens and another still in characters
        # publishes a difference of two different units; writing one from a
        # defaulted 0 publishes a fabricated number. Either is worse than
        # leaving the stale value with a warning attached.
        primary = summary.get(PRIMARY_CONFIG)
        baseline = summary.get(BASELINE_CONFIG)
        both_present = isinstance(primary, dict) and isinstance(baseline, dict)
        both_clean = not (missed_by_config.get(PRIMARY_CONFIG)
                          or missed_by_config.get(BASELINE_CONFIG))
        if both_present and both_clean and PRIMARY_CONFIG in corrected \
                and BASELINE_CONFIG in corrected:
            p_mean = (primary.get("tokens") or {}).get("mean", 0)
            b_mean = (baseline.get("tokens") or {}).get("mean", 0)
            # The aggregator's own format, preserved exactly: benchmark.md
            # renders this string verbatim, so a format change would make the
            # two artifacts disagree on presentation rather than value.
            recomputed_delta = f"{p_mean - b_mean:+.0f}"
            if delta.get("tokens") != recomputed_delta:
                delta["tokens"] = recomputed_delta
                changed += 1
        else:
            warn(f"the token delta was left as reported: it needs {PRIMARY_CONFIG!r} and "
                 f"{BASELINE_CONFIG!r} both present and fully covered by cost records")

    if disagreed:
        warn(f"{disagreed} run(s) carried a tokens figure that disagreed with the "
             f"recomputed token count; the recomputed value was written")
    if missed:
        warn(f"{missed} benchmark row(s) had no matching cost record")

    write_json_atomic(bench_path, benchmark)
    print(f"corrected {changed} tokens figure(s) in {bench_path}")

    # A correction that corrected NOTHING is the failure this command exists to
    # prevent, and it used to exit 0 while saying so in a line nobody reads.
    # Green plus "corrected 0 tokens figure(s)" means the benchmark still holds
    # the character count -- indistinguishable, from the outside, from a run
    # where everything was already right.
    #
    # `--allow-partial` exists for local experiments over a hand-built tree; CI
    # never passes it, so a graded run that produced no joinable cost records
    # fails loudly instead of publishing a mislabelled figure.
    if not args.allow_partial:
        if not by_key:
            print("no cost records were available to correct from; refusing to report "
                  "success on an uncorrected benchmark", file=sys.stderr)
            return 1
        if missed:
            print(f"{missed} benchmark row(s) had no matching cost record; refusing to "
                  "report success on a partially corrected benchmark", file=sys.stderr)
            return 1
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="mode", required=True)

    agg = sub.add_parser("aggregate", help="walk the run tree into a cost summary")
    agg.add_argument("--run-tree", required=True,
                     help="the benchmark directory the runner produced")
    agg.add_argument("--out", required=True, help="where to write cost-summary.json")
    agg.set_defaults(func=cmd_aggregate)

    fix = sub.add_parser("correct", help="rewrite the aggregator's tokens figure")
    fix.add_argument("--benchmark", required=True,
                     help="benchmark.json, rewritten in place")
    fix.add_argument("--cost", required=True,
                     help="the cost-summary.json produced by `aggregate`")
    fix.add_argument("--allow-partial", action="store_true",
                     help="exit 0 even when some benchmark rows had no cost record "
                          "(for local runs over a hand-built tree; CI never passes it)")
    fix.set_defaults(func=cmd_correct)

    return parser


def main() -> int:
    args = build_parser().parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
