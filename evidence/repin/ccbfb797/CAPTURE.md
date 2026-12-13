# Gate budget modes

The clean Arc executable reports version `arc 2026.9.29` and revision
`ccbfb797a8fb5d6efb335c665168307d629d21aa`. Its SHA-256 is
`eaa7084c4b963106208947ec74c8f3bdc4bd163cbcd391b549628594feccd840`.
The public source for the contract is the executable's guide and command
help. The [build](build.txt), [version](version.txt) and [digest](binary.sha256)
identify the comparison independently of the model checkout.

## Reproduction

Use the compiler in the Cabal project and an absolute path to the pinned
executable. Run from the model root under Bash with `OUT` set to an empty
absolute directory on disk.

```bash
export ARC_BUILD OUT
bash evidence/repin/ccbfb797/reproduce.sh
```

The [script](reproduce.sh) checks the digest and runs both offline suites.
The model sandbox captures the bare map, all 78 indexed topics, the complete
guide and 302 help surfaces with [capture.py](../capture.py). The script
rebuilds the 3d77fc17 capture from [480b2a85](../480b2a85) and the
[3a95421e](../3a95421e) and [3d77fc17](../3d77fc17) deltas. The
[guide](guide.diff) and [help](help.diff) deltas use zero context against
that reconstruction. Overlay [topics](topics/) on its topic directory. The
map and both indexes are byte-identical. The script regenerates both deltas
and compares every topic.

## Witnesses

The [budget replay](budget-replay.py) builds each history in the sandbox
from a repository whose `.arc/gates.toml` declares one budgeted gate. A slow
command sleeps 300 ms against a 50 ms budget. Its execution limit is ten
budgets, so it completes. A timed-out command outlives that limit, and a
fast one fits a 5 s budget. No history holds a within-budget pass of the
slow declaration, so no busy-host reference exists and no overrun can be
excused. The replay compares four facts with the model's answers from
`spec --budget-answers`:

- the exit status of `arc verify`, reduced to zero or nonzero
- the exit status of `arc check`
- whether `gates-not-green` is absent from its blockers
- the gate's budget verdict, where the model names `advisory-overrun` or
  `suspended`

Integration rows compare the exit of `arc integrate`. Publication rows
compare whether `arc publication --target master` refuses, after an
integration has recorded master as the destination. The integration row
also asserts that the dry run's plan and the integration event carry the
same `gate_budget_authorizations`. [Rows](budget-results.json) keep both
answers and an `observed` record of Arc's blockers, verdicts, warning,
recorded authorization and performance items. Only the exact
`advisory-suspended` difference is classified.

The [permission](../3d77fc17/permission-replay.py),
[subject](../3a95421e/subject-replay.py) and
[scope](../c4ee5de5/scope-replay.py) replays run beside this executable
digest. Each output must match its retained bytes. The three named
differential transcripts use the prior
[decision](../480b2a85/results-decision.txt),
[execution](../480b2a85/results-execution.txt) and
[coverage](../480b2a85/results-coverage.txt) files with this revision on
line one. Line two normalizes the executable path. All other bytes are
compared. Generated and check-time draws are disabled.
