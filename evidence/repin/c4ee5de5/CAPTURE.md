# Public interface and bounded comparison

The installed Arc 2026.9.29 executable reported clean build
`c4ee5de58618bfcecb25728a15b2ae82d33d64c6`. The copied executable has SHA-256
`7bb76f8ebd38c463ec974adc5cbf704e9ecc6ef7aef7e60049e7c0e527e152be`.
The sandbox capture and comparisons use this copy. The digest and build
identify the executable independently of its release number.

`overview.txt` contains the bare command. `guide.txt` contains the complete
guide. `topics.txt` indexes the 77 routes in `topics/`. The 294 help surfaces
in `help.txt` follow `commands.txt` order. The five text differences use the
retained 954f2334 capture. Individual routes are also directly comparable by
file name. No source checkout or README is needed for the capture.

## Reproduction

Run in the model checkout with an absolute path to the pinned executable in
`ARC_BUILD`. The capture script's dash omits checkout material. Use a fresh
absolute output directory in `CAPTURE`. The commands below require the GHC
version in the Cabal project.

```sh
cabal v2-build --enable-tests -j2
sandbox=$(cabal list-bin arc-model-sandbox)
spec=$(cabal list-bin test:spec)
differential=$(cabal list-bin arc-model-differential)
evidence="$PWD/evidence/repin/c4ee5de5"
"$sandbox" python3 "$evidence/../capture.py" "$ARC_BUILD" - "$CAPTURE"
"$sandbox" python3 "$evidence/scope-replay.py" "$ARC_BUILD" "$spec"
for channel in decision execution coverage; do
  "$differential" --arc "$ARC_BUILD" --channel "$channel" --cases 0 --check-time-cases 0
done
```

`scope-replay.py` checks the digest, creates fixtures in the sealed sandbox
and compares named observations with the spec executable's `--scope-answers`
projection. An absent case, unexpected command failure, failed structural
assertion or unequal answer fails the run. The fallback fixture substitutes a
sandbox-local Git dispatcher that declines replay and records whether real
Git rebase ran. The other fixtures use Git directly within the sandbox.
Each channel transcript replaces the executable path with `<pinned-arc>`.

The integer results in `scope-results.json` are first-blocker exit codes
or successful command exits. The three count cases report eligible rounds.
The debt and after-resolution cases use 1 for a findings-deferred obligation.
After-audit reports the number of remaining obligations. Assertions also
check the exact triage and replay plan fields, baseline reasons, read-only
preview, ungated event history, both repositories' unchanged event histories
and target heads on refusal, group order and both target movements on success.
