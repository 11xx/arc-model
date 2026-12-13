# Stacked replay

The clean Arc executable reports version `arc 2026.9.29` and revision
`f8aa514db2a8b843178954ab636cb373c9d613bc`. Its SHA-256 is
`a77f6df80cad17c5c2188aea8649b8d0424add2f87bf9d2209bebf24c81964df`.
The public source for the contract is the executable's guide and command
help. The [build](build.txt), [version](version.txt) and [digest](binary.sha256)
identify the comparison independently of the model checkout.

## Reproduction

Use the compiler in the Cabal project and an absolute path to the pinned
executable. Run from the model root under Bash with `OUT` set to an empty
absolute directory on disk.

```bash
export ARC_BUILD OUT
bash evidence/repin/f8aa514d/reproduce.sh
```

The [script](reproduce.sh) checks the digest and runs both offline suites.
The model sandbox captures the bare map, 77 of the 78 indexed topics, the
complete guide and 308 help surfaces with [capture.py](../capture.py).
`arc guide change-integration` exits 1 with "compiled topic exceeds its byte
budget". [topic-errors.txt](topic-errors.txt) records that refusal, and the
topic's text remains in the complete guide. The script rebuilds the ccbfb797
capture from [480b2a85](../480b2a85) and the [3a95421e](../3a95421e),
[3d77fc17](../3d77fc17) and [ccbfb797](../ccbfb797) deltas. The
[guide](guide.diff), [help](help.diff) and [index](index.diff) deltas use
zero context against that reconstruction. The index delta covers the topic
and command lists. Overlay [topics](topics/) on its topic directory and
remove each refused topic. The map is byte-identical. The script
regenerates every delta and compares every topic.

## Witnesses

The [stacked replay](stacked-replay.py) builds each history in the sandbox
from a repository with one required gate and its own committer identity. A
child change adds one file, is approved by another actor, and passes its gate.
It is then replayed onto its moved target with `arc rebase`, or onto an open
sibling parent change with `arc rebase --parent`. Both replays carry the
identical edit. The replay compares the exit of `arc check` with the model's
answers from `spec --stacked-answers`, for these histories:

- the target replay
- the stacked replay
- the stacked replay after a fresh approval
- the stacked replay through the `git rebase` fallback, forced by refusing
  `git replay`

[Rows](stacked-results.json) keep both answers and an `observed` record of
Arc's blockers and the dry run's `replayed_approval`. Commit ids are reduced
to whether the reviewed and replayed bases differ, so the bytes reproduce.

The [budget](../ccbfb797/budget-replay.py),
[permission](../3d77fc17/permission-replay.py),
[subject](../3a95421e/subject-replay.py) and
[scope](../c4ee5de5/scope-replay.py) replays run beside this executable
digest. Each output must match its retained bytes. The three named
differential transcripts use the prior
[decision](../480b2a85/results-decision.txt),
[execution](../480b2a85/results-execution.txt) and
[coverage](../480b2a85/results-coverage.txt) files with this revision on
line one. Line two normalizes the executable path. All other bytes are
compared. Generated and check-time draws are disabled.
