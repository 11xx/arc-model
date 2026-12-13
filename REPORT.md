# arc-model report

What the types enforce, what the runtime checks, and what the model leaves
unsettled. The suite that produces the evidence below is run with:

```sh
cabal v2-test spec --test-show-details=direct --test-options="--seed 20260907 --tests 300"
```

## Structural type invariants

These hold by construction; no test can observe them violated, and no
counterexample can be generated for them.

- **Distinct identifiers.** `ChangeId`, `PatchsetId`, `Revision`, `TreeId`,
  `ActorId`, `GateName`, `DeclarationId`, `EventId`, `FindingId`, `DebtId`,
  `ClaimId`, `HoldId`, `FailureLabel`, `ProbeCommand`, `EnvironmentId`, and
  `ProbeName` are separate types. A revision cannot be compared with a tree, a patchset cannot
  be passed where an event is wanted, and an environment identity cannot be
  mistaken for the probe that yields it.
- **Observation is total.** `Observed a = Omitted | Observed a`. There is no
  default, no `Bool`, and no exception path from a missing observation to a
  result: a gate reading can be `Omitted` in every one of its four fields, and
  a probe that yields nothing where the decision is made is `Omitted`, never
  an identity. The observed head is `Observed` too: a change whose branch is
  gone has no head, not a head nobody compares.
- **Four gate readings are four fields.** `GateReading` carries the result,
  the coverage (`Covered` / `NeverEvaluated` / `EvaluatedOtherTree` /
  `DeclarationMoved` / `EvaluatedOtherEnvironment` / `EnvironmentUnrecorded`
  / `EnvironmentUnobserved` / `EvaluatedDirtyTree` / `WorktreeUnrecorded`),
  the availability (`NotProduced` / `Recorded
  execution` / `EvidenceUnreadable`), and the demonstrated falsification
  separately. `gateGreen` reads coverage first, so a pass recorded elsewhere —
  another tree, another declaration, another environment — cannot stand in
  for the ones in force.
- **A basis exists exactly when no ground stands.** `evaluate :: Observations
  -> ChangeState -> Either (NonEmpty Refusal) DecisionBasis`: the left side
  is never empty, the right side exists only when the list would be, and
  `decide` and `refusals` are projections of one value rather than two
  readings that could disagree.
- **A refusal is structured.** `Refusal` is a sum whose payloads are the
  facts that stood in the way; `Refusal` has no free-text constructor, and
  `refusalText` is a rendering, not the carrier.
- **A permission carries its basis.** `Decision = Permitted DecisionBasis |
  Refused Refusal`. `DecisionBasis` names the patchset, head, tree, target,
  policy, authorization, one covered evaluation and the normalized declaration
  values per required gate, each prerequisite's closure, and the finding and hold vectors that had to be
  empty.
- **Permission and effect are different values.** `execute :: Observations ->
  ChangeState -> Decision -> Either Refusal ExecutionPlan` checks the store's
  authority to act, computes readiness again, and rebuilds the basis, and
  plans only where it equals the recorded one; `recordIntegration` is the only function
  that appends an `IntegrationRecord`. A `Decision` alone cannot record
  anything.
- **Authorization is a four-way sum.** `AuthorizedByVerdict`,
  `AuthorizedByWaiver`, `AuthorizedByVerdictUnderWaiver`, and
  `AuthorizedByExternalVerdict` are distinct, so "a waiver authorized this"
  cannot be confused with "a waiver was recorded", and a decision arc
  witnessed cannot be confused with one it was told about.
- **Obligation, outcome, and history are separate types.**
  `CoverageAfterIntegration` carries `read`, `verdict`, `approved`,
  `openFindings`, and `authorization` independently.
  `historicalAuthorization` is a projection of the newest
  `IntegrationRecord`; no function writes over a recorded basis.
- **Reference integrity under shrinking.** A scenario's references are
  positional; `shrinkScenario` filters out any candidate whose debt reference
  would exceed its patchset count, so every counterexample carries the
  references its events need.
- **The waiver query is single-slot.** All debt declarations are retained as
  ledger facts, while `newestWaiver` reads exactly one — the newest bound to
  the latest patchset — which is the semantics of the production reducer.

## Runtime validation

### Unit fixtures

`test/Fixtures.hs` and `test/DebtFixtures.hs` pin 275 exact answers.
`test/GateTierFixtures.hs` adds 30 gate-tier, selector and publication checks.
At seed `20260907`, 93 comparator, 10 sandbox and 21 historical provenance
checks, 15 properties, 18 killed runtime mutants and the coverage sampler
bring the spec suite to 463/463 passing checks. Seven additional deliberate
faults for the public contract delta have retained semantic failure receipts.

| fixture | what it anchors |
| --- | --- |
| `waiver-expiry` | a debt waives `ps-01` and not `ps-02` |
| `debt-beside-refusal` | a changes-requested verdict with an open finding is not permitted; the debt is in no basis; the refusal stands without the finding |
| `under-debt` | integration under a waiver, then a negative audit: the read is fulfilled, the findings stay open, the basis is untouched, fulfilled is not approved |
| `debt-kind` | nothing read, contributor-only verdicts, and an approval followed by an unread patchset each derive their kind; a declared kind wins; a comment followed by an unread patchset owes independent review |
| `repair-review` | an approved first patchset plus an unread repair is a stale approval and an `OwedReview RepairUnread` |
| `unknown` / `elsewhere` / `changed` / `unreadable` / `failed` | omitted, other-tree, shape-moved, unreadable, and failing gate evidence each produce their own reading and refusal |
| `environment` | evidence from another environment, evidence recording none, and a probe that fails here are each their own coverage and refusal; a gate without a probe takes evidence from anywhere |
| `falsified` | any readable passing run for the gate at the counted tree that names a failure discriminates, including another declaration or environment; a later unlabelled pass does not retract it; a failing run or another tree does not discriminate |
| `keyed` | a newer run at another tree, under another declaration, or in another environment neither answers nor hides the pass at the evaluated tree; an earlier revision with the same tree answers; with nothing under the key, the newest record says why |
| `equal-tree` | equal trees with different contributor and obligation scopes decide differently; a waiver rescues the contributor; an unused debt is not named |
| `external` | an external approval authorizes where no independent review is owed and is refused as `no-approval` where one is; beside a local approval the witnessed verdict is named; a change request stands over a local approval and over a waiver; a local refusal stands over an external approval; a rejection stands; an external approval is no independent read |
| `external-scope` | an external approval alone on a declared danger path is refused with self-approval permitted; a local approval beside it authorizes; where no danger path is declared it authorizes alone, unless self-approval is forbidden |
| `debt-beside-external` | beside an external approval that authorizes alone, a debt is left out of the basis and is still owed after the merge |
| `episode` | an expired claim ends liveness, not the retained debt and evidence; the waiver still applies |
| `debt-unused` | a debt recorded beside an approval that stood anyway authorized nothing |
| `stale` / `target-moved` / `policy-moved` | a moved head refuses; a target or policy that moves between decision and execution stands the action down, and a moved target names the new merge as a moved tree and the readiness it refuses |
| `rebuilt` | a finding, a hold, a refusing verdict, a failing run, or a newer pass recorded after the decision stands the execution down; an unchanged history plans and records nothing |
| `authority` | a decision taken with authority permits and its execution stands down once the authority is withheld; a check without authority reports it, alone or beside a refusal, and an execution there answers with the authority whatever was decided |
| `prerequisites` | a permission and the integration it records name each prerequisite's closure; an open prerequisite refuses |
| `undeclared-actor`, `missing-actor`, `append-actor` | readiness reads without an actor; execution requires an established actor and honors both invoking-checkout and destination declaration requirements; a declared subject satisfies the requirement but supplies no invoking actor |
| `every-ground` | a history refused on an open finding and a failing gate reports both grounds, in the model's presentation order; the decision is the first |
| `permission-not-effect` | permission alone records no integration; recording lands the basis |
| `audit` | an open change refuses an audit; an approving audit needs a declared independent identity; a negative audit is open to anyone; a contributor's approving audit is not recorded where self-approval is forbidden, and is recorded elsewhere |
| `provisional` | a provisional approval gates like any other |
| `dirty` | a run on a dirty worktree is not coverage and its result stands beside it; a waiver at its revision counts it, one at another revision does not; a run recording nothing about its worktree is refused; attested evidence carries no worktree |
| `merged-tree` / `needs-rebase` | a merge nobody ran a gate on is refused beside the gate; an evaluated merge permits on the merge's tree; a head that does not merge owes a rebase and nothing else |
| `ff-only` | under the `ff-only` shape a head behind its target owes a rebase, alone where the merge was evaluated and beside the merge's grounds where it was not; a conflicting head owes the rebase alone; a head containing its target permits |
| `closed` | a closed change is judged at its latest patchset's head: a later commit, a deleted branch, and a moved or conflicting target raise no ground, and evidence at a merge does not answer that head's tree |
| `probes` | a discharged probe permits; no base, an equal base and head, a newer failing final run, and final evidence from another brief or revision each leave it undischarged |
| `branch-missing` | a missing branch refuses without a moved head beside it, and refuses execution |
| `conflicting-gates` | declarations two layers disagree on are the only ground, over a finding and a failing gate |
| `question-a` | an older pass at tree A and a newer failing run at tree B, evaluated at A (a latest patchset that reverts to A): the basis names the pass at A (C14) |
| `question-b` | two waivers for different patchsets: each applies to its own patchset, and the latest one's authorizes (C7) |
| `question-c` / `iterating` | iteration suppresses missing, stale, self-rejected, negative and contested approval grounds; red gates still block; clearing iteration restores the approval check |
| `effective-author` | a subject overrides the invoker; an empty contributor set uses the effective author; a nonempty set wins; the represented author cannot independently approve |
| `basis` | consumed declaration values are captured in the decision and integration; declaration motion with applicable evidence stands execution down |
| `demonstration` | the model refuses a contributor reviewer; the deliberate fault permits |

### Comparator checks

`test/Comparator.hs` pins every adjudication rule of the differential
(policy motion, external beside local, and the undeclared reviewer on the
coverage channel; policy motion on the execution channel; and the reading
a history is compared again
under, a declaration or policy move committed on the target) to its exact
answer, and changes each other field of
that answer in turn — whether it integrated, the basis slots, the audit
verdict, the open audit findings, the owed review, the readiness and
blockers of the check beside a dry run — expecting each change to be left
a disagreement. A plan agrees with a dry run that would integrate only where
the check beside it is ready and names no blocker. A newer run that hides
an older pass at the evaluated tree is pinned as a disagreement, since C14
settles that it hides nothing. Iterating checks agree exactly with C11
and refuse any extra approval blocker. An exit 17 agrees only beside a
check naming `integration-mode` and exactly the model's other grounds. 54
checks; a rule that accepted an unrelated field would fail here without a
run against arc.

### Properties

Fourteen properties run, thirteen over generated scenarios and one over the
named histories, deterministically from one
seed: by default seed `20260907` and 300 cases each. Property `n` derives seed
`seed + n * 13`, mutant checks use `1000 + index * 31` and `2000 + index * 31`,
and the coverage sampler uses `seed + index`. The same seed and case count
reproduce every case:

```sh
cabal v2-test spec --test-show-details=direct --test-options="--seed 20260907 --tests 300"
```

| property | statement |
| --- | --- |
| integratable permits | every history the generator marks integratable permits |
| mutation flips | each one-invalid-transition mutation of an integratable history either refuses or stands down at execution |
| basis grounded | every fact in a permitted basis is present in the ledger and observations; an external authorization names an approval of exactly the basis head; the prerequisite closures are the observed ones; the consumed finding and hold vectors were empty |
| unknown never permits | omitted, unreadable, other-tree, shape-moved, other-environment, environment-unrecorded, and probe-failed evidence never permit where no further run could answer instead |
| moved basis stands down | a target or policy moved between decision and execution produces `RefusedBasisMoved`, never a reused basis, unless authority is withheld, which is refused first |
| waiver exact | a named waiver is bound to the basis patchset and is the newest for it |
| refusal stands | a changes-requested or comment-only verdict on the current patchset is never permitted |
| read needs a reader | a fulfilled read implies a declared, non-contributor reader recorded on the shipped revision |
| debt unused | a debt bound to an approved patchset is reported as recorded debt, not as an authorization input |
| negative audit does not approve | a negative audit that fulfils the read leaves the approval flag false unless an independent approving answer exists |
| decision is the first ground | `decide` permits exactly when `refusals` is empty and otherwise refuses on its first element |
| grounds are facts | every ground `refusals` returns names a fact the history and observations hold, checked constructor by constructor, a probe refusal against the probe runs themselves, a rebase against a conflicting head or one behind its target under `ff-only`, and withheld authority against the observed authority; execution-only refusals never appear |
| named grounds are facts | the same, over every named history, which reach the `ff-only` shape and the policies the generators never draw |
| check-time facts refuse | unwaived dirty evidence, a merge nobody evaluated, a head that does not merge with its target, a probe left undischarged, a missing branch, and conflicting declarations never permit |

### Mutants

Eighteen deliberate faults; each must be killed, and each divergence must be of
the predicted class. A decision is compared as `evaluate` answers it, every
standing ground or the basis, not as the first ground `decide` projects.
Distinguishing a different refusal from a permission is deliberate: dropping
one ground of a refusal is a real fault even when another ground answers, and
even when another ground would be listed first.

| fault | channel | predicted divergence | killed (seed 20260907) |
| --- | --- | --- | --- |
| contributor identity ignored | decision | permits, different refusal, different basis | 32 tests, 8 shrinks |
| gate matched by name | decision | permits, different refusal | 1 test, 10 shrinks |
| unknown treated as success | decision | permits, different refusal | 1 test, 9 shrinks |
| authorization reused after its basis moved | execution | permits, different refusal | 9 tests, 7 shrinks |
| fulfilled implies approved | coverage | different value | 13 tests, 2 shrinks |
| latest debt applied to every patchset | decision | permits, different refusal | 1 test, 10 shrinks |
| debt clears a refusing verdict | decision | permits, different refusal | 9 tests, 8 shrinks |
| later audit rewrites the integration basis | historical | different value | 3 tests, 5 shrinks |
| unreadable evidence counts as review | decision | permits, different refusal | 7 tests, 6 shrinks |
| external approval counts as independent review | decision | permits, different refusal, different basis | 9 tests, 10 shrinks |
| environment ignored | decision | permits, different refusal, different basis | 9 tests, 9 shrinks |
| authority ignored | execution | permits, different refusal | 72 tests, 9 shrinks |
| dirty evidence counts | decision | permits, different refusal | 1 test, 12 shrinks |
| merge read as the head | decision | permits, refuses, different refusal, different basis | 4 tests, 11 shrinks |
| rebase ignored | decision | permits, different refusal | 1 test, 10 shrinks |
| a final probe pass suffices | decision | permits, different refusal | 2 tests, 9 shrinks |
| missing branch read as the head | decision | permits, different refusal | 3 tests, 10 shrinks |
| first gate declaration wins | decision | permits, different refusal | 4 tests, 9 shrinks |

A surviving mutant is reported as a failure; the suite exits non-zero. The
reason a mutant may legitimately exhibit more than one class is the fault
itself: a ground dropped from a refusal surfaces as a permission when nothing
else stands in the way, and as a different refusal when something does. The
external-approval fault also surfaces as a different basis: where an external
approval already authorizes, the fault names a witnessed verdict instead. The
environment fault also changes a permitted basis by dropping its probe
from the recorded normalized declaration. The merge-as-head fault also refuses: evidence recorded against the merge does
not answer for the head's tree it reads instead; and where a further run at
the head does answer for that tree, it permits on a basis naming it.

### Demonstrated counterexample

The smallest demonstration is the unit fixture, not a shrunk random case. The
history is one patchset authored by `author`, with `author` also recording an
approving verdict:

- model: `Refused (RefusedSelfApproval (EventId 2) (ActorId "author")
  (fromList [ActorId "author"]))`;
- `contributor-identity-ignored` mutant: `Permitted`, because it drops the
  contributor comparison from the independence rule.

The mutant's property also finds its own smallest random counterexample (32
tests, 8 shrinks): a one-patchset history approved by its own author, under
a policy that requires independence. Both are
reported by the suite; neither is committed as a golden string, because the
fixture pins the behaviour and the shrunk case pins the shrinker.

### Generator coverage

The coverage sampler generates 4000 scenarios and fails if any required class
is never reached. At seed `20260907` the counts are: permitted 121, waived
43, externally authorized 7, external refused 127, self-approval refused
58, gates refused 209, gate failed 23, environment refused 52, verdict
stands 426, head moved 527, target moved 21, policy moved 27, authority
withheld 19, debt unused 36, unknown observation 521, audit fulfilled read
37, audit negative not approved 3, episode expired 1945, equal-tree
contributor variation 2026, dirty refused 389, dirty waived 13, merged tree
unevaluated 503, merge evaluated 9, needs rebase 367, probes refused 1298,
probe discharged 41, branch missing 377, conflicting gates 309, several
verdicts 715, several debts 504, waiver per patchset 10, older evidence
answers 48, evidence inherited 29, iterating 410, repair-unread derived
330. The classes the first ground names count a history once it is refused
on that ground; the check-time classes, iterating, and the classes of the
widened history count every ground, so a history refused first on another
is still counted. A class with a count of zero is reported by name, so the
suite cannot pass on trivial histories. The check-time facts refuse often,
which is why permitted histories are rarer than the decision fields alone
would make them; the audit and permission classes draw from the
integratable generator in the properties and mutants that need them.

A history holds several verdicts, debts, and gate runs, can return its
latest patchset to an earlier tree, and can declare itself iterating. Each
is drawn at a low weight, so most histories stay as small as before, and
the rare shape the contract names — an older pass at the tree the latest
patchset returns to, with a newer run at the tree between — is drawn on
purpose rather than left to independent draws that would reach it too
rarely to count: `older evidence answers` and `evidence inherited` are the
classes that reach it.

## Differential

`arc-model-differential` replays histories through the arc binary and
compares `arc check --json` with the model's grounds. The comparison is over
sets, because arc reports every blocker and `refusals` returns every ground.
`generated-i` rows draw the fields the decision rests on; `check-time-i`
rows draw the same fields from the same seed and then the check-time facts,
so a check-time row differs from its generated twin only in those facts.
The candidate channel replays candidate plans instead, and is described with
the candidate model, under
[Comparing arc's candidate commands](#comparing-arcs-candidate-commands).

### The mapping

Arc's vocabulary is coarser than the model's. The model claims its grounds
appear in arc's answer as follows; the claim is what the run tests.

| model ground | arc blockers |
| --- | --- |
| `closed`, `iterating`, `blocked-by`, `hold-active` | the same, by name |
| `authority-withheld` | `integration-mode` |
| `conflicting-declarations` | none: arc refuses to check at all (`error: conflicting gate declarations`), and the differential records that refusal as `check-refused:conflicting-gate-declarations` |
| `branch-missing` | `branch-missing`, `no-valid-approval`, and `gates-not-green`: with no head, approval validity and gate lookup have nothing to bind to |
| `head-moved` | `no-valid-approval` and `gates-not-green`: arc binds approval validity and gate lookup to the head |
| `needs-rebase`, `merged-tree-unevaluated` | the same, by name; `needs-rebase` is also the `ff-only` shape's refusal of a head behind its target |
| `blocking-findings` | `blocking-findings` |
| `verdict-stands`, `external-verdict-stands`, `stale-approval`, `self-approval`, `no-approval`, `contested-verdict` | `no-valid-approval` |
| `gates` | `gates-not-green`, including evidence on a dirty worktree |
| `acceptance-probes` | `acceptance-probes-not-green` |

While iterating, C11 suppresses `no-valid-approval` in this mapping too,
including where a moved head or absent patchset would otherwise imply it.
The head, gate, and every other ground remain.

### The encoding

Each change is opened with `arc begin --worktree=<path>`, so it has a
worktree of its own and the main checkout stays on the target. Each
scenario field is a command: a patchset is a commit and `arc snapshot`
(with `--contributors` for the extra contributor); a verdict is `arc review`
by `reviewer`, by `author`, or by nobody so that arc assumes the harness
identity; a finding is a blocking finding on a comment-only review by
`other` that the scenario's verdict then supersedes; each debt is `arc debt`
on the patchset it names, in the order the scenario lists them; an external decision is `arc external verdict` at the
current head; gate evidence is `arc verify` under an environment that makes
the declared gate fail or its probe print a chosen identity, or print
nothing so the evidence records none; a changed declaration is a commit on
`master` editing the gate's command in `.arc/gates.toml`, which moves the
target too (C12); a further run is a clean `arc verify` at
the head of the patchset it names, after that patchset's own run; a latest
patchset that returns to an earlier tree is `git revert` of the commit
before it; an iterating change is `arc iterating`; a moved head is a commit
after the last snapshot. The model records gate runs in the order the plan
makes them, patchset by patchset, so the newest run is the same run on both
sides. The decision is asked with the probe printing the local identity,
or nothing when the scenario fails it. Policy is written to
`.arc/policy.toml`, with the policy's integration shape as the project's
`[defaults.integration] shape`, and the change edits the declared dangerous
path exactly when the policy's danger scope puts it inside the gate; outside the gate,
the declared path is one the change never edits, and a repository that
declares no danger path writes no `[danger]` table.

The check-time facts are commands too. Dirty evidence is `arc verify` with
an uncommitted edit in the worktree, removed after the run; a dirty-tree
waiver is `arc verify --command true --waive-dirty`, declared right after
the dirty run to name its revision, or before the first commit to name the
change's base (the ad hoc run it records is no gate evidence, and the model
records nothing for it). A target that moved is a commit on `master` before
the first patchset; the gate then runs at the head, or with `arc verify
--against master` when the scenario evaluates the merge. A conflicting
target is a commit on `master` adding the file the change adds, made just
before the decision. A probe is `arc brief --probes-json` declaring one probe
whose command fails on demand, based at the worktree's head before the first
commit, with its baseline run there and its final run at the last patchset;
a probe that cannot be discharged is based at the last commit, with both
runs at that one revision. A missing branch is the worktree removed and the
branch deleted, and the decision is then asked from the main checkout. A
conflicting declaration is the same gate declared with another command in
the operator's layer, `<git-common-dir>/arc/operator-policy.toml`.

Four fields have no command, and a scenario using one is skipped with the
reason rather than approximated: unreadable evidence, evidence at another
tree when there is no earlier patchset to record it at, a finding on a
history with no verdict, since arc records findings only with one, and dirt
on a run against the merge, since `verify --against` runs in a clean
checkout of its own and records none.

Four scenario fields do not reach the decision: a target or policy moved
before execution, withheld authority, and a post-integration audit. The
decision channel does not replay them; the execution channel replays the
first three, and the coverage channel all four.

A rejection of the head is recorded by arc's command together with the
closure it causes; the scenario builder records both events, as arc does.

The generators draw only the policies named in `scenarios/Scenario.hs`,
all of them `no-ff`, so the seeded rows replay the shape arc integrated with
before it resolved one and stay comparable across pins. The `ff-only`
shape, arc's built-in, is reached by four named histories: a head that
contains its target, one behind it, one behind it with the merge
evaluated, and one that conflicts with it.

### The sandbox

Every replay runs in a sandbox of `Differential.Sandbox`, the differential's
and a replay by hand through `arc-model-sandbox` alike. Its environment is
built from nothing: `PATH`, `LANG`, `LC_ALL`, `LC_CTYPE`, and `TZ` are the
only ambient variables admitted; `HOME`, the XDG directories, `TMPDIR`,
`GIT_CONFIG_GLOBAL`, and `ARC_SANDBOX` point inside the sandbox's root; Git
reads no system configuration and opens no editor. Before anything runs,
a self-check refuses a location outside the root, an unset one, and any
variable nobody admitted, naming each; only once that passes does a probe
write a nonce with `git config --global` and require the file it lands in
to lie inside the root. Each command's final environment is checked again
before it starts. A refusal stops the run with exit 70, so no replay reads
or writes the operator's configuration.

Historical citations pair the original revision with its rewritten id; a
rewritten id names the same tree in a signed commit.

### Results at arc `26f6bdc` (rewritten as `a5f9e03`)

Seed `20260907`, `--cases 200 --check-time-cases 200`: 442 cases, 398
agreed, 44 skipped, 0 adjudicated, 0 disagreed, 0 failed to replay.

| rows | cases | agreed | skipped |
| --- | --- | --- | --- |
| the 29 decision histories named first | 29 | 29 | 0 |
| `generated-0` .. `generated-199` | 200 | 181 | 19: 10 unreadable evidence, 4 other-tree on one patchset, 5 finding without verdict |
| the 13 check-time histories named after them | 13 | 13 | 0 |
| `check-time-0` .. `check-time-199` | 200 | 175 | 25: the same 19, and 6 dirt on a run against the merge |

The generated rows hold every check-time fact at its default, so their
histories are the decision generator's alone. Of the 200 check-time rows, 165 carry at least one check-time fact: 55 dirty
evidence runs (21 unwaived, 14 waived at their revision, 20 waived at the
base), 69 moved targets (22 unevaluated, 27 evaluated, 20 conflicting), 115
briefs (49 discharged, 16 baseline passed, 12 final missing, 13 final
failed, 25 undischargeable), 22 missing branches, and 19 conflicting
declarations. No disagreement class is on record;
`Differential.Compare.adjudicate` is where one is named, with the scenario
shape and blocker sets it applies to, when a run produces one.

### The comparison can object

`--mutant NAME` expects a permission wherever the named fault permits and
the model's grounds elsewhere, so a run objects exactly where the fault
would let arc's refusal through. At seed `20260907` with 40 generated cases:

| fault | rows that object | what arc refused |
| --- | --- | --- |
| contributor identity ignored | `contributor-reviewer`, one generated | `no-valid-approval` |
| environment ignored | `gate-other-environment`, `gate-environment-unrecorded`, `gate-probe-failed`, two generated | `gates-not-green` |
| external approval counts as independent review | `external-approved-danger` | `no-valid-approval` |
| unknown treated as success | every gate history but `gate-covered`, plus generated | `gates-not-green` |

For the check-time faults, at seed `20260907` with `--cases 0
--check-time-cases 40`:

| fault | rows that object | what arc refused |
| --- | --- | --- |
| dirty evidence counts | `gate-dirty`, `gate-dirty-waived-elsewhere` | `gates-not-green` |
| merge read as the head | `target-behind` | `merged-tree-unevaluated`, `gates-not-green` |
| rebase ignored | `target-conflicting` | `needs-rebase` |
| a final probe pass suffices | `probe-baseline-passed`, `probe-undischargeable` | `acceptance-probes-not-green` |
| missing branch read as the head | `branch-missing` | `branch-missing`, `no-valid-approval`, `gates-not-green` |
| first gate declaration wins | `conflicting-gates` | the check itself |

No generated row objects under these faults at 40 cases: a fault permits
only where every other fact would, and a generated history carrying one
check-time fact rarely clears the rest.

Each run exits non-zero. The first row of the first table is the
demonstrated counterexample against the arc binary: one patchset by `author`
approved by `author` under a policy that requires independence, which the
fault permits and arc refuses.

### The execution channel

`--channel execution` compares `execute` with `arc integrate --dry-run`.
arc keeps no decision to re-check at integration: it evaluates readiness
again, refusing a store that does not hold integration authority first, with
exit 17, and a dry run reports what that evaluation answers without
writing. So the model's execution maps onto a dry run as follows:

| `execute` | a dry run |
| --- | --- |
| a plan | exit 0, would integrate, with `arc check` in the same world ready and naming no blocker |
| `authority-withheld` | exit 17, with `arc check` in the same world reporting `integration-mode` beside the blockers the model's other grounds name |
| any other refusal: the decision's own, `basis-moved`, `branch-missing`, `conflicting-declarations` | a non-zero exit other than 17, with `arc check` in the same world reporting the blockers the model's grounds name under the execution-time observations |

A basis that moved is where the two answer differently in kind. The model
computes readiness again and names what moved against the rebuilt basis,
with the grounds where readiness now refuses; arc names the blockers its
fresh evaluation finds. The mapping claims the two
refuse together and that arc's blockers are the model's own grounds under
the moved observations: a target that moved leaves the head behind a merge
nobody evaluated, so `merged-tree-unevaluated` and `gates-not-green`.

The moves are commands made after `arc check` answers: a target moved is a
commit on `master`; a policy moved is a commit on `master` rewriting
`.arc/policy.toml` to the other policy, with the file the change edits
declared dangerous exactly when the new policy's scope puts it inside the
gate;
withheld authority is the store paired with a second repository's store
through `arc replica init`, `pair`, and `authority offer`, which relinquishes
it. The dry run and the second check run where the decision was asked.

What a dry run cannot answer: a moved head or patchset at execution (no
scenario field moves them), and the facts the model names beside a refusal;
the comparison is over exit codes and blockers. What it answers that the
model does not state: the target checkout's own dirt, and contribution mode.

Two disagreement classes are on record. The first names a model defect;
the second is `encoding`. A third, authority at execution, classified a
refused decision in a store without authority as `unsettled` until C20
settled that the authority answers, and the model followed (see
"Adjudicated"):

- **Policy motion.** A policy moved between the decision and the
  integration, where the model's own grounds under the new policy are none:
  arc decides again under that policy and would integrate; the model acts
  only on the decision made before the policy moved, and stands down. C20
  settles the re-decision, so the class names a model defect. The rule
  applies only where the check beside the dry run is ready and names no
  blocker.
- **A move committed on the target.** arc reads declarations and policy
  from the target's commits, so the plan commits a declaration or policy
  move there, and the target moves with it; the scenario states the
  declaration or policy move alone. A row is classified this way only where
  arc's answer is the model's own for the scenario with the target moved as
  well, agreed or adjudicated as that scenario would be. The reread is
  compared literally, so the reading never applies to its own output.

`--mutant authority-ignored` objects on `execute-authority-withheld`, and
`--mutant authorization-reused-after-basis-moved` on
`execute-target-moved`, `execute-policy-tightened`,
`execute-authority-withheld`, and `execute-target-and-authority`; each run
exits non-zero.

At arc `26f6bdc` (rewritten as `a5f9e03`), seed `20260907`, `--channel execution --cases 200
--check-time-cases 200`: 448 cases, 339 agreed, 62 adjudicated, 47 skipped, 0 disagreed, 0
failed to replay.

| rows | cases | agreed | adjudicated | skipped |
| --- | --- | --- | --- | --- |
| the 42 histories named for the decision | 42 | 42 | 0 | 0 |
| the 6 histories named for execution | 6 | 4 | 2: 1 authority, 1 policy | 0 |
| `generated-0` .. `generated-199` | 200 | 150 | 31: 27 authority, 4 policy | 19, as on the decision channel |
| `check-time-0` .. `check-time-199` | 200 | 143 | 29: 28 authority, 1 policy | 28: the decision channel's 25, and 3 policy moved without a worktree |

### The coverage channel

`--channel coverage` replays the history and the execution moves, runs
`arc integrate` for real, records the scenario's audit with `arc audit` (by
`other`, or by `author` when the audit is not independent, with one blocking
finding when it asks for changes), and reads back what arc recorded. The
model's side is `historicalAuthorization` and `coverageAfterIntegration` of
the history the scenario builds, integration and audit included.

