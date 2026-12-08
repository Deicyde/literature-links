#!/usr/bin/env bash
# A project that requires this package from git, as README.md says, and exports its citations:
# the project of test/downstream, with the Mathlib and the Lean of this package.
# Usage: test/downstream.sh [URL [REV]]. By default the package is this checkout, at its HEAD.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
repo=$(cd "$root/.." && pwd)
url=${1:-$repo}
rev=${2:-$(git -C "$repo" rev-parse HEAD)}
mathlib=$(sed -n 's/^rev = "\(.*\)"$/\1/p' "$root/lakefile.toml")
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

cp -R "$root/test/downstream/." "$tmp"
cp "$root/lean-toolchain" "$tmp"
cat > "$tmp/lakefile.toml" <<TOML
name = "downstream"
defaultTargets = ["Downstream"]

[[require]]
name = "mathlib"
git = "https://github.com/leanprover-community/mathlib4"
rev = "$mathlib"

[[require]]
name = "literature-links"
git = "$url"
rev = "$rev"
subDir = "lean"

[[lean_lib]]
name = "Downstream"
TOML

cd "$tmp"
MATHLIB_NO_CACHE_ON_UPDATE=1 lake update
lake exe cache get
lake build
lake exe export_citations --repo https://example.com/downstream --commit 0000000 Downstream
cmp citations.jsonl expected.jsonl || { echo "FAILED: the export is not expected.jsonl"; cat citations.jsonl; exit 1; }
echo "test/downstream.sh: the project exports its citations"
