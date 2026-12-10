#!/usr/bin/env bash
# Exports the citations of Mathlib to OUT, by default citations.jsonl: a project that requires
# Mathlib, on Mathlib's Lean, and this package, as lean/README.md says, runs the exporter on
# Mathlib's libraries Mathlib, Archive and Counterexamples.
# Usage: lean/mathlib-citations.sh [OUT [MATHLIB]]
# MATHLIB is a revision of Mathlib, by default the commit of its master. The package is this
# checkout at its HEAD, which Lake can fetch only from a clone with its full history.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
rev=$(git -C "$root" rev-parse HEAD)
out=${1:-citations.jsonl}
out=$(cd "$(dirname "$out")" && pwd)/$(basename "$out")
repo=https://github.com/leanprover-community/mathlib4
mathlib=${2:-$(git ls-remote "$repo" refs/heads/master | cut -f1)}
[ -n "$mathlib" ] || { echo "FAILED: no commit of Mathlib master"; exit 1; }
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

cd "$tmp"
curl -sSfL "https://raw.githubusercontent.com/leanprover-community/mathlib4/$mathlib/lean-toolchain" \
  > lean-toolchain
cat > lakefile.toml <<END
name = "mathlib-citations"

[[require]]
name = "mathlib"
git = "$repo"
rev = "$mathlib"

[[require]]
name = "literature-links"
git = "$root"
rev = "$rev"
END
MATHLIB_NO_CACHE_ON_UPDATE=1 lake update
lake exe cache get Mathlib Archive Counterexamples
lake exe export_citations --repo "$repo" --commit "$mathlib" \
  --bib .lake/packages/mathlib/docs/references.bib \
  --bibliography https://leanprover-community.github.io/mathlib4_docs/references.html \
  --out "$out" Mathlib Archive Counterexamples
