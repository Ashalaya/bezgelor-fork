#!/usr/bin/env python3
"""Compare the failures of a test run with reference runs of main.

    python3 -I tools/test_compare.py --main main-1.log main-2.log main-3.log --run run.log [run2.log ...]
    python3 -I tools/test_compare.py --main main-*.log --run run.log --json

Each `--main` log is one reference run of main. The `--run` logs together are the run being judged (a run
split in partitions gives one log per partition). The logs are the output of `mix test` (ExUnit): every
failure is a block that starts with `  1) test <name> (<Module>)`.

A failure is told by its name AND its message, so a test that fails on main now and then can never hide a
failure of the same test with a different message. Only three groups are printed:

  new           fails in the run, and nothing on main failed with this name and message.
                A test that fails on main with a different message is listed here, with a note.
  also on main  fails in the run and on main: `n of m` reference runs.
  gone          failed in EVERY reference run (steady on main) and does not fail in the run.
                A test that fails on main only now and then is never listed as gone.

The message is the text between the test's location line and its `code:`/`stacktrace:`... block, without
log lines and without the volatile parts: process ids, references, ports, hexadecimal addresses, time stamps,
durations, binaries (`<<1, 2>>`: entity ids differ from run to run) and the values after `Generated:`. Plain
numbers stay (`left: 50000000` is part of the message); `--loose` also takes the digits out of numbers.

A log without a summary line (`N tests, M failures`) is reported as incomplete: a crashed or cut run has
no failures to compare. Exit status: 0 nothing new, 1 something new, 2 a log could not be used.

Standard library only.
"""
import argparse
import json
import re
import sys
from collections import OrderedDict

HEADER = re.compile(r"^\s{0,3}(\d+)\) (test|property|doctest) (.*) \(([A-Za-z0-9_.]+)\)\s*$")
LOCATION = re.compile(r"^\s+(\S+\.exs?:\d+)\s*$")
SUMMARY = re.compile(r"(\d+) tests?, (\d+) failures?")
END_OF_BLOCKS = re.compile(r"^(Finished in |Randomized with seed|Top \d+ slowest|Excluding tags|Including tags)")
LOG_LINE = re.compile(r"^(\d{4}-\d\d-\d\d[ T]\d\d:\d\d:\d\d|\.?\s*warning:|\.*\[(error|warning|info|debug)\])")
STACK_START = re.compile(r"^\s+stacktrace:\s*$")

MESSAGE_LINES = 12  # a failure's message is compared by its first lines


def normalise(text, loose=False):
    """The message with what changes from run to run taken out."""
    text = re.sub(r"#(PID|Reference|Port)<[0-9.]+>", r"#\1<>", text)
    text = re.sub(r"\b0x[0-9a-fA-F]+\b", "0x", text)
    text = re.sub(r"\d{4}-\d\d-\d\d[ T]\d\d:\d\d:\d\d(\.\d+)?Z?", "<time>", text)
    text = re.sub(r"\b\d+(\.\d+)?\s?(ms|µs|us|s|seconds)\b", "<duration>", text)
    text = re.sub(r"<<[^<>]*>>", "<<>>", text)
    text = re.sub(r"\bseed:? \d+", "seed", text)
    if loose:
        text = re.sub(r"\d+", "<n>", text)
    return re.sub(r"[ \t]+", " ", text).strip()


def parse_log(text, loose=False):
    """`(failures, summaries)`: failures is a list of dicts with name, module, kind, location, message;
    summaries is the list of (tests, failures) pairs of the log's summary lines."""
    lines = text.splitlines()
    summaries = [(int(a), int(b)) for a, b in (m.groups() for m in map(SUMMARY.search, lines) if m)]
    failures = []
    i = 0
    while i < len(lines):
        header = HEADER.match(lines[i])
        if not header:
            i += 1
            continue
        _number, kind, name, module = header.groups()
        j = i + 1
        block = []
        while j < len(lines) and not HEADER.match(lines[j]) and not END_OF_BLOCKS.match(lines[j]):
            block.append(lines[j])
            j += 1
        location = ""
        body = []
        for line in block:
            if not location and LOCATION.match(line):
                location = LOCATION.match(line).group(1)
                continue
            if STACK_START.match(line):
                break
            # A failure's text is indented under its header; a line at the margin is a log line or another
            # script's output. The failing code line stays in the message; generated values change every run.
            if not line.startswith("     ") or LOG_LINE.match(line.strip()) or line.strip().startswith("Generated:"):
                continue
            body.append(line.strip())
        message = normalise("\n".join(body[:MESSAGE_LINES]), loose)
        failures.append(
            {
                "name": f"{module}: {kind} {name}",
                "module": module,
                "kind": kind,
                "location": location,
                "message": message,
            }
        )
        i = j
    return failures, summaries


