#!/usr/bin/env bash
# Tests of `export_citations` on the modules of this folder, whose `docs` has their BibTeX file.
# Run from anywhere in the repository: lean/test/run.sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
if [ -z "${LEAN_PATH:-}" ]; then
  cd "$root" && lake build -q export_citations && exec lake env "$root/lean/test/run.sh" "$@"
fi
lean=${LEAN:-lean}
exe=$root/.lake/build/bin/export_citations
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export LEAN_PATH=$tmp:$LEAN_PATH
page=https://example.com/docs/references.html

# the export with the arguments $@, to $tmp/out.jsonl and $tmp/log
run() {
  rm -f "$tmp/out.jsonl"
  "$exe" --repo https://example.com/fixture --commit 0000000 --out "$tmp/out.jsonl" "$@" \
    > "$tmp/log" 2>&1
}
fail() { echo "FAILED: $1"; cat "$tmp/log"; exit 1; }

cd "$root/lean/test"
# the build checks the keys of the roles against `docs/references.bib` of this folder, and has
# nothing to say
for module in Fixture FixtureBrackets FixtureMarkdown; do
  $lean -o "$tmp/$module.olean" $module.lean > "$tmp/log" 2>&1 && [ ! -s "$tmp/log" ] ||
    fail "$module.lean does not compile without a message"
done

# roles, brackets and tags, with a location only from `Author, *Title* (location)`, sorted
run --bibliography $page Fixture FixtureBrackets || fail "the export stops"
cmp "$tmp/out.jsonl" expected.jsonl || fail "the export is not expected.jsonl"
cp "$tmp/out.jsonl" "$tmp/first.jsonl"
run --bibliography $page Fixture FixtureBrackets && cmp "$tmp/out.jsonl" "$tmp/first.jsonl" ||
  fail "a second run differs"

# a project without a BibTeX file has no citation in brackets
run --bib "$tmp/absent.bib" FixtureBrackets && [ ! -s "$tmp/out.jsonl" ] ||
  fail "brackets cite without a BibTeX file"

# without `--commit` the command only prints its usage
if "$exe" --repo https://example.com/fixture Fixture > "$tmp/log" 2>&1; then
  fail "the command runs without --commit"
fi
grep -q '^usage: ' "$tmp/log" || fail "the command does not print its usage"

# the export with the arguments $2... stops, with the message $1
stops() {
  say=$1; shift
  if run "$@"; then fail "the export does not stop: $say"; fi
  grep -qF "$say" "$tmp/log" || fail "the export does not say: $say"
  [ ! -e "$tmp/out.jsonl" ] || fail "the export writes a file and stops: $say"
}
# the same on `Fixture`, once `sed` has run $2 on the BibTeX file
bibStops() {
  sed "$2" docs/references.bib > "$tmp/references.bib"
  stops "$1" --bib "$tmp/references.bib" Fixture
}
stops 'the entry `testNoAddress` has no `url`, `doi`, `zbl`, `mrnumber` or arXiv `eprint`, and there is no `--bibliography` page' \
  FixtureBrackets
stops 'the docstring of `FixtureMarkdown.markdown` has the text of a `{cite}` role, and is not a Verso docstring' \
  FixtureMarkdown
bibStops 'has no entry `testZbl`, cited in the docstring of `Fixture.notPublic`' 's/testZbl,/testOther,/'
bibStops 'the entry `testZbl` has no `url`, `doi`, `zbl`, `mrnumber` or arXiv `eprint`' \
  '/zbl  /d;/mrnumber  /d'
bibStops 'the field `zbl` of the entry `testZbl` is malformed: `940.14012`' 's/0000.00000/940.14012/'
bibStops 'the key `testDoi` is given twice' 's/testZbl,/testDoi,/'
bibStops 'the field `eprint` of the entry `testArxiv` is malformed: `2101.1`' 's/2101.00001v2/2101.1/'
echo "lean/test/run.sh: all tests pass"
