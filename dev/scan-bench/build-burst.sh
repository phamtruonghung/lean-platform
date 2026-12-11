#!/usr/bin/env bash
#
# Build the bench-only burst entry (frontend/tool/scan_bench/burst_main.dart) in the
# pinned Flutter image, against a COPY of frontend/, and put the result in
# dev/scan-bench/tmp/burst-web/. Mirrors scripts/flutter-ci.sh (copy, never
# bind-mount the real tree; capped container; shared pub cache volume).
#
#     dev/scan-bench/build-burst.sh
#     MODE=profile dev/scan-bench/build-burst.sh   # keep js names; default is release
#     CHECKS=0 dev/scan-bench/build-burst.sh       # skip analyze + module seams
#
# The built page's `--base-href` is "/" so it is served from the root of a static server.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo"

CPUS="${CPUS:-4}"
MEMORY="${MEMORY:-4g}"
IMAGE="${IMAGE:-ghcr.io/cirruslabs/flutter:3.44.0}"
PUB_CACHE_VOLUME="${PUB_CACHE_VOLUME-lean-platform-pub-cache}"
MODE="${MODE:-release}"
CHECKS="${CHECKS:-1}"
OUT="$repo/dev/scan-bench/tmp/burst-web"

# What is being built: HEAD, plus -dirty when frontend/ (the part that is copied) has local changes.
# Taken before the build so the stamp describes the tree that was copied.
sha="$(git rev-parse HEAD)"
if [ -n "$(git status --porcelain -- frontend)" ]; then sha="$sha-dirty"; fi

work="$(mktemp -d "${TMPDIR:-/tmp}/burst-build.XXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/app"
mkdir -p "$app"

echo "== copying frontend/ -> $app"
rsync -a --exclude build/ --exclude .dart_tool/ frontend/ "$app/"

volume_args=()
if [ -n "$PUB_CACHE_VOLUME" ]; then
  volume_args=(-v "$PUB_CACHE_VOLUME:/root/.pub-cache")
fi

echo "== caps: cpus=$CPUS memory=$MEMORY image=$IMAGE mode=$MODE"
docker run --rm \
  --cpus="$CPUS" \
  --memory="$MEMORY" --memory-swap="$MEMORY" \
  -v "$work:/work" \
  ${volume_args[@]+"${volume_args[@]}"} \
  -w /work/app \
  "$IMAGE" \
  bash -c '
    set -euo pipefail
    timeout 900 flutter pub get
    if [ "$2" = 1 ]; then
      echo "== flutter analyze"
      timeout 900 flutter analyze 2>&1 | tail -n 5
      echo "== check_module_seams"
      dart run tool/check_module_seams.dart 2>&1 | tail -n 5
    fi
    timeout 1800 flutter build web -t tool/scan_bench/burst_main.dart --"$1" --base-href /
  ' _ "$MODE" "$CHECKS"

if ! cmp -s frontend/pubspec.lock "$app/pubspec.lock"; then
  echo "NOTE: pubspec.lock differs in the build copy (the real one is untouched)"
fi

rm -rf "$OUT"
mkdir -p "$OUT"
cp -r "$app/build/web/." "$OUT/"
printf '%s\n' "$sha" > "$OUT/build-sha.txt"
echo "== built: $OUT ($sha)"
