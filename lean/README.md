# export_citations

`lake exe export_citations` writes the citations of a Lean project that depends on Mathlib as
Literature Links annotations, one per line:

- each citation of an entry of `docs/references.bib` in a docstring, written `[text][key]`,
  `[key]` or, in a Verso docstring, `{cite "key"}[text]`;
- each cross-reference tag, such as `@[stacks 05GG]`.

A citation written `[Author, *Title* (location)][key]` also gives its location.
`LiteratureLinks/ExportCitations.lean` describes the annotations and says when the export stops.
It began as the script of
[mathlib4#47111](https://github.com/leanprover-community/mathlib4/pull/47111).

## Use

The project needs Lean v4.36.0 or later, with the Mathlib of that release or a later one.

Add this repository to the project's `lakefile.toml`:

```toml
[[require]]
name = "literature-links"
git = "https://github.com/mathlib-initiative/literature-links"
rev = "main"
```

or to its `lakefile.lean`:

```lean
require «literature-links» from git
  "https://github.com/mathlib-initiative/literature-links" @ "main"
```

Run `lake update literature-links` once. It adds the package and leaves the project's Lean,
Mathlib and other packages as they are; Lake warns that the package has no manifest. Then, from
the project's root, after `lake build`:

```sh
lake exe export_citations
```

This writes `citations.jsonl`, or the file that `--out` names, and
[`literature-links validate`](../docs/tools.md) checks it. It exports the Lean libraries that
`lake build` builds, at the commit of `HEAD`, and takes the repository's address from the git
remote `origin`. Module names, `--commit COMMIT` and `--repo URL` give others. `--bib FILE` names
the project's BibTeX file when it is not `docs/references.bib`, and `--bibliography URL` gives the
address of the project's bibliography page, for entries that have no address of their own. The
exporter builds with the project's Mathlib and Lean.

## Tests

`test/run.sh` runs the exporter on the modules of `test`. `test/downstream.sh` makes the project
of `test/downstream` require the package from git, as above, and exports its citations. The `lean`
workflow runs both, the second also with a later Mathlib and Lean, exports the citations of the
Mathlib in `lakefile.toml`, and checks them with `literature-links validate`.
