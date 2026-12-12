#!/usr/bin/env bash
# Run from the model root with an absolute ARC_BUILD and empty output directory.
set -euo pipefail
: "${ARC_BUILD:?}" "${OUT:?}"
pin=$(cd "$(dirname "$0")" && pwd)
prior="$PWD/evidence/repin/480b2a85"
revision=$(awk '{print $4}' "$pin/build.txt")
short=${revision:0:8}
export TMPDIR="$OUT"
timeout 12m cabal v2-build --offline -j2 --enable-tests
timeout 12m cabal v2-test --offline -j2 --test-show-details=direct
sandbox=$(timeout 12m cabal list-bin --offline -j2 arc-model-sandbox)
spec=$(timeout 12m cabal list-bin --offline -j2 test:spec)
differential=$(timeout 12m cabal list-bin --offline -j2 arc-model-differential)

timeout 12m "$sandbox" python3 "$prior/../capture.py" "$ARC_BUILD" - "$OUT/public"
for file in build.txt binary.sha256 version.txt; do
  cmp "$pin/$file" "$OUT/public/$file"
done
for name in overview topics commands; do
  cmp "$prior/$name.txt" "$OUT/public/$name.txt"
done
for name in guide help; do
  diff -U0 --label "480b2a85/$name.txt" --label "$short/$name.txt" \
    "$prior/$name.txt" "$OUT/public/$name.txt" > "$OUT/$name.diff" || test $? = 1
  cmp "$pin/$name.diff" "$OUT/$name.diff"
done
cp -r "$prior/topics" "$OUT/topics"
cp "$pin"/topics/*.txt "$OUT/topics/"
diff -r "$OUT/topics" "$OUT/public/topics"

timeout 12m "$sandbox" python3 "$pin/subject-replay.py" "$ARC_BUILD" "$spec" > "$OUT/subject-results.json"
cmp "$pin/subject-results.json" "$OUT/subject-results.json"
cp "$prior/permission-replay.py" "$prior/../c4ee5de5/scope-replay.py" "$pin/binary.sha256" "$OUT/"
for name in permission scope; do
  timeout 12m "$sandbox" python3 "$OUT/$name-replay.py" "$ARC_BUILD" "$spec" > "$OUT/$name-results.json"
  cmp "$prior/$name-results.json" "$OUT/$name-results.json"
done
for channel in decision execution coverage; do
  timeout 12m "$differential" --arc "$ARC_BUILD" --channel "$channel" \
    --cases 0 --check-time-cases 0 | sed '2s/arc = .*/arc = <pinned-arc>/' \
    > "$OUT/results-$channel.txt"
  sed "1s/480b2a853159d92fc7668bcb42868896d5e514ee/$revision/" \
    "$prior/results-$channel.txt" | cmp - "$OUT/results-$channel.txt"
done
