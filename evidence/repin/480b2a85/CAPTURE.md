# Public interface and permission comparison

Arc reports version 2026.9.29 and clean build
`480b2a853159d92fc7668bcb42868896d5e514ee`. The executable's SHA-256 is
`ae1099668755ce50fd4924b2f00cc088402daed79395f37653cbee76a731f370`.
The executable name in usage lines comes from a byte-identical copy
named `arc`. No source checkout, README or private ledger supplies evidence.

The bare map is in `overview.txt`, the complete guide in `guide.txt` and
the topic index in `topics.txt`. The 78 topic captures in `topics/` use
that index. The 302 help surfaces in `help.txt` follow `commands.txt`.
The five unified differences compare with c4ee5de5. The capture script
normalizes the sandbox value in help.

## Reproduction

Use the compiler pinned by the Cabal project. Supply the absolute path
to the comparison executable as `ARC_BUILD` and an empty absolute output
directory as `OUT`. Run from the model root under Bash.

```bash
set -euo pipefail
evidence="$PWD/evidence/repin/480b2a85"
previous="$PWD/evidence/repin/c4ee5de5"
test "$(sha256sum "$ARC_BUILD" | cut -d' ' -f1)" = "$(cat "$evidence/binary.sha256")"
cp "$ARC_BUILD" "$OUT/arc"
timeout 12m cabal v2-build --offline -j2 --enable-tests
timeout 12m cabal v2-test --offline -j2 --test-show-details=direct
sandbox=$(cabal list-bin --offline -j2 arc-model-sandbox)
spec=$(cabal list-bin --offline -j2 test:spec)
differential=$(cabal list-bin --offline -j2 arc-model-differential)
timeout 12m "$sandbox" python3 "$evidence/../capture.py" "$OUT/arc" - "$OUT/public"
for name in overview guide topics commands help; do
  diff -u --label "c4ee5de5/$name.txt" --label "480b2a85/$name.txt" \
    "$previous/$name.txt" "$OUT/public/$name.txt" > "$OUT/$name.diff" || test $? = 1
  cmp "$OUT/$name.diff" "$evidence/$name.txt.from-c4ee5de5.diff"
done
diff -r "$evidence/topics" "$OUT/public/topics"
timeout 12m "$sandbox" python3 "$evidence/permission-replay.py" "$ARC_BUILD" "$spec" \
  > "$OUT/permission-results.json"
cmp "$OUT/permission-results.json" "$evidence/permission-results.json"
cp "$previous/scope-replay.py" "$evidence/binary.sha256" "$OUT/"
timeout 12m "$sandbox" python3 "$OUT/scope-replay.py" "$ARC_BUILD" "$spec" \
  > "$OUT/scope-results.json"
cmp "$OUT/scope-results.json" "$evidence/scope-results.json"
for channel in decision execution coverage; do
  timeout 12m "$differential" --arc "$ARC_BUILD" --channel "$channel" \
    --cases 0 --check-time-cases 0 | sed '2s/arc = .*/arc = <pinned-arc>/' \
    > "$OUT/results-$channel.txt"
  cmp "$OUT/results-$channel.txt" "$evidence/results-$channel.txt"
done
```

The before run uses model revision
`f608feade6a2f0ef9d7d5e78664b19ae8fa77228` with the same executable,
build and suite options and three channel commands. Compare its transcripts
with `before-CHANNEL.txt`. The revision on line one identifies the model's
contract. Line two identifies the supplied executable by the placeholder
`<pinned-arc>` in both runs. Only line one differs.

The permission replay reads `--permission-answers` from the pure fixtures.
The integer is a command exit status, including 2 for no admitted move
under `history resolve`. Each ready check must also agree with the JSON
ready flag. Explicit assertions verify observation of the same predecessor,
eligibility, debt publication and reuse on refusal, target immobility,
supersession of both tips, the exact selected debt or verdict, stale guard
intent, the mapped successor and branch identity after withdrawal. The
script retains both answers for the two classified C5 differences. Other
differences, missing cases or broken structural assertions fail the replay.
The scope replay uses the previous script unchanged beside this pin's
digest. Its 47 controls and value conventions are described in the
[previous capture](../c4ee5de5/CAPTURE.md).
