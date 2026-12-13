"""Compare C30, C31, C32 and C45 budget modes in a sealed arc-model-sandbox."""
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
observed = {}

# A slow command runs 300 ms against a 50 ms budget: its execution limit is
# ten budgets (500 ms), so it completes. A timed-out command outlives that
# limit. A fast command fits a 5 s budget with room on a loaded host.
SLOW, FAST, TIMEOUT, FAIL = "sleep 0.3", "true", "sleep 3", "sleep 0.3; exit 1"


def run(repo, *args, data="", check=True):
    result = subprocess.run(args, cwd=repo, input=data, text=True, capture_output=True)
    if check and result.returncode:
        raise RuntimeError((repo.name, args[1:], result.returncode, result.stdout[-900:], result.stderr[-900:]))
    return result


def git(repo, *args):
    return run(repo, "git", "-c", "user.name=Tester", "-c", "user.email=tester@arc-model.internal",
               "-c", "commit.gpgsign=false", *args).stdout.strip()


def arc(repo, *args, actor="author", **kwargs):
    return run(repo, binary, *args, "--actor", actor, "--session", actor, **kwargs)


def gate(command=SLOW, budget="50ms", mode=None, events=None, name="test", extra=""):
    lines = [f"[gates.{name}]", f"command = {json.dumps(command)}", f'budget = "{budget}"']
    if mode:
        lines.append(f'budget_mode = "{mode}"')
    if events:
        lines.append("events = " + json.dumps(events))
    return "\n".join(lines) + "\n" + extra


def table(mode):
    return f'[budget]\nmode = "{mode}"\n'


def commit(repo, files, message="edit"):
    for name, content in files.items():
        path = repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
    git(repo, "add", ".")
    git(repo, "commit", "-qm", message)
    return git(repo, "rev-parse", "HEAD")


def project(name, gates):
    repo = root / name
    repo.mkdir()
    git(repo, "init", "-q", "-b", "master")
    commit(repo, {"base": "base\n", ".arc/gates.toml": gates}, "base")
    return repo


def begin(repo, files=None, message="edit"):
    work = root / (repo.name + "-work")
    arc(repo, "begin", "subject", "--worktree", work)
    commit(work, files or {"edit": "value\n"}, message)
    arc(work, "snapshot", "subject", "--solo")
    return work


def review(work, verdict="approved"):
    cause = ["--cause", "executor"] if verdict == "changes-requested" else []
    arc(work, "review", "subject", "--verdict", verdict, "--body", "read", *cause, actor="reader")


def verify(work, *flags):
    result = arc(work, "verify", "subject", *(flags or ("--all",)), check=False)
    return result


def check(work, name, ran):
    result = arc(work, "check", "subject", "--json", check=False)
    value = json.loads(result.stdout)
    assert value["ready"] == (result.returncode == 0)
    blockers = [entry["blocker"] for entry in value["blockers"]]
    labels = sorted({row["budget"]["verdict"] for row in value.get("gates", []) if row.get("budget")})
    rows[name] = {"verify": int(ran.returncode != 0), "check": result.returncode,
                  "gates": "gates-not-green" not in blockers}
    if len(labels) == 1 and labels[0] in ("advisory-overrun", "suspended"):
        rows[name]["verdict"] = labels[0]
    observed[name] = {"verify_exit": ran.returncode, "blockers": blockers, "budget_verdicts": labels,
                      "verify_warning": "accepted over advisory budget" in ran.stdout + ran.stderr}


def history(name, gates, verdict="approved", files=None, message="edit"):
    repo = project(name, gates)
    work = begin(repo, files, message)
    review(work, verdict)
    return repo, work


def simple(name, gates, verdict="approved"):
    _repo, work = history(name, gates, verdict)
    check(work, name, verify(work))


answers = json.loads(run(root, spec, "--budget-answers").stdout)
model = dict(answers)
assert len(answers) == len(model)

# One slow measured pass under each mode, and fast controls.
simple("legacy-unmarked-slow", gate())
for mode in ["legacy", "advisory", "hard"]:
    simple(f"{mode}-slow", gate(mode=mode))
    simple(f"{mode}-fast", gate(FAST, "5s", mode))
simple("table-advisory-slow", gate() + table("advisory"))
simple("table-hard-gate-advisory", gate(mode="advisory") + table("hard"))
simple("table-advisory-gate-legacy", gate(mode="legacy") + table("advisory"))

# A standing refusal stays refused under advisory acceptance.
simple("advisory-request", gate(mode="advisory"), "changes-requested")
simple("legacy-request", gate(mode="legacy"), "changes-requested")

# Failures, timeouts, missing timing and declaration errors refuse under advisory.
simple("advisory-fail", gate(FAIL, mode="advisory"))
simple("advisory-timeout", gate(TIMEOUT, mode="advisory"))
_repo, work = history("advisory-unmeasured", gate(mode="advisory"))
head = git(work, "rev-parse", "HEAD")
check(work, "advisory-unmeasured", verify(work, "--gate", "test", "--attest", "--result", "pass",
                                          "--tested-revision", head, "--execution-host", "elsewhere",
                                          "--runner", "external-ci"))
