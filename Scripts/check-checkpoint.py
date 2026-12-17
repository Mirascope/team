"""Validate a development checkpoint without printing its message or identifiers."""
import json
import sys
from pathlib import Path
from uuid import UUID


def check(condition, reason):
    if not condition:
        raise SystemExit(reason)


def read(path):
    data = json.loads(Path(path).read_bytes())
    check(data["version"] == 1 and len(data["tasks"]) == 1, "Expected a single task in the test journal.")
    task = data["tasks"][0]
    UUID(data["conversation"])
    UUID(task["id"])
    check(task["kind"] == "checkpoint" and task["origin"] == "A" and task["instruction"].strip(),
          "Expected a nonempty checkpoint created in A.")
    return data


def main(paths):
    check(1 <= len(paths) <= 3, "Supply A.json, optionally B.json and reopened.json.")
    first = read(paths[0])
    task = first["tasks"][0]
    check(task["phase"] == "queued" and not task.get("result"), "A must have a pending checkpoint.")
    print("PASS: build A saved one checkpoint.")
    if len(paths) >= 2:
        second = read(paths[1])
        expected = dict(task, phase="completed", result="Restored in build B")
        check(second == dict(first, tasks=[expected]), "B did not restore the original session and task.")
        print("PASS: B restored the original checkpoint.")
        if len(paths) == 3:
            check(read(paths[2]) == second, "The result changed after relaunch.")
            print("PASS: same session, same task, one result across update and relaunch.")


if __name__ == "__main__":
    main(sys.argv[1:])
