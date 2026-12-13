"""Probe `arc rebase` without a committer identity in a sealed arc-model-sandbox."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

root = Path.cwd()
if not __debug__ or Path(os.environ.get("ARC_SANDBOX", "")).parent != root:
    raise SystemExit("Use arc-model-sandbox and enable assertions")
binary = Path(sys.argv[1]).resolve()
assert hashlib.sha256(binary.read_bytes()).hexdigest() == Path(__file__).with_name("binary.sha256").read_text().strip()
# The repositories below configure no user identity; fixture commits name
# theirs per command, so only arc's own replay commits lack one.
for key in ("GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL", "EMAIL"):
    assert key not in os.environ, key
assert subprocess.run(["git", "config", "user.email"], cwd=root, capture_output=True).returncode != 0


def run(directory, *args, check=True):
    result = subprocess.run(args, cwd=directory, capture_output=True, text=True)
    if check and result.returncode:
        raise RuntimeError((args[1:], result.returncode, result.stdout[-900:], result.stderr[-900:]))
    return result


def git(directory, *args):
    return run(directory, "git", "-c", "user.name=Tester", "-c", "user.email=tester@arc-model.internal",
               "-c", "commit.gpgsign=false", *args).stdout.strip()


def arc(directory, *args, actor="author", **kwargs):
    return run(directory, binary, *args, "--actor", actor, "--session", actor, **kwargs)


def commit(directory, files):
    for name, content in files.items():
        (directory / name).write_text(content)
    git(directory, "add", ".")
    git(directory, "commit", "-qm", "fixture")
    return git(directory, "rev-parse", "HEAD")


def begin(repo, name, files):
    work = root / (repo.name + "-" + name)
    arc(repo, "begin", name, "--worktree", work)
    commit(work, files)
    arc(work, "snapshot", name, "--solo")
    return work


def probe(name, stacked, configured=()):
    repo = root / name
    repo.mkdir()
    git(repo, "init", "-q", "-b", "master")
    for key, value in configured:
        git(repo, "config", key, value)
    (repo / ".arc").mkdir()
    commit(repo, {"base": "base\n", ".arc/policy.toml": "", ".arc/gates.toml": "[gates.test]\ncommand = 'true'\n"})
    parent = begin(repo, "parent", {"parent": "parent\n"}) if stacked else None
    work = begin(repo, "child", {"safe": "child\n"})
    if not stacked:
        commit(repo, {"upstream": "unrelated\n"})
    before = git(work, "rev-parse", "HEAD")
    patchsets = len(json.loads(arc(work, "show", "child", "--json").stdout)["patchsets"])
    result = arc(work, "rebase", "child", *(["--parent", "parent"] if stacked else []), check=False)
    after = git(work, "rev-parse", "HEAD")
    return {"exit": result.returncode,
            "branch_moved": before != after,
            "patchsets_added": len(json.loads(arc(work, "show", "child", "--json").stdout)["patchsets"]) - patchsets,
            "reserved_committer": "arc-replay@invalid" in git(work, "log", "-1", "--format=%ce"),
            "stdout": result.stdout.strip().splitlines()[:6],
            "stderr": result.stderr.strip().splitlines()[:6]}


name_only = [("user.name", "Tester")]
# A configured identity whose address uses a reserved domain (C44).
reserved = [("user.name", "Tester"), ("user.email", "tester@arc-model.invalid")]
print(json.dumps({"target": probe("target", False), "parent": probe("parent", True),
                  "target-name-only": probe("target-name-only", False, name_only),
                  "parent-name-only": probe("parent-name-only", True, name_only),
                  "target-reserved": probe("target-reserved", False, reserved),
                  "parent-reserved": probe("parent-reserved", True, reserved)}, indent=2))
