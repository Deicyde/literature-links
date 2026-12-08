import Mathlib.Tactic.CrossRefAttribute
import Mathlib.Util.VersoRoles

/-!
# A project that requires the exporter

It does not use the module system.

## References

* [Reader and van Writer, *A test entry with a DOI*][testDoi]
-/

namespace Downstream

/-- A citation with a location:
[Reader and van Writer, *A test entry with a DOI* (Theorem 2.3)][testDoi]. -/
@[stacks 0BR2]
theorem cited : True := trivial

set_option doc.verso true in
/-- A role: {cite "testDoi"}[Reader and van Writer, _A test entry with a DOI_ (Lemma 4)]. -/
theorem citedByRole : True := trivial

end Downstream
