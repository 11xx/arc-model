"""Compare C5, C8, C9 and C51 in a sealed arc-model-sandbox."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

root = Path.cwd()
if not __debug__ or Path(os.environ.get("ARC_SANDBOX", "")).parent != root:
    raise SystemExit("Use arc-model-sandbox and enable assertions")
binary, spec = [Path(name).resolve() for name in sys.argv[1:]]
assert hashlib.sha256(binary.read_bytes()).hexdigest() == Path(__file__).with_name("binary.sha256").read_text().strip()
rows = {}


def run(repo, *args, data="", check=True):
    result = subprocess.run(args, cwd=repo, input=data, text=True, capture_output=True)
    if check and result.returncode:
        raise RuntimeError((repo.name, args[1:], result.returncode, result.stdout[-700:], result.stderr[-700:]))
    return result


def git(repo, *args):
    return run(repo, "git", "-c", "commit.gpgsign=false", *args).stdout.strip()


def arc(repo, *args, actor="author", **kwargs):
    return run(repo, binary, *args, "--actor", actor, "--session", actor, **kwargs)


def project(name, source=None):
    repo = root / name
    if source:
        git(root, "clone", "-q", source, repo)
        git(repo, "branch", "arc/subject", "origin/arc/subject")
    else:
        git(root, "init", "-q", "-b", "master", repo)
    git(repo, "config", "user.name", "Tester")
    git(repo, "config", "user.email", "tester@arc-model.internal")
    if not source:
        git(repo, "commit", "--allow-empty", "-qm", "base")
    return repo


def begin(repo, *args):
    work = root / (repo.name + "-work")
    arc(repo, "begin", "subject", "--worktree", work, *args)
    (work / "edit").write_text("value\n")
    git(work, "add", "edit")
    git(work, "commit", "-qm", "edit")
    arc(work, "snapshot", "subject", "--solo")
    return work


def review(repo, verdict="approved", *extra, actor="reader", check=True):
    cause = ["--cause", "executor"] if verdict == "changes-requested" else []
    return arc(repo, "review", "subject", "--verdict", verdict, "--body", "read", *cause, *extra,
               actor=actor, check=check)


def external(repo, name):
    head = git(repo, "rev-parse", "arc/subject")
    arc(repo, "external", "verdict", "subject", "--verdict", "approved", "--decided-by", "forge",
        "--reference", "forge/1", "--revision", head)
    check(repo, name)
    if rows[name] == 0:
        selected = json.loads(arc(repo, "integrate", "subject", "--dry-run", "--json").stdout)["authorization"]
        assert selected["external_verdict"]["event_id"] == events(repo, "--change", "subject")[-1]["event_id"]
        assert not selected.get("verdict_event_id") and not selected.get("audit_debt_event_id")


def check(repo, name):
    result = arc(repo, "check", "subject", "--json", check=False)
    assert json.loads(result.stdout)["ready"] == (result.returncode == 0)
    rows[name] = result.returncode


def debt(repo):
    arc(repo, "debt", "subject", "--reason", "read owed")


def export(repo, label):
    bundle = root / (label + ".json")
    arc(repo, "export", "subject", "--output", bundle)
    return bundle


def origin(repo):
    return arc(repo, "replica", "id").stdout.split()[-1]


def enroll(repo, sources):
    origin(repo)
    ids = [origin(source) for source in sources]
    policy = ["[replica]", "trusted_review_replicas = " + json.dumps(ids)]
    for source, identity in zip(sources, ids):
        policy.extend(["[[replica.publishers]]", f'principal = "{source.name}"',
                       f'source_replica_id = "{identity}"'])
        for sender in ids:
            policy.extend(["[[replica.publishers.origins]]", f'replica_id = "{sender}"',
                           'roles = ["facts", "review-input", "review-authority", "waiver", "rewrite"]',
                           'actors = ["author", "reader"]'])
    (repo / ".git/arc/operator-policy.toml").write_text("\n".join(policy) + "\n")


def receive(repo, source, bundle):
    arc(repo, "import", bundle, "--publisher", source.name,
        "--received-sha256", hashlib.sha256(bundle.read_bytes()).hexdigest())


def events(repo, *args):
    return [json.loads(line) for line in arc(repo, "events", *args).stdout.splitlines()]


def resolve(repo, name, original, successor):
    result = arc(repo, "history", "resolve", original, check=False)
    if result.returncode == 0:
        assert successor in result.stdout
    rows[name] = result.returncode


def append(work, trailer):
    old = git(work, "rev-parse", "HEAD")
    arc(work, "rewrite", "trailers", "--from", old, "--append", trailer, "--no-sign")
    new = git(work, "rev-parse", "HEAD")
    assert old != new
    return old, new


def sibling(source, snapshot, name, verdict):
    reader = project(name, source)
    enroll(reader, [source])
    receive(reader, source, snapshot)
    review(reader, verdict)
    return reader, export(reader, name)


def combine(name, source, first, second):
    repo = project(name, source)
    enroll(repo, [source, first[0], second[0]])
    for reader, bundle in [first, second]:
        receive(repo, reader, bundle)
    return repo


answers = json.loads(run(root, spec, "--permission-answers").stdout)
model = dict(answers)
assert len(answers) == len(model)
# Independent first judgments each record an empty observation.
source = project("roots")
begin(source)
snapshot = export(source, "roots-snapshot")
left = sibling(source, snapshot, "left", "approved")
right = sibling(source, snapshot, "right", "approved")
negative = sibling(source, snapshot, "negative", "changes-requested")
later = sibling(source, snapshot, "later", "approved")
for name, first, second in [("roots-approved", left, right), ("roots-request", left, negative),
                            ("roots-request-first", negative, later)]:
    repo = combine(name, source, first, second)
    state = json.loads(arc(repo, "review", "subject", "--json").stdout)
    assert len(state["verdicts"]) == 2, state["verdicts"]
    assert [v["relation"] for v in state["verdicts"]] == [{"kind": "supersedes", "observed": []}] * 2
    assert len(state["verdict_assessments"]) == 2
    assert all(v["gating_eligible"] for v in state["verdict_assessments"])
    check(repo, name)
    if rows[name] == 0:
        selected = json.loads(arc(repo, "integrate", "subject", "--dry-run", "--json").stdout)["authorization"]
        assert selected["verdict_event_id"] in {v["event_id"] for v in state["verdict_assessments"]}
        assert not selected.get("audit_debt_event_id")
    if name == "roots-request":
        external(repo, "roots-request-external")

# On a real fork both readers replace the same earlier judgment.
source = project("source")
begin(source)
review(source)
snapshot = export(source, "shared")
first = sibling(source, snapshot, "first", "approved")
second = sibling(source, snapshot, "second", "approved")
third = sibling(source, snapshot, "third", "changes-requested")
for name, peer in [("approved", second), ("request", third)]:
    repo = combine(name, source, first, peer)
    state = json.loads(arc(repo, "review", "subject", "--json").stdout)
    judgments = state["verdict_assessments"]
    assert len(judgments) == 3 and all(v["gating_eligible"] for v in judgments)
    parent = [v["event_id"] for v in judgments if v["origin_replica_id"] == origin(source)]
    assert len(parent) == 1
    relations = [v["relation"] for v in state["verdicts"]]
    assert sorted(relations, key=lambda r: r["observed"]) == [
        {"kind": "supersedes", "observed": []}] + [{"kind": "supersedes", "observed": parent}] * 2, relations
    assert not any(v["selected_authorizing_event"] for v in judgments)
    check(repo, name + "-fork")
    before = events(repo, "--change", "subject")
    plan = arc(repo, "integrate", "subject", "--dry-run", "--json", "--debt", "read owed", check=False)
    rows[name + "-plan"] = plan.returncode
    assert before == events(repo, "--change", "subject")
    if name == "request":
        target = git(repo, "rev-parse", "master")
        attempt = arc(repo, "integrate", "subject", "--debt", "read owed", check=False)
        rows["request-execute"] = attempt.returncode
        assert git(repo, "rev-parse", "master") == target
        after = events(repo, "--change", "subject")
        assert len(after) == len(before) + 1 and after[-1]["reason"] == "read owed"
        debt(repo)
        assert events(repo, "--change", "subject") == after
    else:
        debt(repo)
    check(repo, name + "-debt")
    if name == "request":
        review(repo)
        check(repo, "request-superseded")
        plan = json.loads(arc(repo, "integrate", "subject", "--dry-run", "--json").stdout)
        records = events(repo, "--change", "subject")
        assert set(records[-1]["relation"]["observed"]) == {v["event_id"] for v in judgments} - set(parent)
        assert plan["authorization"]["verdict_event_id"] == records[-1]["event_id"]
        assert not plan["authorization"].get("audit_debt_event_id")
    else:
        plan = json.loads(arc(repo, "integrate", "subject", "--dry-run", "--json").stdout)
        assert plan["authorization"]["audit_debt_event_id"] == events(repo, "--change", "subject")[-1]["event_id"]
        assert not plan["authorization"].get("verdict_event_id")

# An external approval beside a fork: a standing eligible request blocks it.
external(combine("request-outside", source, first, third), "request-external")
external(combine("approved-outside", source, first, second), "approved-external")

# Corroboration needs a standing eligible verdict and never becomes a tip.
work = begin(project("corroborate"))
before = events(work, "--change", "subject")
assert review(work, "approved", "--relation", "corroborates", check=False).returncode != 0
assert events(work, "--change", "subject") == before
review(work)
first = events(work, "--change", "subject")[-1]["event_id"]
review(work, "approved", "--relation", "corroborates", actor="second")
record = events(work, "--change", "subject")[-1]
assert record["relation"] == {"kind": "corroborates", "observed": [first]}, record.get("relation")
check(work, "corroborated")
selected = json.loads(arc(work, "integrate", "subject", "--dry-run", "--json").stdout)["authorization"]
assert selected["verdict_event_id"] == first

work = begin(project("external"))
external(work, "external-alone")

work = begin(project("comment"))
review(work, "comment-only")
debt(work)
check(work, "comment-debt")

work = begin(project("guard"), "--review-rounds", "1")
debt(work)
review(work, "changes-requested")
token = json.loads(arc(work, "status", "subject").stdout)["review_guards"]["round_limit"]["token"]
arc(work, "keep", "subject", "--kind", "constraint", "--body", "Needs a new read")
rationale = events(work, "--change", "subject")[-1]["event_id"]
intent = ["guard-decision", "subject", "round-limit", "further-review",
          "--basis", token, "--rationale-event", rationale]
arc(work, *intent)
check(work, "guard-decision")
review(work)
assert arc(work, *intent, check=False).returncode != 0
check(work, "guard-superseded")

role = "Planned-by: harness:planner"
source = project("maps")
work = begin(source)
review(work)
old, new = append(work, role)
resolve(work, "local-resolve", old, new)
check(work, "local-approval")
mapping = events(work, "--repository")[-1]["event_id"]
bundle = export(source, "mapped")
legacy = project("legacy", source)
arc(legacy, "import", bundle)
resolve(legacy, "legacy-resolve", old, new)
enroll(legacy, [source])
receive(legacy, source, bundle)
resolve(legacy, "legacy-reimport", old, new)
dest = project("admitted", source)
enroll(dest, [source])
receive(dest, source, bundle)
resolve(dest, "admitted-resolve", old, new)
check(dest, "admitted-approval")
mixed = project("mixed", source)
enroll(mixed, [source])
receive(mixed, source, bundle)
(mixed / ".git/arc/operator-policy.toml").write_text("")
arc(work, "history", "withdraw", mapping, "--reason", "cancel assertion")
resolve(work, "withdrawn-resolve", old, new)
check(work, "withdrawn-approval")
assert git(work, "rev-parse", "HEAD") == new
cancelled = export(source, "withdrawn")
arc(mixed, "import", cancelled)
resolve(mixed, "held-withdrawal", old, new)
receive(dest, source, cancelled)
resolve(dest, "imported-withdrawal", old, new)
arc(work, "history", "rewrite", "--map", "-", "--reason", "confirm exact edit", data=f"{old} {new}\n")
resolve(work, "restored-resolve", old, new)
check(work, "restored-approval")

work = begin(project("waiver"))
debt(work)
append(work, role)
check(work, "role-waiver")
append(work, "Note: extra")
check(work, "stale-waiver")

assert rows.keys() == model.keys(), rows.keys() ^ model.keys()
results = [{"case": name, "model": model[name], "arc": value, "agree": model[name] == value}
           for name, value in rows.items()]
# Preserve both answers. Only the exact unsettled C8 difference is classified.
classified = {"approved-external": ((3, 0), "C8: external approval beside an approval-only contest")}
for row in results:
    answers, label = classified.get(row["case"], (None, None))
    if not row["agree"] and answers == (row["model"], row["arc"]):
        row["classification"] = label
print(json.dumps(results, indent=2))
sys.exit(int(any(not row["agree"] and "classification" not in row for row in results)))