| model | arc |
| --- | --- |
| an integration recorded | `closure.outcome` is `integrated` in `arc show --json` |
| `AuthorizedByVerdict` | the closure's authorization names `verdict_event_id` |
| `AuthorizedByWaiver` | it names `audit_debt_event_id` |
| `AuthorizedByVerdictUnderWaiver` | it names both |
| `AuthorizedByExternalVerdict` | it names `external_verdict` |
| the coverage's audit verdict | the newest of `audit_verdicts` |
| the coverage's open findings | the audit findings of `arc findings --audit --format json` with no disposition |
| a debt authorized the merge and no read fulfilled it | `arc query --debt --json` lists the change |

The model's `approved` flag has no field in arc and is not compared. arc
keeps the two facts it is read from: the authorization's verdict, which no
later audit rewrites, and the audit verdicts beside it. So "Approval beside
a later negative audit" is measured as that pair: after an independent
negative audit, arc's closure still names the verdict and its newest audit
verdict is `changes-requested`, which is what the model's basis and audit
verdict say; whether the pair should read as approved stays unsettled.

"External beside local" is measured as a disagreement. Where a witnessed
approval and an external approval of the head both stand and the policy
lets an external approval count alone, arc's basis names both, and the
model's `AuthorizedByVerdict` names the verdict alone. Inside the danger
gate, or where independent review is owed, the external approval cannot
count alone and arc names the verdict alone, as the model does. The class
is adjudicated `unsettled`.

Policy motion is adjudicated only where arc's record is, field for field,
the one the model makes when it decides afresh under the moved policy:
`Built.redecidedState` is the history the model records from
`decide` under the execution-time observations, integration and admitted
audit included, and the rule compares arc's answer with that history's
authorization, audit verdict, open audit findings, and owed review. The
expectation is the model's alone; nothing in it is read from arc's answer.
Any other difference on such a history stays a disagreement. C20 settles
the re-decision, so the class is adjudicated a model defect.

One class is `encoding`. Where policy requires a declared actor, arc
refuses to record a verdict nobody declared, and the model's ledger holds
it: `require_declared_actor` is modelled for the invoker only. Both
decisions agree, since the refused verdict could not have authorized
anything; the recorded basis differs by that verdict where a waiver
authorized the merge beside it (`cover-undeclared-reviewer-waived`).

One disagreement class on this channel is a model defect, and the model
states the rule that answers it: arc refuses a contributor's approving
audit wherever policy forbids self-approval, and records it, discharging
nothing, elsewhere. `admitAudit` is that rule, and the scenario builder
records only the audits it admits. A builder that recorded every audit
would disagree with arc on `cover-waived-author-audit`: an `approved`
audit verdict where arc has none.

`--mutant fulfilled-implies-approved` cannot object, since it faults only
the `approved` flag arc does not record.

At arc `26f6bdc` (rewritten as `a5f9e03`), seed `20260907`, `--channel coverage --cases 200
--check-time-cases 200`: 453 cases, 396 agreed, 10 adjudicated, 47 skipped, 0 disagreed, 0
failed to replay.

| rows | cases | agreed | adjudicated | skipped |
| --- | --- | --- | --- | --- |
| the 42 histories named for the decision | 42 | 42 | 0 | 0 |
| the 11 histories named for coverage | 11 | 9 | 2: 1 external beside local, 1 undeclared reviewer | 0 |
| `generated-0` .. `generated-199` | 200 | 175 | 6: 1 external beside local, 4 policy motion, 1 undeclared reviewer | 19, as on the decision channel |
| `check-time-0` .. `check-time-199` | 200 | 170 | 2: 1 external beside local, 1 policy motion | 28, as on the execution channel |

