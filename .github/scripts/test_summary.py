#!/usr/bin/env python3
"""Turn `flutter test` output into the PR comment and the run Summary page.

Inputs
  * the JSON event stream from `flutter test --file-reporter json:<file>`
  * coverage/lcov.info from `flutter test --coverage` (optional)

Outputs
  * --comment-out FILE  concise report for the sticky PR comment
  * --summary-out FILE  the same report plus collapsed extras (slowest and
                        skipped tests) for the Actions run Summary page
  * stdout              `key=value` lines for $GITHUB_OUTPUT, including
                        `coverage_ok`, which the gate step uses — so the gate,
                        the comment and the summary can never disagree.

Coverage is computed here (instead of installing lcov on the runner) from the
per-line DA records, after dropping files that match any --exclude glob. The
gate compares whole line counts, so 28.96% can't round up and pass a 29% gate.

Cost: one pass over the events and one over lcov.info — O(n), plus
O(n log 10) for the slowest-tests heap.
"""
import argparse
import heapq
import json
import math
import re
from dataclasses import dataclass, field
from fnmatch import fnmatchcase

GENERIC_WIDGET_FAILURE = "Test failed. See exception logs above."
MAX_LISTED_FAILURES = 30
COLLAPSE_FAILURES_AFTER = 5
MAX_ERROR_LINES = 8
MAX_ERROR_CHARS = 800


# --------------------------------------------------------------------------- #
# Parsing
# --------------------------------------------------------------------------- #
@dataclass
class TestRecord:
    name: str
    path: str
    duration_ms: int = 0
    error: str = ""


@dataclass
class RunResult:
    passed: int = 0
    failures: list = field(default_factory=list)   # [TestRecord]
    skipped: list = field(default_factory=list)    # [TestRecord]
    durations: list = field(default_factory=list)  # [TestRecord] that ran
    run_ms: int = 0

    @property
    def total(self):
        return self.passed + len(self.failures) + len(self.skipped)


def load_events(path):
    """Yield JSON events, skipping blank or malformed lines."""
    try:
        with open(path, encoding="utf-8") as handle:
            for line in handle:
                line = line.strip()
                if line:
                    try:
                        yield json.loads(line)
                    except json.JSONDecodeError:
                        continue
    except FileNotFoundError:
        return


def relative_test_path(path):
    """`/home/runner/work/x/x/test/a_test.dart` -> `test/a_test.dart`."""
    marker = "/test/"
    return path[path.index(marker) + 1:] if marker in path else path


def widget_exception(prints):
    """Pull the useful lines out of Flutter's 'EXCEPTION CAUGHT' print block."""
    lines = "\n".join(prints).splitlines()
    for i, line in enumerate(lines):
        if "EXCEPTION CAUGHT BY" in line:
            body = []
            for text in lines[i + 1:]:
                if text.startswith("When the exception was thrown") or text.startswith("═"):
                    break
                if text.strip():
                    body.append(text.rstrip())
            return "\n".join(body)
    return ""


ABSOLUTE_SOURCE_PATH = re.compile(r"(?:file://)?/\S*?/(test|lib)/")


def first_lines(text):
    text = ABSOLUTE_SOURCE_PATH.sub(r"\1/", text)  # runner paths -> repo paths
    lines = [line.rstrip() for line in text.strip().splitlines() if line.strip()]
    clipped = "\n".join(lines[:MAX_ERROR_LINES])
    return clipped[:MAX_ERROR_CHARS]