def keyed(failures):
    """`{(name, message): failure}`; the same failure twice in one run is one."""
    out = OrderedDict()
    for f in failures:
        out.setdefault((f["name"], f["message"]), f)
    return out


def compare(main_runs, run_failures):
    """`main_runs`: a list (one per reference run) of failure lists. `run_failures`: the run's failure list.
    Returns the three groups."""
    total = len(main_runs)
    main_keys = [set(keyed(r)) for r in main_runs]
    main_names = {}
    for run in main_runs:
        for f in run:
            main_names.setdefault(f["name"], set()).add(f["message"])
    current = keyed(run_failures)

    new, also = [], []
    for (name, message), f in current.items():
        n = sum(1 for keys in main_keys if (name, message) in keys)
        entry = dict(f, runs_with=n, runs_total=total)
        if n:
            also.append(entry)
        else:
            if name in main_names:
                entry["note"] = "fails on main too, but with another message"
            new.append(entry)

    gone = []
    if total:
        steady = set.intersection(*main_keys) if main_keys else set()
        first = {}
        for run in main_runs:
            for f in run:
                first.setdefault((f["name"], f["message"]), f)
        for key in sorted(steady):
            if key not in current:
                gone.append(dict(first[key], runs_with=total, runs_total=total))
    return {"new": new, "also_on_main": also, "gone": gone}


def read(path):
    with open(path, encoding="utf-8", errors="replace") as handle:
        return handle.read()


def load(paths, loose):
    """The failures of one run made of the logs `paths`, and the notes about the logs."""
    failures, notes = [], []
    for path in paths:
        text = read(path)
        found, summaries = parse_log(text, loose)
        if not summaries:
            notes.append(f"{path}: no summary line ('N tests, M failures'): the run may be cut or crashed")
        else:
            expected = sum(b for _a, b in summaries)
            if expected != len(found):
                notes.append(
                    f"{path}: the summary lines say {expected} failure(s), {len(found)} block(s) were read"
                )
        failures.extend(found)
    return failures, notes


def render(groups, notes):
    out = []
    for note in notes:
        out.append(f"NOTE {note}")

    def block(title, entries, show_count):
        out.append(f"{title}: {len(entries)}")
        for e in entries:
            where = f" ({e['location']})" if e["location"] else ""
            count = f" [{e['runs_with']} of {e['runs_total']} main runs]" if show_count else ""
            out.append(f"  - {e['name']}{where}{count}")
            first = e["message"].splitlines()[0] if e["message"] else ""
            if first:
                out.append(f"      {first[:200]}")
            if e.get("note"):
                out.append(f"      note: {e['note']}")

    block("new", groups["new"], False)
    block("also on main", groups["also_on_main"], True)
    block("gone", groups["gone"], True)
    return "\n".join(out) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--main", nargs="+", required=True, metavar="LOG", help="one log per reference run of main")
    parser.add_argument("--run", nargs="+", required=True, metavar="LOG", help="the logs of the run to judge")
    parser.add_argument("--loose", action="store_true", help="also take the digits out of numbers in messages")
    parser.add_argument("--json", action="store_true", help="print the three groups as JSON")
    args = parser.parse_args(argv)

    try:
        main_runs, notes = [], []
        for path in args.main:
            failures, n = load([path], args.loose)
            main_runs.append(failures)
            notes.extend(n)
        run, n = load(args.run, args.loose)
        notes.extend(n)
    except OSError as error:
        print(f"test_compare: {error}", file=sys.stderr)
        return 2

    groups = compare(main_runs, run)
    if args.json:
        print(json.dumps({"notes": notes, **groups}, indent=2, ensure_ascii=False))
    else:
        sys.stdout.write(render(groups, notes))
    return 1 if groups["new"] else 0


if __name__ == "__main__":
    sys.exit(main())