_repo, work = history("advisory-witness-empty", gate(mode="advisory"), message="edit\n\nWitness: none ()")
check(work, "advisory-witness-empty", verify(work))
excess = "edit\n\n" + "".join(f"Witness: {w}\n" for w in "abcd")
_repo, work = history("advisory-witness-excess", gate(mode="advisory"), message=excess)
check(work, "advisory-witness-excess", verify(work))
missing = gate(mode="advisory").replace('budget_mode', 'invariants = "invariants.tsv"\nbudget_mode')
simple("advisory-invariants-missing", missing)

# Evidence at an earlier patchset's tree does not answer the head.
repo = project("advisory-stale", gate(mode="advisory"))
work = begin(repo)
ran = verify(work)
commit(work, {"later": "value\n"})
arc(work, "snapshot", "subject", "--solo")
review(work)
check(work, "advisory-stale", ran)

# A lead's suspension: hard refuses regardless; legacy and advisory accept.
for mode in ["hard", "legacy", "advisory"]:
    name = f"{mode}-suspended"
    _repo, work = history(name, gate(mode=mode))
    arc(work, "gates", "suspend", "--for", "1h", "--reason", "busy host", "--role", "lead")
    check(work, name, verify(work))

# A proposing branch edits the destination's mode; the strictest layer binds.
for name, destination, proposed in [
        ("weaken-legacy-advisory", gate(mode="legacy"), gate(mode="advisory")),
        ("weaken-unmarked-advisory", gate(), gate(mode="advisory")),
        ("weaken-hard-advisory", gate(mode="hard"), gate(mode="advisory")),
        ("tighten-advisory-hard", gate(mode="advisory"), gate(mode="hard")),
        ("unmark-advisory", gate(mode="advisory"), gate()),
        ("weaken-table-hard-advisory", gate() + table("hard"), gate() + table("advisory"))]:
    _repo, work = history(name, destination, files={".arc/gates.toml": proposed, "edit": "value\n"})
    check(work, name, verify(work))

# Integration relies on the advisory overrun; publication judges strictly.


def items(repo):
    report = json.loads(arc(repo, "gates", "--json").stdout)
    return [[item["state"], item["priority"], item["priority_reasons"], item["key"]["policy_mode"]]
            for item in report["overruns"].get("performance_items", [])]


repo, work = history("advisory-integrate", gate(mode="advisory"))
assert verify(work).returncode == 0
unlanded = items(repo)
plan = json.loads(arc(repo, "integrate", "subject", "--dry-run", "--json").stdout)
result = arc(repo, "integrate", "subject", check=False)
rows["advisory-integrate"] = {"integrate": int(result.returncode != 0)}
events = [json.loads(line) for line in arc(repo, "events", "--change", "subject").stdout.splitlines()]
recorded = [e["authorization"]["gate_budget_authorizations"] for e in events
            if "gate_budget_authorizations" in e.get("authorization", {})]
assert len(recorded) == 1
stable = ["budget_acceptance_basis", "budget_mode", "effective_budget_ms", "effective_mode", "surface"]


def authorizations(table):
    return {name: {key: value[key] for key in stable} for name, value in table.items()}


# The dry run's plan and the integration event carry the same authorization.
assert authorizations(plan["authorization"]["gate_budget_authorizations"]) == authorizations(recorded[0])
observed["advisory-integrate"] = {
    "integrate_exit": result.returncode,
    "gate_budget_authorizations": authorizations(recorded[0]),
    "performance_items_before_landing": unlanded,
    "performance_items_after_landing": items(repo),
}
ran = arc(repo, "publication", "--target", "master", check=False)
rows["publication-advisory-slow"] = {"publication": int(ran.returncode != 0)}
observed["publication-advisory-slow"] = {"exit": ran.returncode}

for name, declaration in [
        ("publication-advisory-only-slow", gate(mode="advisory", events=["publication"], name="pub")),
        ("publication-legacy-slow", gate(mode="legacy", events=["publication"], name="pub")),
        ("publication-hard-slow", gate(mode="hard", events=["publication"], name="pub")),
        ("publication-advisory-fast", gate(FAST, "5s", "advisory", ["publication"], "pub"))]:
    repo, work = history(name, declaration)
    arc(repo, "integrate", "subject")
    ran = arc(repo, "publication", "--target", "master", check=False)
    rows[name] = {"publication": int(ran.returncode != 0)}
    observed[name] = {"exit": ran.returncode}

assert rows.keys() == model.keys(), rows.keys() ^ model.keys()
results = []
for name, value in rows.items():
    expected = model[name]
    compared = {key: value.get(key) for key in expected}
    results.append({"case": name, "model": expected, "arc": compared, "agree": compared == expected,
                    "observed": observed.get(name, {})})
# Preserve both answers. Only exact differences named here are classified.
classified = {"advisory-suspended": ({"verify": 0, "check": 0, "gates": True, "verdict": "advisory-overrun"},
                                      "C31: label of an advisory overrun under an active suspension")}
for row in results:
    answer, label = classified.get(row["case"], (None, None))
    if not row["agree"] and answer == row["arc"]:
        row["classification"] = label
print(json.dumps(results, indent=2))
sys.exit(int(any(not row["agree"] and "classification" not in row for row in results)))
