# Replay identity

The clean Arc executable reports version `arc 2026.9.29` and revision
`cad2a8007f2573aa8c5fb3417834f04a452d24ed`. Its SHA-256 is
`b049327c51c546821c4c9a9f752a1f8b488d1e4f6d327de17745ee6b4b315608`.
The public source for the contract is the executable's guide and command
help. The [build](build.txt), [version](version.txt) and [digest](binary.sha256)
identify the comparison independently of the model checkout.

## Reproduction

Use the compiler in the Cabal project and an absolute path to the pinned
executable. Run from the model root under Bash with `OUT` set to an empty
absolute directory on disk.

```bash
export ARC_BUILD OUT
bash evidence/repin/cad2a800/reproduce.sh
```

The [script](reproduce.sh) checks the digest and runs both offline suites.
The model sandbox captures the bare map, all 78 indexed topics, the complete
guide and 308 help surfaces with [capture.py](../capture.py), and requires
that no topic refusal is recorded. The script rebuilds the f8aa514d capture
from [480b2a85](../480b2a85) and the [3a95421e](../3a95421e),
[3d77fc17](../3d77fc17), [ccbfb797](../ccbfb797) and [f8aa514d](../f8aa514d)
deltas, the last one's index delta included. The topic f8aa514d refused keeps
its ccbfb797 text there. The [guide](guide.diff), [help](help.diff) and
[index](index.diff) deltas use zero context against that reconstruction; the
help and index deltas are empty. Overlay [topics](topics/) on its topic
directory. The map is byte-identical. The script regenerates every delta and
compares every topic.

## Witnesses

The [identity probe](identity-probe.py) builds six histories in the sandbox
from a repository with one required gate. Fixture commits name their identity
per command; the repository configures none, only `user.name`, or a name with
a reserved `.invalid` address. A child change with one new file is then
replayed onto its moved target with `arc rebase`, or onto an open sibling
parent change with `arc rebase --parent`. [Rows](identity-results.json) keep
the exit, whether the branch moved, the patchsets added, whether the head
carries `arc-replay@invalid`, and the first lines of output. No commit id is
kept, so the bytes reproduce.

The [stacked](../f8aa514d/stacked-replay.py),
[budget](../ccbfb797/budget-replay.py),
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
