"""C4 represented identities. Run under arc-model-sandbox with a pinned executable."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

root = Path.cwd()
if not __debug__ or Path(os.environ.get("ARC_SANDBOX", "")).parent != root:
    raise SystemExit("Use arc-model-sandbox with assertions enabled")
binary, spec = [Path(arg).resolve() for arg in sys.argv[1:]]
digest = Path(__file__).with_name("binary.sha256").read_text().strip()
assert hashlib.sha256(binary.read_bytes()).hexdigest() == digest


def run(directory, *args, recorder=None, check=True):
    env = os.environ.copy()
    if recorder:
        env["ARC_MODEL"] = recorder
    return subprocess.run(args, cwd=directory, env=env, check=check, capture_output=True, text=True)


def git(directory, *args):
    return run(directory, "git", "-c", "commit.gpgsign=false", *args).stdout.strip()


def events(work):
    return [json.loads(line) for line in
            run(work, binary, "events", "--change", "subject").stdout.splitlines()]


author = "impl-model#high"
other = "other-model#high"
match = "impl-model#low"
clerk = "clerk-model#medium"


def fixture(name, forbid, represented):
    repo, work = root / name, root / (name + "-work")
    git(root, "init", "-q", "-b", "master", repo)
    git(repo, "config", "user.name", "Tester")
    git(repo, "config", "user.email", "tester@arc-model.internal")
    (repo / ".arc").mkdir()
    (repo / ".arc/policy.toml").write_text(
        f'[policy]\nforbid_self_approval = {str(forbid).lower()}\n[danger]\npaths = ["edit"]\n')
    git(repo, "add", ".arc")
    git(repo, "commit", "-qm", "base")
    run(repo, binary, "begin", "subject", "--worktree", work, "--actor", "author")
    (work / "edit").write_text("one change\n")
    git(work, "add", "edit")
    git(work, "commit", "-qm", "edit")
    args = (["--actor", "writer", "--contributors", "agent:" + author] if represented
            else ["--actor", "author", "--solo", "--model", author])
    run(work, binary, "snapshot", "subject", "--harness", "agent", "--session", "writing",
        *args, recorder=other if represented else None)
    snapshot = events(work)[-1]
    assert snapshot["event_type"] == "patchset-added"
    assert snapshot["model"] == author and snapshot["model_source"] == "flag"
    assert snapshot["contributors"] == (["agent:" + author] if represented else ["author"])
    if represented:
        assert snapshot["on_behalf_of"] == "agent:" + author and snapshot["recorder_model"] == other
    return work, snapshot


answers = json.loads(run(root, spec, "--subject-answers").stdout)
model = dict(answers)
assert len(answers) == len(model)
rows = []


def compare(name, key, subject, recorder, expected, *, override=None, actor="recorder",
            forbid=True, contributor=False):
    work, snapshot = fixture(name, forbid, contributor)
    args = ["--on-behalf-of", subject] if subject else []
    if override:
        args.extend(["--model", override])
    run(work, binary, "review", "subject", "--verdict", "approved", "--body", "read",
        "--actor", actor, "--harness", "agent", "--session", "recording", *args, recorder=recorder)
    before = events(work)
    verdict = before[-1]
    assert verdict["event_type"] == "verdict-recorded" and verdict["verdict"] == "approved"
    assert verdict["actor"] == actor and verdict.get("on_behalf_of") == subject
    assert verdict["session"] == "recording" and verdict["harness"] == "agent"
    assert verdict["patchset_id"] == snapshot["patchset_id"]
    target = git(work, "rev-parse", "master")
    check = run(work, binary, "check", "subject", "--json", check=False)
    state = json.loads(check.stdout)
    dry = run(work, binary, "integrate", "subject", "--dry-run", "--json", "--actor", "lead", check=False)
    assert events(work) == before and git(work, "rev-parse", "master") == target
    assert check.returncode == state["exit_code"] == dry.returncode
    assert state["ready"] == (dry.returncode == 0)
    if dry.returncode == 0:
        plan = json.loads(dry.stdout)
        assert plan["approved_head"] == snapshot["head"]
        assert plan["approved_patchset_id"] == snapshot["patchset_id"]
        basis = plan["authorization"]
        assert basis["verdict_event_id"] == state["selected_authorizing_event"] == verdict["event_id"]
        assert not basis.get("audit_debt_event_id")
        assert basis["danger"]["dangerous"] and basis["policy"]["forbid_self_approval"] == forbid
    else:
        assert dry.returncode == 3 and not state.get("selected_authorizing_event")
        assert [item["blocker"] for item in state["blockers"]] == ["no-valid-approval"]
        assert "self-approval" in state["verdict_assessments"][0]["rejection_reason"]

    keys = [key] if key else ["name-absent", "name-env"]
    row = dict(case=name, actor=actor, subject=subject, environment=recorder, override=override,
               recorded=verdict.get("model"), source=verdict.get("model_source"),
               recorder_model=verdict.get("recorder_model"),
               predictions={k: model[k] for k in keys}, dry_run=dry.returncode)
    if key:
        assert row["recorded"] == expected, row
        assert row["source"] == (("flag" if subject else "env") if expected else None), row
        if subject and subject.startswith("agent:") and subject.count(":") == 1 and expected:
            if override and row["recorder_model"] is None:
                row["provenance"] = "C4: recorder model absent with explicit override"
            else:
                assert row["recorder_model"] == recorder, row
        row["agree"] = dry.returncode == model[key]
    else:
        assert (row["recorded"], dry.returncode) in [(None, model["name-absent"]), (author, model["name-env"])]
        row["classification"] = "C4: bare name, unresolved model acquisition"
    rows.append(row)


compare("direct-author-model", "ordinary-match", None, author, author)
compare("direct-other-model", "ordinary-distinct", None, other, other)
compare("plain-session", "session-absent", "agent:impl-model", author, None)
compare("session-author-model", "represented-match", "agent:reader:" + match, clerk, match)
compare("session-distinct", "represented-distinct", "agent:reader:" + other, author, other)
compare("sessionless-author-model", "represented-match", "agent:" + match, clerk, match)
compare("sessionless-distinct", "represented-distinct", "agent:" + other, author, other)
compare("sessionless-dot", "represented-dotted", "agent:worker.7", author, "worker.7")
compare("override-to-author", "represented-match", "agent:reader:" + other, clerk, match, override=match)
compare("override-to-other", "represented-distinct", "agent:" + match, clerk, other, override=other)
compare("author-records", "author-records", "agent:" + other, author, other, actor="author")
compare("author-reviews", "author-reviews", "author", clerk, other, override=other)
compare("policy-off", "policy-off", "agent:" + match, clerk, match, forbid=False)
compare("represented-contributor", "represented-match", "agent:reader:" + match, clerk, match, contributor=True)
compare("bare-name", None, "reader", author, None)
assert {key for row in rows for key in row["predictions"]} == model.keys()
# A valid override cannot repair a malformed subject declaration.
invalid = []
work, _ = fixture("invalid", True, False)
before = events(work)
for subject in ["agent:reader:", "agent:reader:impl-model#"]:
    result = run(work, binary, "review", "subject", "--verdict", "approved", "--body", "read",
                 "--actor", "recorder", "--on-behalf-of", subject, "--model", other, check=False)
    assert result.returncode != 0 and "--on-behalf-of" in result.stderr and before == events(work)
    invalid.append(dict(subject=subject, override=other, refused=result.returncode, events_added=0))
print(json.dumps(dict(approvals=rows, invalid=invalid), indent=2))
sys.exit(int(any(row.get("agree") is False for row in rows)))
