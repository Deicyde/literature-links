module

public import Mathlib.Util.VersoRoles

/-! A module docstring that is not Verso, with {cite "testDoi"}[the text of a role]. -/

namespace FixtureMarkdown

/-- Not a Verso docstring, so `{cite "testDoi"}[Theorem 9]` is not a role. -/
public theorem markdown : True := trivial

/-- A Markdown docstring without the text of a role. -/
public theorem plain : True := trivial

end FixtureMarkdown
