/-
Copyright (c) 2026 Jack McCarthy. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Jack McCarthy
-/
import Lake.CLI.Main
import Lean.Data.Json.Elab
import Lean.Data.Position
import Lean.DocString.Extension
import Mathlib.Tactic.CrossRefAttribute
import Mathlib.Util.VersoRoles
import Std.Data.HashMap.Basic
import Std.Internal.Parsec

/-!
# Export citations as Literature Links annotations

    lake exe export_citations [--repo URL] [--commit COMMIT] [--out FILE] [--bib FILE]
      [--bibliography URL] [MODULE...]

loads the modules `MODULE...` and writes one
[Literature Links](https://github.com/mathlib-initiative/literature-links) annotation per line
(JSONL) for every citation in the loaded modules whose first name component is that of one of
`MODULE...`. A project that depends on Mathlib runs, from its root and after `lake build`:

    lake exe export_citations

Without `MODULE...`, the modules are those of the project's Lean libraries that `lake build`
builds, its default targets, or of all its Lean libraries when none is a default target. `COMMIT`
is by default the commit of `HEAD`, and `URL` the address of the git remote `origin`, as that of a
page: `git@github.com:OWNER/PROJECT.git` gives `https://github.com/OWNER/PROJECT`. For the
Mathlib that a project requires:

    lake exe export_citations --repo https://github.com/leanprover-community/mathlib4 \
      --commit $(git -C .lake/packages/mathlib rev-parse HEAD) \
      --bib .lake/packages/mathlib/docs/references.bib \
      --bibliography https://leanprover-community.github.io/mathlib4_docs/references.html Mathlib

The annotations go to `FILE` (default `citations.jsonl`), sorted by `id`, then by declaration.

A citation is one of the following.

* A citation of an entry `key` of the BibTeX file `--bib` (default `docs/references.bib`, which a
  project may lack) in a docstring: brackets `[text][key]` or `[key]`, which doc-gen4 links to the
  bibliography, or, in a Verso docstring, a role `{cite "key"}[text]`. The subject of its
  annotation is the work: the entry as a CSL-JSON `citation`, at the entry's `url` or else the
  address of its DOI, arXiv identifier, zbMATH number or MathSciNet number. An entry that has none
  of these is at its item of the bibliography page `--bibliography`. The object is the
  declaration, or the module when the citation is in a module docstring. The annotation's `id` is
  `key`.

  The text may give a location in the work, in the format of `docs/references.bib`,
  `Author, *Title* (location)`: the location is what the parentheses that end the text hold, when
  they follow the title in italics, `*Title*` or, in brackets, `_Title_`, and do not hold a year.
  The subject then has the location as its `title`, and the `id` is `key:location`. No location
  is read from a text in another form.
* A cross-reference tag such as `@[stacks 05GG "(1)"]`. The subject of its annotation is the entry
  of the database, with the tag under the database's short name in `identifiers`, the object is
  the declaration, and the tag's comment is the `note`.

Every Lean end is pinned to `COMMIT` of the repository `URL`.

Brackets cite only when they hold a key of the BibTeX file, and the build only warns about a role
whose `key` the file lacks. The export stops on such a role, writing nothing, and also on a cited
entry that has a malformed identifier, or no address when no `--bibliography` is given, on a
docstring that has the text of a role outside code and is not a Verso docstring, where the role
is not read,
and on a `--bib` file that does not exist.

The CSL-JSON fields are the BibTeX ones without the braces that only group, as in `{DOI}`: LaTeX
in them, such as the accents in `Soboci\'nski` and `Erd{\H{o}}s`, is kept as it is written.
-/

open Lean

namespace ExportCitations

/-! ### BibTeX entries -/

/-- An entry of a BibTeX file: its type and field names in lowercase, its key, and its fields as
written but for the outer braces or quotes. -/
structure BibEntry where
  type : String
  key : String
  fields : Array (String × String)
  deriving Inhabited

/-- The value of the field `name` of the entry, when it has one. -/
def BibEntry.field? (e : BibEntry) (name : String) : Option String :=
  (e.fields.find? (·.1 == name)).map (·.2)

namespace Bib
open Std.Internal.Parsec String

/-- The text up to the `close` that ends a `{` or a `"` already read, outside nested braces. -/
partial def delimited (close : Char) (depth : Nat := 0) (acc : String := "") : Parser String := do
  let c ← any
  if c == close && depth == 0 then return acc
  delimited close (if c == '{' then depth + 1 else if c == '}' then depth - 1 else depth)
    (acc.push c)

/-- Whether `c` may be in the name of a field or of a `@string`. -/
def nameChar (c : Char) : Bool := c.isAlphanum || "-_.:+".contains c

/-- A field's value: braced, quoted or bare pieces, joined by `#`. A bare piece is a number or a
name. The name of one of `strings`, the `@string`s read so far by their names in lowercase, stands
for its text, and another name, such as `jan`, for itself. -/
partial def value (strings : Std.HashMap String String) : Parser String := do
  let piece ← match ← peek? with
    | some '{' => skip *> delimited '}'
    | some '"' => skip *> delimited '"'
    | _ => (fun name => strings.getD name.toLower name) <$> many1Chars (satisfy nameChar)
  ws
  if (← peek?) == some '#' then skip; ws; return piece ++ (← value strings) else return piece

/-- What follows an `@`, where `strings` has the `@string`s read so far: an entry
`type{key, field = value, …}`, or `string{name = value}`, which gives `strings` with one more.
There is no entry in a `@comment` or a `@preamble`, or after an `@` that no entry type follows,
which is text between entries. -/
def entry (strings : Std.HashMap String String) :
    Parser (Option BibEntry × Std.HashMap String String) := do
  let type := (← manyChars asciiLetter).toLower
  if type.isEmpty then return (none, strings)
  ws; skipChar '{' <|> fail s!"`\{` is expected after `@{type}`"
  if type == "comment" || type == "preamble" then
    discard <| delimited '}'
    return (none, strings)
  if type == "string" then
    let name ← ws *> many1Chars (satisfy nameChar)
    ws; skipChar '='; ws
    let text ← value strings
    skipChar '}'
    return (none, strings.insert name.toLower text)
  let key ← ws *> many1Chars (satisfy fun c => !c.isWhitespace && !",{}".contains c)
  ws
  if (← peek?) == some '}' then skip; return (some { type, key, fields := #[] }, strings)
  skipChar ',' <|> fail s!"`,` or `}` is expected after the key `{key}`"
  let mut fields := #[]
  repeat
    ws
    if (← peek?) == some '}' then skip; break
    let name ← many1Chars (satisfy nameChar) <|>
      fail s!"a field or `}` is expected in the entry `{key}`"
    ws; skipChar '='; ws
    fields := fields.push (name.toLower, ← value strings)
    if (← peek?) == some ',' then skip
  return (some { type, key, fields }, strings)

/-- Every entry of a BibTeX file. As in BibTeX, the text between entries is ignored. -/
def file : Parser (Array BibEntry) := do
  let mut entries := #[]
  let mut strings : Std.HashMap String String := {}
  repeat
    discard <| manyChars (satisfy (· != '@'))
    if (← peek?).isNone then break
    skip
    let (entry?, defined) ← entry strings
    strings := defined
    if let some e := entry? then
      if entries.any (·.key == e.key) then fail s!"the key `{e.key}` is given twice"
      entries := entries.push e
  return entries

end Bib

/-- The entries of the BibTeX file `path`. -/
def readBib (path : System.FilePath) : IO (Array BibEntry) := do
  let text ← IO.FS.readFile path
  match Bib.file ⟨text, text.startPos⟩ with
  | .success _ entries => return entries
  | .error ⟨s, pos⟩ err =>
    throw <| .userError s!"{path}:{((FileMap.ofString s).toPosition pos.offset).line}: {err}"

/-- `s` with each run of whitespace turned into one space, and none at the ends. -/
def squash (s : String) : String :=
  " ".intercalate ((s.splitToList Char.isWhitespace).filter (!·.isEmpty))

/-- The value of the field `name` of the entry, with its whitespace squashed, when it has one that
is not empty. -/
def BibEntry.text? (e : BibEntry) (name : String) : Option String :=
  ((e.field? name).map squash).filter (!·.isEmpty)

/-- `s`, a web address or a DOI, without what LaTeX needs around it: `\url{…}`, and the `\` of
`\_`, `\%`, `\#` and `\&`. -/
def untex (s : String) : String :=
  let s := if s.startsWith "\\url{" && s.endsWith "}" then
    String.ofList ((s.toList.drop 5).dropLast) else s
  ["_", "%", "#", "&"].foldl (fun s c => s.replace ("\\" ++ c) c) s

/-- Whether `l` has a character that a web address or a DOI does not have as LaTeX leaves it:
whitespace, `\`, `{` or `}`. -/
def hasTex (l : List Char) : Bool := l.any fun c => c.isWhitespace || "\\{}".contains c

/-- Whether `l` is nonempty and made of digits. -/
def allDigits (l : List Char) : Bool := !l.isEmpty && l.all Char.isDigit

/-- `l` without a version suffix, a `v` followed by digits, when it has one. -/
def dropVersion (l : List Char) : List Char :=
  let digits := l.reverse.takeWhile Char.isDigit
  match l.reverse.drop digits.length with
  | 'v' :: rest => if digits.isEmpty then l else rest.reverse
  | _ => l

/-- The fields that say where an entry is, each with a test of its value: a web address, a DOI, a
zbMATH number such as `0940.14012`, or the eight digits that zbMATH gives a new work, a MathSciNet
number, and an arXiv identifier, `YYMM.NNNN`, `YYMM.NNNNN` or `archive/YYMMNNN`, with or without
a version. -/
def identifierFields : List (String × (List Char → Bool)) := [
  ("url", fun l => !hasTex l),
  ("doi", fun l =>
    let registrant := (l.drop 3).takeWhile fun c => c != '/'
    l.take 3 == "10.".toList && 4 ≤ registrant.length && registrant.all (fun c => c.isDigit ||
      c == '.') && l.contains '/' && l.getLast? != some '/' && !hasTex l),
  ("zbl", fun l => (l.length == 10 && allDigits (l.take 4) && l[4]? == some '.' &&
    allDigits (l.drop 5)) || (l.length == 8 && allDigits l)),
  ("mrnumber", allDigits),
  ("eprint", fun l =>
    let l := dropVersion l
    let number := (l.dropWhile (· != '/')).drop 1
    (allDigits (l.take 4) && l[4]? == some '.' && allDigits (l.drop 5) &&
        (l.length == 9 || l.length == 10)) ||
      (l.head?.any Char.isAlpha && number.length == 7 && allDigits number))]

/-- The identifiers of the entry, `(field, value)` for each of `identifierFields` that it has, or
an error naming one that is malformed. A web address and a DOI are given without the LaTeX around
them, a DOI without a resolver address, a zbMATH number
without `Zbl`, a MathSciNet number without `MR` and without the number of its review, as in
`1066460 (91e:17028)`, and an arXiv identifier without `arXiv:`, and with its archive when that is
in `primaryclass`. An `eprint` is read when its `archiveprefix` is
`arXiv`, or when the entry has no `archiveprefix` and the `eprint` is an arXiv identifier. -/
def BibEntry.identifiers (e : BibEntry) : Except String (Array (String × String)) := do
  let archive? := (e.text? "archiveprefix").map (·.toLower)
  let mut ids := #[]
  for (name, isValid) in identifierFields do
    let some v := e.text? name | continue
    let v := match name with
      | "url" => untex v
      | "doi" => (untex v |>.splitOn "doi.org/").getLast!
      | "zbl" => squash (if v.startsWith "Zbl" then (v.drop 3).toString else v)
      | "mrnumber" =>
        let v := squash (if v.startsWith "MR" then (v.drop 2).toString else v)
        match v.splitOn " (" with
        | [number, review] => if review.endsWith ")" then number else v
        | _ => v
      | _ =>
        let v := if v.toLower.startsWith "arxiv:" then squash (v.drop 6).toString else v
        -- an old arXiv identifier may be given as its number, with the archive in `primaryclass`
        match e.text? "primaryclass" with
        | some archive =>
          if v.length == 7 && allDigits v.toList then s!"{(archive.splitOn ".").head!}/{v}" else v
        | none => v
    if name == "eprint" && archive? != some "arxiv" && (archive?.isSome || !isValid v.toList) then
      continue
    unless isValid v.toList do
      throw s!"the field `{name}` of the entry `{e.key}` is malformed: `{v}`"
    ids := ids.push (name, v)
  return ids

/-- The value of the identifier `name` of the entry, when it has a well-formed one. -/
def BibEntry.identifier? (e : BibEntry) (name : String) : Option String :=
  (e.identifiers.toOption.getD #[]).find? (·.1 == name) |>.map (·.2)

/-! ### CSL-JSON -/

/-- The member `key` of a JSON object, when there is a value for it. -/
def opt {α : Type} [ToJson α] (key : String) (value : Option α) : List (String × Json) :=
  (value.map fun v => (key, toJson v)).toList

/-- Whether a `{` after `before`, a text given from its end, begins an argument: the text ends
with a command such as `\emph`, an accent such as `\'`, `^`, `_`, or the `}` of an argument. -/
def beginsArgument : List Char → Bool
  | '^' :: _ | '_' :: _ | '}' :: _ => true
  | before =>
    match before.dropWhile Char.isAlpha with
    | '\\' :: _ => true
    | _ :: '\\' :: _ => before.head?.any (!·.isAlpha)
    | _ => false

/-- `text` without the braces that only group, where `out` is what precedes it, from its end,
`kept` says of each brace that is open whether it stays, and `math` whether a formula is open. -/
def unbraceAux : (text out : List Char) → (kept : List Bool) → (math : Bool) → List Char
  | [], out, _, _ => out.reverse
  | '\\' :: c :: text, out, kept, math => unbraceAux text (c :: '\\' :: out) kept math
  | '$' :: text, out, kept, math => unbraceAux text ('$' :: out) kept !math
  | '{' :: text, out, kept, math =>
    let keep := math || beginsArgument out || text.head? == some '\\'
    unbraceAux text (if keep then '{' :: out else out) (keep :: kept) math
  | '}' :: text, out, keep :: kept, math =>
    unbraceAux text (if keep then '}' :: out else out) kept math
  | c :: text, out, kept, math => unbraceAux text (c :: out) kept math

/-- `s` without the braces that only group, as in `{DOI}` or `{The Test Group}`, and with its
whitespace squashed. The braces that LaTeX needs stay: those of an argument, as in `\H{o}`, those
around a command, as in `{\o}`, and those of a formula between `$`s. -/
def unbrace (s : String) : String := squash (String.ofList (unbraceAux s.toList [] [] false))

/-- The pieces of `s` between the characters satisfying `sep` outside braces. -/
def splitTop (s : String) (sep : Char → Bool) : List String :=
  let (parts, cur, _) := s.foldl (init := (#[], "", 0)) fun (parts, cur, depth) c =>
    if depth == 0 && sep c then (parts.push cur, "", depth)
    else (parts, cur.push c, if c == '{' then depth + 1 else if c == '}' then depth - 1 else depth)
  (parts.push cur).toList

/-- A CSL-JSON name: `family` and `given` from `Last, First` or `First Last`, else `literal`. -/
def cslName (words : List String) : Json :=
  let name := " ".intercalate words
  let person (family given : String) :=
    if (unbrace family).isEmpty || (unbrace given).isEmpty then json% { literal : $(unbrace name) }
    else json% { family : $(unbrace family), given : $(unbrace given) }
  match splitTop name (· == ','), words.dropLast, words.getLast? with
  | [family, given], _, _ => person family given
  | [_], given@(_ :: _), some family => person family (" ".intercalate given)
  | _, _, _ => json% { literal : $(unbrace name) }

/-- The CSL-JSON names of a BibTeX name list: names separated by ` and ` outside braces. -/
def cslNames (names : String) : Array Json :=
  let words := (splitTop (squash names) (· == ' ')).filter (!·.isEmpty)
  ((words.splitOn "and").filter (!·.isEmpty)).toArray.map cslName

/-- The CSL-JSON type of a BibTeX entry type. -/
def cslType : String → String
  | "article" => "article-journal"
  | "book" => "book"
  | "incollection" | "inbook" => "chapter"
  | "inproceedings" => "paper-conference"
  | "phdthesis" | "mastersthesis" => "thesis"
  | "techreport" => "report"
  | _ => "document"

/-- The CSL-JSON item of a BibTeX entry. `number` is the issue of a journal, the number of a book
in its series, and otherwise the number of the work itself. -/
def BibEntry.csl (e : BibEntry) : Json :=
  let text (csl bib : String) := opt csl ((e.text? bib).map unbrace |>.filter (!·.isEmpty))
  let number := if e.type == "article" then "issue"
    else if ["book", "incollection", "inbook", "inproceedings", "proceedings"].contains e.type
    then "collection-number" else "number"
  let year := (e.text? "year").filter (allDigits ·.toList)
  (json% { id : $(e.key), type : $(cslType e.type) }).mergeObj <| Json.mkObj <|
    text "title" "title" ++ opt "author" ((e.text? "author").map cslNames) ++
    opt "editor" ((e.text? "editor").map cslNames) ++
    text "container-title" (if (e.text? "journal").isSome then "journal" else "booktitle") ++
    text "collection-title" "series" ++ opt "volume" (e.text? "volume") ++
    opt number (e.text? "number") ++
    opt "page" ((e.text? "pages").map (·.replace "--" "–")) ++
    text "edition" "edition" ++ text "publisher" "publisher" ++
    text "publisher-place" "address" ++ text "note" "note" ++
    opt "issued" (year.map fun y => json% { "date-parts" : [[$(y.toNat!)]] }) ++
    opt "DOI" (e.identifier? "doi") ++ opt "URL" (e.identifier? "url")

/-- The address of a BibTeX entry, its `url` or else the address of one of its identifiers, and
the version of the work there, when the address is arXiv's and the identifier names one. -/
def BibEntry.address (e : BibEntry) : Option (String × Option String) :=
  let plain (uri : String) : String × Option String := (uri, none)
  ((e.identifier? "url").map plain).orElse fun _ =>
  ((e.identifier? "doi").map (plain s!"https://doi.org/{·}")).orElse fun _ =>
  ((e.identifier? "eprint").map fun id =>
    let bare := String.ofList (dropVersion id.toList)
    (s!"https://arxiv.org/abs/{bare}", some (id.drop bare.length).toString |>.filter (· != ""))
  ).orElse fun _ =>
  ((e.identifier? "zbl").map (plain s!"https://zbmath.org/?q=an:{·}")).orElse fun _ =>
  (e.identifier? "mrnumber").map (plain s!"https://mathscinet.ams.org/mathscinet-getitem?mr={·}")

/-- The identifiers of a BibTeX entry other than its DOI, which its CSL-JSON item has, under
their Literature Links names; the arXiv identifier is without its version. -/
def BibEntry.otherIdentifiers (e : BibEntry) : List (String × Json) :=
  opt "arxiv" ((e.identifier? "eprint").map fun id => String.ofList (dropVersion id.toList)) ++
    opt "zbmath" (e.identifier? "zbl") ++ opt "mr" (e.identifier? "mrnumber")

/-! ### The citations of the loaded modules -/

/-- A citation of the entry `key` of the BibTeX file, in a docstring of the module `module`: the
docstring of the declaration `decl?`, named as Lean prints it, or a module docstring. Its
`location` is the one that its text gives, and is empty when the text gives none. -/
structure BibCitation where
  module : String
  decl? : Option String
  key : String
  location : String
  deriving BEq, Inhabited

/-- The docstring that the citation is in, for a message. -/
def BibCitation.site (c : BibCitation) : String :=
  match c.decl? with
  | some decl => s!"the docstring of `{decl}`"
  | none => s!"a module docstring of `{c.module}`"

open Doc in
/-- The text of an inline element of a docstring, with `*` around what is emphasized. -/
partial def inlineText : Inline ElabInline → String
  | .text s | .code s | .math _ s | .linebreak s => s
  | .emph xs | .bold xs => s!"*{String.join (xs.map inlineText).toList}*"
  | .concat xs | .link xs _ | .footnote _ xs | .other _ xs =>
    String.join (xs.map inlineText).toList
  | .image alt _ => alt

open Doc in
/-- The key and the text of each `{cite}` role in an inline element of a docstring. -/
partial def inlineCites : Inline ElabInline → Array (String × String)
  | .other (.custom v) xs =>
    let here := (v.get? Mathlib.VersoRoles.Citation).map fun cite =>
      (cite.key, String.join (xs.map inlineText).toList)
    here.toArray ++ xs.flatMap inlineCites
  | .emph xs | .bold xs | .concat xs | .link xs _ | .footnote _ xs | .other _ xs =>
    xs.flatMap inlineCites
  | _ => #[]

open Doc in
/-- The key and the text of each `{cite}` role in a block of a docstring. -/
partial def blockCites : Block ElabInline ElabBlock → Array (String × String)
  | .para xs => xs.flatMap inlineCites
  | .ul items | .ol _ items => items.flatMap (·.contents.flatMap blockCites)
  | .dl items => items.flatMap fun d => d.term.flatMap inlineCites ++ d.desc.flatMap blockCites
  | .blockquote bs | .concat bs | .other _ bs => bs.flatMap blockCites
  | _ => #[]

open Doc in
/-- The key and the text of each `{cite}` role in a section of a docstring. -/
partial def partCites (p : Part ElabInline ElabBlock Empty) : Array (String × String) :=
  p.title.flatMap inlineCites ++ p.content.flatMap blockCites ++ p.subParts.flatMap partCites

/-- Whether `words`, what follows the `(` of `[key](` or the `:` of `[key]:` up to the end of the
link that Markdown would read there, are those of a link: an address, which has no whitespace or
is between `<` and `>`, and perhaps a title in quotes or in parentheses. -/
def isLinkTarget (words : String) : Bool :=
  match (squash words).splitOn " " with
  | [_] => true
  | address :: title :: _ =>
    address.startsWith "<" || ["\"", "'", "("].any (title.startsWith ·)
  | [] => false

/-- Whether `after`, the text after `[key]`, makes of it a link that is not a citation:
`[key](address)`, as against `[key](Ch. V, §9)`. -/
def isInlineLink (after : String) : Bool :=
  match after.toList with
  | '(' :: rest =>
    -- what the parentheses hold, when they close
    let rec inside : List Char → Nat → List Char → Option (List Char)
      | [], _, _ => none
      | ')' :: _, 0, held => some held.reverse
      | ')' :: rest, depth + 1, held => inside rest depth (')' :: held)
      | '(' :: rest, depth, held => inside rest (depth + 1) ('(' :: held)
      | c :: rest, depth, held => inside rest depth (c :: held)
    (inside rest 0 []).any fun held => isLinkTarget (String.ofList held)
  | _ => false

/-- Whether `[key]:` defines a link, as `[key]: address` does on a line of its own, where `before`
is the text before the brackets and `after` the text after them. A list of references such as
`* [key]: Author, *Title*` defines none. -/
def isLinkDefinition (before after : String) : Bool :=
  let line := (before.splitOn "\n").getLast!
  let rest := ((after.drop 1).toString.splitOn "\n").head!
  after.startsWith ":" && !line.any Char.isAlpha && !(squash rest).isEmpty && isLinkTarget rest

/-- The text of `[text][key]`, where `pieces` are the pieces of a docstring between its `[`s and
`pieces[i]` begins with `key]`: what is between the `]` before that `[` and the `[` that matches
it, so the text may have brackets of its own. It is empty for `[key]` alone. -/
def bracketText (pieces : Array String) (i : Nat) : String := Id.run do
  unless 2 ≤ i && pieces[i - 1]!.endsWith "]" do return ""
  let mut depth := 0
  let mut text := ""
  for k in [0:i - 1] do
    let piece := pieces[i - 1 - k]!
    text := if k == 0 then piece else piece ++ "[" ++ text
    -- the `]`s of the piece close brackets, and the `[` before it opens one
    depth := depth + (piece.splitOn "]").length - 2
    if depth == 0 then return squash (String.ofList text.toList.dropLast)
  return ""

/-- The key and the text of each citation `[text][key]` or `[key]` in the docstring `doc`, which
is not a Verso docstring; the text is as it is written, and empty for `[key]`. As in doc-gen4,
which links these to the bibliography, brackets cite when they hold just a key of `bib`, and so
does `[key][]`. Brackets that Markdown reads otherwise do not: the text of another link,
`[key](address)` or `[key][other]`, or a link's definition, `[key]: address`. -/
def bracketCites (bib : Std.HashMap String BibEntry) (doc : String) : Array (String × String) :=
  Id.run do
    let pieces := (doc.splitOn "[").toArray
    let mut found := #[]
    for i in [1:pieces.size] do
      let key :: after@(_ :: _) := pieces[i]!.splitOn "]" | continue
      unless bib.contains key do continue
      -- the text after `[key]`, and before it
      let after := "[".intercalate ("]".intercalate after :: (pieces.extract (i + 1)).toList)
      let before := "[".intercalate (pieces.extract 0 i).toList
      -- `[key][other]`, and not `[key][]`
      let isText := after.startsWith "[" && !after.startsWith "[]"
      if isText || isInlineLink after || isLinkDefinition before after then continue
      found := found.push (key, bracketText pieces i)
    return found

/-- The text before the `(` that matches the `)` that ends a text, reversed, and the text between
the two. Here `text` is the text before the `)`, reversed, `depth` is the number of `)` read and
not yet matched, and `inside` is what has been read. -/
def openingParenthesis : (text : List Char) → (depth : Nat) → (inside : List Char) →
    Option (List Char × List Char)
  | [], _, _ => none
  | '(' :: before, 0, inside => some (before, inside)
  | '(' :: text, depth + 1, inside => openingParenthesis text depth ('(' :: inside)
  | ')' :: text, depth, inside => openingParenthesis text (depth + 1) (')' :: inside)
  | c :: text, depth, inside => openingParenthesis text depth (c :: inside)

/-- The location that the text of a citation gives, in the format of `docs/references.bib`,
`Author, *Title* (location)`: what the parentheses that end the text hold, when they follow one
of `closing`, the characters that close a title in italics. It is empty when the text is not in
this form, and when the parentheses hold four digits, which are a year. -/
def citedLocation (text : String) (closing : List Char := ['*']) : String :=
  match (squash text).toList.reverse with
  | ')' :: before =>
    match openingParenthesis before 0 [] with
    | some (before, inside) =>
      let location := squash ((String.ofList inside).replace "*" "")
      if (before.dropWhile (· == ' ')).head?.any closing.contains &&
          !(location.length == 4 && allDigits location.toList) then location
      else ""
    | none => ""
  | _ => ""

/-- What follows the first run of just `n` backticks in `text`, when there is one. -/
partial def afterBackticks (n : Nat) : List Char → Option (List Char)
  | [] => none
  | '`' :: text =>
    let more := text.takeWhile (· == '`')
    if more.length + 1 == n then some (text.drop more.length)
    else afterBackticks n (text.drop more.length)
  | _ :: text => afterBackticks n text

/-- `text` without its code, which is between two runs of the same number of backticks, where
`out` is what precedes it, from its end. -/
partial def withoutCode : (text out : List Char) → List Char
  | [], out => out.reverse
  | '`' :: text, out =>
    let more := text.takeWhile (· == '`')
    let text := text.drop more.length
    withoutCode ((afterBackticks (more.length + 1) text).getD text) out
  | c :: text, out => withoutCode text (c :: out)

/-- Whether the docstring `doc`, which is not a Verso docstring, has the text of a `{cite}` role
outside its code. Only a Verso docstring makes a role of it. -/
def hasRoleText (doc : String) : Bool :=
  let has (doc : String) := 1 < (doc.splitOn "{cite \"").length
  has doc && has (String.ofList (withoutCode doc.toList []))

/-- What the loaded modules cite: the citations of entries of the BibTeX file, the
cross-reference tags, each with its module, and the docstrings that have the text of a `{cite}`
role and are not Verso docstrings. -/
structure Citations where
  bib : Array BibCitation := #[]
  tags : Array (String × Mathlib.CrossRef.Tag) := #[]
  unread : Array String := #[]

/-- The citations of the imported modules whose first name component is one of `roots`, in the
order of the modules, where `bib` has the entries of the BibTeX file. A docstring's citations of
an entry are taken once for each location, and one that gives no location only when the same
docstring, or another module docstring, does not cite the entry with a location. -/
def citations (env : Environment) (roots : List Name) (bib : Std.HashMap String BibEntry) :
    Citations := Id.run do
  let mut cited : Array BibCitation := #[]
  let mut tags := #[]
  let mut unread := #[]
  for module in env.header.moduleNames, idx in [0:env.header.moduleNames.size] do
    unless roots.contains module.getRoot do continue
    let name := module.toString
    let mut found : Array BibCitation := #[]
    -- Verso docstrings: the roles
    for snippet in (getVersoModuleDoc? env module).getD #[] do
      for (key, text) in
          snippet.text.flatMap blockCites ++ snippet.sections.flatMap (partCites ·.2.2) do
        found := found.push ⟨name, none, key, citedLocation text⟩
    for (decl, doc) in versoDocStringExt.getModuleEntries (level := .server) env idx do
      for (key, text) in doc.text.flatMap blockCites ++ doc.subsections.flatMap partCites do
        found := found.push ⟨name, some (privateToUserName decl).toString, key, citedLocation text⟩
    -- other docstrings: the brackets
    for doc in (getModuleDoc? env module).getD #[] do
      if hasRoleText doc.doc then unread := unread.push s!"a module docstring of `{name}`"
      for (key, text) in bracketCites bib doc.doc do
        found := found.push ⟨name, none, key, citedLocation text ['*', '_']⟩
    for (decl, doc) in docStringExt.getModuleEntries (level := .server) env idx do
      let decl := (privateToUserName decl).toString
      if hasRoleText doc then unread := unread.push s!"the docstring of `{decl}`"
      for (key, text) in bracketCites bib doc do
        found := found.push ⟨name, some decl, key, citedLocation text ['*', '_']⟩
    let mut kept : Array BibCitation := #[]
    for c in found do
      if c.location.isEmpty &&
          found.any (fun d => d.decl? == c.decl? && d.key == c.key && !d.location.isEmpty) then
        continue
      unless kept.contains c do kept := kept.push c
    cited := cited ++ kept
    for tag in PersistentEnvExtension.getModuleEntries Mathlib.CrossRef.tagExt env idx do
      tags := tags.push (name, tag)
  return { bib := cited, tags, unread }

/-! ### Annotations -/

/-- An annotation to export: its `id`, the declaration or module of its Lean end, and its JSON
line. -/
abbrev Line := String × String × String

/-- The Lean end of an annotation: the declaration `decl?` of the module `module`, or all of the
module, at `commit` of `repo`. -/
def leanEnd (repo commit module : String) (decl? : Option String) : Json :=
  json% { type : "lean", uri : $(repo), version : $(commit),
    location : $(Json.mkObj <| opt "declaration" decl? ++ [("module", toJson module)]) }

/-- The annotation of the cross-reference tag `tag` of the module `module`. Its `title` is the
text of the link that the tag adds to the docstring, and its `note` is the tag's comment. -/
def tagLine (repo commit module : String) (tag : Mathlib.CrossRef.Tag) : Line :=
  let db := tag.database
  let decl := (privateToUserName tag.declName).toString
  let id := s!"{db.shortName}:{tag.tag}"
  let subject := json% { type : "html", uri : $(db.url tag.tag),
    title : $(s!"{db.label} {tag.tag}"),
    identifiers : $(Json.mkObj [(db.shortName, toJson tag.tag)]) }
  let annotation := json% { id : $(id), subject : [$(subject)],
    object : [$(leanEnd repo commit module (some decl))] }
  (id, decl, (annotation.mergeObj <| Json.mkObj <|
    opt "note" (some tag.comment |>.filter (!·.isEmpty))).compress)

/-- Where the work of the entry is, as the fields of a subject end: its address or, when it has
none, its item on the bibliography page `page?`, which doc-gen4 gives the `id` `ref_` followed
by the key. -/
def BibEntry.whereabouts (e : BibEntry) (page? : Option String) : Option (List (String × Json)) :=
  match e.address, page? with
  | some (uri, version), _ =>
    some <| [("type", toJson (if uri.toLower.endsWith ".pdf" then "pdf" else "html")),
      ("uri", toJson uri)] ++ opt "version" version
  | none, some page =>
    some [("type", toJson "html"), ("uri", toJson page),
      ("location", json% { fragment : $("ref_" ++ e.key) })]
  | none, none => none

/-- The annotation of the citation `c` of the entry `e`. Its `id` is the key, followed by the
location when the citation gives one, which is then the `title` of the subject. It is an error if
the entry has a malformed identifier, or has no address when there is no bibliography page
`page?`. -/
def bibLine (repo commit : String) (page? : Option String) (e : BibEntry) (c : BibCitation) :
    Except String Line := do
  discard e.identifiers
  let some whereabouts := e.whereabouts page?
    | throw s!"the entry `{e.key}` has no `url`, `doi`, `zbl`, `mrnumber` or arXiv `eprint`, and \
        there is no `--bibliography` page"
  let id := if c.location.isEmpty then e.key else s!"{e.key}:{c.location}"
  let subject := Json.mkObj <| whereabouts ++ [("citation", e.csl)] ++
    opt "title" (some c.location |>.filter (!·.isEmpty)) ++
    if e.otherIdentifiers.isEmpty then [] else [("identifiers", Json.mkObj e.otherIdentifiers)]
  return (id, c.decl?.getD c.module, (json% { id : $(id), subject : [$(subject)],
    object : [$(leanEnd repo commit c.module c.decl?)] }).compress)

/-- The annotations of the citations `c`, one JSON line each, sorted by `id`, then by declaration,
where `bib` has the entries of the BibTeX file `bibFile`. Every problem is reported, and then
nothing is exported. -/
def annotations (c : Citations) (bib : Std.HashMap String BibEntry) (bibFile : System.FilePath)
    (page? : Option String) (repo commit : String) : Except String (Array String) := do
  let mut errors := c.unread.map (· ++ " has the text of a `{cite}` role, and is not a Verso \
    docstring, so the role is not read")
  let mut lines := c.tags.map fun (module, tag) => tagLine repo commit module tag
  for b in c.bib do
    match bib[b.key]?.map (bibLine repo commit page? · b) with
    | none => errors := errors.push s!"`{bibFile}` has no entry `{b.key}`, cited in {b.site}"
    | some (.error msg) => errors := errors.push msg
    | some (.ok line) => lines := lines.push line
  unless errors.isEmpty do
    throw s!"cannot export the citations:{String.join (errors.toList.eraseDups.map ("\n  " ++ ·))}"
  -- a canonical order, by `id`, then declaration, keeps the exported file stable
  let sorted := lines.qsort fun a b =>
    (compare a.1 b.1 |>.then (compare a.2.1 b.2.1) |>.then (compare a.2.2 b.2.2)).isLT
  return sorted.map (·.2.2)

/-! ### The command -/

/-- What `git` prints with the arguments `args`, in the current folder, when it succeeds. -/
def git? (args : Array String) : IO (Option String) := do
  try
    let out ← IO.Process.output { cmd := "git", args }
    return if out.exitCode == 0 then some (squash out.stdout) else none
  catch _ => return none

/-- The address of the page of the repository at the git remote `remote`:
`git@github.com:owner/project.git` and `ssh://git@github.com/owner/project` are at
`https://github.com/owner/project`. It keeps no user name, password or `ssh` port. A remote that
is a folder has none. -/
def webAddress? (remote : String) : Option String := do
  -- without the slashes and the `.git` that end it
  let reversed := (squash remote).toList.reverse.dropWhile (· == '/')
  let reversed := if reversed.take 4 == ".git".toList.reverse then reversed.drop 4 else reversed
  let remote := String.ofList reversed.reverse
  guard !remote.contains ' '
  -- `scheme://host/path`, or `host:path`, which is `ssh` and has more than a letter before `:`
  let (scheme, rest) ← match remote.splitOn "://" with
    | [scheme, rest] => do
      guard (["https", "http", "ssh", "git"].contains scheme)
      pure (scheme, rest)
    | [rest] => do
      let host :: path@(_ :: _) := rest.splitOn ":" | none
      guard (1 < host.length && !host.contains '/')
      pure ("ssh", host ++ "/" ++ ":".intercalate path)
    | _ => none
  let host :: path@(_ :: _) := rest.splitOn "/" | none
  let host := (host.splitOn "@").getLast!
  let host := if scheme == "ssh" || scheme == "git" then (host.splitOn ":").head! else host
  let path := "/".intercalate (path.filter (!·.isEmpty))
  guard (!host.isEmpty && !path.isEmpty)
  return s!"{if scheme == "http" then scheme else "https"}://{host}/{path}"

open Lake in
/-- The modules of the Lean libraries among the default targets of the Lake project of the current
folder, which `lake build` builds, or of all its Lean libraries when none is a default target. -/
def projectModules : IO (List Name) := do
  let (elanInstall?, leanInstall?, lakeInstall?) ← findInstall?
  let config ← MonadError.runEIO <| mkLoadConfig { elanInstall?, leanInstall?, lakeInstall? }
  let some ws ← loadWorkspace config |>.toBaseIO
    | throw <| IO.userError "there is no Lake project to load here: give the modules"
  let libs := ws.root.defaultTargets.filterMap ws.root.findLeanLib?
  let libs := if libs.isEmpty then ws.root.leanLibs else libs
  let modules ← libs.flatMapM fun lib => return (← lib.getModuleArray).map (·.name)
  return modules.toList

/-- The command line of `export_citations`. -/
structure Args where
  repo : Option String := none
  commit : Option String := none
  out : System.FilePath := "citations.jsonl"
  bib : Option System.FilePath := none
  bibliography : Option String := none
  modules : List Name := []

/-- How to call `export_citations`. -/
def usage : String :=
  "usage: lake exe export_citations [--repo URL] [--commit COMMIT] [--out FILE] [--bib FILE] " ++
    "[--bibliography URL] [MODULE...]"

/-- The command line `args`, read into `a`. -/
def Args.parse (a : Args) : List String → Except String Args
  | "--repo" :: v :: rest => Args.parse { a with repo := some v } rest
  | "--commit" :: v :: rest => Args.parse { a with commit := some v } rest
  | "--out" :: v :: rest => Args.parse { a with out := v } rest
  | "--bib" :: v :: rest => Args.parse { a with bib := some v } rest
  | "--bibliography" :: v :: rest => Args.parse { a with bibliography := some v } rest
  | arg :: rest =>
    if arg.startsWith "-" then throw s!"unknown option, or one without a value: `{arg}`"
    else Args.parse { a with modules := a.modules ++ [arg.toName] } rest
  | [] => return a

end ExportCitations

open ExportCitations in
/-- `lake exe export_citations`: see the module docstring. -/
def main (args : List String) : IO UInt32 := do
  try
    let a ← IO.ofExcept <| (Args.parse {} args).mapError (s!"{·}\n{usage}")
    let modules ← if a.modules.isEmpty then projectModules else pure a.modules
    if modules.isEmpty then
      throw <| .userError "the project has no Lean library: give the modules"
    let commit ← match a.commit with
      | some commit => pure commit
      | none =>
        let some commit ← git? #["rev-parse", "HEAD"]
          | throw <| .userError "there is no git commit to read here: give `--commit COMMIT`"
        pure commit
    let repo ← match a.repo with
      | some repo => pure repo
      | none =>
        let some repo := (← git? #["remote", "get-url", "origin"]).bind webAddress?
          | throw <| .userError <|
              "the git remote `origin` does not give the address of the repository: " ++
              "give `--repo URL`"
        pure repo
    initSearchPath (← findSysroot)
    let bibFile := a.bib.getD ("docs" / "references.bib")
    let hasBib ← bibFile.pathExists
    if a.bib.isSome && !hasBib then throw <| .userError s!"there is no BibTeX file `{bibFile}`"
    let entries ← if hasBib then readBib bibFile else pure #[]
    let bib : Std.HashMap String BibEntry := entries.foldl (fun bib e => bib.insert e.key e) {}
    let env ← try importModules (modules.toArray.map ({ module := · })) {} catch e =>
      throw <| .userError s!"{e}\nthe export reads the modules as they are built: run `lake build`"
    let roots := (modules.map Name.getRoot).eraseDups
    let lines ← IO.ofExcept <| annotations (citations env roots bib) bib
      bibFile a.bibliography repo commit
    IO.FS.writeFile a.out (String.join (lines.toList.map (· ++ "\n")))
    IO.println s!"Wrote {lines.size} Literature Links annotations to {a.out}: the citations of \
      {", ".intercalate (roots.map (·.toString))} at {commit} of {repo}"
    return 0
  catch e =>
    IO.eprintln e
    return 1
