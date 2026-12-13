"""Compare C48 stacked replay in a sealed arc-model-sandbox."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

root = Path.cwd()
if not __debug__ or Path(os.environ.get("ARC_SANDBOX", "")).parent != root:
    raise SystemExit("Use arc-model-sandbox and enable assertions")
binary, spec = [Path(name).resolve() for name in sys.argv[1:]]
assert hashlib.sha256(binary.read_bytes()).hexdigest() == Path(__file__).with_name("binary.sha256").read_text().strip()
rows = {}
observed = {}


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
        (directory / name).parent.mkdir(parents=True, exist_ok=True)
        (directory / name).write_text(content)
    git(directory, "add", ".")
    git(directory, "commit", "-qm", "fixture")
    return git(directory, "rev-parse", "HEAD")


def project(name):
    # Replays commit under the repository's own identity; without one they
    # carry a reserved committer address that snapshots refuse (C44).
    repo = root / name
    repo.mkdir()
    git(repo, "init", "-q", "-b", "master")
    git(repo, "config", "user.name", "Tester")
    git(repo, "config", "user.email", "tester@arc-model.internal")
    commit(repo, {"base": "base\n", ".arc/policy.toml": "", ".arc/gates.toml": "[gates.test]\ncommand = 'true'\n"})
    return repo


def begin(repo, name, files):
    work = root / (repo.name + "-" + name)
    arc(repo, "begin", name, "--worktree", work)
    commit(work, files)
    arc(work, "snapshot", name, "--solo")
    return work


def approve(work, name):
    arc(work, "review", name, "--verdict", "approved", "--body", "read", actor="reader")


def check(work, name):
    result = arc(work, "check", name, "--json", check=False)
    value = json.loads(result.stdout)
    assert value["ready"] == (result.returncode == 0)
    return result.returncode, [b["blocker"] for b in value["blockers"]]


def replayed_approval(repo, name):
    result = arc(repo, "integrate", name, "--dry-run", "--json", check=False)
    if result.returncode:
        return None
    carried = json.loads(result.stdout)["authorization"].get("replayed_approval")
    # Bases are commit ids, which vary with commit time; keep their relation.
    return carried and {"kind": carried["kind"], "reviewed_patchset": carried["reviewed_patchset"],
                        "bases_differ": carried["reviewed_base"] != carried["replayed_base"]}


def history(name, stacked):
    """An approved child with one identical edit, replayed onto its moved
    target or onto an open parent change's head."""
    repo = project(name)
    parent = begin(repo, "parent", {"parent": "parent\n"}) if stacked else None
    work = begin(repo, "child", {"safe": "child\n"})
    approve(work, "child")
    arc(work, "verify", "child", "--all")
    assert check(work, "child") == (0, [])
    if stacked:
        result = arc(work, "rebase", "child", "--parent", "parent")
        parent_head = git(parent, "rev-parse", "HEAD")
        assert git(work, "rev-parse", "HEAD^") == parent_head
        assert "history rewrite recorded" in result.stdout
    else:
        commit(repo, {"upstream": "unrelated\n"})
        arc(work, "rebase", "child")
    arc(work, "verify", "child", "--all")
    return repo, work


for name, stacked in [("target-identical", False), ("stacked-identical", True)]:
    repo, work = history(name, stacked)
    rows[name], blockers = check(work, "child")
    observed[name] = {"blockers": blockers, "replayed_approval": replayed_approval(repo, "child"),
                      "patchsets": len(json.loads(arc(work, "show", "child", "--json").stdout)["patchsets"])}
    if name == "stacked-identical":
        approve(work, "child")
        rows["stacked-reviewed"], blockers = check(work, "child")
        observed["stacked-reviewed"] = {"blockers": blockers, "replayed_approval": replayed_approval(repo, "child")}

# Force the git rebase fallback for a stacked replay with the same edit.
real_git = shutil.which("git")
shim = root / "shim"
shim.mkdir()
(shim / "git").write_text(f'''#!/bin/sh
for arg do
  if [ "$arg" = replay ]; then touch "{root}/refused"; exit 1; fi
  if [ "$arg" = rebase ]; then touch "{root}/fallback-used"; fi
done
exec "{real_git}" "$@"
''')
(shim / "git").chmod(0o755)
os.environ["PATH"] = str(shim) + os.pathsep + os.environ["PATH"]
repo, work = history("stacked-fallback", True)
assert (root / "refused").exists() and (root / "fallback-used").exists()
rows["stacked-fallback"], blockers = check(work, "child")
observed["stacked-fallback"] = {"blockers": blockers, "replayed_approval": replayed_approval(repo, "child")}

model = dict(json.loads(run(root, spec, "--stacked-answers").stdout))
assert rows.keys() == model.keys(), rows.keys() ^ model.keys()
results = [{"case": name, "model": model[name], "arc": value, "agree": model[name] == value,
            "observed": observed[name]} for name, value in rows.items()]
print(json.dumps(results, indent=2))
sys.exit(int(any(not row["agree"] for row in results)))
