#!/usr/bin/env bash
# Run from the model root with an absolute ARC_BUILD and empty output directory.
set -euo pipefail
: "${ARC_BUILD:?}" "${OUT:?}"
pin=$(cd "$(dirname "$0")" && pwd)
repin="$PWD/evidence/repin"
base="$repin/480b2a85"
revision=$(awk '{print $4}' "$pin/build.txt")
short=${revision:0:8}
export TMPDIR="$OUT"
test "$(sha256sum "$ARC_BUILD" | cut -d' ' -f1)" = "$(cat "$pin/binary.sha256")"
timeout 12m cabal v2-build --offline -j2 --enable-tests
timeout 12m cabal v2-test --offline -j2 --test-show-details=direct
sandbox=$(timeout 12m cabal list-bin --offline -j2 arc-model-sandbox)
spec=$(timeout 12m cabal list-bin --offline -j2 test:spec)
differential=$(timeout 12m cabal list-bin --offline -j2 arc-model-differential)

# Rebuild the ccbfb797 capture from 480b2a85 and the 3a95421e, 3d77fc17 and
# ccbfb797 deltas.
timeout 12m "$sandbox" python3 "$repin/capture.py" "$ARC_BUILD" - "$OUT/public"
for file in build.txt binary.sha256 version.txt topic-errors.txt; do
  cmp "$pin/$file" "$OUT/public/$file"
done
mkdir "$OUT/previous"
cp -r "$base"/{overview,topics,commands,guide,help}.txt "$base/topics" "$OUT/previous/"
for prior in 3a95421e 3d77fc17 ccbfb797; do
  (cd "$OUT/previous" && patch -s -p1 < "$repin/$prior/guide.diff" && patch -s -p1 < "$repin/$prior/help.diff")
  cp "$repin/$prior"/topics/*.txt "$OUT/previous/topics/"
done
cmp "$OUT/previous/overview.txt" "$OUT/public/overview.txt"
diff -U0 --label "ccbfb797/topics.txt" --label "$short/topics.txt" \
  "$OUT/previous/topics.txt" "$OUT/public/topics.txt" > "$OUT/index.diff" || test $? = 1
diff -U0 --label "ccbfb797/commands.txt" --label "$short/commands.txt" \
  "$OUT/previous/commands.txt" "$OUT/public/commands.txt" >> "$OUT/index.diff" || test $? = 1
cmp "$pin/index.diff" "$OUT/index.diff"
for name in guide help; do
  diff -U0 --label "ccbfb797/$name.txt" --label "$short/$name.txt" \
    "$OUT/previous/$name.txt" "$OUT/public/$name.txt" > "$OUT/$name.diff" || test $? = 1
  cmp "$pin/$name.diff" "$OUT/$name.diff"
done
# The one indexed topic the executable refuses to print is absent from the
# capture; its text stays in the complete guide, which the guide delta covers.
cp -r "$OUT/previous/topics" "$OUT/topics"
cp "$pin"/topics/*.txt "$OUT/topics/"
cut -f1 "$pin/topic-errors.txt" | sed 's/^guide //' | while read -r topic; do
  rm "$OUT/topics/$topic.txt"
done
diff -r "$OUT/topics" "$OUT/public/topics"

# C48 stacked replay against the model.
timeout 12m "$sandbox" python3 "$pin/stacked-replay.py" "$ARC_BUILD" "$spec" > "$OUT/stacked-results.json"
cmp "$pin/stacked-results.json" "$OUT/stacked-results.json"

# Prior replays beside this digest reproduce their retained bytes.
mkdir "$OUT/prior"
cp "$repin/ccbfb797/budget-replay.py" "$repin/3d77fc17/permission-replay.py" \
  "$repin/3a95421e/subject-replay.py" "$repin/c4ee5de5/scope-replay.py" "$pin/binary.sha256" "$OUT/prior/"
timeout 12m "$sandbox" python3 "$OUT/prior/budget-replay.py" "$ARC_BUILD" "$spec" > "$OUT/budget-results.json"
cmp "$repin/ccbfb797/budget-results.json" "$OUT/budget-results.json"
timeout 12m "$sandbox" python3 "$OUT/prior/permission-replay.py" "$ARC_BUILD" "$spec" > "$OUT/permission-results.json"
cmp "$repin/3d77fc17/permission-results.json" "$OUT/permission-results.json"
timeout 12m "$sandbox" python3 "$OUT/prior/subject-replay.py" "$ARC_BUILD" "$spec" > "$OUT/subject-results.json"
cmp "$repin/3a95421e/subject-results.json" "$OUT/subject-results.json"
timeout 12m "$sandbox" python3 "$OUT/prior/scope-replay.py" "$ARC_BUILD" "$spec" > "$OUT/scope-results.json"
cmp "$base/scope-results.json" "$OUT/scope-results.json"
for channel in decision execution coverage; do
  timeout 12m "$differential" --arc "$ARC_BUILD" --channel "$channel" \
    --cases 0 --check-time-cases 0 | sed '2s/arc = .*/arc = <pinned-arc>/' \
    > "$OUT/results-$channel.txt"
  sed "1s/480b2a853159d92fc7668bcb42868896d5e514ee/$revision/" \
    "$base/results-$channel.txt" | cmp - "$OUT/results-$channel.txt"
done
