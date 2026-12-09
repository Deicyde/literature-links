import LiteratureLinks.ExportCitations

/-!
# The references that the exporter rewrites

`run.sh` compiles this file: each `#guard` that fails is an error.
-/

open ExportCitations

/-! The way from the folder of the exported file to a folder of places. -/

#guard relativeFolder "/a/b" "/a/b" == ""
#guard relativeFolder "/a/b" "/a/b/places/a work" == "places/a%20work/"
#guard relativeFolder "/a/b/out" "/a/c" == "../../c/"
#guard relativeFolder "/" "/a/b" == "a/b/"
#guard relativeFolder "/a/b" "/" == "../../"
#guard relativeFolder "/" "/" == ""

/-! A name as a segment of a path: nothing in it ends the path or reads as a scheme. -/

#guard refSegment "places-1.2_a~" == "places-1.2_a~"
#guard refSegment "100% #1?" == "100%25%20%231%3F"
#guard refSegment "vol:1" == "vol%3A1"
#guard refSegment "a/b\\c" == "a%2Fb%5Cc"
#guard refSegment "tab\there" == "tab%09here"
#guard refSegment "Erdős\u00a0P" == "Erd%C5%91s%C2%A0P"

/-! A reference of the file `p.json`, from a file two folders above. -/

#guard rebaseRef "places/k/" "p.json" "copy.pdf" == "places/k/copy.pdf"
#guard rebaseRef "places/k/" "p.json" "../copy.pdf" == "places/k/../copy.pdf"
#guard rebaseRef "places/k/" "p.json" "#lemma" == "places/k/p.json#lemma"
#guard rebaseRef "places/k/" "p.json" "?page=3" == "places/k/p.json?page=3"
#guard rebaseRef "places/k/" "p.json" "1a:b" == "places/k/1a:b"
#guard rebaseRef "places/k/" "p.json" "a/b:c" == "places/k/a/b:c"
#guard ["https://example.com/copy.pdf", "urn:isbn:9780000000000", "/copy.pdf", "//example.com/a", ""].all
  fun ref => rebaseRef "places/k/" "p.json" ref == ref
