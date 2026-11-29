#!/bin/sh
# Verifies (default) or updates (--update) moonbit_codegen golden fixtures.
# Check mode never mutates files:
#   1. Renderer output must match committed golden/*.mbt byte-for-byte.
#   2. Every golden file must parse cleanly under the binary `moonfmt` and
#      formatting with `moonfmt` must be strictly idempotent.
# Run from the repo root.
set -eu
cd "$(dirname "$0")/.."

if [ "${1:-}" = "--update" ]; then
  rm -f moonbit_codegen/golden/*.mbt moonbit_codegen/golden/*.actual
  moon test --target native moonbit_codegen/goldentest >/dev/null 2>&1 || true
  moon test --target native moonbit_codegen/goldentest
  echo "updated golden fixtures"
  exit 0
fi

# 1. Rendered output must parse cleanly and match committed golden files byte-for-byte.
moon test --target native moonbit_codegen/goldentest

# 2. Every committed golden file must format idempotently under binary `moonfmt`.
#    Note: `goldentest` already validates syntax via `@ast.parse_source` so
#    unparseable files can never slip through `moonfmt`'s silent-echo fallback.
tmp1=$(mktemp --suffix=.mbt)
tmp2=$(mktemp --suffix=.mbt)
trap 'rm -f "$tmp1" "$tmp2"' EXIT

for f in moonbit_codegen/golden/*.mbt; do
  moonfmt "$f" > "$tmp1"
  moonfmt "$tmp1" > "$tmp2"
  diff -u "$tmp1" "$tmp2"
done

echo "golden fixtures match renderer output and pass binary moonfmt idempotence"