def parse_results(path):
    names, suite_of, suite_path, starts = {}, {}, {}, {}
    errors, prints = {}, {}
    result = RunResult()

    for event in load_events(path):
        result.run_ms = max(result.run_ms, event.get("time", 0))
        kind = event.get("type")
        if kind == "suite":
            suite = event["suite"]
            suite_path[suite["id"]] = relative_test_path(suite.get("path") or "")
        elif kind == "testStart":
            test = event["test"]
            name = test.get("name", "")
            if name.startswith("loading "):  # failed-to-load file (compile error)
                name = "loading " + relative_test_path(name[len("loading "):])
            names[test["id"]] = name
            suite_of[test["id"]] = test.get("suiteID")
            starts[test["id"]] = event.get("time", 0)
        elif kind == "error":
            errors.setdefault(event["testID"], []).append(event.get("error", ""))
        elif kind == "print":
            prints.setdefault(event["testID"], []).append(event.get("message", ""))
        elif kind == "testDone":
            tid = event["testID"]
            if event.get("hidden", False):
                continue
            record = TestRecord(
                name=names.get(tid, f"test #{tid}"),
                path=suite_path.get(suite_of.get(tid), ""),
                duration_ms=max(0, event.get("time", 0) - starts.get(tid, 0)),
            )
            if event.get("skipped", False):
                result.skipped.append(record)
                continue
            result.durations.append(record)
            if event.get("result") == "success":
                result.passed += 1
                continue
            message = (errors.get(tid) or [""])[0]
            if message.startswith(GENERIC_WIDGET_FAILURE):
                message = widget_exception(prints.get(tid, [])) or message
            record.error = first_lines(message) or event.get("result") or "failed"
            result.failures.append(record)

    return result


@dataclass
class Coverage:
    covered: int
    total: int
    minimum: float

    @property
    def percent(self):
        return self.covered / self.total * 100 if self.total else 0.0

    @property
    def needed(self):
        # Small epsilon so float error can't turn an exact 242.0 into 243.
        return math.ceil(self.minimum * self.total / 100 - 1e-9)

    @property
    def ok(self):
        return self.total > 0 and self.covered >= self.needed


def parse_lcov(path, excludes):
    """Count covered/instrumented lines in lcov.info, skipping excluded files."""
    covered = total = 0
    include = False
    try:
        with open(path, encoding="utf-8") as handle:
            for line in handle:
                if line.startswith("SF:"):
                    source = line[3:].strip()
                    if "/lib/" in source and not source.startswith("lib/"):
                        source = source[source.index("/lib/") + 1:]
                    include = not any(fnmatchcase(source, p) for p in excludes)
                elif include and line.startswith("DA:"):
                    total += 1
                    hits = line[3:].split(",")[1]
                    if int(hits.strip() or 0) > 0:
                        covered += 1
    except FileNotFoundError:
        return None
    return covered, total


# --------------------------------------------------------------------------- #
# Rendering
# --------------------------------------------------------------------------- #
def fmt_ms(ms):
    if ms >= 60_000:
        return f"{int(ms // 60_000)}m {round((ms % 60_000) / 1000)}s"
    if ms >= 1_000:
        return f"{ms / 1000:.1f}s"
    return f"{int(ms)}ms"


def plural(count, word):
    return f"{count} {word}{'' if count == 1 else 's'}"


def cell(text, limit=80):
    text = text.replace("|", "\\|").replace("\n", " ")
    return text[: limit - 1] + "…" if len(text) > limit else text


def tests_cell(run):
    parts = []
    if run.failures:
        parts.append(f"**{len(run.failures)} failed**")
    parts.append(f"{run.passed} passed" if run.failures else f"**{run.passed}** passed")
    if run.skipped:
        parts.append(f"{len(run.skipped)} skipped")
    return " · ".join(parts)


def coverage_cell(cov):
    if cov is None:
        return "not measured"
    if cov.total == 0:
        return "⚠️ no lines instrumented"
    status = "✅" if cov.ok else f"❌ needs {cov.needed - cov.covered:,} more lines"
    return (f"**{cov.percent:.2f}%** of {cov.total:,} lines · "
            f"gate {cov.minimum:g}% {status}")


