# Represented reviewers and permission

The clean Arc executable reports revision `3a95421e0a6e88b2c2d51746c67c1e6dc76ba885`.
Its SHA-256 is `a054e7c6b6fcb4635b38208cad130d1766390b19be1c6b12c680636c645a37fa`.
The public source for the contract is the executable's guide and command
help. The [build](build.txt), [version](version.txt) and [digest](binary.sha256)
identify the comparison independently of the model checkout.

## Reproduction

Use the compiler in the Cabal project and an absolute path to the pinned
executable named `arc`. Run from the model root under Bash with `OUT`
set to an empty absolute directory on disk.

```bash
export ARC_BUILD OUT
bash evidence/repin/3a95421e/reproduce.sh
```

The [script](reproduce.sh) runs both offline suites. The model sandbox
captures the bare map, all 78 indexed topics, the complete guide and
302 help surfaces, using [capture.py](../capture.py) without a source
checkout. The [guide](guide.diff) and [help](help.diff) deltas use zero
context against [480b2a85](../480b2a85). Apply either with `patch -p1`
in a copy of that directory. Overlay [topics](topics/) on its topic
directory. The map and both indexes are byte-identical. The script
checks the full capture against this reconstruction by regenerating the
deltas and comparing every topic.

## Witnesses

[Subject replay](subject-replay.py) obtains predictions from the spec's
`--subject-answers` before running Arc. Each dry-run repository has one dangerous
edit, a declared author under `impl-model#high`, no debt, and a recorded
approval. The recorder is separate from the writing session. Actor
labels normalize to author, recorder and reader according to equality.
One snapshot represents its first explicit contributor. The policy
forbids self-approval except in the policy-off control.

[Rows](subject-results.json) pair the resolved input's model decision
with the observed dry-run exit. Zero requires the same verdict selected
by check and plan on the exact snapshot. Three requires a self-approval
rejection and the missing-approval blocker. A dry run leaves the events
and target unchanged. The bare name has both input readings. Recorder
provenance is observed separately. Two malformed declarations are
write-admission controls without a model decision.

The [permission](../480b2a85/permission-results.json) and
[scope](../480b2a85/scope-results.json) comparisons use the prior scripts
beside this executable digest. Each output must match its retained bytes,
including both C5 disagreements. The three named differential transcripts
use the prior [decision](../480b2a85/results-decision.txt),
[execution](../480b2a85/results-execution.txt) and
[coverage](../480b2a85/results-coverage.txt) files with this revision
on line one. Line two normalizes the executable path. All other bytes
are compared. Generated and check-time draws are disabled.
