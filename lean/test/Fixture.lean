module

public import Mathlib.Tactic.CrossRefAttribute
public import Mathlib.Util.VersoRoles

set_option doc.verso true
set_option doc.verso.suggestions false

/-!
# A fixture

Its works are not works: see {cite "testDoi"}[Reader and van Writer].

## References

* {cite "testZbl"}[The Test Group, *A test entry*]
-/

namespace Fixture

/-- A role inside a sentence (Reader–Writer, {cite "testDoi"}[Theorem 2.3]). -/
public theorem inSentence : True := trivial

/-- A role on a declaration that is not `public`.

Reference: {cite "testZbl"}[Theorem 14 (a)]. -/
theorem notPublic : True := trivial

/-- Two places of one work, one of them twice.

References: {cite "testArxiv"}[Lemma 2]; {cite "testArxiv"}[Lemma 1]; {cite "testArxiv"}[Lemma 2]. -/
public theorem twice : True := trivial

/-- A role and a tag: {cite "testDoi"}[Theorem 5]. -/
@[stacks 0BR2 "Part (b)"]
public theorem roleAndTag : True := trivial

/-- A tag and nothing else. -/
@[wikidata Q11518]
public theorem tagged : True := trivial

/-- A role with a location in the format of the bibliography:
{cite "testDoi"}[Reader and van Writer, _A test entry_ (Lemma 8.16)], and one with its title in
bold, {cite "testZbl"}[The Test Group, *A test entry* (§II.4)]. -/
public theorem locatedRole : True := trivial

/-- A line break before the location,
{cite "testDoi"}[Reader and van Writer, _A test entry_
(Theorem 2.3)], and parentheses in a location:
{cite "testZbl"}[The Test Group, *A test entry* (Theorem 14 (a))]. -/
public theorem brokenLine : True := trivial

/-- Parentheses that do not end the text,
{cite "testZbl"}[The Test Group, *A test entry* (Theorem 14), part (a)], and empty ones,
{cite "testOldArxiv"}[*A test entry* ()]: both cite the whole work. -/
public theorem notLocated : True := trivial

/-- A role in the parentheses of a sentence (see
{cite "testDoi"}[Reader and van Writer, _A test entry_ (Theorem 2.3)]). -/
public theorem inParentheses : True := trivial

/-- Two places of a work and the work itself, which is not exported beside them:
{cite "testArxiv"}[*A test entry* (Lemma 2)]; {cite "testArxiv"}[*A test entry* (Lemma 1)];
{cite "testArxiv"}[The Test Group]. -/
public theorem placesAndWork : True := trivial

end Fixture