def render(run, cov, tests_outcome, *, summary, commit="", run_url=""):
    tests_ok = not run.failures and run.total > 0 and tests_outcome in ("", "success")
    passed = tests_ok and (cov is None or cov.ok)
    out = [
        f"## {'✅' if passed else '❌'} Unit & Widget Tests {'passed' if passed else 'failed'}",
        "",
        "| Tests | Coverage | Test time |",
        "| :-- | :-- | :-- |",
        f"| {tests_cell(run)} | {coverage_cell(cov)} | {fmt_ms(run.run_ms)} |",
        "",
    ]

    if run.total == 0:
        out += ["> [!WARNING]",
                "> No test results were recorded — `flutter test` likely failed "
                "before any test ran (build or setup error). Check the **Run tests** step log.",
                ""]
    elif tests_outcome not in ("", "success") and not run.failures:
        out += ["> [!WARNING]",
                "> `flutter test` failed outside any test (timeout, crash or a "
                "`tearDownAll` error). Check the **Run tests** step log.",
                ""]

    if run.failures:
        out += ["### Failing tests", ""]
        listed = run.failures[:MAX_LISTED_FAILURES]
        for i, record in enumerate(listed):
            if i == COLLAPSE_FAILURES_AFTER:
                rest = len(listed) - COLLAPSE_FAILURES_AFTER
                out += ["<details>", f"<summary>{plural(rest, 'more failing test')}</summary>", ""]
            out += [f"**{cell(record.name, 140)}**  ", f"`{record.path}`", "",
                    "```text", record.error, "```", ""]
        if len(listed) > COLLAPSE_FAILURES_AFTER:
            out += ["</details>", ""]
        if len(run.failures) > MAX_LISTED_FAILURES:
            out += [f"_…and {len(run.failures) - MAX_LISTED_FAILURES} more — see the run log._", ""]

    if summary:
        slowest = heapq.nlargest(10, run.durations, key=lambda r: r.duration_ms)
        if slowest:
            out += ["<details>", "<summary>Slowest tests</summary>", "",
                    "| Test | File | Time |", "| :-- | :-- | --: |"]
            out += [f"| {cell(r.name)} | `{r.path}` | {fmt_ms(r.duration_ms)} |" for r in slowest]
            out += ["", "</details>", ""]
        if run.skipped:
            out += ["<details>", f"<summary>{plural(len(run.skipped), 'skipped test')}</summary>", ""]
            out += [f"- {cell(r.name, 140)} — `{r.path}`" for r in run.skipped]
            out += ["", "</details>", ""]
    elif run_url:
        short = f"`{commit[:7]}` · " if commit else ""
        out += [f"<sub>{short}[Full report and logs]({run_url})</sub>", ""]

    return "\n".join(out)


# --------------------------------------------------------------------------- #
# Entry point
# --------------------------------------------------------------------------- #
def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("results", help="flutter test JSON reporter output")
    parser.add_argument("--lcov", default="", help="path to lcov.info")
    parser.add_argument("--exclude", action="append", default=[],
                        help="glob of source files left out of coverage (repeatable)")
    parser.add_argument("--min-coverage", type=float, default=0.0)
    parser.add_argument("--tests-outcome", default="",
                        help="outcome of the test step (success/failure)")
    parser.add_argument("--comment-out", default="")
    parser.add_argument("--summary-out", default="")
    parser.add_argument("--commit", default="")
    parser.add_argument("--run-url", default="")
    args = parser.parse_args()

    run = parse_results(args.results)
    counts = parse_lcov(args.lcov, args.exclude) if args.lcov else None
    cov = Coverage(*counts, args.min_coverage) if counts else None

    if args.comment_out:
        with open(args.comment_out, "w", encoding="utf-8") as out:
            out.write(render(run, cov, args.tests_outcome, summary=False,
                             commit=args.commit, run_url=args.run_url) + "\n")
    if args.summary_out:
        with open(args.summary_out, "w", encoding="utf-8") as out:
            out.write(render(run, cov, args.tests_outcome, summary=True) + "\n")

    print(f"passed={run.passed}")
    print(f"failed={len(run.failures)}")
    print(f"skipped={len(run.skipped)}")
    print(f"total={run.total}")
    print(f"coverage={cov.percent:.2f}" if cov else "coverage=")
    print(f"covered={cov.covered if cov else ''}")
    print(f"lines={cov.total if cov else ''}")
    print(f"needed={cov.needed if cov else ''}")
    print(f"coverage_ok={'true' if cov and cov.ok else 'false'}")


if __name__ == "__main__":
    main()