`--mutant later-audit-rewrites-integration-basis` objects on
`cover-waived-negative-audit`, where the fault names the audit as a
verdict and arc's basis names the debt, and exits non-zero; `--mutant
fulfilled-implies-approved` agrees everywhere and exits zero.

### Results against an installed arc

The adjudications in this section describe the contract used for that run.

The same seed and case counts, replayed against the arc installed when the
run was made, `arc 2026.9.9`, whose binary postdates arc `1170fb4` (rewritten as `c9f3ca1`). The
model still characterizes `comparisonRevision`. The histories include the
widened generator's and the five named after the contract's questions.

| channel | earlier run, at the comparison revision | this run, installed arc |
| --- | --- | --- |
| decision | 442 cases: 398 agreed, 0 adjudicated, 44 skipped, 0 disagreed | 447 cases: 368 agreed, 39 adjudicated, 40 skipped, 0 disagreed |
| execution | 448 cases: 339 agreed, 62 adjudicated, 47 skipped, 0 disagreed | 453 cases: 315 agreed, 93 adjudicated, 45 skipped, 0 disagreed |
| coverage | 453 cases: 396 agreed, 10 adjudicated, 47 skipped, 0 disagreed | 458 cases: 398 agreed, 15 adjudicated, 45 skipped, 0 disagreed |

No replay failed. Before these classes were named, a first pass left 16,
37, and 3 rows unclassified on the three channels. Each adjudicated row
falls in one class:

| class | kind | decision | execution | coverage |
| --- | --- | --- | --- | --- |
| a declaration or policy moved by an uncommitted edit, which the installed arc does not read | arc moved since the pin | 24 | 37 | 6 |
| an iterating change without approval | unsettled (C11) | 11 | 11 | 0 |
| a newer run from another environment hides the pass at the evaluated tree | Rust defect (C14) | 1 | 1 | 1 |
| a newer run recording no environment hides the pass at the evaluated tree | unsettled (C14) | 3 | 3 | 3 |
| authority at execution | unsettled (C20) | – | 41 | – |
| external beside local | unsettled (C9) | – | – | 4 |
| undeclared reviewer | encoding | – | – | 1 |

- **Arc moved since the pin.** The installed arc reads `.arc/gates.toml`
  and `.arc/policy.toml` from the target branch's commits, which is reading
  (ii) of C12 and reading (i) of C20's policy motion. The plan moves a
  declaration and a policy by editing the worktree's files without
  committing them, so for this arc nothing moved. A row is classified this
  way only where arc's answer is the model's own for the scenario with
  those moves undone, agreed or adjudicated as that scenario would be. This
  is not a defect of either side. It does mean that, against this arc, the
  declaration-changed and policy-motion histories measure nothing about
  C12 or C20 until the plan commits the move on the target. The policy
  motion class (C20) therefore no longer appears: every history it
  classified at the comparison revision is explained by the unmoved
  reading.
- **Iterating without approval (C11).** arc's check reports `iterating` and
  leaves out `no-valid-approval`, which is reading (ii). The model reads
  (i). On the execution channel the dry run refuses with exit 13 on the
  same blockers. With withheld authority it exits 17 beside them, which
  the authority class then covers.
- **An older pass hidden by a newer run from another environment (C14).**
  This is `gate-older-pass-newer-other-environment` and the rows that
  generate its shape. The latest patchset returns to tree A. A pass at A
  from this environment is followed by a run at A from another
  environment, and arc refuses the gate. C14 is settled: a record from
  another environment never hides one that answers. With the newer run
  left out arc is ready, and with the older pass left out arc refuses as
  the model does, so the newer record alone is the difference. Filed in
  arc's journal as the feature request
  `gate-evidence-hidden-by-other-environment`, with the replay steps.
- **An older pass hidden by a newer run recording no environment (C14).**
  This is the same shape with a probe that printed nothing. C14 does not
  say whether an unknown environment is another key or an unknown reading
  under the key in force. The contract records both readings; the model
  reads the first and arc behaves as the second.
- The authority, external-beside-local, and undeclared-reviewer classes
  are the ones on record at the comparison revision.

### Results at arc `b320731` (rewritten as `5858200`)

The same seed and case counts, against arc `b320731` (rewritten as `5858200`), the comparison
revision of that run, built from source, with the plan committing its declaration and
policy moves on the target. Every channel ran under the compiled-in heap
cap.

| channel | arc `26f6bdc` (rewritten as `a5f9e03`) | installed arc, `1170fb4` (rewritten as `c9f3ca1`) and later | arc `b320731` (rewritten as `5858200`) |
| --- | --- | --- | --- |
| decision | 442 cases: 398 agreed, 0 adjudicated, 44 skipped, 0 disagreed | 447 cases: 368 agreed, 39 adjudicated, 40 skipped, 0 disagreed | 447 cases: 362 agreed, 45 adjudicated, 40 skipped, 0 disagreed |
| execution | 448 cases: 339 agreed, 62 adjudicated, 47 skipped, 0 disagreed | 453 cases: 315 agreed, 93 adjudicated, 45 skipped, 0 disagreed | 453 cases: 288 agreed, 125 adjudicated, 40 skipped, 0 disagreed |
| coverage | 453 cases: 396 agreed, 10 adjudicated, 47 skipped, 0 disagreed | 458 cases: 398 agreed, 15 adjudicated, 45 skipped, 0 disagreed | 458 cases: 413 agreed, 5 adjudicated, 40 skipped, 0 disagreed |

No replay failed. The 40 skips are the decision channel's on every channel:
20 unreadable evidence, 8 other-tree on one patchset, 10 finding without
verdict, 2 dirt on a run against the merge. A policy moved on a history
whose branch is gone now replays, since the move no longer dirties the
target's checkout.

| class | kind | decision | execution | coverage |
| --- | --- | --- | --- | --- |
| a move committed on the target | encoding (C12, C3) | 34 | 73 | 0 |
| an iterating change without approval | unsettled (C11) | 11 | 11 | 0 |
| authority at execution | unsettled (C20) | – | 41 | – |
| external beside local | unsettled (C9) | – | – | 4 |
| undeclared reviewer | encoding | – | – | 1 |

| rows | decision | execution | coverage |
| --- | --- | --- | --- |
| named | 47: 45 agreed, 1 target, 1 iterating | 53: 48 agreed, 3 target, 1 authority, 1 iterating | 58: 56 agreed, 1 external, 1 undeclared reviewer |
| `generated-0` .. `generated-199` | 158 agreed, 18 target, 5 iterating, 19 skipped | 117 agreed, 39 target, 20 authority, 5 iterating, 19 skipped | 179 agreed, 2 external, 19 skipped |
| `check-time-0` .. `check-time-199` | 159 agreed, 15 target, 5 iterating, 21 skipped | 123 agreed, 31 target, 20 authority, 5 iterating, 21 skipped | 178 agreed, 1 external, 21 skipped |

- **The C14 rows agree.** `gate-older-pass-newer-other-environment` and
  the generated rows of its shape, filed as a Rust defect against the
  installed arc, agree: a newer run from another environment no longer
  hides the pass at the evaluated tree. So do the three rows where the
  newer run recorded no environment, which the contract now settles on the
  model's reading. Nothing classifies either shape any more, so its return
  would be a disagreement.
- **A move committed on the target.** Every declaration-changed history
  now answers `merged-tree-unevaluated` beside `gates-not-green`, and every
  policy-motion history refuses at execution with exit 14 on the merge
  nobody evaluated. With the declaration in the target's tree, a
  declaration moved after the evidence cannot leave the evaluated tree
  where it was, so `declaration_changed` at the evaluated tree is reachable
  only through the operator's layer, which moves no tree. The plan does not
  move it there, so C12's `declaration_changed` and C20's policy motion
  are not measured by this run; the policy-motion classes on the execution
  and coverage channels match no row. On coverage the moved histories
  agree outright: the model stands down on the moved policy and arc does
  not integrate the merge nobody evaluated, so neither records anything.
- **No Rust defect** is on record at this revision, and nothing was filed.
- The iterating, authority, external-beside-local, and undeclared-reviewer
  classes are the ones on record before.

### Results at arc `e10d981` (rewritten as `9464071`)

Installed `arc 2026.9.29`, master
`e10d981b01c1613fec0b5f0925492ed83df501f6` (rewritten as `94640716c12a30791fe8af3278732d3d01833bfa`), seed `20260907`,
`--cases 200 --check-time-cases 200` on each of decision, execution, and
coverage. Every channel used one captured installed binary, SHA-256
`a23ef76b230a8e8a2501813dec724e985909ed97dd6f743b3c48d80848992a02`,
selected with `--arc`, and the compiled-in heap cap. Replay roots were
under an ignored `target/` directory and sealed by `Differential.Sandbox`.

| channel | arc `b320731` (rewritten as `5858200`) | installed arc `e10d981` (rewritten as `9464071`) |
| --- | --- | --- |
| decision | 447 cases: 362 agreed, 45 adjudicated, 40 skipped, 0 disagreed | 449 cases: 389 agreed, 20 adjudicated, 40 skipped, 0 disagreed |
| execution | 453 cases: 288 agreed, 125 adjudicated, 40 skipped, 0 disagreed | 455 cases: 300 agreed, 115 adjudicated, 40 skipped, 0 disagreed |
| coverage | 458 cases: 413 agreed, 5 adjudicated, 40 skipped, 0 disagreed | 460 cases: 415 agreed, 5 adjudicated, 40 skipped, 0 disagreed |

No replay failed. The named histories `iterating-gate-failed` and
`iterating-refusing-verdict` agree on every channel. C11 has zero
adjudications: its settled approval suppression is in the model and vocabulary mapping, with no alternate-reading classifier.
A synthetic extra approval blocker remains a comparator disagreement.

Every remaining mismatch has one of the contract's three diagnoses. The
comparator retains `Encoding` as its technical label for the two replay
representation defects; that label does not grant semantic agreement.
No Rust defect was observed, so no Rust journal todo was filed.

| mismatch | diagnosis | decision | execution | coverage |
| --- | --- | --- | --- | --- |
| declaration/policy committed on the target moves that target too, while the original scenario omits the move | model defect in replay representation (comparator: encoding; C12, C3) | 20 | 70 | 0 |
| a refused decision beside withheld integration authority | unsettled contract (C20: authority before readiness versus returning the existing refusal) | 0 | 45 | 0 |
| external approval beside a witnessed approval | unsettled contract (C9: whether both authorizations are consumed) | 0 | 0 | 4 |
| undeclared reviewer under required declared identity: replay cannot record the verdict held by the model's unconstrained ledger | model defect in replay representation (comparator: encoding; C18) | 0 | 0 | 1 |

The encoding diagnoses retain their exact reread/recording boundaries;
neither changes authorization rules to match arc. Authority precedence and
external-approval consumption retain their stated readings. All are
separate from the five guide clauses.

| rows | decision | execution | coverage |
| --- | --- | --- | --- |
| named | 49: 48 agreed, 1 target | 55: 51 agreed, 3 target, 1 authority | 60: 58 agreed, 1 external, 1 undeclared reviewer |
| generated | 200: 170 agreed, 11 target, 19 skipped | 200: 121 agreed, 38 target, 22 authority, 19 skipped | 200: 179 agreed, 2 external, 19 skipped |
| check-time | 200: 171 agreed, 8 target, 21 skipped | 200: 128 agreed, 29 target, 22 authority, 21 skipped | 200: 178 agreed, 1 external, 21 skipped |

The 40 skips on each channel are 20 unreadable evidence, 8 other-tree on
one patchset, 10 findings without a verdict, and 2 dirty runs against a
merge that the replay evaluates in its own clean checkout. They are not
agreements. The coverage channel inspects authorization and audit slots,
not the full basis encoding or advisory falsification. C13's advisory
scope and C19's captured declaration values have independent fixtures.

### Results at arc `01c618a` (rewritten as `0e178db`)

Installed `arc 2026.9.29`, master
`01c618a92f08739edd4d4c5cb2573e637105571b` (rewritten as `0e178db63f76e676774fc9356fd5761cba136ef7`), seed `20260907`, `--cases 200
--check-time-cases 200` on each of decision, execution, and coverage, and
`--cases 240` on the candidate channel. Every channel used one captured
copy of the installed binary, SHA-256
`a998a28104966ee53d47c254a7df4378c0c2ad0d10f10a79fadb622fb1b26555`,
selected with `--arc`, and the compiled-in heap cap. Replay roots were
under an ignored `target/` directory and sealed by `Differential.Sandbox`.

| channel | installed arc `e10d981` (rewritten as `9464071`) | installed arc `01c618a` (rewritten as `0e178db`) |
| --- | --- | --- |
| decision | 449 cases: 389 agreed, 20 adjudicated, 40 skipped, 0 disagreed | 454 cases: 394 agreed, 20 adjudicated, 40 skipped, 0 disagreed |
| execution | 455 cases: 300 agreed, 115 adjudicated, 40 skipped, 0 disagreed | 460 cases: 305 agreed, 115 adjudicated, 40 skipped, 0 disagreed |
| coverage | 460 cases: 415 agreed, 5 adjudicated, 40 skipped, 0 disagreed | 467 cases: 422 agreed, 5 adjudicated, 40 skipped, 0 disagreed |
| candidate | 253 cases at `37b0e72` (rewritten as `75d5610`): 165 agreed, 3 adjudicated, 85 skipped, 0 disagreed | 253 cases: 165 agreed, 3 adjudicated, 85 skipped, 0 disagreed |

No replay failed. Every generated and check-time row answers as it did at
`e10d981` (rewritten as `9464071`); the new rows are the named histories that reach the two
authorization rules arc `01c618a` (rewritten as `0e178db`) changed, and each of them agrees.

| rows | decision | execution | coverage |
| --- | --- | --- | --- |
| named | 54: 53 agreed, 1 target | 60: 56 agreed, 3 target, 1 authority | 67: 65 agreed, 1 external, 1 undeclared reviewer |
| generated | 200: 170 agreed, 11 target, 19 skipped | 200: 121 agreed, 38 target, 22 authority, 19 skipped | 200: 179 agreed, 2 external, 19 skipped |
| check-time | 200: 171 agreed, 8 target, 21 skipped | 200: 128 agreed, 29 target, 22 authority, 21 skipped | 200: 178 agreed, 1 external, 21 skipped |

| mismatch | diagnosis | decision | execution | coverage |
| --- | --- | --- | --- | --- |
| declaration/policy committed on the target moves that target too, while the original scenario omits the move | model defect in replay representation (comparator: encoding; C12, C3) | 20 | 70 | 0 |
| a refused decision beside withheld integration authority | unsettled contract (C20: authority before readiness versus returning the existing refusal) | 0 | 45 | 0 |
| external approval beside a witnessed approval | unsettled contract (C9: whether both authorizations are consumed) | 0 | 0 | 4 |
| undeclared reviewer under required declared identity: replay cannot record the verdict held by the model's unconstrained ledger | model defect in replay representation (comparator: encoding; C18) | 0 | 0 | 1 |

The candidate channel's three adjudications are its two classified
readings, both unsettled: a gate that declares no environment probe
(`candidate-environment-unprobed`) and what a root reaches
(`candidate-sibling-evidence-reused`, `candidate-generated-12`). Its 85
skips are 29 unobserved targets, 18 evaluations at another tree, 16
`only-supplied`, 14 `only-inferred`, and 8 unknown outcomes. No Rust defect
was observed on any channel, so nothing was filed in arc's journal.

The policy-motion class is adjudicated a model defect since C20 settles
the re-decision, and no row of this run falls in it: every policy the plan
moves is committed on the target, which moves the target too.

#### The authorization rules arc `01c618a` (rewritten as `0e178db`) changed

The operator ruled that an external approval never counts alone inside
the danger gate, and that a debt beside an approval that stands without it
is left out of the basis and still owed (C9, C6). The named histories that
reach each case, replayed before and after the model followed the
contract, against the binary at each revision (arc `e10d981` (rewritten as `9464071`) built from
source for the comparison):

| history | channel | model before, arc `e10d981` (rewritten as `9464071`) | model before, arc `01c618a` (rewritten as `0e178db`) | model after, arc `e10d981` (rewritten as `9464071`) | model after, arc `01c618a` (rewritten as `0e178db`) |
| --- | --- | --- | --- | --- | --- |
| `external-approved-danger-self-permitted`: an external approval alone on a declared danger path, self-approval permitted | decision, coverage | agreed (ready; basis `external`) | disagreed: arc refuses `no-valid-approval` | disagreed: arc is ready | agreed (refused) |
| `external-beside-local-danger-self-permitted`: the same beside an independent local approval | decision, coverage | agreed (decision); external beside local (coverage) | agreed (basis `verdict`) | agreed (decision); external beside local (coverage) | agreed (basis `verdict`) |
| `external-approved-danger-undeclared`, `cover-external-danger-undeclared`: alone where no danger path is declared, self-approval permitted | decision, coverage | agreed (ready; basis `external`) | agreed | agreed | agreed |
| `external-approved-danger-undeclared-self-forbidden`: the same with self-approval forbidden | decision, coverage | agreed (refused) | agreed | agreed | agreed |
| `external-approved-beside-debt`, `cover-debt-beside-external`: a debt beside a standing external approval, outside the gate | coverage | disagreed: arc's basis names `debt external`, the model's `debt` | disagreed: arc's basis names `external` | disagreed: arc's basis names `debt external` | agreed (basis `external`; review owed) |

The two histories whose answer arc `01c618a` (rewritten as `0e178db`) changed disagree with the
model of the earlier rule and agree with the model of the contract. Arc
`e10d981` (rewritten as `9464071`) already disagreed with the model on the debt beside an external
approval, recording both, which no history reached before. On every
revision arc still lists that debt under `arc query --debt`.

### Results at arc `3c0c537` (rewritten as `6de12b7`)

Installed `arc 2026.9.29`, master
`3c0c53769114de1fac2a7179fdd0dcbf906d5142` (rewritten as `6de12b7c75e9fc199eced539ce00c8e54fef41d6`), built clean, seed `20260907`,
`--cases 200 --check-time-cases 200` on each of decision, execution, and
coverage, and `--cases 240` on the candidate channel. Every channel used
one captured copy of the installed binary, SHA-256
`4be7d0faa790f72a1f38bc9d0932c7dc9600c5f4bf0b81cab6ac953c411b5f3f`,
selected with `--arc`, and the compiled-in heap cap. Replay roots were
under an ignored `target/` directory and sealed by `Differential.Sandbox`.

| channel | installed arc `01c618a` (rewritten as `0e178db`) | installed arc `3c0c537` (rewritten as `6de12b7`) |
| --- | --- | --- |
| decision | 454 cases: 394 agreed, 20 adjudicated, 40 skipped, 0 disagreed | 458 cases: 400 agreed, 18 adjudicated, 40 skipped, 0 disagreed |
| execution | 460 cases: 305 agreed, 115 adjudicated, 40 skipped, 0 disagreed | 464 cases: 367 agreed, 57 adjudicated, 40 skipped, 0 disagreed |
| coverage | 467 cases: 422 agreed, 5 adjudicated, 40 skipped, 0 disagreed | 471 cases: 426 agreed, 5 adjudicated, 40 skipped, 0 disagreed |
| candidate | 253 cases: 165 agreed, 3 adjudicated, 85 skipped, 0 disagreed | 253 cases: 165 agreed, 3 adjudicated, 85 skipped, 0 disagreed |

No replay failed. The four new rows are the named `ff-only` histories, and
each agrees on every channel.

| rows | decision | execution | coverage |
| --- | --- | --- | --- |
| named | 58: 57 agreed, 1 target | 64: 61 agreed, 3 target | 71: 69 agreed, 1 external, 1 undeclared reviewer |
| generated | 200: 171 agreed, 10 target, 19 skipped | 200: 149 agreed, 32 target, 19 skipped | 200: 179 agreed, 2 external, 19 skipped |
| check-time | 200: 172 agreed, 7 target, 21 skipped | 200: 157 agreed, 22 target, 21 skipped | 200: 178 agreed, 1 external, 21 skipped |

| mismatch | diagnosis | decision | execution | coverage |
| --- | --- | --- | --- | --- |
| declaration/policy committed on the target moves that target too, while the original scenario omits the move | model defect in replay representation (comparator: encoding; C12, C3) | 18 | 57 | 0 |
| external approval beside a witnessed approval | unsettled contract (C9: whether both authorizations are consumed) | 0 | 0 | 4 |
| undeclared reviewer under required declared identity: replay cannot record the verdict held by the model's unconstrained ledger | model defect in replay representation (comparator: encoding; C18) | 0 | 0 | 1 |

The authority class is gone: the 45 execution rows it classified at
`01c618a` (rewritten as `0e178db`) agree, since C20 now settles that the authority answers and the
model follows. Fifteen rows leave the target class, two on the decision
channel and thirteen on execution: each is a closed change, which arc no
longer judges against its target, so the move the class rereads no longer
reaches its answer. The
candidate channel answers as it did, its three adjudications its two
unsettled readings and its 85 skips the same 29 unobserved targets, 18
evaluations at another tree, 16 `only-supplied`, 14 `only-inferred`, and 8
unknown outcomes. No Rust defect was observed on any channel, so nothing
was filed in arc's journal.

#### The rules arc `3c0c537` (rewritten as `6de12b7`) changed

Three rules moved under the model, each found by a channel and settled in
the contract before the model followed it:

| rule | rows that reach it | model before, arc `3c0c537` (rewritten as `6de12b7`) | model after |
| --- | --- | --- | --- |
| `ff-only` is the built-in shape (C3) | `target-behind`, `target-behind-evaluated`, `gate-declaration-changed`, and the three execution rows that move the target, replayed under arc's default | disagreed: arc adds `needs-rebase` (exit 11), and refuses `target-behind-evaluated` where the model was ready | the seeded and named rows declare `no-ff` and agree; the four `ff-only-*` rows agree, the merge's grounds standing beside the rebase |
| a check reports a store without authority (C20) | `execute-authority-over-refusal`, and the 44 seeded execution rows of the former authority class | disagreed: arc's check adds `integration-mode` beside exit 17, outside the old adjudication | agreed |
| a closed change is judged where it closed (C2) | 14 seeded decision rows, each closed by an external rejection beside a moved head, a missing branch, or a moved target | disagreed: the model raised `head-moved`, `branch-missing`, `needs-rebase`, or the merge's grounds, and read gates at the merge | agreed |

Before the encoding asked for a worktree, every replay failed at its first
command, since `begin` opens a change in place by default; the candidate
channel failed the same way at its second `begin`.

### Results at arc `73bff20`

Captured `arc 2026.9.29`, clean build and source revision
`73bff2027fc211568811e16f4cc5de0546278b17`, executable SHA-256
`1aeb78658082eab0481d654954085c598dc29da0b8c42e099d06f03c4837cc1c`.
Seed `20260907`, `--cases 200 --check-time-cases 200` on decision,
execution, and coverage; `--cases 240` on candidate. Each channel selected
that executable with `--arc`, ran under its compiled-in heap cap, and
replayed through `Differential.Sandbox` with roots under an ignored build
directory. All four commands exited 0.

| channel | cases | agreed | adjudicated | skipped | disagreed | failed to replay |
| --- | --- | --- | --- | --- | --- | --- |
| decision | 458 | 400 | 18 | 40 | 0 | 0 |
| execution | 464 | 367 | 57 | 40 | 0 | 0 |
| coverage | 471 | 426 | 5 | 40 | 0 | 0 |
| candidate | 253 | 165 | 3 | 85 | 0 | 0 |

Every adjudicated row and its exact compared answers and diagnosis is
retained in [classified-rows.txt](evidence/repin/classified-rows.txt).
The diagnoses remain distinct from agreement; neither model nor arc was
edited in response to these mismatches.

| mismatch | diagnosis | decision | execution | coverage | candidate |
| --- | --- | --- | --- | --- | --- |
| declaration/policy committed on target moves the target too, absent from original scenario | model defect in replay representation (comparator: encoding; C12/C3) | 18 | 57 | 0 | 0 |
| external approval beside a witnessed approval | unsettled contract (C9: authorization consumption) | 0 | 0 | 4 | 0 |
| undeclared reviewer cannot record the model ledger's verdict | model defect in replay representation (comparator: encoding; C18) | 0 | 0 | 1 | 0 |
| candidate evaluation at an unprobed gate without recorded environment | unsettled candidate requirements | 0 | 0 | 0 | 1 |
| a selection's root does not retain the registration supplying reused evaluation | unsettled candidate reachability | 0 | 0 | 0 | 2 |

The 40 skips on each integration channel are 20 unreadable evidence,
8 other-tree evidence with one patchset, 10 findings without a verdict,
and 2 dirty runs against a merge evaluated in a clean checkout. The
candidate channel's 85 skips retain the previous split: 29 unobserved
targets, 18 evaluations at another tree, 16 only-supplied, 14 only-inferred,
and 8 unknown outcomes. No additional mismatch class appeared. The
comparison excludes the previously declared unsupported protocols; a quiet
run grants no claim about them. Both arc source/build directories were
removed after the runs. The captured texts, identities and classifications
remain in the repository.

### Results at arc `3e020e5`

Captured `arc 2026.9.29`, clean build and source revision
`3e020e5df520818d8ce21154b549877d4dea0d26`, executable SHA-256
`1429db2ca8544fff5accbf9a00059da3ac857b9cf7ea0bef766fe366ec744a36`.
Seed `20260907`, `--cases 200 --check-time-cases 200` on decision,
execution, and coverage; `--cases 240` on candidate. Each channel selected
that executable with `--arc`, ran under its compiled-in heap cap, and
replayed through `Differential.Sandbox` with roots under the scratch
directory. The sandbox admits one more scenario variable, `ARC_MODEL`, so a
read can record the model the plan gives it. All four commands exited 0.

| channel | cases | agreed | adjudicated | skipped | disagreed | failed to replay |
| --- | --- | --- | --- | --- | --- | --- |
| decision | 458 | 400 | 18 | 40 | 0 | 0 |
| execution | 464 | 367 | 57 | 40 | 0 | 0 |
| coverage | 494 | 446 | 8 | 40 | 0 | 0 |
| candidate | 253 | 165 | 3 | 85 | 0 | 0 |

Every adjudicated row and its exact compared answers and diagnosis is
retained in [classified-rows.txt](evidence/repin/classified-rows.txt).
Neither the model nor arc was edited in response to these mismatches.

| mismatch | diagnosis | decision | execution | coverage | candidate |
| --- | --- | --- | --- | --- | --- |
| declaration/policy committed on target moves the target too, absent from original scenario | model defect in replay representation (comparator: encoding; C12/C3) | 18 | 57 | 0 | 0 |
| external approval beside a witnessed approval | unsettled contract (C9: authorization consumption) | 0 | 0 | 4 | 0 |
| undeclared reviewer cannot record the model ledger's verdict | model defect in replay representation (comparator: encoding; C18) | 0 | 0 | 1 | 0 |
| a read under an implementer's model beside a debt: arc counts it as the independent read, the model leaves the debt owed | unsettled contract (C4, C22: whether the second identity also stops a read from discharging) | 0 | 0 | 3 | 0 |
| candidate evaluation at an unprobed gate without recorded environment | unsettled candidate requirements | 0 | 0 | 0 | 1 |
| a selection's root does not retain the registration supplying reused evaluation | unsettled candidate reachability | 0 | 0 | 0 | 2 |

The rows other than the implementer-model one are the classes the former pin
recorded, with the same counts on every channel. The candidate channel's 85 skips keep the previous split of
29 unobserved targets, 18 evaluations at another tree, 16 only-supplied, 14
only-inferred and 8 unknown outcomes. The coverage channel gained 23
named scenarios for the new rules, and the generated histories draw the new
facts after every older field, so each older field draws what it did.

The 40 skips on each integration channel are the same 20 unreadable
evidence, 8 other-tree evidence with one patchset, 10 findings without a
verdict, and 2 dirty runs against a merge evaluated in a clean checkout.
The comparison excludes the protocols listed under "Known unsupported
semantics"; a quiet run grants no claim about them. The arc source and build
directory were removed after the runs.

### The rules arc `3e020e5` changed

What the new coverage scenarios agreed on, as the coverage channel reads it
through `arc show`, `arc findings --audit` and `arc query --debt`
(an `ineligible-review` debt is listed as owed until it is cleared):

- A verdict never clears an `ineligible-review` debt: an independent
  approval beside the debt leaves it owed (`cover-ineligible-open`).
- An audit with no assessment, an `ineligible` one, one that describes
  another model or another effort, one listing no identity, one by an auditor
  that recorded no model, or one whose authors omit an `Implemented-by` model
  of the range leaves the debt owed; a bound, eligible audit clears it, a
  `changes-requested` one included; an empty range asks nothing of the
  authors.
- A declaration arc refuses is absent from both sides: no verdict to name, an
  assessment file that says the read counts.
- A debt declared through an assessment file reads as assessed and clears the
  same way.
- An approval under an implementer's model is a self-approval where the
  policy forbids one, whatever its effort; an audit recorded under it is
  refused in the same case, and recorded where policy does not forbid it.

The three adjudicated coverage rows are the one place the new scenarios
disagree. Where self-approval is not forbidden, an audit under an
implementer's model (`cover-ineligible-audit-implementer-model`,
`cover-implementer-model-audit-negative`), and an approving verdict under it
(`cover-implementer-model-waived`, which the gate rejects as a
self-approval and a waiver rescues), count in arc as the independent read
of a debt; the model's C4 reading, "not that it was independent", leaves the
debt owed, as it does for a contributor's read, where arc agrees with the
model. The guide says only that such a read "shows a review happened and not
that it was independent"; it does not say a debt stays owed. The clause
states the model's reading as settled by that sentence; the rows show the
sentence also admits arc's reading. It is unsettled, recorded under
"Unsettled design", and the clause is left as it is until it is adjudicated.

Rules not reached by any channel, and why, are listed under "Known
unsupported semantics": the plan with `--debt` and `--expect-basis`, a
named `--read`, and an unreadable range.

### Re-pin todos answered

- **`repin-ineligible-review-discharge`**: answered. The `ineligible-review`
  kind, its record, the audit-only discharge, the bound-and-covering
  assessment (including `authors-uncovered` and `authors-unread`), and the
  rule that a verdict never clears it are C21 and C22, encoded as the
  declaration (`declareDebt`), the binding (`assessmentBinding`) and the
  clearing audit (`auditClears`), and compared on the coverage channel. The
  model is pinned at `3e020e5`, after both `e8eebd9f` and `48d1e14f`.
- **`repin-rewrite-reapproval`**: answered by recording that the documented
  rules are the ones C1, C5 and C6 already state, with their quotations
  refreshed at `3e020e5` (the approval anchor, fresh patchsets after content
  and trailer rewrites, stale earlier verdicts and waivers, the implicit and
  explicit review behaviours). Shared-history protection, `--include-shared`,
  the refusal ordering, rollback and the keep pin are Git effects and stay
  outside the contract's scope, now said so in its Scope section. The
  documentation for them is unchanged since `73bff20`.
- **`settle-c3-from-guide`**: answered. C3 was already settled on the
  model's reading; its source now quotes the guide's sentence ("a change
  behind its target still lists `merged-tree-unevaluated` beside
  `needs-rebase` in `check --json`, and `check` exits 11 for the rebase
  before it would exit 14"). The `ff-only` fixtures pin both grounds and the
  decision channel's `ff-only-behind` scenarios agree with arc at `3e020e5`.

### Results at arc `6e7f9dfb`

Captured `arc 2026.9.29`, clean build and source revision
`6e7f9dfbba9f9c2f3430272986e388b43b776a7b`, executable SHA-256
`f30eb13cc85e06b75406653237116545cdd5f26cede05d9624891d22d8b86bbc`.
Seed `20260907`, and each channel at its defaults (60 generated and 60
check-time histories). Each channel selected that executable on `PATH`, ran
under its compiled-in heap cap, and replayed through `Differential.Sandbox`
with roots under the scratch directory. All three commands exited 0.

| channel | cases | agreed | adjudicated | skipped | disagreed | failed to replay |
| --- | --- | --- | --- | --- | --- | --- |
| decision | 181 | 162 | 6 | 13 | 0 | 0 |
| execution | 187 | 158 | 16 | 13 | 0 | 0 |
| coverage | 222 | 204 | 5 | 13 | 0 | 0 |

The last recorded run, at `3e020e5`, drew 200 generated and 200 check-time
histories per channel, so the generated counts are not comparable one for
one. The named scenarios are: 61 shared decision scenarios against 58, 67
execution cases against 64, and 102 coverage cases against 94.
[Retained summaries](evidence/repin/6e7f9dfb/comparison-results.txt) record
the counts.

Every adjudicated row and its exact compared answers and diagnosis is
retained in [classified-rows.txt](evidence/repin/6e7f9dfb/classified-rows.txt).
Neither the model nor arc was edited in response to these mismatches.

| mismatch | diagnosis | decision | execution | coverage |
| --- | --- | --- | --- | --- |
| declaration/policy committed on target moves the target too, absent from original scenario | model defect in replay representation (comparator: encoding; C12/C3) | 6 | 13 | 0 |
| external approval beside a witnessed approval | unsettled contract (C9: authorization consumption) | 0 | 3 | 4 |
| undeclared reviewer cannot record the model ledger's verdict | model defect in replay representation (comparator: encoding; C18) | 0 | 0 | 1 |

No row shows arc behaving against its own documentation, so nothing was
filed in arc's journal.

Six named coverage rows that disagreed before the clauses were re-derived
now agree: the two `cover-implementer-model-approval` histories,
`cover-implementer-model-waived`, both `cover-implementer-model-audit`
histories, and `cover-ineligible-audit-implementer-model`. The model read an
`Implemented-by` trailer as the implementer's model. arc reads the ledger: a
commit trailer supplies no coordinate, so a read under the trailer's model
is independent, and a debt it answers is discharged. The decision channel
had agreed: no history it drew paired the trailer with a read under its
model. The one generated coverage history that did, `check-time-43`,
disagreed the same way and now agrees, the seventh row.

The 13 skips on each channel are the same 6 unreadable evidence, 6 findings
without a verdict, and 1 dirty run against a merge evaluated in a clean
checkout. The comparison excludes the protocols listed under "Known
unsupported semantics"; a quiet run grants no claim about them. The captured
texts and identities remain in the repository; no arc source or build
directory was used or retained.

#### The rules arc `6e7f9dfb` changed

The guide's authorship passage and the `review`, `audit`, `debt`,
`integrate`, `snapshot` and `rebase` help moved the rules from commit
trailers to the ledger, and the new named histories agree with arc on all of
them:

- Authorship is the ledger's: a patchset's recorded contributor set when one
  was declared, else its effective author. The planner, orchestrator and
  integrator are recorded roles and are not authorship. A read under the
  model the ledger records for the implementer is a self-review at any
  effort; when the ledger records no model, the read is judged by the actor,
  session and harness it names. A commit trailer supplies no model
  (`implementer-model-trailer`, `implementer-model-ledger`,
  `implementer-model-ledger-other-effort`).
- A clean `arc rebase` records a mechanical replay carrying every
  contributor at the recorded coordinate. A fallback `git rebase`, or a
  stopped resolution, records ordinary work, and a snapshot after it records
  the head as the snapshot taker's work.
- Coverage follows the same ledger: `cover-ledger-model-waived` leaves the
  debt owed beside the rescue, `cover-ledger-model-permitted` records the
  approval where policy permits self-approval and still owes the read, and
  `cover-ledger-model-audit` and `cover-ledger-model-audit-negative` leave
  it owed while `cover-ledger-model-audit-distinct` discharges it. The
  assessment binding for `ineligible-review` still answers to the range's
  `Implemented-by` projection, which is why the trailer histories keep
  their `authors-uncovered` readings.

What no channel reaches: rebase inheritance, an audit's planning and
orchestration roles, and the recovery of a shipped patchset a closure did
not record. The first is a Git effect the differential never runs; the
second is recorded by the model and read by no rule; the third cannot arise
because the model's integrations name the patchset they shipped. They are
fixtures only, listed under "Known unsupported semantics".

### Actor admission at arc `73bff20`

`evidence/repin/actor-replay.sh`, run through `arc-model-sandbox` against
each captured binary, opens and approves a change with declared actors,
then removes the sandbox repository's user name and the test harness/session
fallbacks. `require_declared_actor` is false. Its final commands run without
an established actor; no user configuration is read or changed.

| source/build revision | readiness check | integration dry run |
| --- | --- | --- |
| `6de12b7` | ready, exit 0 | would integrate, exit 0 |
| `73bff20` | ready, exit 0 | exit 1: no actor established, naming `--actor` and `ARC_ACTOR` |

This is arc having changed since the former pin, documented in C18. The
model before the actor guard permitted the write as the old binary did;
`missing-actor` refused that permission as a model defect under C18 before
implementation. `append-actor` also exposed the omitted invoking-checkout
requirement, already stated by the former guide. The source pin regression
failed until it named `73bff2027fc211568811e16f4cc5de0546278b17`. Fixtures
retain assumed established actors, target requirements, read access, and a
declared subject distinct from the invoking actor. The dry-run observation
is separate evidence from the generated differential: its actor case is
outside that channel's `StoodDown` mapping, as the unsupported semantics
record.

### What a quiet run means

Every replayed history agreed, or disagreed in a class somebody read and
named, over the fields the CLI can express and on the channel the run
compared. It is supporting evidence for the model's characterization of
these decisions and for arc's implementation of them, and nothing more:
the fields the CLI cannot record, the answers arc keeps no field for (the
model's `approved`), and the operating-system behaviour a pure model cannot
state remain outside it.

### Recommendation

The blocker derivation, which turns already-computed facts — approval
validity, gate greenness, probe discharge, open findings, holds, the
branch, dependency and rebase state, and whether the merge was evaluated —
into the blocker list, is a pure module at the comparison revision. It has
an independent twin in `evaluate`, and the differential agrees with it on
every history it replays or classifies. The approval-validity
computation above it, where local, external, waiver, and danger interact,
is the next candidate and the one where the vocabulary differences listed
under unsettled design would have to be settled first.

## Comparison revision

comparisonRevision names source revision
cad2a8007f2573aa8c5fb3417834f04a452d24ed. The clean comparison
executable has build revision `cad2a8007f2573aa8c5fb3417834f04a452d24ed`.
Its SHA-256 is `b049327c51c546821c4c9a9f752a1f8b488d1e4f6d327de17745ee6b4b315608`.
The [replay identity comparison](evidence/repin/cad2a800/CAPTURE.md) uses the
preceding source revision
f8aa514db2a8b843178954ab636cb373c9d613bc. The clean comparison
executable has build revision `f8aa514db2a8b843178954ab636cb373c9d613bc`.
Its SHA-256 is `a77f6df80cad17c5c2188aea8649b8d0424add2f87bf9d2209bebf24c81964df`.
The [stacked-replay comparison](evidence/repin/f8aa514d/CAPTURE.md) uses the
preceding source revision
ccbfb797a8fb5d6efb335c665168307d629d21aa. The clean comparison
executable has build revision `ccbfb797a8fb5d6efb335c665168307d629d21aa`.
Its SHA-256 is `eaa7084c4b963106208947ec74c8f3bdc4bd163cbcd391b549628594feccd840`.
The [budget-mode comparison](evidence/repin/ccbfb797/CAPTURE.md) uses the
preceding source revision
3d77fc1779f1a99ed548b36d5ce8e0c277de6ae2. The clean comparison
executable has build revision `3d77fc1779f1a99ed548b36d5ce8e0c277de6ae2`.
Its SHA-256 is `8c97e4124c68c17ee1f669aee98601ba4796b6529229707260308a576ecccb03`.
The [first-verdict comparison](evidence/repin/3d77fc17/CAPTURE.md) uses the
preceding source revision
3a95421e0a6e88b2c2d51746c67c1e6dc76ba885. The clean comparison
executable has build revision `3a95421e0a6e88b2c2d51746c67c1e6dc76ba885`.
Its SHA-256 is `a054e7c6b6fcb4635b38208cad130d1766390b19be1c6b12c680636c645a37fa`.
The [public comparison](evidence/repin/3a95421e/CAPTURE.md) uses the preceding
source revision
480b2a853159d92fc7668bcb42868896d5e514ee. The clean comparison
executable has build revision `480b2a853159d92fc7668bcb42868896d5e514ee`.
Its SHA-256 is `ae1099668755ce50fd4924b2f00cc088402daed79395f37653cbee76a731f370`.
The [capture](evidence/repin/480b2a85/CAPTURE.md) compares with source revision
c4ee5de58618bfcecb25728a15b2ae82d33d64c6. The clean installed
executable has build revision `c4ee5de58618bfcecb25728a15b2ae82d33d64c6`.
Its SHA-256 is `7bb76f8ebd38c463ec974adc5cbf704e9ecc6ef7aef7e60049e7c0e527e152be`.
The [public contract](evidence/repin/c4ee5de5) compares with prior source/build
revision `954f23340cec1a7b96130fceb1ec311eb5f5cf9b`.
Its SHA-256 is `33f0e0c93d785cfbedc3e850c5e6d65134fcf75c594be9f5f196839aa8a82153`.
The public interface capture is retained under
[evidence/repin/954f2334](evidence/repin/954f2334); no arc source or build
checkout was used.

The preceding pin is source/build revision
35f9501d9c17d1fcd46a3b49bec19310aa55c179, clean, with SHA-256
`85edecfeefc5ba8239bcad5248aff7e890036551bac9ad1d83b593cd8aaac884`; its
capture is retained under [evidence/repin/35f9501d](evidence/repin/35f9501d)
(including its earlier comparisons at `510e3f0a680bbc5252a28bbd23fee268f7bff4ab`,
SHA-256 `47bdf645e5c1e3d5cf776f8a171c506d9c8b8bff7ed43e0e55b4ce882d179e70`, and
`12dd52f5d003434fa07eb77908ea26af3c39af9d`, SHA-256
`ac51e4b124db738bd4f4112921a3738d99fc35814e3fbd535de6670b911f358a`, under
[at-510e3f0a](evidence/repin/35f9501d/at-510e3f0a) and
[at-12dd52f5](evidence/repin/35f9501d/at-12dd52f5)).

The pin before it is source/build revision
b405104a7fc6758afa0ffd9ff0fc538eb6c02b9b, clean, with SHA-256
`1b16bfcd7e1d923e063b1928b939faad4cef0bc1e7a2aa0106778d204ff3ef42`; its
capture is retained under [evidence/repin/b405104a](evidence/repin/b405104a).
The pin before it is source/build revision
6e7f9dfbba9f9c2f3430272986e388b43b776a7b, clean, with SHA-256
f30eb13cc85e06b75406653237116545cdd5f26cede05d9624891d22d8b86bbc.
Executable identity is independent of integration into a checkout.
The previous comparison capture, source revision
`8d93a6e58d780090f3f83d99ac855316d7185c08`, has build revision
`8d93a6e58d780090f3f83d99ac855316d7185c08`, reported clean, and SHA-256
`d522d621aa3e5d15d9de60bff582d4823f16c275b3bc42ca7cf84a0608cb7e49`.
The capture before it, source revision
`3e020e5df520818d8ce21154b549877d4dea0d26`, has the same build revision,
reported clean, and SHA-256
`1429db2ca8544fff5accbf9a00059da3ac857b9cf7ea0bef766fe366ec744a36`.
The comparison capture at the former pin, source revision
`73bff2027fc211568811e16f4cc5de0546278b17`, has build revision
`73bff2027fc211568811e16f4cc5de0546278b17`, reported clean, and SHA-256
`1aeb78658082eab0481d654954085c598dc29da0b8c42e099d06f03c4837cc1c`.
The capture before it, at source revision
`6de12b7c75e9fc199eced539ce00c8e54fef41d6`, has build revision
`6de12b7c75e9fc199eced539ce00c8e54fef41d6`, reported clean, and SHA-256
`59e4f02471a5a3b635022bcf964daa379723d7efc5cbb84421069025067b33fc`.
These are rebuilt executables, not the historical executable whose build
was `3c0c53769114de1fac2a7179fdd0dcbf906d5142` (rewritten as `6de12b7c75e9fc199eced539ce00c8e54fef41d6`).

Historical sources include the captured guides, command help, public README,
and two retained operator rulings that read the guide. The current capture
uses only the installed public binary interface; it does not assert a current
README capture. No Rust source informs the model. The 6e7f9dfb binary
was the installed clean build at that capture; its identity remains above. The `3e020e5`
build is a fresh clone of the arc
repository outside its checkout, at the pinned revision, built with
`cargo build --release --locked`, `CARGO_BUILD_JOBS=4`; its `arc env` reports
the pinned revision clean. The earlier builds used isolated source exports
with Git metadata anchored to their source revisions, outside the arc
checkout, with `CARGO_BUILD_JOBS=4 RUST_TEST_THREADS=4`. Initial builds that
picked up the containing repository's build identity were discarded and
rebuilt; only binaries reporting the comparison source's clean identity were
used.

### Captured documentation at `6e7f9dfb`

The clean public build `6e7f9dfbba9f9c2f3430272986e388b43b776a7b`,
SHA-256 `f30eb13cc85e06b75406653237116545cdd5f26cede05d9624891d22d8b86bbc`,
is captured under [6e7f9dfb](evidence/repin/6e7f9dfb): guide, 205 recursive
help surfaces, command inventory, README and executable identity. The
command inventory and the README are byte-identical to the `8d93a6e`
capture. The capture uses `arc-model-sandbox`; its binary is copied before
capture and has the same digest as the named public build. Integration is
reported separately from executable identity. The
retained `*.from-8d93a6e.diff` files compare both public captures.

Every changed guide hunk is indexed by its new line.

| guide line | passage | classification |
| --- | --- | --- |
| 794 | snapshot grants no approval; only a clean `arc rebase` keeps the replayed patchset's recorded contributor coordinates | C1: recorded contributor coordinates |
| 1089 | `git replay` performs the replay itself; it records a mechanical replay carrying every contributor at the recorded coordinate, falls back to `git rebase` as ordinary work, and a resolved snapshot records the taker's work | C1; C5's snapshot boundary unchanged |
| 2128 | the ledger, never commit trailers, says who held which role; authorship, planner, orchestrator and integrator; the implementer's model identity; `Planned-by` and `Orchestrated-by` never refuse; trailers are a projection | C4 settled |
| 2348 | production names the ledger's planner, implementer, orchestrator and integrator; `trailer_implementers` is a projection kept for comparison, never the source of a role | C21 settled |
| 2430 | a debt without a production record reads the shipped patchset's authorship; a closure recovers its shipped patchset; an approving audit needs an identity the ledger does not credit with authorship; planning and orchestrating are held roles, never refusing | C22 settled |
| 2470 | a read under the ledger implementer's model leaves the debt owed at any effort; where no model is recorded, the read is judged by the actor, session and harness; trailers never supply it | C4, C22 settled |
| 4331, 4347 | path-stable build storage, its lease and its freshness rules | outside: build preparation never supplies a gate result (C13 unchanged) |

The changed command surfaces index the same rules.

| command | classification |
| --- | --- |
| `accept`, `begin`, `publication`, `verify` | outside: worktree preparation and build leases; storage reuse never supplies a passing gate result |
| `rebase`, `snapshot` | C1: mechanical replay, inherited contributor coordinates, ordinary work after a fallback or stopped resolution |
| `review` | C4: ledger authorship and the ledger implementer's model; planning and orchestrating never refuse |
| `audit`, `debt`, `integrate --debt` | C21, C22: production roles, the `trailer_implementers` projection, the ledger implementer's model |
| `arc --help` command summaries | the same surfaces' one-line summaries |

### Captured documentation at `8d93a6e`

The clean public build `8d93a6e58d780090f3f83d99ac855316d7185c08`,
SHA-256 `d522d621aa3e5d15d9de60bff582d4823f16c275b3bc42ca7cf84a0608cb7e49`,
is captured under [8d93a6e](evidence/repin/8d93a6e): guide, 205 recursive
help surfaces, command inventory, README and executable identity. The
capture uses `arc-model-sandbox`; its binary is copied before capture and
has the same digest as the named public build. Integration is reported
separately from executable identity. The README is byte-identical to the
`3e020e5` capture. The seven added command surfaces are `guide`,
`publication`, `cost evidence`, `workspace retire`, `workspace restore`,
`journal relocate` and `journal redact`.
The earlier clean candidate `10b5d8702da3241ec3dbf4173cacf39eec3b42f9`,
SHA-256 `414e2df205fbc4ec4a2a3424ad42f0f9f5274f4e615acd2f7cb04f7d225823cf`,
is retained under [10b5d87](evidence/repin/10b5d87). Its guide and README
are identical; `publication --help` has three additional option descriptions
at `8d93a6e`, retained in the help diff between the captures.

The retained `*.from-3e020e5.diff` files compare both public captures. Every
guide hunk is indexed below by its new line. Repeated command-help identity
text describes bounded native-model lookup and changes no modeled identity
predicate. The affected authorization help surfaces are `snapshot`,
`verify`, `done`, `publication`, `review` and `audit`; capture includes the
other surfaces without treating diagnostics, storage or accounting as
integration rules.

| guide line | passage | classification |
| --- | --- | --- |
| 12 | indexed guide topics | outside: documentation navigation |
| 30 | bounded native model lookup and private checkpoints | outside: identity acquisition; observed model remains an input |
| 110 | read-only command inventory | C18 unchanged; additional commands record nothing |
| 237 | workspace retirement and restoration | outside: registration lifecycle |
| 286 | relocated journal fate | outside: journal display |
| 364 | journal relocation and redaction | outside: body storage |
| 795 | explicit snapshot gates rerun; ordinary verification reuses | C12/C14 unchanged evidence scope; execution is not modeled |
| 828 | done uses green-tree reuse | C14 unchanged |
| 870 | guide command route | outside: documentation navigation |
| 880 | object/custody import receipts | outside: exchange effects |
| 2400 | implementer-model reads leave debt owed regardless of approval policy | C4/C22 settled; comparator rejects improper discharge |
| 2454 | bounded routing requests | outside: assurance subprocess |
| 2888 | reused evaluation supplies no supplier pin root | candidate model defect; exact reading classified, retention repair deferred |
| 3009 | held candidate evidence and retry boundaries | outside: custody and write effects |
| 3038 | supplier retirement and retained evaluated tree | candidate model defect as at 2888 |
| 3127 | context export schema compatibility | outside: encoding boundary |
| 3253 | explicit snapshot subject changes patchset identity at equal content | C1 recorded patchset identity; recording protocol is outside |
| 3324 | captured gate diagnostics and retention | outside: output custody; results remain gate evidence |
| 3429 | cost attribution and native children | outside: accounting |
| 3471 | cost footprint and price semantics | outside: accounting |
| 3552 | consumption partitioning and provenance | outside: accounting |
| 3850 | skipped attribution sources | outside: accounting |
| 3863 | trailer-session model provenance | outside: advisory contribution display |
| 3914 | exported cost evidence | outside: accounting export |
| 4122 | doctor reports malformed policy | outside: diagnostic command |
| 4226 | event tiers, delta selectors, publication and warm preparation | C12/C14/C29/C30; preparation is never gate evidence |
| 4293 | publication retention refs | outside: Git retention effects |
| 4330 | event and selector schemas | C12/C14/C29/C30 vocabulary; output retention is outside |
| 4361 | attribution-evidence schema | outside: accounting |
| 4390 | cost-evidence file format | outside: accounting |
| 4402 | journal event schema | outside: journal effects |
| 4424 | model lookup checkpoint location | outside: identity acquisition |

### Captured documentation at `3e020e5`

[evidence/repin](evidence/repin) holds the guide, README, build identity,
executable digest, command inventory and recursive help capture of the build
at `3e020e5`: 198 command surfaces, against 191 at `73bff20`; the new ones
are `cost`, `cost show`, `cost retain`, `cost note`, `forge show`,
`forge observe` and `run bind`. `capture.py` ran through `arc-model-sandbox`
as before. `guide.txt.diff`, `help.txt.diff` and `README.md.diff` compare
`73bff20` with `3e020e5`; the README differs in one line, the schema of
`arc explain --json`. The earlier tables, which index the guide at
`73bff20`, follow this one under their own headings.

Every changed guide hunk is indexed by its starting line in the new capture.
"Outside" means outside integration authorization, not agreement evidence.

| guide line | passage | classification |
| --- | --- | --- |
| 45 | review coverage of a debt declared before it carried a session | outside: provenance display |
| 99 | `forge show`, `cost show`, `cost note` record nothing | C18 unchanged: reads need no actor |
| 295, 533, 641 | pending-successor refusals, quotation and answer-settlement rules | outside: journal availability and presentation |
| 734, 817, 841, 1301 | `--custody-dir` on `accept`, `export`, `import`; `observed-commit` objects | outside: transport and custody; C26's acceptance rules are unchanged |
| 1260, 1281 | unreadable changelog declaration; changelog renderer projection | outside: advice never blocks (C10) |
| 1387 | candidate evidence-request digest on import | outside: candidate protocol |
| 1496 | a refusal after a declaration prints `debt event <id> <written\|reused> publication=<state>` | C6/C25 unchanged: publication observation is unsupported |
| 1711, 1720 | forge profile, `forge show`, `forge observe`, deliveries, disclosures, custody, coverage, identities, evidence origins | outside: forge facts are "non-authorizing"; C10 keeps forge readiness independent |
| 1974 | the patchset's approval anchor; content or trailer rewrites keep the anchor and a fresh snapshot binds the successor | C5 settled: quoted there; forge head matches and legacy bindings are outside |
| 2047 | the reviewing model is a second identity | C4, C22 settled; one reading of it is unsettled (below) |
| 2138 | `integrate --debt --dry-run` plans the declaration | C28 settled |
| 2162, 2174 | the `ineligible-review` kind, its record, audit-only discharge, binding, `trailer_implementers` | C21, C22 settled |
| 2290 | a debt's standing: `declared`, `owed`, `discharged` | C27 settled |
| 2340 | review assurance and staleness | outside: a derived read-time projection that "never gates anything" |
| 2604 | `rewrite trailers` refuses an `Assisted-by` line without its `(role)` that is no fresh coordinate | outside: Git message editing |
| 2706 | forge-recorded commits retained through rewrites | outside: Git retention |
| 2836, 2865, 2999 | received evidence on candidates | outside: candidate protocol; "eligibility for selection is unchanged" |
| 3010, 3020 | forge origins and disclosures in `context declare` | outside: context records |
| 3286 | `run dispatch --journal`, `run list`, `run bind`, `cost show`, `cost retain`, `cost note` | outside: execution cost and measurement |
| 3506 | `forge observe` exit codes | outside: forge diagnostics |
| 3607, 3745 | custody directory; retention of forge-cited commits | outside: ledger layout and retention |
| 3770, 3795, 3826, 3867 | schema versions, assurance cache | outside: serialization |

The rules the old tables classified as outside remain so: rewrites,
`--include-shared`, shared-ref protection, the keep pin and rollback are Git
effects (CONTRACT's scope), and C1, C5 and C6 state what a rewrite means for
a patchset, an approval and a waiver. The documentation for those rules did
not change between `73bff20` and `3e020e5`.

### Changed command-help passages at `3e020e5`

| command | classification |
| --- | --- |
| `integrate` (`--dry-run`, `--debt`, `--kind`, `--read`, `--assessment`, `--qualifier`, `--route-version`) | C28, C21: plan with a declaration; the new kind and its record |
| `debt` (`--kind`, `--read`, `--assessment`, `--qualifier`, `--route-version`; production record) | C21 |
| `audit` (`--assessment`; discharge of `ineligible-review`; the implementer-model warning and refusal) | C22, C4 |
| `review` (the implementer-model warning; `--forge-source`) | C4; `--forge-source` is outside: forge drift never invalidates a verdict |
| `status` (`debt_standing`) | C27 |
| `check` (unreadable changelog declaration) | outside: C10 advice |
| `history rewrite --map`, `rewrite trailers` | outside: Git/message editing |
| `finding --forge-source`; `message`; `context declare`; `candidate` and its subcommands; `forge` and its subcommands; `cost`, `run` and their subcommands | outside: forge, candidate, cost and run records |
| `accept`, `export`, `import` custody | outside: transport |
| `query`, `show`, `explain`, `log`, `brief`, `changelog`, `chain`, `events`, `doctor`, `workspace`, `workspace backlog` | outside: display and diagnostics |
| `journal` and its subcommands | outside: journal |

### Captured documentation at `73bff20` (the former pin)

The tables below index `evidence/repin/73bff20/guide.txt`; the diff they were
made from is the one the commit that pinned `73bff20` retained.

[evidence/repin](evidence/repin) holds each guide, README, build identity,
executable digest, command inventory, and the complete recursive help
capture: 190 command surfaces at `6de12b7`, 191 at `73bff20`, including
all integration and replay commands. `capture.py` runs through
`arc-model-sandbox`; it replaces only the random sandbox path in the
`ARC_SANDBOX` help environment annotation with `<sandbox>`. The guide and
README are unchanged by capture. The `.diff` files compare these texts;
`README.md.diff` is empty because the README is byte-identical. Help
markers name each command, including parent-command summaries and the
common inherited flags.

Every changed guide hunk is indexed below by its starting line in the new
capture. Multiple rows at one line distinguish passages in the same hunk.
“Outside” means outside integration authorization, not agreement evidence.
Rules about rewrites and replicas retain the contract's declared scope:
the ledger has no rewrite mapping, foreign event origin, staging branch,
or delivery preparation. Their admission protocols are stated in the
contract, and remain unsupported rather than approximated by local events.

| guide line | passage | classification |
| --- | --- | --- |
| 20 | `--version` build line and `-V` | outside: executable provenance |
| 20 | placeholder actors, subjects, harnesses, sessions and supplied model segments | C18 settled: validated identity or absence is observed; spelling validation is outside the model |
| 20 | raw and rendered producer models | outside: provenance display, not reviewer eligibility |
| 20 | issuance lock, durable ULID floor and independent scratch IDs | outside: durability and issuance, not authorization |
| 20 | provisional reservations, abandonment recovery and ID cursors | C25's retained intent protocol; outside the pure decision |
| 20 | imported origin IDs and historical projections | outside: arrival/replay ordering; C24's eligibility is unchanged |
| 20 | event/message cursors and export prefixes | outside: transport and event streaming |
| 20 | no established actor refuses a write; omitted journal provenance | C18 settled; `execute` refuses an omitted invoking actor; omitted journal keys are outside |
| 111 | reads leave ledger files byte-identical | C18 unchanged; readiness remains a read |
| 134 | detection ambiguity, session-store failures and model fallback | C18 observes the established identity; lookup and diagnostic production are outside |
| 246 | successor publication and evidence activity in inventory | outside: journal availability and staleness |
| 268 | worktree-space inspection fallback | outside: workspace diagnostics |
| 288 | absent fork base | outside: fork display |
| 288 | pending successors outside actionable counts | outside: journal promotion availability |
| 314 | malformed planner corrections grant no credit | outside: contribution credit, never approval |
| 335 | hot/cold journal lookup and exact topics | outside: journal navigation |
| 357 | artifact claim TTL renewal | outside: advisory claim lifecycle, not integration eligibility |
| 367 | evidence append, target preflight and cold-storage refusal | outside: journal mutation protocol |
| 445 | `unreplayable-change` doctor diagnostic | outside: diagnostics; unresolved prerequisites already refuse under C10 |
| 503 | discussion hot/cold lookup | outside: journal navigation |
| 513 | correction targets, JSON evidence and quotation rules | outside: journal representation and diagnostics |
| 547 | identity repair validation | outside: historical provenance repair |
| 547 | durable complete successor preparation and retry | outside: journal transition durability |
| 691 | implicit planning/orchestration assertions | outside: assertions grant no approval |
| 711 | implicit brief planner assertion | outside: contribution credit |
| 720 | takeover evidence spelling | outside: advisory liveness; any reason remains accepted |
| 730 | fresh patchset after a non-signature rewrite | C1/C5 settled; fresh patchsets never grant approval; rewrite mapping remains unsupported |
| 764 | original failure revision in falsification | C13 advisory evidence; rewritten references are outside the model |
| 778 | implicit review refusal and explicit historical verdicts after rewrite | C1/C5 settled; historical verdicts remain stale; rewrite admission is unsupported |
| 813 | canonical history checksums | outside: export encoding |
| 825 | retained objects and rewrite-authority proof for falsification/claim replay | C24 admission remains settled; transport, retention and rewritten evidence are unsupported |
| 863 | partial journal import | outside: journal exchange |
| 1201 | no-changelog declaration and masked text provenance | outside: changelog advice never blocks integration |
| 1308 | worker rebase snapshot, contributors and delivered-head equality | C26 settled; acceptance remains deferred; C1/C5's local fresh-patchset boundary is unchanged |
| 1418 | provisional debt publication states and failed reread | C6/C25 settled: a refused attempt retains any declared debt; publication observation is unsupported |
| 1487 | per-artifact journal admission and checksums | outside: journal exchange |
| 1508 | partial-import receipts and global recovery command | outside: journal exchange recovery |
| 1583 | global promotion recovery and metadata cleanup | outside: journal durability |
| 1615 | evidence appended to an existing item | outside: journal filing |
| 1646 | forge observed/resolved heads and hosted readiness | outside: provider diagnostics; local integration uses its gates and judgments independently |
| 1784 | equivalent debt reuse confirms its backing publication | C6 unchanged waiver scope; syncing is outside the model |
| 1784 | debt head motion and signature-only rewrite eligibility | C6 settled; message/content rewrites require a fresh snapshot/declaration; mapping is unsupported |
| 1937 | implicit roles, declared contribution attribution and malformed-trailer advice | C10 settled: neither missing nor placeholder trailers block; contribution projection is outside |
| 2023 | rewrite range, shared-ref permission, validation and edits | outside: Git/rewrite execution; no approval is granted |
| 2107 | withdrawal keeps retained refs and removes falsification proof | outside: rewrite/retention protocol; C13 remains advisory |
| 2129 | exact trailer edits format and validation | outside: Git message editing |
| 2180 | retention, rewrite preflight, rollback and uncertain publication | outside: Git effects, durability and recovery |
| 2244 | fresh snapshot/verdict after a message/content rewrite | C1/C5 settled; a rewrite grants no approval; mapping remains unsupported |
| 2465 | complete foreign-claim match and lead-owned integration | C10: the warning is settled advisory; whether lead ownership is an enforced role boundary is unsettled |
| 2465 | owned journal claim/lane writes require complete identities | outside: journal lifecycle; no integration lock |
| 2489 | takeover evidence spelling | outside: advisory liveness |
| 2525 | bounded rescue lookup reason | outside: diagnostics |
| 2538 | watch Git-probe timeout and pipe cleanup | outside: process supervision |
| 2557 | `ff-only` retains merged-tree ground beside rebase | C3 settled on the model's existing reading; `ff-only` fixtures already pin both grounds |
| 2589 | journal enumeration failure diagnostic | outside: journal reference lookup |
| 2623 | hostname fallback on evaluations | outside: execution provenance, not environment-probe identity |
| 2635 | active rewrite proof and verification replay preflight | C13 advisory falsification; malformed event admission and mapping are unsupported |
| 2663 | journal append-order replay | outside: journal ordering |
| 2711 | exit 11 shadows 14 | C3 settled; exit precedence remains presentation under C23 |
| 2792 | only a missing config selects defaults; access/parse errors persist | resolved-input precondition under C3/C12/C18; configuration reading is outside the pure model |
| 2803 | unreadable auto-log configuration disables logging with warning | outside: journal logging, not authorization |
| 2922 | resolved patchset pins and retained original commits | outside: Git retention; pins grant no approval |
| 2943 | schema/input versioning and provisional publication schema | outside: serialization; C25's authorization requirements are unchanged |
| 2980 | fork schema | outside: display |
| 2991 | question/discussion schemas | outside: journal display |
| 3004 | optional journal identity, owned lifecycle and unsupported imports | outside: journal exchange and lifecycle |
| 3004 | complete private successor recovery evidence | outside: journal durability |
| 3063 | unsupported journal artifacts and incomplete promotion source | outside: journal/change opening; existing change integration rules are unchanged |

### Changed command-help passages at `73bff20`

The inherited `--actor` passage is C18's established-identity rule on every
surface; read commands still proceed without one. The inherited `--harness`,
`--session`, `--model`, and `--on-behalf-of` passages validate supplied
coordinates (C18). `--contributors` and `--solo` validate recorded actors
(C1), without changing effective-author or independence rules (C4).
These repeated passages are classified once here; their occurrences remain
visible in `help.txt.diff`. Line wrapping, synopsis alignment, and parent
summaries repeat the same contracts and add no authorization rule.

| command-specific passage | classification |
| --- | --- |
| `accept --branch` | C26: latest delivered patchset head or signature-only successor; worker rebase needs a snapshot |
| `begin` detection; `--planned-by`, `--orchestrated-by`, `--from-journal` | outside: provenance, credit and opening-source availability |
| `brief --planned-by`, `--must-read` | outside: contribution credit and journal lookup diagnostics |
| `candidate verify` hostname | outside: execution provenance |
| `catchup` | outside: producer-model and recent-session display |
| `changelog` declaration, provenance, `--write` | outside: advice/projection; no authorization blocker |
| `check` trailers and changelog advice | C10: advice changes neither readiness nor exit code |
| `claim --ttl`, `--because` | outside: advisory renewal and takeover evidence |
| `config` missing versus unreadable file | outside: configuration inspection; resolved inputs remain a precondition |
| `debt` rewrite eligibility; `--reason` reuse | C6: waiver review head and unchanged obligation; mapping/publication are unsupported |
| `doctor` retained objects, unreplayable changes and rewrite proof | outside: diagnostics |
| `env` detection, lookup and supplied models | C18's observed identity boundary; lookup diagnostics are outside |
| `events` and `--since` | outside: ID issuance, imports, cursors and streaming |
| `explain` producer-model display | outside: presentation |
| `export` retained objects, checksums and `--since` | outside: transport and ID reservation boundary |
| `forge`, `forge checks`, `forge link`, `forge pr-state` | outside: hosted/provider readiness is separate from local integration |
| `fork`, `fork list` | outside: absent-base display and schema |
| `fr --planned-by` | outside: journal planner credit |
| `history`, `history rewrite`, `history withdraw` | outside: rewrite proof, retention and recovery; C5/C6 mapping remains unsupported |
| `import` rewrite authority, retention and origin IDs | C24 admission remains settled; exchange and rewritten evidence are unsupported |
| `inbox` | outside: producer-model display and schema |
| `instructions git --check` | outside: contribution-coordinate validation |
| `integrate` provisional reservation recovery | C25's unsupported recovery protocol; no fresh preparation authority granted |
| `integrate` foreign claim and trailer warnings | C10: advisory, never a refusal |
| `integrate --json` debt publication | C6/C25: retained declared debt is distinct from transition publication |
| `integrate --debt` rewrite and backing publication | C6: same waiver scope; mapping and durability remain unsupported |
| `review` implicit historical-head refusal; `--snapshot` | C1/C5: fresh patchset after invalidating rewrite; historical judgments stay stale |
| `snapshot` | C1/C5: snapshot is evidence, not approval |
| `rewrite sign` ranges, shared refs, dry-run preflight, retention and rollback | outside: Git/rewrite protocol |
| `rewrite trailers` exact edits and coordinate validation | outside: Git/message editing; C5's stale approval rule applies |
| `roles` | outside: implicit role assertions grant no approval |
| `show`, `status` | outside: forge diagnostics and raw/rendered producer-model display |
| `trailers` | outside: attribution and coordinate suggestions; advice never blocks |
| `verify` failure revision and hostname | C13 advisory falsification; hostname is provenance |
| `watch --timeout` | outside: process and pipe cleanup |
| `messages --since` | outside: origin timestamps and read filtering |
| `replica`, `replica import` | outside: origin IDs and local issuance order; authority admission is unchanged |
| `rescue`, `resume` | outside: bounded diagnostics and producer-model display |
| `workspace`, `workspace inbox`, `workspace report` | outside: space/debt/provenance display |
| `workspace backlog` | outside: producer models, pending successor display and evidence activity |
| `journal answer` | outside: journal target preflight, amendment or quotation rules; no integration authorization |
| `journal catchup` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal checkpoint` | outside: journal target preflight, amendment or quotation rules; no integration authorization |
| `journal conclusion` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal correct` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal decision` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal dir` | outside: journal lookup, pending availability or presentation; no integration authorization |
| `journal discussion` | outside: journal lookup, pending availability or presentation; no integration authorization |
| `journal doctor` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal events` | outside: journal append-order replay; no integration authorization |
| `journal evidence` | outside: journal evidence append and activity; no integration authorization |
| `journal export` | outside: journal exchange/publication and recovery; no integration authorization |
| `journal feature-request` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal filed` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal handoff` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal import` | outside: journal exchange/publication and recovery; no integration authorization |
| `journal incident` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal inventory` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal lane close` | outside: journal occupancy ownership and renewal; no integration lock |
| `journal lane` | outside: journal occupancy ownership and renewal; no integration lock |
| `journal lane open` | outside: journal occupancy ownership and renewal; no integration lock |
| `journal lane renew` | outside: journal occupancy ownership and renewal; no integration lock |
| `journal later` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal list` | outside: journal lookup, pending availability or presentation; no integration authorization |
| `journal memory` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal note` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal open` | outside: journal lookup, pending availability or presentation; no integration authorization |
| `journal plan` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal position` | outside: journal target preflight, amendment or quotation rules; no integration authorization |
| `journal promote` | outside: journal exchange/publication and recovery; no integration authorization |
| `journal question` | outside: journal target preflight, amendment or quotation rules; no integration authorization |
| `journal questions` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal reattribute` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal retract` | outside: journal target preflight, amendment or quotation rules; no integration authorization |
| `journal review` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal show` | outside: journal lookup, pending availability or presentation; no integration authorization |
| `journal spool` | outside: journal append-order replay; no integration authorization |
| `journal suggest` | outside: journal target preflight, amendment or quotation rules; no integration authorization |
| `journal todo` | outside: journal metadata, planner validation and display; no integration authorization |
| `journal transition` | outside: journal exchange/publication and recovery; no integration authorization |

