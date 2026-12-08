module

public import Mathlib.Util.VersoRoles

/-!
# A fixture with citations in brackets

See [testDoi] and [testDoi] again, and [a link](https://example.com/testDoi).

## References

* [The Test Group, *A test entry*
  with a second line][testZbl]
* [testArxiv]
* [not a key][notAKey], [testNoAddress], [testDoi](https://example.com) and [testDoi][testZbl]

[testDoi]: https://example.com/a-definition
-/

namespace FixtureBrackets

/-- A statement of [Reader and van Writer, Theorem 2.3][testDoi]; see also [testDoi]. -/
public theorem withText : True := trivial

/-- See [testZbl], Theorem 14, and [testOldArxiv]. -/
theorem bare : True := trivial

/-- No citation: `[simp]`, `a[i]` and [1, 2]. -/
public theorem none : True := trivial

/-- A location in the format of the bibliography:
[Reader and van Writer, *A test entry* (Theorem 7.21)][testDoi], and again
[Reader and van Writer, *A test entry*
(Proposition 3.1.2/1(2))][testDoi]. The same work without a location: [testDoi].
An entry without an address: [N. Body, *No address* (Section 7)][testNoAddress]. -/
public theorem located : True := trivial

/-- Not in the format: [Reader and van Writer, *A test entry*, Theorem 3][testZbl],
[Komiya (1988)][testArxiv] and [Theorem 6.6][testOldArxiv]. -/
public theorem notLocated : True := trivial

end FixtureBrackets
