#!/usr/bin/env bash
# Run from the model root with an absolute ARC_BUILD and empty output directory.
set -euo pipefail
: "${ARC_BUILD:?}" "${OUT:?}"
pin=$(cd "$(dirname "$0")" && pwd)
base="$PWD/evidence/repin/480b2a85"
prior="$PWD/evidence/repin/3a95421e"
revision=$(awk '{print $4}' "$pin/build.txt")
short=${revision:0:8}
export TMPDIR="$OUT"
test "$(sha256sum "$ARC_BUILD" | cut -d' ' -f1)" = "$(cat "$pin/binary.sha256")"
timeout 12m cabal v2-build --offline -j2 --enable-tests
timeout 12m cabal v2-test --offline -j2 --test-show-details=direct
sandbox=$(timeout 12m cabal list-bin --offline -j2 arc-model-sandbox)
spec=$(timeout 12m cabal list-bin --offline -j2 test:spec)
differential=$(timeout 12m cabal list-bin --offline -j2 arc-model-differential)

timeout 12m "$sandbox" python3 "$base/../capture.py" "$ARC_BUILD" - "$OUT/public"
for file in build.txt binary.sha256 version.txt; do
  cmp "$pin/$file" "$OUT/public/$file"
done
mkdir "$OUT/previous"
cp -r "$base"/{overview,topics,commands,guide,help}.txt "$base/topics" "$OUT/previous/"
(cd "$OUT/previous" && patch -s -p1 < "$prior/guide.diff" && patch -s -p1 < "$prior/help.diff")
cp "$prior"/topics/*.txt "$OUT/previous/topics/"
for name in overview topics commands; do
  cmp "$OUT/previous/$name.txt" "$OUT/public/$name.txt"
done
for name in guide help; do
  diff -U0 --label "3a95421e/$name.txt" --label "$short/$name.txt" \
    "$OUT/previous/$name.txt" "$OUT/public/$name.txt" > "$OUT/$name.diff" || test $? = 1
  cmp "$pin/$name.diff" "$OUT/$name.diff"
done
cp -r "$OUT/previous/topics" "$OUT/topics"
cp "$pin"/topics/*.txt "$OUT/topics/"
diff -r "$OUT/topics" "$OUT/public/topics"

timeout 12m "$sandbox" python3 "$pin/permission-replay.py" "$ARC_BUILD" "$spec" > "$OUT/permission-results.json"
cmp "$pin/permission-results.json" "$OUT/permission-results.json"
cp "$prior/subject-replay.py" "$PWD/evidence/repin/c4ee5de5/scope-replay.py" "$pin/binary.sha256" "$OUT/"
timeout 12m "$sandbox" python3 "$OUT/subject-replay.py" "$ARC_BUILD" "$spec" > "$OUT/subject-results.json"
cmp "$prior/subject-results.json" "$OUT/subject-results.json"
timeout 12m "$sandbox" python3 "$OUT/scope-replay.py" "$ARC_BUILD" "$spec" > "$OUT/scope-results.json"
cmp "$base/scope-results.json" "$OUT/scope-results.json"
for channel in decision execution coverage; do
  timeout 12m "$differential" --arc "$ARC_BUILD" --channel "$channel" \
    --cases 0 --check-time-cases 0 | sed '2s/arc = .*/arc = <pinned-arc>/' \
    > "$OUT/results-$channel.txt"
  sed "1s/480b2a853159d92fc7668bcb42868896d5e514ee/$revision/" \
    "$base/results-$channel.txt" | cmp - "$OUT/results-$channel.txt"
done
