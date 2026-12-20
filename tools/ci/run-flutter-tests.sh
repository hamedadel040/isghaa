#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Run the Flutter test suite in small sequential chunks.
#
# Why: one `flutter test` over the whole suite keeps a resident
# compiler plus every test isolate alive and can be OOM-killed on
# small machines; worse, a killed compiler has been observed to
# leave `flutter test` exiting 0 with a truncated log, which CI
# then reported as PASS. Chunking bounds peak memory, and every
# chunk must print "All tests passed" or this script fails.
#
# Usage: run-flutter-tests.sh <flutter-bin> [extra flutter test args...]
# Env:   CI_FLUTTER_TEST_CHUNK  files per chunk (default 12)
set -u

FLUTTER="${1:?usage: run-flutter-tests.sh <flutter-bin> [args...]}"
shift
chunk_size="${CI_FLUTTER_TEST_CHUNK:-12}"
case "$chunk_size" in
  ''|*[!0-9]*|0) echo "FAIL: CI_FLUTTER_TEST_CHUNK must be a positive integer" >&2; exit 2 ;;
esac

# Run from app/ (check-app.sh cd's there). Sorted for determinism.
mapfile -t test_files < <(printf '%s\n' test/*_test.dart | sort)
if [ "${#test_files[@]}" -eq 0 ] || [ ! -e "${test_files[0]}" ]; then
  echo "FAIL: no test/*_test.dart files found from $(pwd)" >&2
  exit 2
fi

total="${#test_files[@]}"
chunks=$(( (total + chunk_size - 1) / chunk_size ))
echo "flutter test: $total files in $chunks chunk(s) of <=$chunk_size, concurrency=1"

tmp_log="$(mktemp "${TMPDIR:-/tmp}/isghaa-flutter-test.XXXXXX.log")"
trap 'rm -f "$tmp_log"' EXIT

index=0
chunk_no=0
while [ "$index" -lt "$total" ]; do
  chunk_no=$((chunk_no + 1))
  chunk=("${test_files[@]:index:chunk_size}")
  echo ""
  echo "== chunk $chunk_no/$chunks: ${chunk[0]} .. ${chunk[-1]}"
  # Extra args first so callers can still pass e.g. --name filters;
  # chunk files last so they always scope the run.
  "$FLUTTER" test --concurrency=1 "$@" "${chunk[@]}" 2>&1 | tee "$tmp_log"
  rc="${PIPESTATUS[0]}"
  if [ "$rc" -ne 0 ]; then
    echo "FAIL: chunk $chunk_no exited $rc" >&2
    exit 1
  fi
  # Guard against a compiler OOM that exits 0 with a cut log:
  # a real green chunk always ends with this line and never
  # reports a loading error.
  if ! grep -q "All tests passed" "$tmp_log"; then
    echo "FAIL: chunk $chunk_no exited 0 without 'All tests passed'" >&2
    echo "      (truncated log / dead compiler must not pass CI)" >&2
    exit 1
  fi
  if grep -qE "loading .* \[E\]|compiler exited unexpectedly" "$tmp_log"; then
    echo "FAIL: chunk $chunk_no log contains a loading/compiler error" >&2
    exit 1
  fi
  index=$((index + chunk_size))
done

echo ""
echo "flutter test: all $chunks chunk(s) passed ($total files)"
