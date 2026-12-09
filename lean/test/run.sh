#!/usr/bin/env bash
# Tests of `export_citations` on the modules of this folder, whose `docs` has their BibTeX file.
# Run from anywhere in the repository: lean/test/run.sh
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
if [ -z "${EXPORT_CITATIONS_TEST:-}" ]; then
  # build the exporter, then run again with the search path of its package
  cd "$root"
  lake build -q export_citations
  EXPORT_CITATIONS_TEST=1 exec lake env "$root/lean/test/run.sh" "$@"
fi
lean=${LEAN:-lean}
exe=$root/.lake/build/bin/export_citations
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export LEAN_PATH=$tmp:$LEAN_PATH
page=https://example.com/docs/references.html
commit=0000000000000000000000000000000000000000

# the export with the arguments $@, to $tmp/out.jsonl and $tmp/log
run() {
  rm -f "$tmp/out.jsonl"
  "$exe" --repo https://example.com/fixture --commit $commit --out "$tmp/out.jsonl" "$@" \
    > "$tmp/log" 2>&1
}
fail() { echo "FAILED: $1"; cat "$tmp/log"; exit 1; }

cd "$root/lean/test"
# the build checks the keys of the roles against `docs/references.bib` of this folder, and has
# nothing to say
for module in Fixture FixtureBrackets FixtureMarkdown; do
  "$lean" -o "$tmp/$module.olean" $module.lean > "$tmp/log" 2>&1 && [ ! -s "$tmp/log" ] ||
    fail "$module.lean does not compile without a message"
done

# roles, brackets and tags, with a location only from `Author, *Title* (location)`, sorted
run --bibliography $page Fixture FixtureBrackets || fail "the export stops"
cmp "$tmp/out.jsonl" expected.jsonl || fail "the export is not expected.jsonl"
cp "$tmp/out.jsonl" "$tmp/first.jsonl"
run --bibliography $page Fixture FixtureBrackets && cmp "$tmp/out.jsonl" "$tmp/first.jsonl" ||
  fail "a second run differs"

# a project without `docs/references.bib` has no citation in brackets
(cd "$tmp" && run FixtureBrackets) && [ -e "$tmp/out.jsonl" ] && [ ! -s "$tmp/out.jsonl" ] ||
  fail "brackets cite without a BibTeX file"

# with an option that it does not have, the command only prints its usage
if "$exe" --nothing Fixture > "$tmp/log" 2>&1; then fail "the command runs with --nothing"; fi
grep -q '^usage: ' "$tmp/log" || fail "the command does not print its usage"

# without `--repo` and `--commit`, they are the address of the git remote `origin`, as that of a
# page and without what it has of a user, and the commit of `HEAD`
git init -q "$tmp/repo"
git -C "$tmp/repo" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m test
sed "s/$commit/$(git -C "$tmp/repo" rev-parse HEAD)/" expected.jsonl > "$tmp/expected.jsonl"
# the export from `$tmp/repo`, with the arguments $@
inRepo() {
  rm -f "$tmp/out.jsonl"
  (cd "$tmp/repo" && "$exe" --out "$tmp/out.jsonl" --bib "$root/lean/test/docs/references.bib" \
    --bibliography $page "$@" Fixture FixtureBrackets > "$tmp/log" 2>&1)
}
for remote in git@example.com:fixture.git ssh://git@example.com:2222/fixture.git/ \
    https://user:password@example.com/fixture; do
  git -C "$tmp/repo" remote remove origin 2> /dev/null || true
  git -C "$tmp/repo" remote add origin "$remote"
  inRepo && cmp "$tmp/out.jsonl" "$tmp/expected.jsonl" ||
    fail "the export is not expected.jsonl with the remote $remote"
done

# the export with the arguments $2... stops, with the message $1
stops() {
  say=$1; shift
  if run "$@"; then fail "the export does not stop: $say"; fi
  grep -qF "$say" "$tmp/log" || fail "the export does not say: $say"
  [ ! -e "$tmp/out.jsonl" ] || fail "the export writes a file and stops: $say"
}
# the same on `Fixture`, or with the arguments $3..., once `sed` has run $2 on the BibTeX file
bibStops() {
  say=$1
  sed "$2" docs/references.bib > "$tmp/references.bib"
  shift 2
  stops "$say" --bib "$tmp/references.bib" "${@:-Fixture}"
}
# a remote that is a folder, and a folder that is in no git repository
git -C "$tmp/repo" remote set-url origin "$tmp/elsewhere"
if inRepo; then fail "the export takes a folder as the repository's address"; fi
grep -qF 'give `--repo URL`' "$tmp/log" || fail "the export does not ask for --repo"
inRepo --repo https://example.com/fixture && cmp "$tmp/out.jsonl" "$tmp/expected.jsonl" ||
  fail "the export is not expected.jsonl with --repo and the commit of HEAD"
if (cd "$tmp" && "$exe" --repo https://example.com/fixture Fixture > "$tmp/log" 2>&1); then
  fail "the export finds a commit where there is none"
fi
grep -qF 'give `--commit COMMIT`' "$tmp/log" || fail "the export does not ask for --commit"
# this package has no Lean library, so it has no modules to export when none is given
if (cd "$root" && run); then fail "the export finds modules in a project without a library"; fi
grep -qF 'the project has no Lean library: give the modules' "$tmp/log" ||
  fail "the export does not ask for the modules"
stops 'run `lake build`' FixtureNotBuilt
stops 'there is no BibTeX file' --bib "$tmp/absent.bib" FixtureBrackets
stops 'the entry `testNoAddress` has no `url`, `doi`, `zbl`, `mrnumber` or arXiv `eprint`, and there is no `--bibliography` page' \
  FixtureBrackets
stops 'the docstring of `FixtureMarkdown.markdown` has the text of a `{cite}` role, and is not a Verso docstring' \
  FixtureMarkdown
if grep -qF 'FixtureMarkdown.plain' "$tmp/log"; then
  fail "a docstring without the text of a role stops the export"
fi
bibStops 'has no entry `testZbl`, cited in the docstring of `Fixture.notPublic`' 's/testZbl,/testOther,/'
bibStops 'the entry `testZbl` has no `url`, `doi`, `zbl`, `mrnumber` or arXiv `eprint`' \
  '/zbl  /d;/mrnumber  /d'
bibStops 'the field `zbl` of the entry `testZbl` is malformed: `940.14012`' 's/0000.00000/940.14012/'
bibStops 'the key `testDoi` is given twice' 's/testZbl,/testDoi,/'
bibStops 'the field `eprint` of the entry `testArxiv` is malformed: `2101.1`' 's/2101.00001v2/2101.1/'
bibStops 'the field `url` of the entry `testString` is malformed: `https://example.org/a test`' \
  's|a\\_test|a test|' --bibliography $page FixtureBrackets
bibStops 'a field or `}` is expected in the entry `testDoi`' 's/^  volume .*/  volume = {7/'
echo "lean/test/run.sh: all tests pass"