### Historical executable provenance

Run headings, build revisions, digests, and comparison-table labels identify
actual historical evidence. Rewritten source revisions locate corresponding
source trees; they do not identify the executables used in those runs. Arc
embeds the build commit in its executable, so source-tree equality alone
cannot establish binary identity. Replacing a run's build attribution requires
a rebuilt executable and a fresh run with its own evidence.

| historical revision | rewritten source revision |
| --- | --- |
| `26f6bdc` | `a5f9e03` |
| `1170fb4` | `c9f3ca1` |
| `b320731` | `5858200` |
| `e10d981` | `9464071` |
| `01c618a` | `0e178db` |
| `3c0c537` | `6de12b7` |
| `37b0e72` | `75d5610` |

The historical-revision column preserves the recorded coordinates, including
`1170fb4` (rewritten as `c9f3ca1`) as a lower bound for an installed binary, rather than an exact build.
The four captured SHA-256 values in the results identify the original
executables; no rebuilt executable or rerun is claimed for this mapping.

**Evidence defect:** attributing a captured executable to a rewritten source
commit conflates build identity with source correspondence. The provenance
checks reject substituted run identities, mismatched digest/build pairs,
unpaired historical citations, and missing source mappings across all seven
historical coordinates and all four captured executables. The comparison pin identifies source correspondence;
the captured binary retains its original build revision.

At the `6de12b7` source comparison, every clause was re-sourced against the installed binary's text, compared
with the text a build of arc `01c618a` (rewritten as `0e178db`) prints; every quotation the contract
makes was checked against the new text. The section the review clauses
cite is now "Review coverage and debt".

