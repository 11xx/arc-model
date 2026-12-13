# Independent first verdicts and external approval

The clean Arc executable reports version `arc 2026.9.29` and revision
`3d77fc1779f1a99ed548b36d5ce8e0c277de6ae2`. Its SHA-256 is
`8c97e4124c68c17ee1f669aee98601ba4796b6529229707260308a576ecccb03`.
The public source for the contract is the executable's guide and command
help. The [build](build.txt), [version](version.txt) and [digest](binary.sha256)
identify the comparison independently of the model checkout.

## Reproduction

Use the compiler in the Cabal project and an absolute path to the pinned
executable. Run from the model root under Bash with `OUT` set to an empty
absolute directory on disk.

```bash
export ARC_BUILD OUT
bash evidence/repin/3d77fc17/reproduce.sh
```

The [script](reproduce.sh) checks the digest and runs both offline suites.
The model sandbox captures the bare map, all 78 indexed topics, the complete
guide and 302 help surfaces with [capture.py](../capture.py). The script
rebuilds the 3a95421e capture from [480b2a85](../480b2a85) and the
[3a95421e](../3a95421e) deltas. The [guide](guide.diff) and [help](help.diff)
deltas use zero context against that reconstruction. Overlay [topics](topics/)
on its topic directory. The map and both indexes are byte-identical. The
script regenerates both deltas and compares every topic.

## Witnesses

[Permission replay](permission-replay.py) extends the 480b2a85 replay. Each
first judgment must record `supersedes` with an empty observation. A fork's
parent records the same, and each sibling observes only the parent. Five
rows are new:

- `roots-request-external` and `request-external` add an external approval
  of the head beside a standing request among independent roots and in a
  fork.
- `approved-external` adds one beside two competing approvals with no debt.
- `external-alone` is the positive control: a single repository with no
  local verdict, where the external approval authorizes.
- `corroborated` records an approval and then a corroboration by a second
  reader. The dry run must select the first approval.

Before that, a corroboration with no standing verdict must be refused and
append no event. When an external approval authorizes, the dry run must
select that external event with neither a verdict nor a debt. The
replay repositories declare no danger path and leave `forbid_self_approval`
off. The model's answers for the external rows use that policy.
[Rows](permission-results.json) keep both answers. Only the exact
`approved-external` difference is classified.

The [subject](../3a95421e/subject-results.json) and
[scope](../480b2a85/scope-results.json) comparisons use the prior scripts
beside this executable digest. Each output must match its retained bytes.
The three named differential transcripts use the prior
[decision](../480b2a85/results-decision.txt),
[execution](../480b2a85/results-execution.txt) and
[coverage](../480b2a85/results-coverage.txt) files with this revision on
line one. Line two normalizes the executable path. All other bytes are
compared. Generated and check-time draws are disabled.
