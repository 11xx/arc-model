"""C46-C50. Run only under arc-model-sandbox, with the pinned Arc executable."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

root = Path.cwd()
binary = Path(sys.argv[1]).resolve()
if not os.environ.get("ARC_SANDBOX") or Path(os.environ["ARC_SANDBOX"]).parent != root:
    raise SystemExit("Run inside arc-model-sandbox")
if not __debug__:
    raise SystemExit("Replay assertions require normal Python execution")
digest = Path(__file__).with_name("binary.sha256").read_text().strip()
assert hashlib.sha256(binary.read_bytes()).hexdigest() == digest
rows = {}


def run(directory, *args, data="", check=True):
    result = subprocess.run(args, cwd=directory, input=data, capture_output=True, text=True)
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
        path = directory / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content if isinstance(content, bytes) else content.encode())
    git(directory, "add", ".")
    git(directory, "commit", "-qm", "fixture")
    return git(directory, "rev-parse", "HEAD")


def project(name, policy="", gated=False):
    directory = root / name
    directory.mkdir()
    git(directory, "init", "-q", "-b", "master")
    git(directory, "config", "user.name", "Tester")
    git(directory, "config", "user.email", "tester@arc-model.internal")
    files = {"base": "base\n", ".arc/policy.toml": policy}
    if gated:
        files[".arc/gates.toml"] = "[gates.test]\ncommand = 'true'\n"
    commit(directory, files)
    return directory


def begin(repo, name, *flags, brief=(), files=None):
    work = root / ("wt-" + name)
    arc(repo, "begin", name, "--worktree", work, *flags)
    if brief:
        arc(work, "brief", name, *brief)
    commit(work, files or {"safe": name + "\n"})
    arc(work, "snapshot", name, "--solo")
    return work


def approve(work, name):
    arc(work, "review", name, "--verdict", "approved", "--body", "read", actor="reader")


def request(work, name, safety=False):
    finding = {"summary": "repair", "blocking": True, "severity": "major"}
    if safety:
        finding["tags"] = ["data-safety"]
    arc(work, "review", name, "--verdict", "changes-requested", "--cause", "executor",
        "--findings-json", "-", actor="reader", data=json.dumps([finding]))
    return json.loads(arc(work, "findings", name, "--json").stdout)["findings"][-1]["id"]


def check(work, name):
    result = arc(work, "check", name, "--json", check=False)
    value = json.loads(result.stdout)
    assert value["ready"] == (result.returncode == 0)
    return result.returncode


def resolve(work, name, fid, *flags):
    arc(work, "resolve", name, fid, "--status", "resolved", "--evidence", "checked", *flags)


def status(work, name):
    return json.loads(arc(work, "status", name).stdout)


def repair(repo, name, edits, *flags, brief=(), external=False):
    work = begin(repo, name, "--review-rounds", "1", *flags, brief=brief)
    fid = request(work, name)
    if external:
        arc(work, "external", "verdict", name, "--verdict", "changes-requested",
            "--decided-by", "upstream", "--reference", "upstream/1", "--revision", git(work, "rev-parse", "HEAD"))
    rev = commit(work, edits)
    arc(work, "snapshot", name, "--solo")
    resolve(work, name, fid, "--commit", rev)
    rows[name] = check(work, name)


repo = project("main")
home = begin(repo, "followup")
home_id = status(home, "followup")["change_id"]
work = begin(repo, "first", "--review-rounds", "1")
fid = request(work, "first", True)
defer = ["resolve", "first", fid, "--status", "deferred", "--to", home_id, "--evidence", "tracked"]
assert arc(work, *defer, check=False).returncode != 0
rows["safety-block"] = check(work, "first")
arc(work, *defer, "--override-data-safety", "bounded exposure")
rows["deferred"] = check(work, "first")
plan = json.loads(arc(repo, "integrate", "first", "--dry-run", "--json").stdout)
triage = plan["authorization"]["reviewed_with_findings"]
assert triage["rounds"] == triage["limit"] == 1 and triage["verdict"]
tip = triage["findings"][0]
assert tip["finding"] == fid and tip["disposition"] and tip["status"] == "deferred"
assert tip["deferral"]["data_safety_override"] == "bounded exposure"
assert tip["deferral"]["home"]["reference"] == home_id
assert not json.loads(arc(repo, "query", "--debt", "--json").stdout)
arc(repo, "integrate", "first")
rows["debt"] = int(json.loads(arc(repo, "query", "--debt", "--json").stdout)[0]["debt_missing"] == "findings-deferred")
arc(repo, "resolve", "first", fid, "--status", "resolved", "--evidence", "follow-up")
rows["after-resolution"] = int(json.loads(arc(repo, "query", "--debt", "--json").stdout)[0]["debt_missing"] == "findings-deferred")
arc(repo, "audit", "first", "--verdict", "approved", "--body", "shipped read", actor="auditor")
rows["after-audit"] = len(json.loads(arc(repo, "query", "--debt", "--json").stdout))

work = begin(repo, "ordinary")
resolve(work, "ordinary", request(work, "ordinary"))
rows["ordinary"] = check(work, "ordinary")
arc(work, "review-rounds", "ordinary", "1")
rows["routing-only"] = check(work, "ordinary")
assert status(work, "ordinary")["routing_review_rounds"] == 1
before = arc(work, "events", "--change", "ordinary").stdout
for flags in [("--all",), ("--against", "master"), ("--all", "--dry-run", "--json")]:
    result = arc(work, "verify", "ordinary", *flags)
    if "--json" in flags:
        assert json.loads(result.stdout)["schema"] == "arc-verify-preview/1"
assert before == arc(work, "events", "--change", "ordinary").stdout

work = begin(repo, "repeated", "--review-rounds", "2")
for _ in range(2):
    resolve(work, "repeated", request(work, "repeated"))
rows["repeated"] = check(work, "repeated")
rows["count"] = status(work, "repeated")["review_rounds_completed"]
commit(work, {"again": "edit\n"})
arc(work, "snapshot", "repeated", "--solo")
resolve(work, "repeated", request(work, "repeated"))
rows["distinct"] = check(work, "repeated")
arc(work, "review-rounds", "repeated", "unlimited")
rows["unlimited"] = check(work, "repeated")

repair(repo, "at-limit", {"safe": "fixed\n"}, "--final-round-max-lines", "2")
repair(repo, "over-limit", {"safe": "fixed\n"}, "--final-round-max-lines", "1")
repair(repo, "binary", {"new": b"\x00\x01"}, "--final-round-max-lines", "1")
repair(repo, "external", {"safe": "fixed\n"}, external=True)
advisory = ("--body", "Scope\n\n```siblings\nunaffected peer -- reserved\n```")
repair(repo, "advisory", {"peer": "new\n"}, brief=advisory)
danger = project("danger", '[danger]\npaths = ["sensitive/**"]\n')
repair(danger, "danger-path", {"sensitive/file": "new\n"})

body = """## Ledger
Work
## Siblings
```siblings
changed src
unaffected src/peer -- reserved
changed src/peer/ok
```
## Scope
Source
## Out of scope
Other
## Acceptance
Check
"""
work = begin(repo, "bounded", brief=("--scaffold", "bounded", "--body", body),
             files={"src/edit": "x", "src/peer/ok": "x", "src/peer/other": "x"})
approve(work, "bounded")
rows["excluded"] = check(work, "bounded")
arc(work, "brief", "bounded", "--body", "Local release", "--cause-note", "release")
arc(work, "snapshot", "bounded", "--solo")
approve(work, "bounded")
rows["relaxed"] = check(work, "bounded")


# A policy election and a positive override change the authorization threshold.
repo = project("rounds", "[review]\nrounds = 2\n")
work = begin(repo, "threshold")
resolve(work, "threshold", request(work, "threshold"))
rows["threshold-before"] = check(work, "threshold")
arc(work, "review-rounds", "threshold", "1")
rows["threshold-after"] = check(work, "threshold")
arc(work, "review-rounds", "threshold", "3")
rows["threshold-raised"] = check(work, "threshold")
# A line count recorded at opening can override a destination default locally.
repo = project("policy", "[review]\nrounds = 1\nfinal_round_max_lines = 1\n")
repair(repo, "explicit-cap", {"safe": "fixed\n"}, "--final-round-max-lines", "2")
repair(repo, "policy-cap", {"safe": "fixed\n"})
work = begin(repo, "local-repair", "--final-round-max-lines", "20")
fid = request(work, "local-repair")
commit(work, {"other": "unrelated\n"})
rev = commit(work, {"safe": "fixed\n"})
arc(work, "snapshot", "local-repair", "--solo")
resolve(work, "local-repair", fid, "--commit", rev)
rows["unrelated"] = check(work, "local-repair")

# Identical replay changes the evaluated tree even when the edit is identical.
repo = project("carry", gated=True)
work = begin(repo, "carry")
approve(work, "carry")
arc(work, "verify", "carry", "--all")
old_base = git(repo, "rev-parse", "HEAD")
new_base = commit(repo, {"upstream": "unrelated\n"})
arc(work, "rebase", "carry")
rows["destination-gate"] = check(work, "carry")
arc(work, "verify", "carry", "--all")
rows["replay"] = check(work, "carry")
plan = json.loads(arc(repo, "integrate", "carry", "--dry-run", "--json").stdout)
assert plan["authorization"]["verdict_event_id"]
assert plan["authorization"]["replayed_approval"] == {
    "kind": "replayed-identical", "reviewed_patchset": "ps-01",
    "reviewed_base": old_base, "replayed_base": new_base,
}

# A fresh, unrelated target edit forces a distinct patch-id survivor.
repo = project("survival")
work = begin(repo, "survive")
fid = request(work, "survive")
rev = commit(work, {"safe": "fixed\n"})
resolve(work, "survive", fid, "--commit", rev)
commit(repo, {"upstream": "unrelated\n"})
git(work, "rebase", "master")
arc(work, "snapshot", "survive", "--solo")
approve(work, "survive")
rows["patch-id"] = check(work, "survive")
commit(work, {"safe": "survive\n"})
arc(work, "snapshot", "survive", "--solo")
approve(work, "survive")
rows["reverted"] = check(work, "survive")
resolve(work, "survive", fid)
rows["commitless"] = check(work, "survive")

repo = project("probes")
for name, marker in [("zero", "running 0 tests"), ("compile", "error[E0425]: cannot find value"),
                     ("custom", "failure")]:
    cmd = f"probe=test -f safe || (cat test.sh && echo '{marker}' && exit 1)"
    work = begin(repo, name, brief=("--body", "Check", "--probe", cmd, "--probe-overlay", "test.sh"),
                 files={"test.sh": "fixture\n", "safe": "fixed\n"})
    approve(work, name)
    result = arc(work, "verify", name, "--probe", "probe", "--probe-phase", "baseline", check=False)
    assert result.returncode == int(name != "custom")
    if name != "custom":
        assert {"zero": "zero-tests", "compile": "base-compile-error"}[name] in result.stdout + result.stderr
    arc(work, "verify", name, "--probe", "probe")
    rows[name] = check(work, name)


left = project("left", gated=True)
right = project("right", gated=True)
a = begin(left, "one")
b = begin(right, "two")
approve(a, "one")
for work, name in [(a, "one"), (b, "two")]:
    arc(work, "verify", name, "--all")
arc(left, "metadata", "one", "--lands-with", "right::two")
rows["solo"] = check(left, "one")
rows["reverse"] = check(right, "two")
args = ["land", "one", "right::two"]
heads = [git(directory, "rev-parse", "HEAD") for directory in [left, right]]
events = [arc(directory, "events").stdout for directory in [left, right]]
rows["preflight"] = arc(left, *args, check=False).returncode
assert heads == [git(directory, "rev-parse", "HEAD") for directory in [left, right]]
assert events == [arc(directory, "events").stdout for directory in [left, right]]
approve(b, "two")
result = arc(left, *args, "--dry-run", "--json")
preview = json.loads(result.stdout)
assert preview["schema"] == "arc-multi-repo-landing-plan/1"
assert [item["project"] for item in preview["repositories"]] == ["left", "right"]
assert heads == [git(directory, "rev-parse", "HEAD") for directory in [left, right]]
rows["coordinated"] = arc(left, *args).returncode
assert all(before != git(directory, "rev-parse", "HEAD") for before, directory in zip(heads, [left, right]))

sender = project("sender", "[review]\nrounds = 1\nfinal_round_max_lines = 1\n")
source = arc(sender, "replica", "id").stdout.split()[-1]


def receive(name, receiver, roles, trusted=False):
    bundle = root / (receiver + ".json")
    arc(sender, "export", name, "--output", bundle)
    dest = root / receiver
    git(sender, "clone", "-q", sender, dest)
    git(dest, "branch", "arc/" + name, "origin/arc/" + name)
    arc(dest, "replica", "id")
    path = dest / ".git/arc/operator-policy.toml"
    path.parent.mkdir(exist_ok=True)
    path.write_text(f'''[replica]
trusted_review_replicas = {json.dumps([source] if trusted else [])}
[[replica.publishers]]
principal = "sender"
source_replica_id = "{source}"
[[replica.publishers.origins]]
replica_id = "{source}"
roles = {json.dumps(roles)}
actors = ["author", "reader"]
''')
    arc(dest, "import", bundle, "--publisher", "sender", "--received-sha256",
        hashlib.sha256(bundle.read_bytes()).hexdigest())
    return dest


work = begin(sender, "foreign")
resolve(work, "foreign", request(work, "foreign"))
for receiver, trusted in [("trusted", True), ("untrusted", False)]:
    dest = receive("foreign", receiver, ["facts", "review-input", "review-authority", "waiver"], trusted)
    rows[receiver] = check(dest, "foreign")
    rows[receiver + "-count"] = status(dest, "foreign")["review_rounds_completed"]

work = begin(sender, "exclude", brief=("--scaffold", "bounded", "--body", body),
             files={"src/edit": "x", "src/peer/ok": "x", "src/peer/other": "x"})
arc(work, "brief", "exclude", "--body", "Release", "--cause-note", "release")
arc(work, "snapshot", "exclude", "--solo")
for receiver, roles in [("facts", ["facts"]), ("waiver", ["facts", "waiver"])]:
    dest = receive("exclude", receiver, roles)
    approve(dest, "exclude")
    rows[receiver] = check(dest, "exclude")

begin(sender, "opening", "--final-round-max-lines", "2")
for receiver, roles in [("facts-cap", ["facts"]), ("waiver-cap", ["facts", "waiver"])]:
    dest = receive("opening", receiver, roles)
    git(dest, "switch", "arc/opening")
    fid = request(dest, "opening")
    rev = commit(dest, {"safe": "fixed\n"})
    arc(dest, "snapshot", "opening", "--solo")
    resolve(dest, "opening", fid, "--commit", rev)
    rows[receiver] = check(dest, "opening")

repo = project("composed", gated=True)
for name in ["low", "high"]:
    work = begin(repo, name, files={name: "edit\n"})
    approve(work, name)
result = arc(repo, "land", "low", "high", "--dry-run", "--json", check=False)
assert json.loads(result.stdout)["shape"] == "composed"
result = arc(repo, "land", "low", "high", check=False)
rows["composed"] = result.returncode

repo = project("fallback", gated=True)
work = begin(repo, "fallback")
approve(work, "fallback")
commit(repo, {"unrelated": "edit\n"})
real_git = shutil.which("git")
shim = root / "shim"
shim.mkdir()
wrapper = shim / "git"
wrapper.write_text(f'''#!/bin/sh
for arg do
  if [ "$arg" = replay ]; then touch "{root}/refused"; exit 1; fi
  if [ "$arg" = rebase ]; then touch "{root}/fallback-used"; fi
done
exec "{real_git}" "$@"
''')
wrapper.chmod(0o755)
os.environ["PATH"] = str(shim) + os.pathsep + os.environ["PATH"]
arc(work, "rebase", "fallback")
assert (root / "refused").exists() and (root / "fallback-used").exists()
arc(work, "verify", "fallback", "--all")
rows["fallback"] = check(work, "fallback")
model = dict(json.loads(run(root, Path(sys.argv[2]).resolve(), "--scope-answers").stdout))
assert rows.keys() == model.keys(), rows.keys() ^ model.keys()
results = [{"case": name, "model": model[name], "arc": value, "agree": model[name] == value}
           for name, value in rows.items()]
print(json.dumps(results, indent=2))
sys.exit(int(any(not row["agree"] for row in results)))