| clause | re-sourced | change |
| --- | --- | --- |
| C5, C7, C8, C9, C10, C11, C12, C13, C15, C16, C17, C21, C22 | the same passages, under the renamed review section | none; C5's patchset at an unchanged head, C7's several debts, C9's four readings, C12's declaration fields, C16's waivers, C21's earlier non-approvals, and C22's three readings stay open |
| C1 | `arc snapshot --help`, `--contributors` | recording a patchset over another actor's live claim needs declared contributors or `--solo`: a condition on recording, not on authorizing |
| C2 | "Run a change" (closed changes) | a closed change is judged at the head its closure recorded, or its latest patchset's, with neither its branch nor its target read |
| C3 | "Run a change" (`--shape`), "Files" (style precedence), "Exit codes" (11) | the resolved shape is part of the rule: `ff-only`, the built-in, refuses a head behind its target as needing a rebase. Whether the merge's own grounds stand beside it is unsettled; the model reads that they do |
| C4 | "Review coverage and debt" | `review_options` re-quoted; the section's new opening names policy as what requires independence without saying which, so when independence is owed stays open |
| C6 | the same section ("A refused `arc integrate --debt` keeps the debt it declared") | none to the waiver; an imported debt waives only as C24 allows |
| C14 | `arc verify --help`, `--skip-green` | reuse takes only the newest evidence readiness counts; no rule change |
| C18 | "Say who you are" (the commands that record nothing name `check`), "Run a change" (destination declarations pinned to the transition's revision) | none; the destination's actor requirement is read where the integration observes it |
| C19 | "Run a change" (the recorded shape) | the basis names the resolved shape, through the policy; the history written (`fast-forward`, `merge`, `already-contained`) is a Git effect |
| C20 | `arc check --help` (the exit status table), "Pair replica stores" ("Plain integrate refuses there with exit 17") | settled: a check reports `integration-mode` beside the other grounds, and an integration in a store without authority answers for the authority first |
| C23 | `arc check --help` ("in precedence order") | still presentation; the one answer an execution gives is C20's |
| C24, C25, C26 | "Pair replica stores", "Prepare a delivered change", the replica authorization decision | added: foreign review eligibility, provisional integration, and acceptance. No model function realizes them; see "Deferred out of this package" |

The first-parent history since `01c618a` (rewritten as `0e178db`) was read for its effect on the
modelled decision from its messages and public documentation, not from its
diffs:

| commits | subject | effect on the model |
| --- | --- | --- |
| `7584528`, `df9cbb3`, `d9016be`, `2361c7c`, `8b4a2b8` | integration defaults to a guarded fast-forward; layered shape defaults and constraints | modelled: `IntegrationShape` in `Policy`, and `ff-only` owes a rebase where the head is behind. Fixture `ff-only`; the encoding declares the policy's shape, and four named histories reach `ff-only` |
| `5cab4c5`, `4c1c6cf`, `1c3a117` | destination authorization at the transition revision, throughout, and for ready-to-send | C12 and C18 re-sourced; the destination is the target the model observes, so no model change |
| `ee88620`, `dddb7c7`, `cbbe997` | queue preflight of actors and destination authorization | queues are unsupported |
| `c703337`, `f242bf4`, `e192378`, `2f59613` | contribution assertions; implementation attributed to declared patchset subjects; attribution on review snapshots, squash, and rebase over a claim | C1 re-sourced; trailers are advisory and never block, so no model change |
| `f84613a`, `1746e97`, `1cb5f98`, `e040a32`, `2e5cffb` | replica import authorization of publishing origins; receiver-scoped review eligibility | C24, deferred |
| `ac30dd8` .. `dc0896c`, `cc49120` | delivered-change acceptance; checkouts bound to their recording replica | C26, deferred |
| `bb41747` .. `6de12b7` | provisional integration by a replica without authority | C25, deferred; C20's `integration-mode` blocker, modelled as a decision ground. Fixture `authority` |
| `415eeab`, `20f5a96`, `b41bb2c` | a closed change reads its head from its closure; closed change reporting | modelled: `evaluateDeclared` judges a closed change at its latest patchset's head. Fixture `closed` |
| `232acc0` | an external refusal voids a waiver | C9's reading (i), already the model's; `external-over-waiver` agrees |
| `d4a5356`, `2eeceaf` | `--skip-green` keyed by tree, newest evidence only | C14 re-quoted; no change |
| `90ee4cb`, `6a05f31`, `574dadb` | resolving a finding on an integrated change | a later disposition is no verdict and discharges nothing; unsupported, see "Known unsupported semantics" |
| `9286af8`, `86bb243` | `begin` resolves checkout defaults, in place by default | encoding: every replay asks for its worktree |
| `b0f3846`, `dc9d829` | baseline probes in a scratch checkout; brief probe edits and preserved bases | C17 unchanged; brief versions stay unsupported |
| `bca007a`, `0c75dfc`, `2499317`, `bee45d0`, `e1e9e7c` | findings batch fields, the review lock and write order, check exit 6 | no effect on the decision; the encoding's findings already conform |
| the rest | cleanup, changelog, journal, workspace, watch, build revision, tests | no effect on the decision |

For the pin before, `01c618a` (rewritten as `0e178db`), every clause citing the guide or `--help`
was re-sourced against the installed binary's text, compared with the text
arc `e10d981` (rewritten as `9464071`) prints. Each quotation the contract made still stood. The guide's authorization text
is unchanged; what moved is the operator's reading of two of its passages,
which arc `01c618a` (rewritten as `0e178db`) implements, and the integration plan paragraph.

| clause | re-sourced | change |
| --- | --- | --- |
| C1, C2, C3, C5, C7, C8, C10, C11, C12, C13, C15, C16, C17, C18, C21, C23 | the same passages, unchanged | none; C5's patchset at an unchanged head, C7's several debts, C12's declaration fields, and C16's waiver readings stay open |
| C4 | "When no independent reviewer is reachable" and the ruling's amendment | the danger scopes stated: inside the gate (declared, escalated, or undetermined), outside it, uniform where none is declared. When independence is owed stays open; the two readings agree in a uniform repository |
| C6 | "Run a change" ("only when its waiver supplied the approval or let it stand"), the ruling, `arc integrate --help` `--debt` | a debt beside an approval that stands without it, local or external, is out of the basis and still owed |
| C9 | the same section ("never alone on a dangerous path") and the ruling | an external approval never counts alone inside the gate, whatever `forbid_self_approval` says; in a uniform repository it counts alone unless independence is owed. Its four unsettled readings stay open |
| C14 | `arc verify --help` `--skip-green` | reuse is keyed by the tree it answers; no rule change |
| C19 | "Run a change", the integration plan (`arc-integration-plan/1`, `--json`) | the danger determination is the policy's danger scope, without provenance; committed versus uncommitted declaration observation stays open |
| C20 | "Run a change" (`--expect-basis` "never changes the decision"; a moved declaration is a warning when the integration proceeds) | policy motion settled on re-deciding, which the model does not take: see "Open decisions against the contract". Authority before readiness stays open |
| C22 | "The history model" | a discharge never rewrites the basis; no rule change |

The new history-model and context sections, the candidate selection and
promotion commands, and the restated network guarantee ("Every transport
it offers is a file the caller moves") change no clause: the candidate
protocol is outside the contract, except that a promoted patchset is read
as any other, which the scope now says; context relations authorize
nothing; and the network guarantee bears on the sandbox, which already
gives arc nothing to reach.

Every merge since `e10d981` (rewritten as `9464071`) was read for its effect on the modelled
decision from its message and public documentation, not from its diff:

| merges | subject | effect on the model |
| --- | --- | --- |
| `0e178db` (`8a2dc0d`) | external approvals and debt waivers follow the guide | modelled: `DangerScope`, `independenceOwed`, `externalApprovalCountsAlone`; `authorizationFor` asks an external approval before a waiver; coverage owes a debt left out of the basis. Fixtures `external-scope` and `debt-beside-external` |
| `45ee036` (`314fde5`, `cec5ab5`, `8332920`, `6048d44`) | the integration decision as one pure function; `integrate --dry-run --json` and `--expect-basis` | C19 and C20 re-sourced; C20's policy motion settled. The execution channel still compares the dry run's exit and the check beside it, not the printed plan |
| `c955fba` (`63dd9ac`, `9aa275e`, `5a51fa4`) | the history model and the network guarantee in the guide | C22 and the scope re-sourced; no rule change |
| `e2de326` (`2eae58d`, `d2bd6cb`, `6db6971`) | reuse bound to its content tree; unreadable changes isolated in aggregate reads | C14 re-sourced; an unreadable prerequisite cannot authorize, which `Observations.prerequisites` already states as an open one |
| `c5e9abb` (`2f98d87`, `75d5610`) | candidate selection and promotion | the candidate channel, already exercising them; the scope reads a promoted patchset as any other |
| `4acc3ea` (`8f90816`, `cdcbee8`, `70e3f34`, `605775e`) | context relations | outside the contract; the candidate channel's read requirements |

For the pin before `e10d981` (rewritten as `9464071`), `b320731` (rewritten as `5858200`), every merge since `26f6bdc` (rewritten as `a5f9e03`) was read for
its effect on the modelled decision from its message and public documentation,
not from its diff:

| merges | subject | effect on the model |
| --- | --- | --- |
| `c52b3ed`, `5858200` | gate and policy declarations read from the target branch; `target-unreadable` | C12 settled on the target's declarations, and C20 notes that a policy moved on the target moves the target. The model takes declarations as observations and is unchanged. `target-unreadable` has no model ground; see "Open decisions against the contract" |
| `8205a9d` | evidence selected within the applicable key | C14 settled on the model's readings: the newest run under the key decides, and a run from another environment, or from none, hides nothing. No model change |
| `6f90209` | an approval follows a rewrite only when the signature is all that changed | C5 settled on that reading; rewrites stay unsupported |
| `36cf72c` | `docs/` retired; the guide and `--help` are the reference | every clause re-sourced; a clause whose rule the new sources no longer state is unsettled with its readings |
| `dc14af8` | the blocker derivation extracted into a pure module | behaviour-preserving, no effect |
| `8e371c3`, `c9f3ca1`, `5426ee4`, `1ec88e2`, `3352b05`, `4a3cd13`, `d17ec60`, `1f15978`, `9cbd2e0` | the model's own repository, session links, release, toolchain, changelog, workspace reports | no effect on the decision |

Between `df47db0` and `26f6bdc` (rewritten as `a5f9e03`), the model changes were written from the
behaviour each commit's tests and docs state:

| commits | subject | effect on the model |
| --- | --- | --- |
| `e620ea8`, `6d39560` | verdicts decided outside arc; local refusals kept beside an external approval | modelled: `ExternalVerdict` record, `RefusedExternalVerdictStands`, `AuthorizedByExternalVerdict`; a local refusal is checked before the external decision; the `external` fixture and the external-approval mutant |
| `d5e263e`, `c5ab4fb` | gate evidence bound to the environment a probe reports; a failed probe is no identity | modelled: `Declaration.environment`, `Verification.environment`, `Observations.environments`, three coverage constructors; the `environment` fixture and the environment-ignored mutant |
| `a10e865`, `0351cff`, `0773306`, `6f63bb6` | replica pairing and integration authority | modelled at execution: `IntegrationAuthority`, `RefusedAuthorityWithheld`; the protocol that decides who holds authority is an observation, not modelled |
| `f03dc54`, `7b3cdd7`, `1056f41` | operator policy layered with project policy; conflicting gate declarations refused | the model takes the effective policy and declaration set as observations; the gates two layers declare differently are an observation too, refused alone as `RefusedConflictingDeclarations` |
| `0ca2352` | `done` with no gate declared reports a check state | already modelled: no required gate yields an empty gate basis |
| `8828093` | a contribution is recorded ready to send instead of merged | no change to the decision; the effect kind is unsupported |
| `6749ad6`, `7988a6d`, `e291031`, `8e1f3f7`, `f354880`, `c3588a8` | already-contained heads, checkout guards, squash rollback | Git effects, unsupported |
| `dbee729`, `6bc3ec8`, `31c37f2`, `0f87cff`, `51e3f4d`, `b20300a`, `dce3df5` | session identity detection and its reader | no change: identity collapses to the declared/assumed boolean |
| `7cf0642`, `72a9520`, `0abd870`, `11d3cae`, `8d76c6c`, `ce9311a` | bundles, journal exchange, patchset links, store stamps, build | no effect on the decision |
| `fc5801b`, `2309683`, `5e8bac7`, `8e4866c`, `1f567a5`, `2f49188`, `6db63c7`, `78d9873`, `483c542`, `f9fcbd9`, `54c9fe2`, `50eda71` | workspace views, journal locking, docs | no effect on the decision |

## Unsettled design

Points where the model fixes a reading that production or a future slice may
still choose differently. Each is a deliberate choice, not an oversight.

- **Required independence (C4).** The guide requires another author on a
  dangerous path and also permits contributor approvals with
  `forbid_self_approval` off. Whether danger alone requires independence or
  danger and that policy together do remains open. The model takes the
  latter; the effective-author and contributor-fallback rules and the
  danger scopes are settled. The operator's ruling on external approvals
  decides nothing here: it keys an external approval on danger alone and
  leaves a witnessed self-approval where it was.
- **Declaration observation (C19).** The basis records normalized values,
  and the model captures consumed declarations and policy as observations.
  The guide does not say for every layer whether those values came from
  committed files or a checkout including local edits. C12 identifies the
  target as the project source; the operator-layer boundary is still open.
- **Refusal order is presentation.** The semantics of a refusal is the set
  of grounds that stand (CONTRACT.md, C23). `refusals` lists them in a fixed
  order and `decide` names the first, but neither order carries meaning:
  arc's documentation gives each blocker an exit code and derives no
  precedence among them, and the model claims none. Refusals compare as
  sets, which is how the differential compares them. Conflicting
  declarations are the one structural exception, a set of one ground
  because nothing else can be evaluated.
- **A moved head is its own ground.** The model names `RefusedHeadMoved` and
  still evaluates authorization and gates against the recorded patchset.
  Production folds a moved head into approval validity and gate lookup, so
  it reports no valid approval and gates not green instead. The facts agree;
  the vocabulary does not, and the differential's mapping states the
  correspondence.
- **External beside local.** When a witnessed approval and an external
  approval both stand, the model's basis names the witnessed verdict.
  Production records both in its authorization basis where the policy lets
  the external approval count; the coverage channel adjudicates each such
  history.
- **Tree before environment.** Coverage reads the tree before the environment,
  so evidence from another tree in another environment is reported as
  other-tree. Production tests both and reports neither first. The worktree
  sits between them: dirty evidence at another tree is other-tree, and dirty
  evidence at this tree is dirty whatever its environment.
- **A merge nobody evaluated.** The model names it when the head is behind
  its target, a gate is required, and no record of a required gate carries
  the evaluated tree, whatever that record's result. Production reads the
  evidence its gate lookup selects for the evaluated tree; the two agree on
  every history the CLI can record, where no record at that tree is ever
  unreadable.
- **Conflicting declarations stand alone.** Production refuses to check at
  all, so no blocker is reported beside the conflict; the model returns that
  one ground, not every ground, because there is no declaration set to read
  the rest against.
- **Lead-owned integration (C10).** The guide names the lead as owner but
  states no role refusal. It can mean workflow ownership, or an enforced
  lead-only execution boundary. The model takes workflow ownership and has
  no role observation; claims remain advisory under either reading.
- **Missing actor beside withheld authority (C18).** The identity guard may
  refuse before integration is evaluated, or C20's unconditional exit 17 may
  answer first. The model takes the authority first; the differential's
  ordinary invoker is established, so the seeded histories do not decide
  this precedence.
- **Debt kind derivation.** `nothing-read`, `contributor-only`,
  `repair-unread`, and `independent-review` are derived;
  `merge-resolution-unread` is accepted only when declared, because the
  ledger sees a merge resolution and a repair identically. Whether the
  ledger itself should distinguish them is open.
- **Coverage after a repair.** A negative audit fulfils the read and leaves
  its findings open. A repair after that audit starts a fresh obligation in
  the model. Whether the fulfilled read should survive a repair is a policy
  question the model does not answer.
- **Approval beside a later negative audit.** `approved` reports
  whether an independent approving answer exists. An independent approval on
  the shipped patchset makes it true even after a negative audit; the audit's
  verdict remains its own field. Production keeps no such flag: it keeps the
  authorization's verdict unrewritten and the audit verdicts beside it, and
  the coverage channel compares that pair. Whether a later negative audit
  should withdraw the approval flag is open.
- **The binding where several parts fail (C22).** The model judges the
  auditor (model recorded, identities listed, model among them, effort) before
  the work (authors covered, authors read). The documentation lists the
  outcomes without an order. The debt stays open either way, and the coverage
  channel compares only whether it is.
- **A declaration with no why (C21).** The documentation says an
  `ineligible-review` declaration takes why from `--assessment` or
  `--qualifier`; the model refuses one with neither or with no qualifier,
  and the differential does not draw it.
- **A planned debt's identity (C28).** The documentation says only that a plan
  that would declare "names no debt event in `authorization`". The model gives
  it a placeholder identity no recorded debt carries, and the execution adopts
  the event it writes, so a debt declared meanwhile or reused is a move. The
  debts a plan saw join its basis (`debts`), so a debt declared after any plan
  is a move beside an approval it never consumed. As with every moved fact,
  the model stands the execution down where the clause would proceed on the
  rebuilt basis, the open decision recorded under "A decision made earlier
  never changes the integration's (C20)".
- **A waiver "binding only for `owed`" (C27).** Read literally, a waiver that
  bound only after integration would rescue nothing the integration needed.
  The model keeps C6's scope and reads "binding" as the obligation's.
- **Replica boundaries (C24 to C26).** The decision uses receiver eligibility
  observations for review, waiver and rewrite authority. Provisional
  integration, transport and acceptance remain external.
- **Contested verdicts (C8).** Competing tips have no governing approval.
  The model protects current comment-only tips like requests and requires
  separate debt even beside an external approval. The guide names a
  standing request as blocking debt and external approval, and names debt
  as available to approval-only forks. It names neither comment-only tips
  nor an external approval beside approval-only tips.
- **Budget modes (C31).** The model combines a gate's `budget_mode` with
  its layer's `[budget] mode` by the stricter of the two, lets a layer that
  budgets no gate contribute its table mode, and labels an overrun that an
  excuse or a suspension accepts under `advisory` by that basis before the
  advisory one. The guide orders modes across layers but says none of these
  three things.
- **Claim episodes.** A claim's expiry is modelled as a fact about liveness
  only. Stage budgets, staleness, and claim generation are not modelled.

## Open decisions against the contract

Where the model and a settled clause of [CONTRACT.md](CONTRACT.md) answer
differently. Each is recorded here, not repaired, until it is adjudicated as
a model defect or a contract to amend; it then moves to
[Adjudicated](#adjudicated). Where a clause is unsettled, the clause itself
names the reading the model takes, and nothing is listed here.

- **A target that cannot be resolved (C12).** The clause refuses a change
  whose target branch cannot be resolved (`target-unreadable`), since no
  declaration says what it owes. The model has no such ground: its
  observations always carry a target and a declaration set, so a missing
  target cannot be stated, let alone refused. Open until it is adjudicated
  as a model defect or as a fact the model leaves to its observations, as
  it leaves which layer a declaration comes from. No differential history
  deletes the target, so the run cannot show it.

## Adjudicated

- **An implementer's model as an independent read (C4, C22): settled documentation.**
  "Review coverage and debt" states that a read under the model the ledger
  records for an implementer, at any effort, leaves that debt owed,
  regardless of `forbid_self_approval`, and that commit trailers are a
  projection that never supplies a model. Approval authority and independent
  coverage are separate. The model enforces that reading against the ledger's
  coordinate: `implementerModelMatch` reads `Patchset.implementerModels`, and
  the trailer projection answers only C22's assessment binding. The results
  at `3e020e5` and `8d93a6e` retain the historical rows where the model read
  an `Implemented-by` trailer as the implementer's model; the run at
  `6e7f9dfb` agrees. Comparator fixtures require agreement on the retained
  debt, disagreement on its improper discharge, and no obligation where only
  a trailer names the model.
- **Publication selector scope (C29): model defect.** The public "Files"
  passage restricts delta selection to integration and requires every
  publication gate on a changed tree. A `Publication` call to `planGate`
  requires a run even with an excluding complete selector and green source
  evidence. The event-independent draft plan contradicted that clause;
  `selector/publication` rejects that faulty reading.

- **Execution re-decides current readiness (C20): model defect.** An earlier
  decision cannot constrain a later integration. `execute` computes current
  readiness and binds the current policy, target, tree, selected approval and
  gate evidence. A current finding, hold, refusing verdict or failed gate
  refuses; a newer passing run or a loosened policy can permit. The policy-motion
  comparator requires agreement rather than accepting a model-defect exception.
  The execution channel reads `arc-integration-plan/1` and compares C19's plan
  fields after naming replay-created coordinates by their role. Corruption of
  any compared field remains a disagreement. The generators draw declared
  danger without a self-approval ban and undeclared danger after the existing
  history and check-time draws; earlier draws retain their seeded values.
- **Answered dirty evidence (C14): property defect.** Dirt is a refusing fact
  only at the evaluated tree while no newer record under the same gate,
  declaration, shape and environment key answers it. A clean later run can
  make the gate green. `prop_check_time_refuses` counts unanswered dirt; a
  deterministic dirty-then-clean history exercises this boundary.
- **Plan declaration projection (C19): encoding boundary.** The public
  `arc-integration-plan/1` gate rows contain the command, timeout and declaring
  sources. They carry no environment-probe command. The plan comparison checks
  those published fields; the model's gate evidence still requires the
  declaration's observed environment, but the plan JSON cannot independently
  compare the probe command.
- **Plan event coordinates: encoding boundary.** Finding creation emits an
  Arc comment-only verdict as well as the finding, while the model records
  the finding directly. Approval coordinates count the verdicts emitted by
  review steps; finding-only comments do not shift them. The execution plan
  channel classifies the already-known external-beside-local basis difference
  as unsettled only when all other plan fields agree.


Disagreements between the model and the contract, each with its class and
the change that settled it. A model defect carries a fixture that fails on
the model before the fix.

- **Established actors and invoking-checkout policy (C18): model defect.**
  A missing actor could execute under an open policy, and the invoking
  checkout's declared-actor requirement was not an observation. Fixtures
  `missing-actor` and `append-actor` fail on those permissions before the
  guards are added. `execute` reads an observed actor and both declared-actor
  requirements, while readiness reads neither. Assumed established actors
  still execute under open policy, and a declared subject supplies no
  invoking actor. Identity spelling validation stays outside the model.
- **The `ff-only` merged-tree blocker (C3): contract settled.** The guide
  explicitly names `merged-tree-unevaluated` beside `needs-rebase`. The model
  and the `ff-only` fixtures already implement this reading; no side was
  changed to match a differential answer.

- **The integration shape (C3): model defect.** The model owed a rebase
  only where the head conflicts with its target. C3, re-sourced against arc
  `3c0c537` (rewritten as `6de12b7`), has `ff-only`, the built-in shape, owe one wherever the head is
  behind. `Policy` carries the resolved `IntegrationShape`, and
  `evaluateDeclared` owes the rebase under `ff-only` beside the merge's
  grounds, C3's reading (i). Fixture `ff-only`; commit `ccc89cd`.
- **Authority at readiness and execution (C20): model defect.** The model's
  check never read the store's authority, and its `execute` answered a
  refused decision with that refusal. C20 now settles that a check reports
  `integration-mode` beside every other ground and that an integration in a
  store without authority answers for it first. `evaluateDeclared` reports
  `RefusedAuthorityWithheld`, and `execute` refuses for it before anything
  else. Fixture `authority`; commit `ccc89cd`.
- **A closed change (C2): model defect.** The model judged a closed change
  against the observed head and target, so a commit after the closure, a
  deleted branch, or a moved target raised grounds. C2 judges it where it
  closed, reading neither. `evaluateDeclared` evaluates a closed change at
  its latest patchset's head and tree. Fixture `closed`; commit `715307a`.

- **External approvals and debts beside them (C9, C6): model defect.**
  The model let an external approval authorize alone wherever no
  independent review was owed, so on a declared danger path with
  `forbid_self_approval` off, and asked a waiver before an external
  approval, so a debt beside a standing external approval became the
  authorization. The clauses, re-sourced with the operator's ruling, refuse
  the first and leave the debt out of the basis, still owed. `Policy`
  carries the danger scope; `externalApprovalCountsAlone` decides the
  first, `authorizationFor` asks the external approval before the waiver,
  and `coverageAfterIntegration` owes a debt the basis left out. Fixtures
  `external-scope` and `debt-beside-external`; commit `f035283`.
- **Iteration (C11): model defect under the settled guide rule.** Approval
  grounds stood beside iteration. The guide explicitly suppresses
  `no-valid-approval`, so `evaluateDeclared` suppresses approval grounds
  and `expected` suppresses that blocker when a head or patchset ground
  implies it. Fixtures retain failed gates and restore the approval check
  when iteration clears. The differential carries no C11 adjudication.
- **Counted-tree falsification (C13): model defect.** The advisory reading
  required the current declaration and environment. The guide says any
  passing evidence for the gate at the counted tree names a falsification;
  `readGate` uses that scope, leaving gate coverage under its full key.
  Fixtures distinguish another tree from another declaration or environment.
- **Normalized declarations in the basis (C19): model defect.** Declaration
  identifiers did not preserve the normalized values consumed. The guide
  explicitly requires those values. Decision and integration records capture
  each required gate's declaration, and execution compares them when
  rebuilding the basis. The `basis` fixture keeps evidence applicable while
  dropping an environment probe, and detects the changed declaration.
- **Which verification answers a gate (C14): model defect.** `readGate`
  took the newest record for the gate and declaration across every tree,
  so a newer run at tree B hid an older pass at the evaluated tree A, and a
  newer record under another declaration or environment hid a matching one.
  The model keys evidence by tree, declaration, and environment; the newest
  record under the key decides, which is the clause's reading (i) for
  several matching records, and the newest record overall only says why
  nothing answers. Fixture `keyed`; commit `827944b`.
- **Falsification (C13): model defect.** `readGate` read `falsified` from
  the newest record at the evaluated tree, so a later pass naming no
  failure hid an earlier one that did. The model reads it from any
  readable passing record under the key in force; the counted revision is
  read through C14, where two commits with one tree are one evaluation.
  Advisory only; no decision changes. Fixture `falsified`; commit `f945664`.
- **Declared actors (C18): model defect.** `evaluateDeclared` refused an
  undeclared invoker as a decision ground. The clause, from
  `docs/review.md` ("Reading is unaffected"; `integrate` checks before it
  merges), leaves the readiness check alone. `RefusedUndeclaredActor` is an
  execution refusal, raised by `execute` after withheld authority. Fixture
  `undeclared-actor`; commit `a8fdc5c`.
- **The basis (C19): model defect.** `DecisionBasis` named no prerequisite
  closures, and the observations named only the prerequisites still open.
  `docs/changes.md` lists each prerequisite's closure in the authorization
  basis. `Observations.prerequisites` names each prerequisite with the
  closure that integrated it, where one did; the open ones refuse, and the
  basis and the integration record name the rest. Fixture `prerequisites`,
  which the model without the slot does not compile; commit `678c1ad`.
- **Execution rebuilds the basis (C20): model defect.** `execute` compared
  the basis with the observed head, target, tree, and policy and never
  computed readiness again, so a finding opened, a hold set, a verdict
  recorded, or gate evidence superseded between the decision and the
  execution left the plan standing. `docs/changes.md` recomputes readiness
  and rebuilds the basis before merging. `execute` evaluates again; a
  refusal stands down with `MovedReadiness` and its grounds beside the
  observed moves, and a rebuilt basis that differs names each moved slot.
  Permission is still not effect: the plan records nothing, and policy
  motion still stands down, the clause's reading (ii). Fixture `rebuilt`;
  commit `66d15f6`.
- **Debt kinds and the owed review (C21): contract to amend.** The clause
  said the ledger derives neither `merge-resolution-unread` nor
  `repair-unread`. `docs/review.md` defines `repair-unread` in ledger terms
  ("an approved patchset, then authored work nobody read") and reserves
  only the merge resolution for the caller, "because the ledger sees a
  resolution and a repair the same way"; `arc debt --help` says the same.
  The clause now derives `repair-unread` for a patchset with no verdict
  after an approved one, and keeps `merge-resolution-unread` declared-only.
  Its unsettled case narrows to earlier verdicts none of which approves,
  read as `independent-review`: `nothing-read` is defined as no verdict on
  any patchset, so it is no reading there. The model disagreed with both
  texts in different ways — `debtKindFor` derived `nothing-read` after an
  approval, and `reviewObligation` derived `repair-unread` from the absence
  of a change request — and answers to the amended clause through one
  derivation, `derivedKind`, for the debt and the owed review. Fixture
  `debt-kind`; commit `ca8029a`.

## Deferred out of this package

Recorded here so a reader does not read the package's scope as a claim
about them:

- **The candidate protocol.** The proposed challenge/evaluation/selection
  semantics is a separate model in its own component, described under
  [The proposed candidate protocol](#the-proposed-candidate-protocol). The
  existing-authorization model carries none of its rules and cannot import
  it.
- **Replica transport and delivery (C24 to C26).** The scoped projection
  takes origin and admission as observations. The sandbox compares actual
  imports with and without trust or waiver authority. The model has no
  transport validator, staging destination, provisional delivery obligation
  or acceptance transition. Audit selection assumes admitted history.
- **A multi-obligation debt representation.** The single-slot waiver query
  is the production reducer's semantics; a representation carrying several
  obligations would be a different model, not a refinement of this one.

## Gate tiers and selector coverage

C12 and C14 distinguish declaration scope from evidence scope. An omitted
scope on a declaration selects integration and publication. A verification
records one event; the public guide reads a legacy event omission as
integration. `GateReading` reports an
other-event observation separately, and such a record cannot hide the newest
record under the requested event's key.

C29's `planGate` consumes typed selector answers. Only a complete known
selection excluding the required gate, observed delta coordinates, and green
same-event source evidence offer `ReusePassing`. The receipt keeps the gate,
event, source evidence, delta, selector, effective declarations and environment.
It records no passing verification. Delta selection is restricted to
integration; publication checks its complete tier on a changed tree. Missing,
failed, malformed, incomplete, unknown and affected selections require a run. C30's `publicationEvidence`
checks the selected publication tier at the observed branch tree without a
change, patchset or verdict. `publicationAt` also checks a caller's queued
revision against the observed local head.

`test/GateTierFixtures.hs` contains 30 checks for these caller-visible claims.
Deliberate model faults confirm that the fixtures reject event-blind evidence,
ignored declaration event sets and selectors assumed complete: respectively
5, 3 and 6 semantic assertions fail. An unconditional-reuse fault fails all
14 conservative fallback assertions. Publication-selector, ignored queued
revision and improper same-model-discharge faults fail 1, 1 and 2 targeted
assertions. [Model mutant receipts](evidence/repin/8d93a6e/model-mutants.txt)
retain the exact semantic failures. The restored head passes 463 spec checks
and 102 candidate checks. `evidence/repin/gate-tier-replay.py`, run through
`arc-model-sandbox`, exercises event isolation and standalone publication
through the public CLI; it does not build an environment or change Git
identity configuration.

The four existing differential channels keep their historical scope. Their
ordinary gate runs exercise integration with omitted declaration event sets;
they do not generate selectors or publication histories. The bounded replay
covers those event/publication claims separately. Selector execution and
receipt decoding are not compared: the pure fixtures exercise selection
semantics, not the selector process, its timeout or persistence. Warm worktree
preparation is outside authorization; the public guide says preparation is
never gate evidence. No model executable is installed as an operator tool.
Same-model coverage scenarios share the patchset's implementer snapshot with
the debt's production record. A disagreement between those snapshots, or a
range unread at one observation and readable at another, is not generated;
the pure coverage predicate reads the patchset snapshot. C13's advisory
falsification remains separate from coverage and reads any passing evidence
at the counted tree, as its public "any passing evidence" rule states.

### Bounded comparison at `8d93a6e`

The seed `20260907` includes every named history, eight generated histories
per channel, and eight check-time histories for decision, execution and
coverage. [Retained summaries](evidence/repin/8d93a6e/comparison-results.txt)
and the [six public CLI claims](evidence/repin/8d93a6e/publication-replay.json)
record this bounded comparison.

| Channel | Cases | Agreed | Adjudicated | Skipped | Disagreed | Replay failures |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| decision | 74 | 71 | 1 | 2 | 0 | 0 |
| execution | 80 | 75 | 3 | 2 | 0 | 0 |
| coverage | 110 | 106 | 2 | 2 | 0 | 0 |
| candidate | 21 | 15 | 2 | 4 | 0 | 0 |

Adjudicated differences and unsupported cases retain their stated
classifications. The reuse-only candidate supplier-retention defect remains
separate from the event-gate contract. These runs are supporting evidence,
not a proof of equivalence.

## Known unsupported semantics

- **Current external authorization requirements.** C14 documents commit binding
  (and `signature_only`/`role_additions` carry); C10 documents finding
  `resolved --commit` ancestry/patch-id survival and default fast-forward
  auto-stamping shared-history refusals; C31-C45 state budget/raise/total
  timing checks and the busy-host rule (Version 2), baseline retention and full
  publication audits, coverage acquisition, host locks/batches and `--parallel`
  isolated worktrees, bound-run attribution, eligible rewrite acquisition,
  observed/dated review clearance, extents, receipts, atomic landing,
  acceptance execution, write-confinement scope and kernel enforcement, the
  reserved commit-identity guard (`reserved-identity`, exit 21), and Git
  trailer/invariant file reading. They remain absent from the pure input
  vocabulary except the C6/C22/C27/C29/C35/C36 decisions, C31-C33's pure
  budget-suspension and `[budget]` enforcement-key rules (`Arc.Model.Budget`),
  C43's open-change confinement resolution and identity, C45's gate-trailer
  validation and `invariants`/trailer identity, and the review, observed diff,
  survival and landing decisions in C46-C50. Model
  permissions assume those independent requirements succeeded.

- **Planning with `--debt`, and `--expect-basis`.** The model realizes both
  (`planDeclaring`, `executeDeclaring`; C28), pinned by fixtures. No channel
  replays them: the execution channel's dry run takes no debt, and arc names
  what moved in a line of text the differential does not read.
- **A named `--read`, an unreadable range, and the assessment file beyond its
  shape.** The plan never passes `--read`, so the default read is the only one
  compared; arc cannot be made to leave a range unread through the CLI, so
  `authors-unread` and the empty production record are fixtures only; the
  assessment documents the differential writes carry the fields the
  documentation names and nothing else.
- **Binding labels.** Arc keeps the assessment's binding on the audit event;
  the coverage channel reads whether the debt is owed and not which label the
  audit recorded.
- **Review assurance.** `arc query --assurance` is a read-time advisory
  projection that gates nothing, outside the model.

- **Full basis encoding.** The model captures normalized gate declarations
  and policy and references the approving verdict, which carries its
  provisional reason. The execution channel compares the dry run's
  `arc-integration-plan/1`: patchset, head, target, tree, shape, authorization,
  gate evidence, consumed declarations, policy, danger, prerequisites,
  findings and holds after naming replay-created coordinates. It does not
  validate every encoded basis field or raw source document. The policy's
  danger scope represents the determination without its source provenance.
  The coverage channel compares authorization slots, not the full basis.
- **Unresolved counted tree for falsification.** The guide falls back to
  revision when the tree is unresolved; the model observes an evaluated
  tree and cannot represent that fallback.
- **Git effects.** Synthesizing a merged tree, deciding whether it
  conflicts, verifying that a merge commit's tree is the evaluated one,
  closing a change the target already contains, the checkout guards, squash
  rollback, and the reset after a mismatch are outside the model. The head,
  the target, how the two merge, and the evaluated tree are observations;
  the `needs-rebase`, `merged-tree-unevaluated`, and `branch-missing`
  blockers are grounds read from them.
- **Fork branches.** The `fork-branch` blocker is not modelled and has no
  replay: arc refuses to open a change on a fork's branch and refuses a fork
  marker over an open change's branch, so no command sequence puts a change
  on one.
- **A tree that moved during the run.** Production records evidence whose
  worktree changed while the command ran and never counts it. The model's
  verifications carry no such flag, and no plan step can move a tree
  mid-run deterministically.
- **Durability, locking, races, crash recovery.** A pure model cannot
  establish them; they stay independent OS-level tests.
- **Gate declarations beyond the conflict.** Which layer a declaration
  comes from, and how two agreeing layers merge, are not modelled: the model
  takes the effective declaration set, and the names of the gates two layers
  declare differently, as observations.
- **Ledger replay of environments.** Where production evaluates without a
  checkout, evidence carrying any identity counts. The model characterizes
  the live decision, where the identity must be observed here and equal.
- **External change-request findings.** Production carries them on the
  external verdict; the model's external decision carries none, and the
  change request itself is the refusal.
- **Contribution mode.** Whether a permitted integration merges or is
  recorded ready to send is an effect kind the model does not name.
- **Acceptance probes beyond discharge.** The probe decision reads the
  selected brief's base and the patchset's head. Probe declaration edits
  and attestation transport are external. C47 separately observes sibling
  directives in successive brief versions.
- **Actor admission on the execution channel.** The scenario generator
  always invokes integration as a declared actor. The execution comparator's
  generic `StoodDown` requires the check beside a refused dry run to be
  unready. An actor-admission refusal can leave that check ready (C18), so
  this mapping cannot compare such a scenario: a model defect in differential
  representation, outside the generated rows. The separate sandbox replay
  below exercises missing identity without extending that mapping.
- **Provenance categories.** `actor_source` values (`flag`, `env`, `derived`,
  `git-fallback`) collapse to an observed actor and a declared/assumed boolean.
  Identity spellings, harness/session/model validation, and configuration
  parse failures are outside the model; observations carry validated actors
  and resolved append and destination requirements. `require_declared_actor`
  is modelled for the invoker only.
- **Forks, worktrees, retention, bundles, journal, changelog projection,
  replica exchange.** None are modelled; authority is an observation.
- **Queues.** `integrate` over several changes or a tag, its preflight, and
  its projected destinations are not modelled; the model decides one change.
- **The history an integration writes.** Whether it fast-forwards, writes a
  merge commit, or finds the head already contained is a Git effect; the
  model names the resolved shape and the refusal `ff-only` owes.
- **A closure's own head.** The model's closures record no head, so a
  closed change is judged at its latest patchset's head; a closure recording
  another one, such as an asserted integration, is not represented.
- **A closed change's declarations (C12).** arc reads a closed change's
  project gates and policy at the target revision its closure recorded,
  plus the gates its judged head adds, and the target's current ones only
  where the closure recorded no target revision; the operator's layer is
  read as it stands. The model selects no revision: it takes the
  declaration set as an observation. Its closures, abandoned and
  superseded, are exactly the ones that record no target revision, and a
  change the model integrates is never closed for readiness, so the
  closure that pins its declarations to a recorded target revision is not
  represented. The differential closes a change only through an external
  rejection, an abandonment, and hands the model the target's current
  declarations, which is the guide's reading for that closure.
- **Dispositions after integration.** `arc resolve` on an integrated change
  records how a finding stood after it shipped. It is no verdict and
  discharges nothing, and the model records no disposition after an
  integration.
- **Review-map advisories.** `reviewer-behind-final-patchset`,
  `no-independent-reviewer`, and the other advisories are not modelled; they
  never block, and the model's job is the blocking decision.
- **Rebase inheritance, an audit's held roles, and a closure's recovered
  patchset.** C1 and C22 state them; no channel generates them. A mechanical
  replay's inheritance is a recording, and the model reads the recorded
  contributor coordinates rather than replaying Git; the audit's planning
  and orchestration roles are recorded and read by no rule, and the
  differential passes no role assertions; the model's integrations always
  name the shipped patchset, so the closure's recovery of one that recorded
  none cannot arise. They are fixtures and documentation only.
- **Dependency status.** `Observations.prerequisites` names each prerequisite
  and the closure that integrated it; how a chain's readiness is computed is
  not modelled.

## The proposed candidate protocol

A separate model of the candidate protocol. The candidate spec checks it for
consistency and for sensitivity to named faults; the differential's
candidate channel compares it with arc's candidate commands, as
[Comparing arc's candidate commands](#comparing-arcs-candidate-commands)
describes. The spec's evidence below is produced by:

```sh
cabal v2-test candidate-spec --test-show-details=direct --test-options="--seed 20260907 --tests 300"
```

### Separation

The candidate model is the internal library `arc-model:candidate`, whose
only project dependency is `arc-model`, and of it only
`Arc.Model.Identifiers` and `Arc.Model.Observed` are imported. The main
library cannot use it. An `import Arc.Candidate` in an `Arc.Model.*` module
is refused as a hidden package:

```
Could not load module 'Arc.Candidate'.
It is a member of the hidden package 'arc-model-0.1.0.0:candidate'.
```

and declaring the dependency to force it is refused before anything builds:

```
Dependency cycle between the following components:
    library
    library candidate
```

No `Arc.Model.*` module, the `spec` suite, or the scenarios depend on the
candidate component. Two components do: the internal library
`arc-model:candidate-plans`, which holds the candidate plan, what building
it yields, and its generators, and which the `candidate-spec` suite and the
differential share; and the differential executable, whose candidate
channel depends on `arc-model:candidate` and `arc-model:candidate-plans`.
Neither model library depends on the differential or on the plans.

### Structural type invariants

- **Distinct identifiers.** `CandidateId`, `EpisodeId`, `EvaluationId`,
  `ReviewId`, `SelectionId`, `ToolRecordId`, `JournalId`, `ArtifactName`,
  `RepositoryId`, `ContentId`, `PathName`, `VersionId`, and
  `InferenceSource` are separate types, beside the shared ones. A candidate
  is never its tree: registrations compare by `CandidateId`, trees by
  `TreeId`.
- **A registration has no change.** `Registration` carries no change or
  patchset field, so registering an alternative cannot open one; only a
  `SelectionBasis` names a `Destination`.
- **Everything shipped is registered.** `Proposal` names a registration and
  no content of its own, and `shippedTree` is the chosen registration's
  tree. A repair is a `Registration` whose parent is the candidate it
  repairs and whose producers are its authors.
- **A parent is not an adoption.** `Registration.parents` and
  `Registration.adopts` are separate fields. `lineage` follows parents
  only, so `contributorsOf` and `readSatisfaction` never reach through an
  adoption.
- **A reference separates address from observation.** `ContextRef` holds a
  `Locator` and, separately, an `Observed VersionId` and an `Observed
  Extent`. `resolve` goes through the version; an omitted version resolves
  to `VersionUnobserved`, never to the locator's current content.
- **Relations carry their establishment.** `ContextRelation` is a sum of
  `Supplied`, `Read`, `Declared`, and `Inferred`; only `Read` holds a
  `ToolRecordId`, only `Declared` an attributed declarant, only `Inferred` an
  `InferenceSource`. `readSatisfaction` consults `Read` alone.
- **Omitted is not a result.** `EvaluationRecord.outcome` and `.environment`,
  `Observations.target` and `.environment`, reference coverage, and the
  capture a provider reported are `Observed` values; no code path turns
  `Omitted` into a pass, a match, full coverage, or a pin.
- **The reuse policy has no default.** `evaluate` and `refusals` take a
  `ReusePolicy` argument; `Requirements` has no reuse field and the library
  exports no default value. Every basis records the policy it was decided
  under.
- **Selection is validation.** `evaluate :: ReusePolicy -> Requirements ->
  Observations -> State -> Proposal -> Either (NonEmpty Refusal)
  SelectionBasis` takes the choice as input and returns no state. Recording
  it is a separate `record` of `SelectionRecorded`, which touches only the
  selection map.
- **Permission is not effect.** `promote` returns a `PromotionPlan`; only
  `recordPromotion`, given an `Observed` result, writes a `Promotion`.
- **Collection is not permitted by the model.** `collection` answers
  `CollectionRefused root` or `NoRootReaches`; there is no constructor for
  permission to delete.

### Runtime validation

#### Unit fixtures

`candidate-test/Fixtures.hs`, 77 checks:

| fixture | what it anchors |
| --- | --- |
| `equal-tree` | two registrations of one tree share one storage entry; a review of A authorizes A and not B (`ReviewOfOtherCandidate`); B's producer may review A and not B |
| `different-tree` | two trees, two storage entries; either is selectable |
| `selection-immutable` | selecting and promoting leaves every registration as recorded; the basis names the proposal's choice |
| `stale-target` / `stale-evaluation` | a proposal naming an old target is `target-moved`; evidence at another tree, declaration, or environment is refused with the coordinate; a target moved after the decision stands the promotion down |
| `episode` | an episode with no candidate, one with three, and a candidate citing two episodes |
| `expiry` | an expired episode is not live; the selected candidate and its episode record stay rooted; an unrooted alternative is reached by no root; a declared root retains a losing alternative |
| `amended` | a read of the first version resolves to it after an amendment and still meets the requirement; an unversioned reference resolves to nothing; a lost version is unavailable |
| `lead-repair` | the lead's repair is a registration whose parent is the executor's candidate; the lead is among the contributors, the repaired tree ships, and the parent's read answers for it; the lead cannot be the independent reviewer; a review of the parent's tree is stale, and a review of the parent is not a review of the repair |
| `parent-other-contract` | a parent registered under another change's brief, or another version of the same brief, is refused as `ParentOtherContract`; a parent under the same contract is accepted |
| `adoption-drops-producer` | an adoption whose producers miss a producer of the adopted lineage is refused as `AdoptionDropsProducer`, naming it, including the repaired candidate's producer when a repair is adopted; an adoption keeping every producer is accepted and recorded as an `Adopted` relation; the adopted registration is no ancestor, so the adopter's producers are its contributors and the adopted registration's reads do not count; an unknown registration cannot be adopted |
| `reuse` | the same selection is refused under `ReuseNever` (`OtherRegistration`) and permitted under `ReuseOnMatchingCoordinates`; the latter still needs the tree and a recorded environment; review authority is never reused |
| `claims` | a declared reliance, an inference, a supply, an unknown coverage, a partial read, and no read are each their own shortfall; relations stand as record, claim, or inference by establishment |
| `citation` | a declaration citing an unrecorded read is refused; one citing a recorded read is accepted and remains a claim |
| `registration` | a second registration of one identity and an unversioned brief are refused |
| `effect` | a promotion plan records nothing without an observed result |
| `capture` | a rooted reference is retained when pinned, at risk when unpinned or unobserved |
| `unknown` | an unobserved outcome, target, or environment, and no named evaluation, each refuse |
| `every-ground` | a stale target, a failed gate, a changes-requested review, and a declared-only read are all reported, in order |
| `demonstration` | a producer reviewing its own candidate is refused; the contributor-identity fault permits |

#### Properties

Fifteen properties over generated plans:

| property | statement |
| --- | --- |
| registrations immutable | the registrations after every event are exactly the ones registered |
| selection is named | the basis's candidate, target, selector, destination, evaluations, and review are the proposal's |
| review authority | a required review in a basis names the chosen registration and shipped tree, approves, and is by no contributor |
| evidence grounded | every basis evaluation is at the shipped tree, the required declaration, the observed environment, passed, and on the chosen registration unless the policy reuses |
| contributors along the chain | basis contributors are exactly the producers of the chosen registration and of every registration along its parent chain, walked apart from the library's `lineage` |
| contracts and adoptions | every recorded parent shares its child's brief locator and version, and every adopter's producers include the producers along the adopted lineage, after the plan's probe registration |
| unknown never permits | an unobserved target, environment, outcome, or coverage never permits |
| reads are observed | every read in a basis is a tool record of an episode cited along the chosen registration's parent chain, covering the required version and extent |
| target moved stands down | a target moved after the decision refuses the promotion as `basis-moved` |
| roots retain | a selection's candidate, tree, evaluations, brief, and episodes are refused collection |
| expiry deletes nothing | every collection answer is the same with and without episode expiry |
| reuse-never is stricter | whatever `ReuseNever` permits, `ReuseOnMatchingCoordinates` permits |
| unpinned at risk | a retained reference is `Retained` only when its provider reported it pinned |
| reference resolves observed | every read resolves to the version it observed, or reports it unavailable |
| relations by establishment | a tool record stands as a record, a declaration as a claim, an inference as an inference |

#### Mutants

Each must be killed, and each divergence must be of the predicted class.
Decision and write faults draw from every plan; promotion and retention
faults from plans the model permits. The write channel is the answer to
the plan's probe registration, recorded against the built ledger.

| fault | channel | predicted divergence | killed (seed 20260907) |
| --- | --- | --- | --- |
| candidate identity dropped when trees match | decision | permits, different refusal | 2 tests, 9 shrinks |
| decision reused after the target moved | promotion | permits | 15 tests, 11 shrinks |
| contributor identity ignored in selection authority | decision | permits, different refusal | 46 tests, 8 shrinks |
| unknown context treated as complete | decision | permits, different refusal | 1 test, 8 shrinks |
| collection permitted of rooted content | retention | permits | 1 test, 8 shrinks |
| episode TTL expires a retained candidate | retention | permits | 2 tests, 11 shrinks |
| declared context consumed as a read | decision | permits, different refusal | 27 tests, 8 shrinks |
| parent contract ignored | write | permits | 5 tests, 9 shrinks |
| adoption dropping a producer permitted | write | permits | 23 tests, 5 shrinks |

Each shrunk counterexample is the smallest plan exhibiting its fault: an
evaluation of the equal-tree sibling under `ReuseNever`; a target moved
after a permitted decision; B's producer reviewing B; a read with unobserved
coverage; any permitted selection, whose candidate is reached only through
it; an expired episode under a selection; a declared-only reliance; a
probe naming the chosen candidate as its parent under another change's
brief; a probe adopting the chosen candidate with the lead as its only
producer. A mutant that agrees with the model on every generated plan
fails the suite as `SURVIVED`.

#### Generator coverage

4000 plans at seed `20260907`: permitted 529, equal-tree pair 2376,
zero-candidate episode 1927, episode of three 957, expired episode under a
root 693, amended reference 1961, lead repair permitted 105, parent chain
of three registrations 133, recorded adoption 664, divergent reuse policies
51, stale target 509, stale evaluation 593, declared-only read 247, coverage
unknown 224, retained at risk 825, promotion stood down 114. A class with a
count of zero fails the suite by name.

### Open decisions

The owning design leaves these open; the model takes each as a parameter or
reports it unsupported, and states no default:

| decision | treatment |
| --- | --- |
| evaluation reuse across registrations | `ReusePolicy` argument: `ReuseNever`, `ReuseOnMatchingCoordinates` (tree, declaration, and recorded environment equal; an unrecorded environment matches nothing). The `reuse` fixture decides one selection both ways and gets different answers; review authority is outside the policy and never reused |
| provider durable-capture guarantees | an observation per referenced version, `Pinned` or `Unpinned`, or absent; a rooted reference is `RetainedAtRisk` unless pinned, and an unversioned one is at risk as `ReferenceUnversioned` |
| retention budgets for unreferenced history | unsupported: `NoRootReaches` states a reference fact and grants nothing |
| canonical context and manifest encoding | unsupported: locators and versions are opaque identifiers compared for equality |
| initial trace-mapping scope | unsupported: no mapping from source ranges to candidates is represented |
| production core language and packaging | unsupported, and not a question a model answers |

### Unsettled design

Readings the model fixes where the sources do not; each could be chosen
differently. Historical candidate results retain the classifications of the
public documentation at their recorded revisions. At `10b5d87`, the guide
explicitly excludes an evaluation-only supplier and its ancestry from pin
roots. The candidate model retains that supplier; its exact differential
reading is classified as a model defect and deferred outside the gate-tier
authorization change. The model's `collection` follows evaluation references; the documented
production roots follow only the chosen registration, its parents and its
adoptions. Correcting that distinct retention model is separate work.

- **Liveness.** Episode expiry gates no write: a registration may cite, and a
  tool may record a read for, an expired episode. What an expired episode may
  still record is not stated by the sources.
- **An environment where the gate declares no probe.** An evaluation whose
  environment is `Omitted` answers no gate (`EnvironmentUnrecorded`), since
  `Requirements` names a declaration and not whether it declares an
  environment probe. arc takes a candidate evaluation from any environment
  for a gate that declares no probe, as C15 settles for patchset evidence.
  The channel classifies the difference as unsettled; adopting C15 would
  need `Requirements` to carry whether each gate declares a probe.
- **Recording a basis.** `SelectionRecorded` accepts any `SelectionBasis`;
  that it came from `evaluate` is the caller's obligation, as a decision
  basis is in the existing model.

### Decided readings

Readings that `20260928T162921Z-agent-native-vcs-settled-decision.md` in
arc's journal settles, with its amending position, and how the model
states them:

- **What selection authority is.** Who may select is unconstrained and
  recorded. The model keeps the independent review a selection may require
  — bound to one registration and tree, and by no contributor — as
  `ReviewRecord` and `ReviewShortfall`; it is outside the candidate
  contract, as "Review is outside the channel" maps it.
- **Unnamed negative reviews.** A changes-requested review the proposal does
  not name refuses nothing. A candidate-level review is not built, so the
  model requires none: review authority binds to the destination patchset
  after promotion.
- **Repairs.** A repair is a registration whose parent is the repaired
  candidate and whose producers are its authors; the repaired tree ships as
  that registration's tree. A parent shares its child's contract, the brief
  locator and version, or the write is refused as `ParentOtherContract`.
  Content carried into another contract is an adoption, whose producers
  must include every producer along the adopted registration's parent
  chain, or the write is refused as `AdoptionDropsProducer`, naming them.
  The decision names the adopted registration's producers; the model reads
  those of an adopted repair as including the producers of the candidate it
  repairs, since both are contributors to what it ships.
- **Which reads count.** A read requirement is met by reads from episodes
  cited by the chosen registration or by any registration along its parent
  chain; the selector's reads, and an adopted registration's, do not count.

### Comparing arc's candidate commands

`arc-model-differential --channel candidate` replays candidate plans
through arc's candidate commands and compares, in arc's vocabulary: the
refusals of a selection as sets of codes, the recorded basis with
`SelectionBasis`, the promotion with `promote`, the probe registration with
`record`, and every `candidate retire` with `collection`. It runs the named
candidate histories, then plans drawn from the candidate spec's own
generator (`genPlan`, shared through `arc-model:candidate-plans`), each in a
sandbox of `Differential.Sandbox`:

```sh
cabal v2-run arc-model-differential -- --channel candidate [--cases N] [--seed N] [--arc PATH]
```

Every row agrees, is skipped with the reason no command can record it, is
adjudicated in a class somebody read and named, or disagrees. A disagreement
nobody has classified, or a replay that broke, fails the run.

#### Review is outside the channel

`Requirements.independentReview` is `False` in every production-mapped
plan, and `ReviewRecord` and the review shortfalls are outside the candidate
channel: production records no candidate-level review. Review authority
binds to the destination patchset after promotion, which records a new
patchset, so a changes-requested verdict on an earlier patchset does not
block promoting a repair.

#### The mapping

The encoding (`Differential.Candidate.Encoding`) walks the model's own
`buildEvents` and maps each event to the one command that records it, so the
replay records exactly the ledger the model answers for. The fixture gives
the model's symbolic coordinates their arc meanings: the destination is the
change `work`, whose brief is `briefRef`; `otherBriefRef` is the brief of a
second change, `other`; context at `briefLocator` and `briefFirst` is the
file `contract.md` at the revision the brief is based on; a tree is a tree
holding the fixture and a file naming it; a declaration is a gate command
naming it, committed on the target before the runs and the selection that
consume it; an environment is what the gate's probe prints.

| model | arc |
| --- | --- |
| `EpisodeOpened e` | `arc claim work` as an actor named after `e`, then `arc release-claim work`; the episode is the claim's `claim_id` from `arc status --json` |
| `Registered r` | `arc candidate register --id r.candidateId --tree <tree> --brief work\|other --producer … --parent … --adopts … --episode <claim>…` |
| `Read t` (`ToolRead`) | `arc context read --subject <registration> --episode <claim> --record t.record --path contract.md --digest sha256:<bytes read> --at <base>`, with `--whole` for `Whole`, `--lines a-b` for `Lines a b`, neither for an omitted coverage. The subject is the first registration along the chosen registration's parent chain that cites the episode |
| `Declared d` | `arc context declare --subject d.candidate --cites\|--relies-on\|--considers --path contract.md --at <base> [--citation]` as `d.declarant` |
| `Observations.captures` | `arc context capture --record <each read of the version> --pinned\|--unpinned` |
| `Judged j` | `arc candidate judge j.candidate --rejected\|--superseded-by` as `j.declarant` |
| `EvaluationRecorded e` | the gate declared as `e.declaration` on the target, then `arc candidate verify e.candidate` as `e.evaluator`, `PROBE_ENV` set to `e.environment` (unset when `Omitted`) and `GATE_FAIL` set for `Failed`; `e.evaluationId` is the printed `evaluation: <event>` |
| `Requirements.gates` | `.arc/gates.toml` on the target at the selection, declaring `build` as the requirement's declaration, with an environment probe |
| `Requirements.reads` | `arc brief work --must-read <base>:contract.md[:a-b]` |
| `ReusePolicy` | `[candidates] evaluation_reuse = "never"` or `"matching-coordinates"` in `.arc/policy.toml` |
| `Observations.target` | the target's head when the selection is asked |
| `Observations.environment` | `PROBE_ENV` of the selection; unset when `Omitted` |
| `Proposal` | `arc candidate select --chosen --into work --target <head> --evaluation <event>… --rationale` as `proposal.selector`; a proposal target other than `targetNow` is the head before a commit on the target |
| `SelectionBasis.selectionId` | `candidate-selected` event id (named, not compared) |
| `.chosen` | the registration whose `arc candidate show --json` lists the selection |
| `.destination.change` | `.selections[].destination` |
| `.target` | `.selections[].target` |
| `.tree` | the chosen registration's `tree` |
| `.gates` | `.selections[].evaluations[]`: `gate`, `event_id`, and the evaluation's registration as `candidate_id` |
| `.reads` | `.selections[].reads[]`: `requirement.path@requirement.revision`, `requirement.extent.kind`, `record` |
| `.reuse` | `.selections[].reuse` |
| `.contributors` | `.selections[].contributors` |
| `.selector` | `.selections[].selector` |
| `.review` | outside the channel |
| `promote` permits, effect observed | `.selections[].status` `promoted`, `patchset_id` `ps-01` for `Destination.patchset` 1, and `refs/arc/candidate-promotion/<candidate>/<selection>` holding `.selections[].revision` |
| effect not observed | a dirty destination checkout, which the promotion refuses before any effect: status `unpromoted` |
| `RefusedBasisMoved` | the effect refused as above, a commit on the target, then `arc candidate promote <selection>`: `basis-moved`, status `unpromoted` |
| `collection` `CollectionRefused` | `arc candidate retire` exits 1, `rooted-candidate`, naming the selection or promotion |
| `collection` `NoRootReaches` | `arc candidate retire` exits 0, `retired` |

The refusals, as the codes `arc candidate select` leads its refusal lines
with, and `arc candidate register` its error:

| model | arc code |
| --- | --- |
| `RefusedUnknownCandidate` | `unknown-candidate` |
| `RefusedTargetMoved` | `target-moved` |
| `RefusedEnvironmentUnobserved` | `environment-unobserved` |
| `RefusedGate _ []` | `no-evaluation` |
| `EvaluationUnrecorded` | `unrecorded` |
| `OtherRegistration` | `other-registration` |
| `OtherTree` | `other-tree` |
| `OtherDeclaration` | `other-declaration` |
| `EnvironmentUnrecorded` | `environment-unrecorded` |
| `OtherEnvironment` | `environment-other` |
| `OutcomeFailed` | `failed` |
| `ReadPartial` | `partial` |
| `ReadCoverageUnknown` | `unknown-coverage` |
| `OnlyDeclared` | `only-declared` |
| `OnlySupplied` | `only-supplied` (skipped: see below) |
| `NotRead` | `not-read` |
| `RefusedBasisMoved` | `basis-moved`, from `arc candidate promote` |
| `DuplicateCandidate` | `duplicate-candidate` |
| `NoProducers` | `no-producers` |
| `UnknownParent` | `unknown-parent` |
| `UnknownCandidate` of an adoption | `unknown-adopted` |
| `ParentOtherContract` | `parent-other-contract` |
| `AdoptionDropsProducer` | `adoption-drops-producer` |
| `UnknownEpisode` | `unknown-episode` |
| `CitationUnresolved` | `unknown-citation` |
| `DuplicateToolRecord` | `duplicate-record` |

`RefusedTargetUnobserved`, `OutcomeUnknown`, `OnlyInferred`, and
`RefusedNoIndependentReview` have no arc code; their plans are skipped or
their fields set aside. `BriefUnversioned`, `DuplicateEpisode`, and the
duplicate and unknown refusals of evaluations, reviews, selections, and
promotions have none either: arc versions every brief, names its own
events, and refuses those writes by construction. arc's
`reuse-policy-undeclared`, `candidate-retired`, `destination-other-contract`,
and `destination-closed` have no model ground; the fixture always declares
the policy, retires only after the selection, and selects into the brief's
own change, so no plan meets them.

#### Outside the channel

Set aside before the model answers, for every plan alike, and counted per
run:

- **Review** (`ReviewRecord`, the review shortfalls,
  `Requirements.independentReview`): outside the candidate contract; review
  authority binds to the destination patchset after promotion.
- **Declared roots**: arc builds none; its roots are selections and
  promotions, which is all its guide names.
- **Episode expiry**: arc holds one live claim per change, so every episode
  is released before the next opens; liveness gates no write in either.
- **A later version of read context**: it changes only what a reference
  resolves to, which no arc command reports for a candidate.
- **An inference or a supply nothing requires**: arc records neither for a
  candidate, and no compared answer rests on one.
- **Retention risk** (`retention`): arc reports a read `at_risk` in
  `candidate show` whether or not a root reaches it, and the model answers
  risk only for what a root retains. Capture reports are recorded; the
  answers are not compared.

Skipped, the plan unrecorded, when a plan needs:

- **An unobserved target**: arc reads the target at every selection.
- **An unknown outcome**: arc records the result of every gate run.
- **An evaluation at a tree its registration does not name**: arc runs a
  candidate's gates at its own tree.
- **`only-inferred`**: arc records no inference a read requirement could
  rest on alone.
- **`only-supplied`**: arc's supplied context is the contract's own plan or
  opening artifact, never context supplied to an episode.

#### Classified readings

A disagreement is adjudicated only when arc's answer is, field for field,
the model's under the fewest readings that explain it, the plan otherwise
unchanged.

| reading | class | how it shows |
| --- | --- | --- |
| a gate that declares no environment probe takes a candidate evaluation from any environment, as C15 has such a gate take patchset evidence; the model binds every evaluation to a recorded environment | unsettled | the named `candidate-environment-unprobed` history: the model refuses `environment-unrecorded`, arc selects and promotes, exactly as the model does for the evaluation run in the observed environment |
| a selection and a promotion reach the chosen registration and what its parents and adoptions carry, not the registration whose evaluation the selection relies on | model defect at `10b5d87`; historically unsettled | under `matching-coordinates`, an equal-tree sibling's evaluation answers; the model refuses to collect the sibling, arc retires it, and every other answer agrees |

arc keeps a promotion at `refs/arc/candidate-promotion/<candidate>/<selection>`.
The model names no ref, so this is no disagreement with it; the channel
checks the ref holds the promoted commit. A name under
`refs/arc/candidate/<id>/` would be refused by Git beside the pin
`refs/arc/candidate/<id>` itself (`'refs/arc/candidate/c1' exists; cannot
create 'refs/arc/candidate/c1/promotion-s1'`).

#### Results at arc `37b0e72` (rewritten as `75d5610`)

`arc 2026.9.29` built from arc's `agent/work-history/candidate-selection`,
whose head was `37b0e7274f772b03e8dbe9a9be4725536bffacfe` (rewritten as `75d561037205db74feea3f14d3d9713c3bde111d`) at the run,
binary SHA-256
`0887bd220854e3e9c75fc73ab463ee336171387f8f1091b61d60ddc62c9eeeea`,
selected with `--arc`, seed `20260907`, the compiled-in heap cap.

| run | cases | agreed | adjudicated | skipped | disagreed | failed |
| --- | --- | --- | --- | --- | --- | --- |
| default: 13 named + 60 generated | 73 | 47 | 3 | 23 | 0 | 0 |
| `--cases 240`: 13 named + 240 generated | 253 | 165 | 3 | 85 | 0 | 0 |

The three adjudications at the default are `candidate-environment-unprobed`
(probe-less gate) and `candidate-sibling-evidence-reused` and
`candidate-generated-12` (what a root reaches); the 240-case run finds no
other. The default run's 23 skips are 8 unobserved targets, 6
`only-inferred`, 4 evaluations at another tree, 3 `only-supplied`, and 2
unknown outcomes; review was set aside in all 73 plans, episode expiry in
34, a later context version in 32, declared roots in 19, and an unrequired
inference or supply in 1. The rows that did not object exercised: 21
selections, 12 promoted, 5 promotions refused `basis-moved`, 4 left
unpromoted; refusals `target-moved` 4, `environment-unobserved` 4,
`no-evaluation` 4, `other-tree` 4, `only-declared` 4, `other-registration`
3, `failed` 3, `partial` 3, `other-declaration` 2, `unknown-coverage` 2,
`environment-unrecorded` 1, `not-read` 1; probe registrations accepted 15,
refused `parent-other-contract` 10 and `adoption-drops-producer` 5; a
retirement refused in 21 rows and permitted in 50. No plan the generator
draws reaches `duplicate-candidate`, `unknown-episode`, `unknown-citation`,
or `unrecorded`.

No Rust defect was observed, so none was filed in arc's journal. The
decision, execution, and coverage channels, run at their defaults against
the same binary, summarize as at `e10d981` (rewritten as `9464071`): decision 169 cases, 148
agreed, 7 adjudicated, 14 skipped; execution 175 cases, 130 agreed, 31
adjudicated, 14 skipped; coverage 180 cases, 161 agreed, 5 adjudicated, 14
skipped; none disagreed or failed to replay, and every adjudication is one
of the classes recorded there.

## Re-pin at b405104a

The comparison source is the clean installed build
b405104a7fc6758afa0ffd9ff0fc538eb6c02b9b. Public text and recursive help,
including every guide route, are retained in
[evidence/repin/b405104a](evidence/repin/b405104a). The old text is the
retained 6e7f9dfb capture; no arc implementation was read or rebuilt.
The current README is not available through the binary interface and is
not asserted identical to the old README.

### Contract classification before implementation

The documentation settles C31 to C38's budget, raise, base-pass, coverage,
admission, bypass, batch and attribution rules. C14 additionally documents
commit binding; C39 to C42 cover role-addition carry, clearance/extents,
atomic landing and external execution boundaries. These are authorization
requirements even when their implementation lies outside this pure model.
Each clause names that boundary rather than converting a duration, host
lock, retained Git object or session recording into a fabricated observation.

The old planGate accepts a complete selector answer without proof that it
acknowledged the entire request. C29 at this revision explicitly requires
that acknowledgment: this is changed arc semantics, not a reason to infer a
rule from arc code. The model's input and decision will represent it.
Likewise ordinary debt discharge now excludes comment-only reads and audits
with ineligible assessments; the old model counted both in ordinary coverage.
C22 settles that change directly from the guide and audit help. C35/C36 add
representable not-admitted and bypass observations. No timing, baseline,
batch, dispatch, ladder or filesystem acquisition is inferred from them.

### Findings for arc's public documentation

These findings belong to arc but are recorded here under the instruction not
to write arc's repository, ledger or journal. They are not silently adjudicated.
Exact sentences refer to the captured topic/help text.

1. **An assessed verdict clearing ineligible-review (C22, unsettled).**
   The exact competing sentences are in CONTRACT.md C22, sourced from
   debt-obligations and debt-recovery. The former admits a clearing
   assessed verdict, the latter requires an audit. The model retains the audit
   reading and has no verdict-assessment input.
2. **Candidate verification exit status (C42, unsettled).**
   Candidate verify help: "Exits 0 when every gate run passes and 1 otherwise."
   Guide gates: "A command outcome remains pass in the ledger even when its
   run_ms exceeds the budget in force." The same topic says:
   "Every path that accepts gate evidence judges it against the budget in force:
   verify, status, integrate, accept, land, candidate selection and promotion,
   and publication." The help does not say whether "passes" is raw outcome or
   current budget acceptance, and the accepting-path list omits candidate
   verification while guide candidates says "Execution and selection judge
   timing against the effective budgets in" the gates topic. Retain
   the execution-budget requirement and leave this CLI exit interpretation
   open; the candidate model has no durations.
3. **The boundary page denies the ladder's judgment (C40, unsettled prose).**
   Guide boundaries: "arc never scores the coordinates a debt records,
   joins them against a roster, or orders two models against each other."
   Guide debt-clearance: "With an applicable ladder, arc owns capability."
   It also says "Findings eligibility requires the reader rank to meet every
   agent author's floor." A global denial and the explicit assessed-policy
   exception do not agree. The contract scopes the old ordinary rules and
   states assessed clearance separately; no ladder is modeled.
4. **Danger and policy-off self-approval (C4, inherited unsettled reading).**
   The exact competing sentences remain in C4, sourced from debt-review
   and debt-recovery. Danger alone versus danger plus policy remains the
   existing choice; the model retains the latter. An explicit debt still
   supplies the separate permitted route and does not settle self-approval.

### Modeled changes and negative controls

C35/C36 add a third raw gate observation, not-admitted, and a bypass execution
kind. A newest matching not-admitted observation prevents fallback to an old
pass. A bypass is not an execution, answers no failure, and cannot hide a
real pass or failure. C29 compares the typed acknowledged delta and complete
gate inventory with the current request before offering reuse. C22 excludes
comment-only judgments and explicitly ineligible ordinary audits from debt
standing and coverage; auditDischarges also requires an independent later read
of the shipped revision rather than unconditionally clearing ordinary debt.

Nineteen targeted checks and five properties (300 deterministic examples each)
name these claims. Five actual source mutants fail for their predicted
semantic reason: admission treated as pass, bypass treated as execution,
acknowledgment ignored, comment upgraded to judgment and ineligible assessment
ignored. The runner restores every source in a finally block;
[model-mutants.txt](evidence/repin/b405104a/model-mutants.txt) retains the exact
failed assertions. These are semantic rejections, not compiler failures.
At the restored model, both suites passed: 494 spec checks and 102 candidate
checks. The candidate model's structural rules are unchanged.

Commit binding, path/coverage identity acquisition, budget/time/total/raise
judgments, baseline retention, host batches/locks, completed-dispatch derivation,
observed identities, dated elections/ladders, assessment/2 and author effort
binding, extents, receipt ingestion, role-addition byte validation and atomic
landing remain unrepresented or external as each contract clause states.

### Replay encoding findings

Before updating the replay, decision and execution each had seven new differing
rows. Three were generated-4, check-time-4 and check-time-10: the scenario
explicitly requests another execution, but the CLI call omitted the explicit
rerun switch, so the current default reused an earlier pass. This is an encoding
defect exposed by changed documented reuse defaults (C14), not a model/arc
semantic repair. The encoding now asks for rerun only when that binary's public
help advertises it, preserving older-baseline compatibility. The retained
publication replay had the same explicit-failure trigger and requires the same
correction.

The other four rows, target-behind-evaluated, ff-only-behind-evaluated,
generated-2 and check-time-55, assume an observed probe identity when no clean
evaluated-content checkout remains. The first, second and fourth need the
discarded merge checkout; generated-2 closed and then moved its branch, leaving
no clean checkout of the closed head. C15/C42 now explicitly require that content.
This is an observation encoding difference. Its adjudication omits only the
probe identity and compares the entire rebuilt refusal answer, readiness,
dry-run plan and authority exit. Seven comparator assertions preserve the exact
difference and reject unrelated blockers, readiness and authority changes.
Neither arc nor the model was changed to match these rows.

### Results at b405104a

Seed 20260907, each channel at its defaults: 60 generated histories, all named
histories, and 60 additional check-time histories except on candidate.
The copied executable retained its captured digest. Every arc/git child ran
through Differential.Sandbox, with roots under the requested cache scratch.
Each channel exited 0. These results compare with the retained prior-pin
summaries; no old executable was retained or rebuilt, so this is not a new
two-executable baseline run.

| channel | cases | agreed | adjudicated | skipped | disagreed | failed replay |
| --- | --- | --- | --- | --- | --- | --- |
| decision | 181 | 158 | 10 | 13 | 0 | 0 |
| execution | 187 | 154 | 20 | 13 | 0 | 0 |
| coverage | 222 | 204 | 5 | 13 | 0 | 0 |
| candidate | 73 | 47 | 3 | 23 | 0 | 0 |

Every mismatch is retained with its exact expected and actual answers in
[classified-rows.txt](evidence/repin/b405104a/classified-rows.txt).
No mismatch is silently counted as agreement.

| mismatch | classification | decision | execution | coverage | candidate |
| --- | --- | --- | --- | --- | --- |
| committing target declarations/policy also moves the target | encoding/model replay representation, C12/C3; inherited | 6 | 13 | 0 | 0 |
| no clean evaluated-content checkout can supply the assumed probe observation | encoding/observation boundary, C15/C42; documented arc change | 4 | 4 | 0 | 0 |
| external approval retained beside a witnessed approval | unsettled authorization consumption, C9; inherited | 0 | 3 | 4 | 0 |
| declared-actor policy refuses the model's assumed reviewer event | encoding/model replay representation, C18; inherited | 0 | 0 | 1 | 0 |
| selection roots a reuse-only evaluation supplier in the candidate model | candidate model defect, inherited; candidate-sibling-evidence-reused and candidate-generated-12 | 0 | 0 | 0 | 2 |
| candidate model demands an environment even with no probe | unsettled candidate contract; candidate-environment-unprobed | 0 | 0 | 0 | 1 |

The four new observation rows are target-behind-evaluated,
ff-only-behind-evaluated, generated-2 and check-time-55 on both decision and
execution. Their exact extra gate refusal is classified above. Three other
initial differences on each channel (generated-4, check-time-4, check-time-10)
were the explicit-execution encoding defect; rerun now performs the history
requested, and the answers agree. The before answers remain in
[before-classified-rows.txt](evidence/repin/b405104a/before-classified-rows.txt).

The retained prior-pin comparison used the same decision/execution/coverage
counts, with 162/158/204 agreed and 6/16/5 adjudicated, respectively.
The four clean-content observation cases account for the current shift from
agreement to adjudication on decision/execution; coverage's counts are unchanged.
The candidate channel retains its own structural comparison and known readings.

The 13 skips per ordinary channel are unchanged: 6 unreadable records the CLI
cannot create, 6 findings without a verdict, and 1 dirty run against a merge
that arc evaluates in its own clean checkout. Candidate skips are 8 unobserved
targets, 4 evaluations at a registration's other tree, 6 inferred-only reads,
3 supplied-only reads and 2 unknown outcomes. All remain explicit coverage limits.

The retained publication replay passed 6/6 claims, including the deliberately
executed later publication failure. The additional modeled-change replay passed
8/8: successful execution, retained not-admitted, no old-pass fallback, retired
bypass refusal, no gate waiver from debt/bypass, comment-only debt standing,
ineligible-assessment debt standing and discharge by an independent negative
audit. These are public-CLI sandbox replays, not inferred implementation claims.
Selector acknowledgment is exercised by pure properties and an actual faulty
source variant; selector-process persistence and wire decoding are not compared.

The old auditDischarges helper also unconditionally marked ordinary debt clear
without checking independence, revision or chronology. This is a model defect
against C22's existing later independent shipped-read requirement, visible in the
removed unconditional branch. The helper now applies those preconditions with
the changed judgment/assessment bars. Historical authorization remains separate.

### Documentation findings and acceptance boundary

The five findings, including exact competing sentences, source routes and the
retained readings, are collected in
[documentation-findings.md](evidence/repin/b405104a/documentation-findings.md).
D1 (assessed verdict versus audit-only discharge), D2 (candidate verify raw-pass
exit wording), D3 (global denial versus ladder capability), D4 (inherited danger
versus policy-off self-approval) and D5 (which eligible /2 answer refuses a debt)
remain open. Nothing was filed into arc's repository or journal under this task.

The complete guide diff contains 89 hunks, each indexed and classified in
[authorization-index.md](evidence/repin/b405104a/authorization-index.md).
The full recursive help diff preserves all changed sentences and options;
command-passages.diff is an additional inspection view with shared global
option blocks omitted. C1/C4/C6/C12-C15/C18-C22/C27/C29/C30 and C31-C42 state
the represented rules and the limits of the model separately. Existing unsettled
readings remain open; the report never treats a quiet comparison as proof of
unmodeled duration, host, filesystem, replica, ladder or landing behavior.

The required build passed with tests enabled and one job. Both test suites
passed, 501/501 spec checks and 102/102 candidate checks, under their compiled
1 GiB heap caps; cabal ran with the same cap. Five source mutants failed their
predicted semantic assertions before restoration. Exact commands and result
summaries are in [gate-results.txt](evidence/repin/b405104a/gate-results.txt).

This episode completes local implementation and comparison only. The change
remains on arc/repin-gate-budgets in its retained worktree for the lead's review;
it was not pushed, integrated or installed. The owned cache scratch and newly
created dist-newstyle build output are removed after verification. The complete
public text, result summaries, classified answers and replay/mutant drivers stay
under evidence/repin/b405104a. Future integration, independent review and the
documented unrealized protocols remain outside this stopping point.

## Re-pin at 35f9501d

The comparison source is the clean installed build
35f9501d9c17d1fcd46a3b49bec19310aa55c179. Its guide, every route and its
recursive help are retained in
[evidence/repin/35f9501d](evidence/repin/35f9501d), with their complete
difference from the retained b405104a capture. No arc implementation was read
or rebuilt; the current README is not available through the binary interface.

The installed arc moved twice during this work, and each comparison names the
build it ran against:

| build | SHA-256 | public text | comparisons run against it |
| --- | --- | --- | --- |
| 510e3f0a680bbc5252a28bbd23fee268f7bff4ab | 47bdf645e5c1e3d5cf776f8a171c506d9c8b8bff7ed43e0e55b4ce882d179e70 | first capture; the source of every contract change but C31's waited-CPU condition | reserved-identity before run, the corrected four-channel run, modeled-change replay ([at-510e3f0a](evidence/repin/35f9501d/at-510e3f0a)) |
| 12dd52f5d003434fa07eb77908ea26af3c39af9d | ac51e4b124db738bd4f4112921a3738d99fc35814e3fbd535de6670b911f358a | one `change-gates` paragraph differs from 510e3f0a ([diff](evidence/repin/35f9501d/topics.from-510e3f0a.diff)) | all four channels and all three replays ([at-12dd52f5](evidence/repin/35f9501d/at-12dd52f5)) |
| 35f9501d9c17d1fcd46a3b49bec19310aa55c179 | 85edecfeefc5ba8239bcad5248aff7e890036551bac9ad1d83b593cd8aaac884 | byte-identical to 12dd52f5: guide, every route, index, overview and 240 help surfaces | the results below, all three replays and the source mutants |

### Contract classification before implementation

Each changed sentence that states what integration, landing, promotion,
publication or acceptance permits or refuses is classified hunk by hunk in
[authorization-index.md](evidence/repin/35f9501d/authorization-index.md).
By family:

| family | clauses | boundary |
| --- | --- | --- |
| busy-host excuse, references, retirement, waited-CPU condition, format 12 | C31, C32 (unexcused raise evidence), C33 (no excused baseline) | outside: durations, instruction counts, CPU shares, host shape and store formats are not observations; the model's raw pass assumes the budget judge accepted |
| write confinement | C43, C12, C14, C34 | modeled: a declaration's roots and `required` flag are part of the shape evidence answers; outside: scope resolution, launch refusals, root validation, layering, kernel enforcement, fallback |
| reserved commit identities | C44 | documented, unrealized: commit addresses are Git object bytes the model's patchset does not carry |
| debt settlements D1, D3, D4, D5 | C22, C27, C40, C4, C21 | modeled: an assessed verdict on the shipped patchset clears ineligible-review and an ineligible assessment on a verdict leaves ordinary debt owed (D1); C4's danger-and-policy reading is now the documented one (D4); C21's /1 refusal without review_clearance is unchanged (D5); C40's ladder judgment stays unrealized (D3) |
| candidate verify exit (D2) | C42 | settled; outside the candidate model, which judges no durations |
| integrate's target check | C20 | settled as a basis that differs; the model decides readiness and plan from one observation set, so they agree by construction and the race is outside |
| budget rule wording | C31, C32 | settled; the removed-gate route changes no acceptance. "Enforcement keys" replaces "when that table exists" undefined (E1) |
| preparation outside gates, the advisory landing budget, `arc gates init` and `measure`, journal workbenches and bindings, run-time guide topics, Git launch counts, Git environment scrubbing and configuration health | none | outside: each is a report, diagnostic, advisory or tool that confers or removes no permission; the landing budget "never changes acceptance" |

### Findings for arc's public documentation

The b405104a findings D1 to D5 are all closed by the new text; the exact
settling sentences and E1 to E6 are in
[documentation-findings.md](evidence/repin/35f9501d/documentation-findings.md).
The `ineligible-review` help sentence "arc never derives it", which disagreed
with assessed derivation at b405104a, now agrees with the guide. New findings:

1. **E1 (C31).** "Enforcement keys" in a `[budget]` table is undefined; a
   table holding only `raise`, `raise_per` or `exclude` required every budget
   at b405104a and may not now.
2. **E2 (C43).** Whether a change head's own `[confine]` governs its commands
   before it lands, against "Project commands run under the committed
   destination's declaration", and what a widening head does.
3. **E3 (C44).** `arc check` names no blocker for a reserved commit, so a
   patchset recorded before the guard can read ready and be refused by
   `integrate`; "recorded patchsets" does not say which are checked.
4. **E4 (C22).** A verdict can clear an ineligible-review debt only if it is
   recorded after the declaration; the guide does not say a debt declared at
   integration cannot be answered that way. arc refused `arc review` on an
   integrated change ("event is open-only") in the replay.
5. **E5 (C20).** The target-check sentence lives only in the `ARC_TRACE`
   coverage paragraph of `identity-options`; no route names its refusal.
6. **E6 (C31).** The waited-CPU condition is part of the rule ("beyond 5%
   less is not excused"; "only with" in `gates` states necessary conditions),
   but it is stated only in `change-gates` among the rule's limits: `gates`
   lists the rule without it, `gate-costs` does not mention it, and no route
   names the rule's version.

### Modeled changes and negative controls

`Declaration` and `DeclarationShape` carry the effective confinement, so
evidence under other roots, another `required` flag, or no confinement does
not answer a confined declaration, and a newer pass under another
confinement hides nothing. `Verdict` carries routing's assessment;
`assessmentBinding` takes the reader's model so a verdict binds exactly as an
audit does, and `verdictClears` lets the newest clearing audit or verdict on
the shipped patchset answer ineligible-review in `debtStanding` and coverage.
A verdict carrying an ineligible assessment no longer discharges ordinary
debt; approval authority is unchanged.

Sixteen targeted checks and two properties name these claims. Four source
mutants fail for their predicted semantic assertions against the pinned
model: confinement dropped from identity, the former audit-only reading,
verdict binding ignored, and an ineligible verdict discharging ordinary debt;
[model-mutants.txt](evidence/repin/35f9501d/model-mutants.txt) retains the
failed assertions. The runner restores every source in a finally block.

### Replay encoding findings

arc refuses snapshots of commits authored or committed under reserved domains
(C44), and every replay committed as `tester@example.invalid`. Against
510e3f0a, before any correction, all 551 ordinary replays failed at their first
snapshot (decision 168, execution 174, coverage 209) and the retained
publication and modeled-change replays stopped the same way; the candidate
channel, which records no snapshot, was unaffected.
[before-results.txt](evidence/repin/35f9501d/at-510e3f0a/before-results.txt)
keeps the counts and refusal. This is an encoding defect exposed by a
documented arc change: replays now commit as `tester@arc-model.internal`, in
the private-use `.internal` domain outside arc's reserved set. Neither arc nor
the model was changed to match. That differential "before" run is also the
replay evidence for C44's snapshot refusal.

### Results at 35f9501d

Seed 20260907, each channel at its defaults: 60 generated histories, all named
histories, and 60 additional check-time histories except on candidate. The
copied executable matched the installed one byte for byte. Every arc/git child
ran through Differential.Sandbox, with roots under the cache scratch. Each
channel exited 0.

| channel | cases | agreed | adjudicated | skipped | disagreed | failed replay |
| --- | --- | --- | --- | --- | --- | --- |
| decision | 181 | 158 | 10 | 13 | 0 | 0 |
| execution | 187 | 154 | 20 | 13 | 0 | 0 |
| coverage | 222 | 204 | 5 | 13 | 0 | 0 |
| candidate | 73 | 47 | 3 | 23 | 0 | 0 |

510e3f0a (after the identity correction) and 12dd52f5 gave the same counts.
Decision, execution and coverage rows equal the retained b405104a rows case for
case; candidate rows differ only in replay-created identifiers. Every mismatch
therefore keeps its b405104a classification, retained with exact expected and
actual answers in
[classified-rows.txt](evidence/repin/35f9501d/classified-rows.txt):

| mismatch | classification | decision | execution | coverage | candidate |
| --- | --- | --- | --- | --- | --- |
| committing target declarations/policy also moves the target | encoding/model replay representation, C12/C3; inherited | 6 | 13 | 0 | 0 |
| no clean evaluated-content checkout can supply the assumed probe observation | encoding/observation boundary, C15/C42; inherited | 4 | 4 | 0 | 0 |
| external approval retained beside a witnessed approval | unsettled authorization consumption, C9; inherited | 0 | 3 | 4 | 0 |
| declared-actor policy refuses the model's assumed reviewer event | encoding/model replay representation, C18; inherited | 0 | 0 | 1 | 0 |
| selection roots a reuse-only evaluation supplier in the candidate model | candidate model defect, inherited | 0 | 0 | 0 | 2 |
| candidate model demands an environment even with no probe | unsettled candidate contract, inherited | 0 | 0 | 0 | 1 |

No generated history exercises confinement or a verdict assessment, so the
quiet channels do not test the modeled changes; the replay below does. The
skips are unchanged: 6 unreadable records, 6 findings without a verdict and
1 dirty run against a merge per ordinary channel; 23 candidate coverage limits.

The modeled-change replay
([repin-replay.py](evidence/repin/35f9501d/repin-replay.py),
[result](evidence/repin/35f9501d/repin-replay.json)) agreed on 15 of 15 claims
against 35f9501d, as it had against 510e3f0a and 12dd52f5: five C43 claims
moving only the operator `[confine]` so no tree moves with the declaration,
four C22/C27 claims on assessed and ineligible verdicts, and six C44 spot
checks of the unmodeled snapshot guard (author, committer, subdomain, base
override, identity-health exception, and an unreserved control). The retained
publication replay agreed 6/6 and the retained b405104a modeled-change replay
8/8, after the same identity correction.

### Documentation findings and acceptance boundary

The contract settles every family above from the documentation, or leaves it
unsettled with its readings (E1 to E4). The model realizes confinement
identity and assessed-verdict discharge; budgets and the busy-host rule,
confinement enforcement, the reserved-identity guard and the target-check
race remain outside it, and a model permission assumes those external
requirements succeeded. Nothing was filed into arc's repository or journal.

This episode completes local implementation and comparison only. The change
remains on its branch in its retained worktree for the lead's review; it was
not pushed, integrated or installed.

## Re-pin at 954f2334

The comparison source is the clean installed build
`954f23340cec1a7b96130fceb1ec311eb5f5cf9b` (SHA-256
`33f0e0c93d785cfbedc3e850c5e6d65134fcf75c594be9f5f196839aa8a82153`). Its guide,
every route (including new `progress` and `milestones` routes), and all 291
recursive help surfaces are retained in
[evidence/repin/954f2334](evidence/repin/954f2334), with their complete
difference from the retained `35f9501d` capture (66 guide hunks across 34
topics). No arc implementation or checkout was read or rebuilt; the current
README is not exposed by the installed binary.

### Contract classification before implementation

Every changed sentence that states what integration, landing, promotion,
publication, or acceptance permits or refuses is classified hunk by hunk in
[authorization-index.md](evidence/repin/954f2334/authorization-index.md). By
family:

| family | clauses | boundary |
| --- | --- | --- |
| gate budget suspensions (`arc gates suspend` / `resume`, format 13) and `[budget]` enforcement keys (closes E1) | C31, C32, C33, C42 | modeled in `Arc.Model.Budget`: bounded <= 24h admission, store-local scope, early resume, integration-only acceptance of over-budget passes while active, strict refusal of failures/not-admitted/unmeasured/declaration errors/publication, exclusion of runs recorded under suspension from work references / raise evidence / base-pass seeds, and `[budget]` enforcement keys; outside: wall clocks, durations, store format 13, role enforcement |
| canonical busy-host rule Version 2 / Version 1 (closes E6) | C31 | settled in `CONTRACT.md` from `gate-costs`; outside the pure model (perf counters, host CPU shares, durations) |
| open-change `[confine]` resolution (closes E2) | C43, C12 | modeled (`resolveOpenConfinement`): destination + operator roots; head governs only when neither declares a table, else head roots are ignored (never refused) and `required = true` on any side enforces; outside: kernel enforcement, fallback, closed-change revision resolution (F4) |
| earlier-patchset waiver retirement | C6, C22, C27 | modeled (`waiverRetiredBy`, `StandingRetired`): guarded integration authorized by an independent, non-denied approval of the shipped patchset retires earlier-patchset waivers so they create no shipped obligation; a waiver used to authorize remains owed |
| gate trailers (`arc-gate-trailers/1`: `Witness:`, `Change-size: interface`) and `invariants` | C12, C14, C31, C45 | modeled (`validateGateTrailers`, `DeclarationShape.invariants`, `DeclarationShape.gateTrailers`): syntax validation, refusal of invalid/empty/multiline/mixed/>3 witnesses and invalid change-size, and reuse-identity binding; outside: Git commit trailer reading, `ARC_WITNESSES`/`ARC_CHANGE_SIZE`/`ARC_INVARIANTS` env vars, `interface_budget` timing |
| reserved commit identities (`reserved-identity`, exit 21, shipped patchset scope; closes E3) | C44 | settled in `CONTRACT.md`; unrealized in the pure model (commit addresses are Git object bytes) |
| verdict vs audit clearing of `ineligible-review` (closes E4) | C22 | settled in `CONTRACT.md`: `arc review` is open-only and `arc audit` is integrated-only, so `integrate --debt` clears only with an audit |
| integration readiness target/merge-tree check (closes E5) | C20 | settled in `CONTRACT.md` (exit 1, writing nothing); observation race remains outside the pure model |
| commit-bound gate passes and raises following `signature_only`/`role_additions` rewrites; bundle rewrite conflict filtering | C14, C32, C39 | settled in `CONTRACT.md`; unrealized (no rewrite maps in the pure model) |
| finding `resolved --commit` ancestry / patch-id / survival rule | C10 | settled in `CONTRACT.md`; unrealized (commit ancestry, Git patch-ids, and revert detection are Git effects) |
| `--parallel` isolated temporary worktrees producing green gating evidence | C16, C37 | settled in `CONTRACT.md`; unrealized (worktree execution is external) |
| default role-trailer auto-stamping (`[trailers] auto = true`, `--no-trailers`), shared-history refusal, `Reviewed-by` projection, and squash/derived asserted correspondence | C10, C39, C41 | settled in `CONTRACT.md`; unrealized (Git rewrites and correspondence verification are external) |
| snapshot `--contributors` `on_behalf_of` fallback, `arc env` leaving `ARC_ACTOR` unset, Antigravity harness | C1, C18, C38, C40 | settled in `CONTRACT.md`; unrealized (identity acquisition is external) |
| `progress`, `milestone`, `feedback`, `journal reopen`, journal raster attachments, offline `forge ingest`, `stats --by-model`, landing-time stamps, `CACHEDIR.TAG`, `cat-file --batch-command` | none | outside: pull-only tracking, journal records, offline observation ingestion, diagnostics, and timing reports conferring no authorization |

### Findings for arc's public documentation

All six findings from `35f9501d` (E1 to E6) are closed by the `954f2334`
captured text; the settling sentences and new findings F1 to F6 are retained in
[documentation-findings.md](evidence/repin/954f2334/documentation-findings.md):

1. **F1 (C31, C42).** `arc verify --help` still omits budget suspensions from
   its over-budget exit sentence (in the sandbox replay, `arc verify` exited 0
   with `accepted over budget` under an active suspension); `rules-rounds`
   restricts `arc gates suspend` to lead without stating whether `arc gates
   resume` is also lead-only; and `gates` vs `candidate verify --help` leave
   open whether candidate verification/selection/promotion honour an active
   suspension.
2. **F2 (C31, C45).** Neither `arc check --help` nor `exit-codes` names a
   blocker or exit code for invalid gate trailers (the sandbox replay observed
   exit 5, blocker `gates-not-green`, and `gate_declaration_errors` in
   `arc-check/4`); and `interface_budget`'s interaction with `[budget] total`
   and absent `interface_budget` under `Change-size: interface` is unstated.
3. **F3 (C6, C27).** Earlier-patchset waiver retirement says the waiver "stays
   in the event history and creates no shipped obligation" without naming its
   JSON `debt_standing` representation (the sandbox replay observed `debt: null`
   in `arc show --json` and absent from `arc query --debt`).
4. **F4 (C12, C43).** `gate-confinement` states "A closed change uses its
   destination branch's current table", whereas C12 (`change-integration`) pins a
   closed change's project gate declarations to the closure's recorded
   `target_before` revision.
5. **F5 (C10, C39).** The top paragraph of `arc integrate --help` still says
   "Review credit stays in the ledger" and "Contribution trailers are advisory
   only", contradicting `--no-trailers` in the same help text (default
   auto-stamping of `Reviewed-by` and fast-forward shared-history refusal) and
   `topics/contributions.txt`; `arc check --help` also omits `--sync` and
   `Reviewed-by`.
6. **F6 (C10).** `arc resolve --help` omits the `--commit` ancestry, patch-id,
   and revert-survival rule stated in `topics/change-commands.txt`.

### Modeled changes and negative controls

- `Arc.Model.Budget` models budget suspension admission (`admitSuspension`,
  local-only, nonempty reason, positive window <= 24h), early termination
  (`resumeSuspensions`), coverage (`suspensionCovers`), budget judgment
  (`judgeGateBudget`, integration-only, never lifting failures, not-admitted,
  unmeasured runs, declaration errors, or publication), non-seeding of runs
  recorded under a suspension (`eligibleAsWorkReference`,
  `eligibleAsRaiseEvidence`, `eligibleAsBasePassSeed`), and E1's `[budget]`
  enforcement-key rule (`budgetTableEnforces`).
- `Arc.Model.Declaration` adds `resolveOpenConfinement` (E2), C45 gate-trailer
  validation (`validateGateTrailers`, `GateTrailers`, `WitnessDeclaration`,
  `ChangeSize`, `GateTrailerRefusal`), and binds `invariants` and
  `gateTrailers` into `Declaration` and `DeclarationShape` so changing either
  invalidates prior passes at an unchanged tree.
- `Arc.Model.Coverage` adds `waiverRetiredBy` and `StandingRetired EventId` in
  `DebtStanding` so a guarded integration shipping a later patchset under an
  independent, non-denied approval retires earlier-patchset waivers.

Forty-seven targeted checks and four QuickCheck properties in
`test/RepinChecks.hs` (total 82 repin checks and 11 repin properties) pin these
claims, bringing `spec` to **570/570** passing checks (`candidate-spec` stays
**102/102**). Eight source mutants in
[model-mutants.py](evidence/repin/954f2334/model-mutants.py) each fail for
their predicted semantic assertion before restoration
([model-mutants.txt](evidence/repin/954f2334/model-mutants.txt)):
`suspension-ignores-locality`, `suspension-permits-publication`,
`suspension-lifts-failure`, `suspension-seeds-reference`,
`budget-table-landing-enforces`, `confinement-admits-head-roots`,
`earlier-waiver-not-retired`, and `gate-trailers-outside-identity`.

### Replay encoding findings

[actor-replay.sh](evidence/repin/actor-replay.sh) still committed as
`tester@example.invalid`, which C44 refuses at snapshot; updating its address
to `tester@arc-model.internal` lets the sandboxed actor replay pass (`check`
exit 0, `integrate --dry-run` exit 1 for unestablished actor). No other
differential encoding change was needed for `954f2334`.

### Results at 954f2334

Seed `20260907`, each channel at its defaults (60 generated histories, all
named histories, and 60 check-time histories on `decision`, `execution`, and
`coverage`). Every `arc` and `git` subprocess ran inside `Differential.Sandbox`
with scratch under `$XDG_CACHE_HOME/arc-model/repin/954f2334`. Each channel
exited 0.

| channel | cases | agreed | adjudicated | skipped | disagreed | failed replay |
| --- | --- | --- | --- | --- | --- | --- |
| decision | 181 | 158 | 10 | 13 | 0 | 0 |
| execution | 187 | 154 | 20 | 13 | 0 | 0 |
| coverage | 222 | 204 | 5 | 13 | 0 | 0 |
| candidate | 73 | 47 | 3 | 23 | 0 | 0 |

Decision, execution, and coverage rows equal the retained `35f9501d` rows case
for case; candidate rows differ only in replay-created identifiers. Every
mismatch keeps its classification in
[classified-rows.txt](evidence/repin/954f2334/classified-rows.txt):

| mismatch | classification | decision | execution | coverage | candidate |
| --- | --- | --- | --- | --- | --- |
| committing target declarations/policy also moves the target | encoding/model replay representation, C12/C3; inherited | 6 | 13 | 0 | 0 |
| no clean evaluated-content checkout can supply the assumed probe observation | encoding/observation boundary, C15/C42; inherited | 4 | 4 | 0 | 0 |
| external approval retained beside a witnessed approval | unsettled authorization consumption, C9; inherited | 0 | 3 | 4 | 0 |
| declared-actor policy refuses the model's assumed reviewer event | encoding/model replay representation, C18; inherited | 0 | 0 | 1 | 0 |
| selection roots a reuse-only evaluation supplier in the candidate model | candidate model defect, inherited | 0 | 0 | 0 | 2 |
| candidate model demands an environment even with no probe | unsettled candidate contract, inherited | 0 | 0 | 0 | 1 |

The targeted sandboxed replay
([repin-replay.py](evidence/repin/954f2334/repin-replay.py),
[result](evidence/repin/954f2334/repin-replay.json)) agreed on **22/22 claims**
and recorded **3 observations** (F1 `verify` exit 0 during suspension, F2
`arc-check/4` exit 5 + `gate_declaration_errors`, F3 `debt: null` after
retirement): 9 budget-suspension claims, 2 E1 enforcement-key claims, 2 E2
open-change confinement claims, 2 C6/C27 earlier-patchset waiver retirement
claims, 3 C45 gate-trailer & identity claims, 1 C37 `--parallel` clean
isolated-worktree claim, 2 C10 `resolved --commit` survival/revert claims, and
1 C44 reserved-identity snapshot refusal claim. The retained replays also
passed in `arc-model-sandbox`: `actor-replay.sh` (exit 0), `gate-tier-replay.py`
(6/6, [result](evidence/repin/954f2334/publication-replay.json)),
`35f9501d/repin-replay.py` (15/15, [result](evidence/repin/954f2334/35f9501d-replay.json)),
and `b405104a/repin-replay.py` (8/8, [result](evidence/repin/954f2334/b405104a-replay.json)).
Exact gate commands and summaries are in
[gate-results.txt](evidence/repin/954f2334/gate-results.txt) and
[comparison-results.txt](evidence/repin/954f2334/comparison-results.txt).

### Documentation findings and acceptance boundary

`CONTRACT.md` settles E1 to E6 and every newly documented `954f2334` rule from
the captured text, leaving F1 to F4's open questions explicitly marked
unsettled and recording F5 and F6 as documentation drift/placement findings.
The pure model realizes budget-suspension judgment and non-seeding, `[budget]`
enforcement keys, open-change confinement layering, earlier-patchset waiver
retirement, and gate-trailer validation and reuse identity; wall clocks,
durations, busy-host counters, store formats, commit-bound and raise rewrite
carry, `--commit` finding survival, trailer auto-stamping, and reserved
commit-address checking remain external, and a model permission assumes those
external requirements succeeded. Nothing was filed into arc's repository or
journal.

## Re-pin at c4ee5de5

The [capture and reproduction instructions](evidence/repin/c4ee5de5/CAPTURE.md)
identify the clean installed build and its complete public guide and help.
The [guide changes](evidence/repin/c4ee5de5/guide.txt.from-954f2334.diff)
and [help changes](evidence/repin/c4ee5de5/help.txt.from-954f2334.diff)
compare with 954f2334. The comparison is bounded to C46–C50 and the
corresponding prior contract questions. No Arc implementation, build tree
or checkout supplied rules. The installed executable supplies no README.

### Classification by authorization boundary

| Public contract | Model decision | Boundary |
| --- | --- | --- |
| Repair, review-rounds, begin, milestone start, change-integration, replicas (C46) | Count eligible distinct request patchsets. Separate routing from elected authorization. Select the governing request, require linked blocking findings and record their disposition identities. | Inputs include captured plan and milestone values, admission and current trust. Live role, home lookup, policy parsing and import publication are external. |
| Resolve, repair, debt-obligations (C46, C50) | Release a blocker on authorized deferral to an available home, including an explicit data-safety override when required. Derive the obligation only from a recorded integration. Track its audit witness separately. | Disposition events identify the handoff. The model assumes the named home was valid at recording. Later completion of that work carries no independent review credit. |
| Probes, bounded-plans, exit-codes, boundaries (C47) | Classify patchset paths by longest whole prefix. Retain earlier exclusions through unauthorized relaxation. Keep the 12, 22, 24, 23, 4 display order. | Inputs are normalized brief history through the bound version, own-diff paths and unproved items. No glob engine, journal reader, historical checkout selection or scaffold parser. |
| Repair, files, begin (C47) | Use a separate reviewed-to-shipped diff. Check recorded fixes, exclusions under either mode, newly entered danger paths and the optional insertions-plus-deletions limit. | Git graph, file classifications, danger matches and numstat observations are supplied at decision time. No footprint is consumed. A missing observation cannot certify a repair. |
| Repair, rebase, change-landing (C48) | Keep the local approval event and both bases after checking edit identity and preserved attribution. Check ordered edits on fallback and require destination gate evidence. | Git performs replay. The independent model compares complete path maps and ordered linear edits supplied by the caller. It cannot attest the origin of these observations. |
| Change-landing, metadata, land (C49) | Require symmetric closure over open partners, refuse wedged and unreachable edges, preflight every group and retain the installed prefix on a later failure. | Each group's own readiness is an input. Registry resolution, withdrawal writes, locking, local gate union and install recovery are external. No global atomicity across repositories is assumed. |
| Probes, change-gates, verify, resolve (C50) | Inconclusive baselines cannot discriminate. Require ancestry or exact patch identity plus survival on open review findings. | Output markers, Git tracking and eligible disposition tips are observations. Actual overlay, preview, empty-profile execution and Git rebase are sandbox checks. |

Store formats 14 (deferral and carry), 15 (foreign landing links) and 16
(persisted line limits) are transport details. Routing queues, advisory
scope growth, cost, debt importance and presentation confer no permission.
The spec's ordinary scenarios use an empty review context. The scoped
fixtures supply review and scope evidence explicitly. The final-round
obligation is separate from caller-declared waiver identifiers. The
ordinary review-obligation projection describes the verdict that stands,
while the decision and recorded coverage answer whether it can ship and
what audit remains due.

### Public wording and open readings

- **G1, composed identity (C41, C48).** The [landing guide](evidence/repin/c4ee5de5/topics/change-landing.txt)
  permits identical local approval carry. The opening paragraph and exit
  text of `land --help` and the unconditional replay description under
  debt-obligations suggest debt for an approved replay onto another parent.
  The guide reading is modeled. A sandbox composition of two disjoint
  approved edits with a required gate landed without declaring debt.
  This is a documentation conflict. The observation does not settle it.
- **G2, original-head refusal (C9, C46, C48).** Repair names an external
  refusal without specifying the revision when the repair has a new head.
  The model checks both revisions for authority relying on the source read.
  The sandbox refused a recorded repair with a change request only on the
  original head. The same source-head case for identical approval carry
  remains a conservative reading, without a separate binary witness.
- **G3, existing election (C46).** A mid-change number on an undeclared
  repository cannot opt in. Help does not spell out whether an opening,
  plan or milestone election without repository policy counts as declared
  for a subsequent numeric override. The model allows replacement of an
  existing election. The sandbox covers an unelected repository, an
  elected destination, and unlimited on an opening election. Interactions
  among multiple elections and repeated changes of authority remain open.
- **Encoding boundary.** All replay repositories need an ordinary Git
  identity for generated commits. An exploratory direct replay with only
  per-command commit identity moved the branch but failed snapshot on the
  reserved generated committer `arc-replay@invalid` (C44). Repository-local
  fixture identity permits the approval comparison. Identity acquisition
  and recovery after that refusal are outside C48. From cad2a800 the
  rebase refuses before the branch moves instead
  ([Re-pin at cad2a800](#re-pin-at-cad2a800)).

### Disposition of earlier documentation findings

F1 is answered by verify help, rules-rounds and gates. Suspension applies to
candidate judgments, any role can resume, and publication stays strict.
F2 is answered by check help, exit-codes and gates. Invalid trailers block at
5, interface budgets fall back to ordinary limits, and only ordinary limits
enter the total. Debt-recovery specifies an absent current debt on retirement
(F3). Gate-confinement distinguishes closure-pinned declarations from
checkout commands (F4). Integrate and check help describe projected role
stamping and sync advice (F5). Resolve help states patch-id survival and
post-shipment disposition (F6). These are documentation classifications.
The comparison does not expand the candidate timing model, commit-address
reader, trailer writer or transport protocol.

### Bounded comparison results

The [decision channel](evidence/repin/c4ee5de5/results-decision.txt) has 58
agreements and three classified encoding differences in 61 named histories.
Changing a declaration by committing it also moves the target (C12). Two
behind-target histories supply an environment identity for content with no
clean observing checkout (C15, C42). No history was skipped, failed to
replay or produced an unclassified disagreement.

All 47 [scope comparisons](evidence/repin/c4ee5de5/scope-results.json)
agree. Two requests on one patchset counted once. A subsequent eligible
request on a distinct patchset met the elected threshold. A routing-only
override left the ordinary refusal intact. A data-safety deferral required
a reason. Integration created a findings-deferred obligation that survived
a later resolution and cleared on an eligible audit. The same review bundle
counted once with trust and zero times without it. Separate facts-only
imports could neither relax an exclusion nor raise a destination line cap.
The corresponding waiver admissions allowed both.

A two-line replacement passed at two and failed at one. Binary content
contributed zero lines. An unrelated commit, a new danger path and an
advisory exclusion each defeated repair authority. Both direct and fallback
replay carried approval. A different destination tree still needed a gate
pass. Zero-test and overlay compile failures blocked, a custom failure
discriminated, and patch-id survival followed by a revert reopened the
finding. The two-repository fixture checked both directions of the edge.
With one approval missing it observed no event or target change in either
repository. A complete preflight preserved order and both targets advanced.
Install failure after a successful prefix, unavailable peers, deeper graph
closure, plan and milestone inheritance, and unreadable Git evidence have
pure fixtures only.

The [execution channel](evidence/repin/c4ee5de5/results-execution.txt)
has 62 agreements in 67 named histories. Two differences reflect checkout
availability and three reflect target movement, the same encoding classes
as in the decision channel. The [coverage channel](evidence/repin/c4ee5de5/results-coverage.txt)
has 100 agreements in 102 named histories. The external approval recorded
beside a local one remains the unsettled C9 basis reading. A fixture with
an undeclared reviewer supplies an event that the binary refuses at write
time, an encoding difference. Neither channel skipped a case, failed a
replay or produced an unclassified disagreement. These runs exercise named
histories only. No generated or candidate differential rows are claimed.

The two Cabal suites passed 677 model and 102 candidate checks with the
pinned GHC. The scope executable projection and the sandbox observations
agree by name and value for every retained row.

## Re-pin at 480b2a85

The [public capture and reproduction](evidence/repin/480b2a85/CAPTURE.md)
bind the guide and help to a clean build and executable digest. The
[guide differences](evidence/repin/480b2a85/guide.txt.from-c4ee5de5.diff)
and [help differences](evidence/repin/480b2a85/help.txt.from-c4ee5de5.diff)
use c4ee5de5 as their baseline. The comparison asks what evidence gives an
open change permission to integrate. It does not assess deployment or
series completion.

### Contract classification

| Public surface | Permission and boundary |
| --- | --- |
| [Debt obligations](evidence/repin/480b2a85/topics/debt-obligations.txt), debt-review, review, integrate and debt (C5–C8, C24, C28) | A current eligible change request vetoes ordinary debt even in a contest. Competing approvals can use debt, with the waiver alone in the basis. Supersession consumes all named tips. Corroboration supplies no competing authority. A debt-input admission preserves an obligation without a waiver. |
| [Repair](evidence/repin/480b2a85/topics/repair.txt), guard-decision, rules-runs and settlement (C8, C46) | Intent, triage routing, operator corrections and their withdrawal or supersession cannot release a blocker, waive review or discharge debt. The model omits these records from permission inputs. A superseded eligible request still counts toward the routing and review thresholds. |
| [Rewrites](evidence/repin/480b2a85/topics/rewrites-evidence.txt), replicas, change-bundles, history and rules-evidence (C39, C51) | Each assertion and withdrawal needs its own local recording or bound rewrite admission. A held event cannot transfer permission. Current resolution and carry use the active graph. A reference supported only by withdrawn proof is set aside on import too. Absent or unrelated proof cannot justify a rewritten reference. |
| [Landing](evidence/repin/480b2a85/topics/change-landing.txt), land, rebase and repair (C9, C21, C41, C48) | G1 is settled. Identical replay needs a nonempty edit and an eligible non-provisional local approval. Explicit landing debt on approved replay onto a new parent selects replayed-unread even for identical edits. A recorded member-head refusal still blocks. No dry run, preview, gate comparison or diagnostic produces an approval. |
| Repair and review-rounds (C9, C46, C48) | G2 is settled for single changes. The latest eligible external refusal on the original head blocks reliance on that read. Separate debt on a distinct final head may authorize. A final-head refusal blocks even debt. G3 is settled for the four declared threshold sources. A positive override without one affects routing only. |
| Delivery, accept and replicas (C26, C39) | Preparation requires the delivered head or its admitted signature-only successor. A role addition can carry approval without satisfying this narrower preparation rule. Delivery and provisional authority transfer remain external. |
| Debt recovery, debt-list, audit, resolve and schemas (C4, C10, C22, C27, C50) | Independent coverage remains separate from permission to approve. An author can raise problems without supplying independent discharge. Post-shipment disposition and importance do not revise the shipping basis. Filtered lists, audit packets, batch input and schema changes supply no new authority. |

The C5, C8 and C51 clauses determine the witnesses. Four checks against
the baseline model exposed two distinct errors and a contract change.
The standalone authorization query returned a waiver beside a contested
request while the complete decision refused. Corroboration became a second
tip. The blanket contest blocker rejected the approval-only fork with debt
and prevented its waiver basis. The corresponding checks exercise both
authorization and its callers. The ordinary suite's iteration, gate,
coverage, assessment and mutant controls remain in force.

### Independent first verdicts

The [permission comparison](evidence/repin/480b2a85/permission-results.json)
preserves two **unsettled C5 disagreements** in 28 rows. Two trusted stores
each recorded a first verdict on the same snapshot. The receiver admitted
both, with neither verdict naming an observed predecessor. With two approvals
(`roots-approved`) or a request followed by an approval
(`roots-request-first`), the model refused with 3. Arc returned 0 and
selected a verdict without debt. With the approval recorded first and a
request second, both refused. Only the exit status agrees on that last
case. These observations do not establish how Arc orders events.

The guide specifies two replacements of the same earlier verdict. It
leaves open whether independent first judgments are competing tips or
can be read as a sequence. The model retains both. A receiver can therefore
observe a request and still get permission from Arc in a history where the
approving store never observed that request. The classification is limited
to relationless first verdicts. It does not apply to a documented fork.

All 25 remaining rows agree. Two sibling stores explicitly superseded the
same verdict. A competing request refused planning and execution with debt.
Execution retained one declaration and left the target untouched. Reuse
added no event. A local approval naming both tips restored verdict authority.
Two competing approvals needed a waiver and consumed that waiver alone.
A comment-only judgment refused debt in this fixture. A recorded guard
decision left the request in force and its token failed after supersession.

The same role-append map moved the review anchor locally and with a rewrite
receipt. Legacy import and later re-delivery left it unmoved. A held
withdrawal left an admitted assertion active. An admitted withdrawal
cancelled it, left the branch in place and invalidated the old approval at
that branch until reassertion. A role append preserved a waiver and a
different trailer edit broke it. The [scope controls](evidence/repin/480b2a85/scope-results.json)
also agree in all 47 rows, including exact replay and the original-head
external refusal on repair.

### Named histories and limits

The same pinned executable served both the baseline and re-pinned model.
All named transcripts agree byte for byte after removing the model pin
line and normalizing the executable path. No skipped, failed or unclassified
rows occur in these three channels.

| Channel | Before and after | Agreement | Classified |
| --- | ---: | ---: | ---: |
| [Decision](evidence/repin/480b2a85/results-decision.txt) | 61 | 58 | 3 |
| [Execution](evidence/repin/480b2a85/results-execution.txt) | 67 | 62 | 5 |
| [Coverage](evidence/repin/480b2a85/results-coverage.txt) | 102 | 100 | 2 |

Four encoding differences arise because committing a gate declaration or
policy moves the target (C12). Four more supply probe identity without a
clean observing checkout at the evaluated content (C15, C42). One coverage
fixture supplies a verdict the declared-actor rule prevents recording (C18).
The other retains the unsettled external-beside-local basis reading (C9).
The two offline suites passed 677 model and 102 candidate checks before
the change, 746 and 102 after it. The differential uses named cases only.
No generated, check-time or candidate differential rows are claimed.

The model consumes normalized verdict relations, eligible origin facts,
full revision identities, per-event rewrite permissions and receiver carry
judgments. It neither authenticates those facts nor executes Git or import
transactions. Directed proof, convergence, mixed withdrawn paths, drops,
cycles, contradictory successors and missing withdrawal targets have pure
controls. No legacy falsification or receipt bytes were synthesized. The
model does not derive commit-bound gate or budget-raise transport, historical
extent matching, landing debt publication or multi-step replay from Git.
Source and destination controls for a single replay step are pure. Further
open readings include comment-only forks, external approval beside a contest,
same-head patchset identity, equal-successor classification conflicts and
whether historical proof requires simultaneous activity of every link.

## Re-pin at 3a95421e

The [public capture](evidence/repin/3a95421e/CAPTURE.md) compares a clean
executable with 480b2a85. The [guide](evidence/repin/3a95421e/guide.diff)
and [help](evidence/repin/3a95421e/help.diff) differences cover six topics
and ten help surfaces. The map, indexes and remaining topics agree.

### Identity and permission

[Identity options](evidence/repin/3a95421e/topics/identity-options.txt)
assign the model to the represented reviewer for the agent forms they
describe. The [review rules](evidence/repin/480b2a85/topics/debt-review.txt)
judge the effective actor and the model independently. C4 consumes the
ledger's resolved reviewer coordinate, if any, and the implementer slugs.
The ordinary independence decision already compares these after dropping
effort. The model has no second input for a recorder model. The recorder
is the acting identity and supplies the effective actor only in the
absence of a subject. C18 distinguishes an established actor from a
declared one. A declared subject cannot establish a missing invoker.

All 14 [dry runs](evidence/repin/3a95421e/subject-results.json) with
one permission prediction agree. Each verdict recorded successfully.
The refusals concern its authority to integrate.

- On a direct read, the environment model matched the implementer and
  refused, or differed and permitted. A plain `agent:impl-model` supplied
  no model despite its spelling and the recorder's matching environment.
  Its declared independent actor could approve.
- A subject declaring the author model at lower effort refused, with or
  without a session. A distinct reviewer permitted even when recorded by
  the author or under the author's model. A dotted sessionless coordinate
  remained a model. Explicit overrides in either direction controlled
  the decision. An override failed to rescue an empty declared model or
  effort in two separate write controls. Neither appended an event.
- A represented contributor could not independently approve under a
  different model. With the policy off a model match could approve.
  C22 still distinguishes that permission from independent coverage.
  A snapshot representing its first declared contributor attributed the
  model to that contributor. A matching read refused. Snapshot, squash,
  review, done and rebase help refer represented contributors to the same
  subject rules (C38). Only snapshot exercised that fallback here.

### Open readings and provenance

**Bare name (C4, unsettled acquisition).** With `--on-behalf-of reader`,
the event recorded the recorder's `impl-model#high` from the environment.
Check and dry run refused with 3. With that coordinate the model refuses
with 3. Without it the model permits with 0. The guide specifies plain
session IDs and declared agent models. It does not say explicitly whether
a bare label invokes ordinary resolution or also separates the recorder's
environment. Both predictions remain beside this fifteenth observation.

**Sessionless override (C4, recorder provenance).** The same sessionless
subject and recorder environment yielded `recorder_model` on the verdict
without an override and no such field with `--model other-model#high`.
The latter approval correctly used the explicit reviewer model. This is
a discrepancy with the broad reading of the guide's separate recorder
evidence rule. Whether a recorder model from the environment is still
established when an explicit flag overrides the subject is unspecified.
[Schema wording](evidence/repin/3a95421e/topics/schemas.txt) permits the
field and preserves absent provenance. No cost or retrospective recorder
value is inferred from the field's absence.

Synthetic sessions have no observed models. Conflicting session
observations, tie-break elections, assessed clearance, cost attribution,
receipt ingestion and session discovery remain outside this comparison.
The replay checks public events, readiness and dry-run selection. It
does not authenticate identities or execute these approvals.

### Other public changes

- [Verification evidence](evidence/repin/3a95421e/topics/rules-evidence.txt)
  names the tested revision across a concurrent snapshot. Closure can
  prevent publication. C14 consumes published evidence. Locking, ref
  preparation, failure retention and recovery are external.
- [Cleanup](evidence/repin/3a95421e/topics/cleanup.txt), integrate and fork
  retire describe recovery after worktree removal fails. These Git effects
  supply no authorization. [Replica documentation](evidence/repin/3a95421e/topics/replicas.txt)
  and journal import reject duplicate decoded journal events before writing.
  Journal transport supplies no verdict or review admission.
- [Build identity](evidence/repin/3a95421e/topics/identity-basics.txt),
  env and doctor distinguish reusable invariant builds reporting unknown.
  The comparison requires the captured clean identity and digest.

### Retained comparisons

The [permission cases](evidence/repin/480b2a85/permission-results.json)
reproduce 26 agreements and the two unsettled C5 differences in 28 rows.
On `roots-approved` and `roots-request-first` Arc authorized a verdict
without debt (0) while the model kept both independent first judgments
as tips and refused (3). With the approval first and request second both
refused. No ordering rule follows from these observations. All 47
[scope cases](evidence/repin/480b2a85/scope-results.json) agree.
Both JSON outputs reproduce their prior bytes. The offline suites pass
758 model checks and 102 candidate checks.

All 230 named differential rows reproduce the previous transcripts after
substituting the comparison revision and normalizing the executable path.

| Channel | Named | Agreed | Classified |
| --- | ---: | ---: | ---: |
| [Decision](evidence/repin/480b2a85/results-decision.txt) | 61 | 58 | 3 |
| [Execution](evidence/repin/480b2a85/results-execution.txt) | 67 | 62 | 5 |
| [Coverage](evidence/repin/480b2a85/results-coverage.txt) | 102 | 100 | 2 |

The same four target moves (C12), four unavailable probe observations
(C15/C42) and one undeclared reviewer (C18) are encoding differences.
External beside local (C9) remains unsettled. There were no skips, replay
failures or unclassified differences. These runs include no generated,
check-time or candidate differential cases.

## Re-pin at 3d77fc17

The [public capture](evidence/repin/3d77fc17/CAPTURE.md) compares the clean
executable `arc 2026.9.29`, build `3d77fc1779f1a99ed548b36d5ce8e0c277de6ae2`,
SHA-256 `8c97e4124c68c17ee1f669aee98601ba4796b6529229707260308a576ecccb03`,
with 3a95421e. The [guide](evidence/repin/3d77fc17/guide.diff) and
[help](evidence/repin/3d77fc17/help.diff) differences cover five topics and
seven help surfaces. The map, both indexes and the remaining topics agree.
The contract was reconciled with these differences before any replay.

### Contract classification

| Public surface | Permission and boundary |
| --- | --- |
| [Debt obligations](evidence/repin/3d77fc17/topics/debt-obligations.txt), `review --relation` (C5, C8, C9) | Every first judgment records `supersedes` with an empty observation. Independent first verdicts stay competing tips like a fork. A corroboration with no standing eligible verdict is refused when recorded. A standing eligible change request blocks ordinary debt and external approvals. C5's independent-roots question is settled. C8 still leaves open an external approval beside approval-only tips. |
| The same paragraph, relationless records (C5) | Historical closures and open same-origin records at schema version 3 or below keep a sequential reading. Distinct-origin or later relationless records compete. This normalization happens before the model's input and is not exercised here. |
| [Gate costs](evidence/repin/3d77fc17/topics/gate-costs.txt), `gates` | Grouped overrun observations are a read. They record no events and supply no gate evidence (C14, C31). |
| [Identity options](evidence/repin/3d77fc17/topics/identity-options.txt) | `stats --by-model` may attribute cost to a recorder's separate model. Review independence still uses the represented model (C4). |
| [Orient](evidence/repin/3d77fc17/topics/orient.txt), [progress](evidence/repin/3d77fc17/topics/progress.txt), `catchup`, `coordinate`, `progress`, `progress list`, `journal workbench list` | These change ordering, collapsing and walk bounds in reports. None records an event or grants authority. |

### Independent first verdicts

At 480b2a85 and 3a95421e, `roots-approved` and `roots-request-first`
disagreed. The model refused with 3 and Arc permitted with 0. Both were
classified as the unsettled C5 reading of relationless first verdicts.
That classification stands for those revisions. The guide now settles the
reading the model took. At this pin Arc refuses with 3 in `roots-approved`,
`roots-request` and `roots-request-first`, and each pair of verdicts
records two empty `supersedes` observations. The model's answers and
contract reading are unchanged. The difference closed because Arc changed
since the revision the contract pinned. Neither side was edited to match.

### Standing requests and external approval

Five rows extend the [permission replay](evidence/repin/3d77fc17/permission-results.json).
They use a repository that declares no danger path and leaves
`forbid_self_approval` off, so C9 lets an external approval count alone.

- `external-alone` is the positive control. Both permit, and Arc's plan
  selects the external event with no verdict or debt.
- `request-external` (fork) and `roots-request-external` (independent roots)
  add an external approval of the head beside a standing request. Both
  refuse with 3.
- `corroborated` agrees at 0, and Arc selects the first approval. A
  corroboration with no standing verdict was refused and appended no event.

**External approval beside approval-only tips (C8, unsettled).** In
`approved-external` two independent readers' approvals fork the chain and
there is no debt. An external approval of the head is recorded. The model
refuses with 3 under reading (i): the contest has no governing approval.
Arc permits with 0, and its dry run selects the external approval with no
verdict or debt. That is reading (ii). The guide names a standing request
as blocking external approvals and names debt as available to approval-only
forks. It says neither that such a contest blocks an external approval nor
that it doesn't. This is a classified contract question, not a defect in
either side. It is the only difference at this pin.

### Retained comparisons

The permission replay has 33 rows. All 28 rows carried from 480b2a85 agree,
including the three `roots-*` rows. Four of the five new rows agree. The
[scope cases](evidence/repin/480b2a85/scope-results.json) reproduce all 47
agreements byte for byte. The [subject cases](evidence/repin/3a95421e/subject-results.json)
reproduce their bytes. These are 14 agreements, the bare-name row with both
predictions, and two write-admission controls that appended no event.

All 230 named differential rows reproduce the 480b2a85 transcripts after
substituting the comparison revision and normalizing the executable path.

| Channel | Named | Agreed | Classified |
| --- | ---: | ---: | ---: |
| [Decision](evidence/repin/480b2a85/results-decision.txt) | 61 | 58 | 3 |
| [Execution](evidence/repin/480b2a85/results-execution.txt) | 67 | 62 | 5 |
| [Coverage](evidence/repin/480b2a85/results-coverage.txt) | 102 | 100 | 2 |

The four target moves (C12), four unavailable probe observations
(C15/C42) and one undeclared reviewer (C18) remain encoding differences.
External beside local (C9) remains unsettled. There were no skips, replay
failures or unclassified differences. The offline suites pass 766 model
checks and 102 candidate checks.

The replay does not synthesize relationless legacy records, so the
sequential fallback is unexercised. Historical closures are also
unexercised. A single store's second judgment observes its first, so
same-origin roots cannot arise there. External approval beside a
comment-only contest is not exercised. These runs include no generated,
check-time or candidate differential cases.

## Re-pin at ccbfb797

The [public capture](evidence/repin/ccbfb797/CAPTURE.md) compares the clean
executable `arc 2026.9.29`, build `ccbfb797a8fb5d6efb335c665168307d629d21aa`,
SHA-256 `eaa7084c4b963106208947ec74c8f3bdc4bd163cbcd391b549628594feccd840`,
with 3d77fc17. The [guide](evidence/repin/ccbfb797/guide.diff) and
[help](evidence/repin/ccbfb797/help.diff) differences cover three topics and
three help surfaces. The map, both indexes and the remaining 75 topics agree.
The contract was reconciled with these differences before any replay.

### Contract classification

| Public surface | Permission and boundary |
| --- | --- |
| [Gates](evidence/repin/ccbfb797/topics/gates.txt), `verify` (C12, C31) | A gate's `budget_mode` and a layer's `[budget] mode` are `advisory`, `legacy` or `hard`; unmarked is `legacy`. The effective mode is the strictest of every applicable layer and landing member, so a proposing branch cannot weaken its destination. `hard` refuses every overrun, even excused or suspended. `legacy` keeps busy-host proof and suspensions. `advisory` accepts completed measured integration passes as `advisory-overrun`. Failures, timeouts, missing timing, stale trees and other blockers still refuse. Within-layer combination, table-only layers and the label under several bases are unsettled (C31). |
| `publication` (C30) | The strict publication surface resolves `advisory` to `legacy`; `hard` stays `hard`. |
| The same topic (C32, C33) | Advisory overruns never earn raises, seed work references or base passes, or set targets. |
| [Gate costs](evidence/repin/ccbfb797/topics/gate-costs.txt), `gates` | Overrun groups and performance items are reads. An item opens on the first completed landing relying on an advisory overrun and never blocks. `gates init` writes `[budget] mode = "advisory"`. None records gate evidence. |
| [Schemas](evidence/repin/ccbfb797/topics/schemas.txt) | Store format 17 fences non-legacy modes, advisory-overrun receipts and `gate_budget_authorizations`. Store admission is outside the model. |

### Budget modes

The model gains `BudgetMode`, strictest-layer resolution
(`effectiveBudgetMode`), the publication surface (`surfaceBudgetMode`) and
an advisory overrun judgment. The seed predicates take the run's recorded
condition, so an advisory overrun seeds nothing. The
[budget replay](evidence/repin/ccbfb797/budget-replay.py) runs 34 histories
in the sandbox. Each one compares the model's verify exit, check exit,
whether `gates-not-green` is absent, and the documented budget label where
one applies. A slow gate runs 300 ms against a 50 ms budget, and no
within-budget reference exists, so the busy-host rule cannot excuse it.
[Rows](evidence/repin/ccbfb797/budget-results.json) keep both answers and
what Arc reported beside them.

These 33 rows agree:

- **Mode on the same slow history.** `legacy-unmarked-slow`, `legacy-slow`
  and `hard-slow` refuse (verify 1, check 5). `advisory-slow` and
  `table-advisory-slow` accept with `advisory-overrun` and a warning. The
  `legacy-fast`, `advisory-fast` and `hard-fast` controls accept.
  `table-hard-gate-advisory` and `table-advisory-gate-legacy` refuse. That
  is consistent with the model's stricter-key reading but doesn't settle it,
  since the override reading agrees on the second row.
- **A standing review refusal.** `advisory-request` refuses with 3 and no
  gates blocker, so the advisory acceptance holds while the review blocks.
  `legacy-request` refuses with 3 and the gates blocker as well.
- **Refusals advisory never lifts.** `advisory-fail`, `advisory-timeout`
  (killed at ten budgets), `advisory-unmeasured` (attested, no `run_ms`),
  `advisory-witness-empty` (`Witness: none ()`), `advisory-witness-excess`
  (four witnesses) and `advisory-invariants-missing` refuse (verify 1,
  check 5). `advisory-stale` passes verify at the first patchset and checks 5
  once a later patchset is approved.
- **Suspensions.** `hard-suspended` refuses. `legacy-suspended` accepts as
  `suspended`.
- **A proposing branch.** `weaken-legacy-advisory`,
  `weaken-unmarked-advisory`, `weaken-hard-advisory`,
  `weaken-table-hard-advisory`, `tighten-advisory-hard` and
  `unmark-advisory` all refuse: the strictest layer binds.
- **Integration and publication.** `advisory-integrate` integrates. The dry
  run's plan and the integration event both carry
  `gate_budget_authorizations` with effective mode `advisory`, surface
  `integration` and basis `advisory-overrun`. One active priority
  performance item appears after the landing and none before it. Publication
  of that tree refuses (`publication-advisory-slow`), as do the
  publication-only `publication-advisory-only-slow`, `publication-legacy-slow`
  and `publication-hard-slow`. `publication-advisory-fast` passes.

**An advisory overrun under a suspension (C31, unsettled).** In
`advisory-suspended` a lead's suspension covers the gate and its mode is
`advisory`. Both sides accept, with verify 0 and check 0. The model labels
the run `suspended` under reading (i), where a suspension precedes the
advisory basis. Arc labels it `advisory-overrun`, which is reading (ii).
The guide orders neither. Acceptance agrees. The label decides whether the
run counts toward advisory performance items. This is a classified contract
question, not a defect in either side. It is the only difference at this pin.

### Retained comparisons

The [permission](evidence/repin/3d77fc17/permission-results.json),
[scope](evidence/repin/480b2a85/scope-results.json) and
[subject](evidence/repin/3a95421e/subject-results.json) replays run beside
this digest and reproduce their retained bytes. That is 33 permission rows
with the one classified C8 reading `approved-external`, 47 scope agreements,
and 14 subject agreements with the bare-name row and two write-admission
controls. All 230 named differential rows reproduce the 480b2a85 transcripts
after substituting the comparison revision and normalizing the executable
path.

| Channel | Named | Agreed | Classified |
| --- | ---: | ---: | ---: |
| [Decision](evidence/repin/480b2a85/results-decision.txt) | 61 | 58 | 3 |
| [Execution](evidence/repin/480b2a85/results-execution.txt) | 67 | 62 | 5 |
| [Coverage](evidence/repin/480b2a85/results-coverage.txt) | 102 | 100 | 2 |

The four target moves (C12), four unavailable probe observations
(C15/C42) and one undeclared reviewer (C18) remain encoding differences.
External beside local (C9) remains unsettled. There were no skips, replay
failures or unclassified differences. The offline suites pass 792 model
checks and 102 candidate checks.

The busy-host rule is not exercised: a host-load excuse cannot be produced
reliably in the sandbox, so `hard` refusing an excuse is checked only in the
model. Raises, base passes and work references are not driven to show that
an advisory overrun seeds none. Mixed landings across repositories,
operator-layer and staging modes, performance item recovery and reopening,
store format 17 fences, `gates init` and `--parallel` runs are not
exercised. These runs include no generated, check-time or candidate
differential cases.

## Re-pin at f8aa514d

The [public capture](evidence/repin/f8aa514d/CAPTURE.md) compares the clean
executable `arc 2026.9.29`, build `f8aa514db2a8b843178954ab636cb373c9d613bc`,
SHA-256 `a77f6df80cad17c5c2188aea8649b8d0424add2f87bf9d2209bebf24c81964df`,
with ccbfb797. The [guide](evidence/repin/f8aa514d/guide.diff),
[help](evidence/repin/f8aa514d/help.diff) and
[index](evidence/repin/f8aa514d/index.diff) differences cover 27 changed
topics, 29 changed and 6 added help surfaces. The map agrees. Of the 78
indexed topics, 50 agree and one cannot be printed (below). The contract was
reconciled with these differences before any replay.

### Contract classification

| Public surface | Permission and boundary |
| --- | --- |
| `rebase`, [rewrites evidence](evidence/repin/f8aa514d/topics/rewrites-evidence.txt), [change commands](evidence/repin/f8aa514d/topics/change-commands.txt) (C48) | `arc rebase --parent` replays a child's own range onto an open parent change's exact head, records the patchset on the parent revision with an exact rewrite map, and keeps the child's integration target. It carries no approval: "an eligible approval carries only through an identical target replay". Modeled. |
| `import`, `export`, `accept`, [delivery](evidence/repin/f8aa514d/topics/delivery.txt), [replicas](evidence/repin/f8aa514d/topics/replicas.txt), [change bundles](evidence/repin/f8aa514d/topics/change-bundles.txt) (C24, C26) | Ordinary delivery is scoped to the change's verified dependency closure, excluding `blocked_by` prerequisites and unrelated rewrites. Import and acceptance verify the closure before publishing, and any refusal admits nothing. Non-branch objects travel in a companion Git bundle and must be held before acceptance. The return path imports the authority's signed closure under enrolled capabilities. Admission stays an observation. |
| `integrate`, [sandbox](evidence/repin/f8aa514d/topics/sandbox.txt) (C20) | A bare repository integrates only through an explicit `GIT_DIR` + `GIT_WORK_TREE` checkout whose `HEAD` holds the target branch with no tracked modifications. Otherwise integration refuses and names that route. Checkout binding is outside the model. |
| `roles`, `trailers`, [contributions](evidence/repin/f8aa514d/topics/contributions.txt), [schemas](evidence/repin/f8aa514d/topics/schemas.txt) (C4, C27) | Post-integration role corrections are append-only, ledger-only facts. They change no closure authorization, approval, model-independence fact or debt. Per-commit trailer scoping and single-participant advice never block. |
| `query`, [assurance](evidence/repin/f8aa514d/topics/assurance.txt) (C40) | A read whose recorded model disagrees with its session store's observation is `model-contested` and never `fresh`. Staleness gates nothing. |
| [Gates](evidence/repin/f8aa514d/topics/gates.txt), `gates admission` (C35) | Exclusive admission orders waiters `landing` > `acceptance` > `implementation`, FIFO within a role, with a two-bypass starvation bound. Cancelling never records a pass. Ordering stays outside evidence identity and outside the model. |
| `env`, `log`, [identity topics](evidence/repin/f8aa514d/topics/identity-sessions.txt) | Parent model attribution with live subagents now needs an authoritative stop event per child, and unresolved lookups record `model_unavailable`. These rules decide which reviewer coordinate is recorded. The model takes that coordinate as input (C4). |
| `verify` (C16) | On bare external work trees or with `status.showUntrackedFiles=no`, worktree snapshots stage only tracked updates. Tree acquisition is an observation, and dirty evidence still needs its waiver. |
| `rewrite sign`, `rewrite trailers`, [rewrites operations](evidence/repin/f8aa514d/topics/rewrites-operations.txt) | A proven namespaced fetch mapping can identify a change's tracking ref for scoped signing. Target and protected refs stay protected. Shared-history protection is outside the contract. |
| `gates`, `stats`, `show`, [change gates](evidence/repin/f8aa514d/topics/change-gates.txt), [gate costs](evidence/repin/f8aa514d/topics/gate-costs.txt) | Landing-stage timings and comparable groups are read-only diagnostics that alter no acceptance. |
| `ledger status`, `events --id`, `journal park`/`unpark`, journal discussions, cost commit ownership, `rescue`/`catchup` T3 projections, `sandbox diff` | Reads, journal tiers and accounting. None is an authorization input. |

### Findings for arc's public documentation

These findings belong to arc and are recorded here rather than in arc's
repository or ledger.

1. **An indexed topic the executable refuses to print.** `arc guide
   change-integration` exits 1 with `error: compiled topic exceeds its byte
   budget`. The topic is listed in `arc guide` and `arc guide change`, and
   several clauses cite it. Its text, including the bare-repository route
   above, is still printed by `arc guide --all`, which the guide delta
   covers. At ccbfb797 the topic was 16,197 bytes. The capture records the
   refusal in [topic-errors.txt](evidence/repin/f8aa514d/topic-errors.txt),
   and [capture.py](evidence/repin/capture.py) now records any topic that
   fails this way instead of aborting.
2. **The identical-replay section does not distinguish a stacked replay
   (C48).** The repair topic still says "`arc rebase` can carry an eligible,
   non-provisional local approval" without naming the target. The rebase
   help and rewrites-evidence settle it, so the contract reads the
   section through them.

The model's [stacked replay](evidence/repin/f8aa514d/stacked-replay.py)
also observed that a rebase in a repository with no committer identity
replays under `arc-replay@invalid`. The snapshot then refuses that reserved
address (C44) after the branch has moved, and the rebase exits 1. This
happens with both target and `--parent` rebases. The refusal is
conservative: no patchset is recorded and no approval carries. The branch
movement is a Git effect outside the contract. The replay configures a
repository identity for this reason.

### Stacked replay

`ReplayProof` gains `onto` (`OntoTarget` or `OntoParent`), and
`identicalReplay` carries only `OntoTarget`. The
[stacked replay](evidence/repin/f8aa514d/stacked-replay.py) builds each
history in the sandbox from a gated repository. A child change with one new
file is approved and verified. In `stacked-*` rows a sibling parent change is
open beside it. The model's answers come from `spec --stacked-answers`.
[Rows](evidence/repin/f8aa514d/stacked-results.json) keep both answers with
Arc's blockers and the dry run's `replayed_approval`.

| Row | History | Model | Arc |
| --- | --- | ---: | ---: |
| `target-identical` | the target moves; `arc rebase` replays the identical edit | 0 | 0 |
| `stacked-identical` | `arc rebase --parent parent` replays the identical edit | 3 | 3 |
| `stacked-reviewed` | the stacked head then gets a fresh approval | 0 | 0 |
| `stacked-fallback` | as `stacked-identical`, with `git replay` refused so `git rebase` runs | 3 | 3 |

All four agree. In `target-identical` the plan carries `replayed-identical`
from `ps-01` across different bases. In both stacked rows Arc reports
`no-valid-approval` and the plan carries no replayed approval. With the
`OntoTarget` guard removed, the model answers 0 for `stacked-identical` and
`stacked-fallback`, so the replay detects the missing rule. The scope
answers that the 480b2a85 replay compares are unchanged.

### Retained comparisons

The [budget](evidence/repin/ccbfb797/budget-results.json),
[permission](evidence/repin/3d77fc17/permission-results.json),
[scope](evidence/repin/480b2a85/scope-results.json) and
[subject](evidence/repin/3a95421e/subject-results.json) replays run beside
this digest and reproduce their retained bytes. That keeps the one
classified C31 label row `advisory-suspended` and the one classified C8
reading `approved-external`. All 230 named differential rows reproduce the
480b2a85 transcripts after substituting the comparison revision and
normalizing the executable path. Their counts and classified encoding
differences are those at ccbfb797. There were no skips, replay failures or
unclassified differences. The offline suites pass 796 model checks and 102
candidate checks.

Stacked rebases that stop on a conflict and finish with `--continue`, or
are abandoned with `--abort`, are not exercised. Neither are parent changes
that move, close or retarget between the pin and the replay. Integration of
a stacked child before or after its parent, closure-scoped export and
import refusals, companion Git bundles, the worker return path, bare-checkout
integration, post-integration role corrections, contested assurance reads
and exclusive admission order are not exercised either. These runs include
no generated, check-time or candidate differential cases.

## Re-pin at cad2a800

The [public capture](evidence/repin/cad2a800/CAPTURE.md) compares the clean
executable `arc 2026.9.29`, build `cad2a8007f2573aa8c5fb3417834f04a452d24ed`,
SHA-256 `b049327c51c546821c4c9a9f752a1f8b488d1e4f6d327de17745ee6b4b315608`,
with f8aa514d. The map, the topic and command index and all 308 help
surfaces agree. The [guide difference](evidence/repin/cad2a800/guide.diff)
is one paragraph of `change-integration`, the `arc rebase` description,
rewritten shorter. All 78 indexed topics print. `arc guide change-integration`
exits 0 with 15,764 bytes, and the capture records no topic refusal, which
answers the first f8aa514d finding.

### Contract classification

| Public surface | Permission and boundary |
| --- | --- |
| [Change integration](evidence/repin/cad2a800/topics/change-integration.txt), `rebase` (C1, C38, C48) | The rebase paragraph keeps the clean replay's inherited coordinates, the replaying session not being the implementer, the `git rebase` fallback with approval carry under `arc guide repair`, the conflict route and the live-claim refusal before the branch moves. It no longer says the patchset names exactly the tip that replay wrote, or that arc reads the ref Git updated. `arc rebase --help` still states both, and C1 cites it, so no clause changes. |

The contract and the model are unchanged apart from the comparison
revision.

### Replay without a committer identity

At f8aa514d a rebase in a repository with no committer identity replayed
under `arc-replay@invalid`, moved the branch, and then failed its snapshot
on that reserved address (C44). The
[identity probe](evidence/repin/cad2a800/identity-probe.py) repeats that
history in the sandbox for a target rebase and an `arc rebase --parent`
rebase. Fixture commits name their identity per command. The repository
configures no identity, only `user.name`, or a name with an `.invalid`
address. [Rows](evidence/repin/cad2a800/identity-results.json) keep each exit,
whether the branch moved, the patchsets added and the refusal text.

| Repository identity | Target | Parent | Refusal |
| --- | ---: | ---: | --- |
| none | 1 | 1 | "without a Git committer name" |
| `user.name` only | 1 | 1 | "without a Git committer email" |
| name and `tester@arc-model.invalid` | 1 | 1 | "with reserved-domain committer email" |

In all six rows the branch does not move, no patchset is recorded and the
head keeps its fixture committer. The rebase now refuses before replaying,
and each refusal names `user.name`, `user.email` or the matching
`GIT_COMMITTER_*` variable. No approval carries in either release, so C48's
answers are unchanged. The branch movement was a Git effect outside the
contract.

### Findings for arc's public documentation

1. **The replay identity refusal is undocumented.** Neither `arc rebase
   --help`, the `change-integration` topic nor `arc guide exit-codes`
   names the refusal of a missing or reserved committer identity, or that
   it happens before the branch moves. C44 names only the snapshot,
   readiness and integration refusals. The contract does not state the
   rebase refusal. It is recorded here as observed behaviour.

### Retained comparisons

The [stacked](evidence/repin/f8aa514d/stacked-results.json),
[budget](evidence/repin/ccbfb797/budget-results.json),
[permission](evidence/repin/3d77fc17/permission-results.json),
[scope](evidence/repin/480b2a85/scope-results.json) and
[subject](evidence/repin/3a95421e/subject-results.json) replays run beside
this digest and reproduce their retained bytes. That keeps the one
classified C31 label row `advisory-suspended` and the one classified C8
reading `approved-external`. All 230 named differential rows reproduce the
480b2a85 transcripts after substituting the comparison revision and
normalizing the executable path. Their counts and classified encoding
differences are those at f8aa514d. There were no skips, replay
failures or unclassified differences. The offline suites pass 796
model checks and 102 candidate checks.

Identity supplied only through `GIT_COMMITTER_*` variables, other reserved
domains, a rebase stopped on a conflict, and the `git rebase` fallback
without an identity are not probed. These runs include no generated,
check-time or candidate differential cases.
