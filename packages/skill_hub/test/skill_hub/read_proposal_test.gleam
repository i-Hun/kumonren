//// Behaviour of the read slice of proposals with a fake store.

import gleam/option.{type Option, None, Some}
import registry
import skill_hub
import skill_hub/bundle
import skill_hub/domain
import skill_hub/fake
import skill_hub/ports

fn read(
  found: Option(#(domain.Proposal, String)),
) -> Result(#(skill_hub.Proposal, List(skill_hub.File)), skill_hub.Refusal) {
  let store =
    ports.Store(..fake.unreachable(), find_proposal: fn(scopes, using, id) {
      assert scopes == ["team/finance"]
      assert using == ["company"]
      assert id == "p1"
      Ok(found)
    })
  skill_hub.read_proposal(
    store,
    scopes: ["team/finance"],
    using: ["company"],
    id: "p1",
  )
}

pub fn a_proposal_comes_with_its_files_test() -> Nil {
  let body = bundle.encode([domain.File("a.md", "a")])
  assert read(Some(#(fake.proposal("abc"), body)))
    == Ok(#(fake.proposal("abc"), [skill_hub.File("a.md", "a")]))
}

pub fn an_unknown_proposal_is_absent_test() -> Nil {
  assert read(None) == Error(skill_hub.Refused(registry.NotFound))
  assert skill_hub.read_proposal(
      fake.unreachable(),
      scopes: [],
      using: [],
      id: "a b",
    )
    == Error(skill_hub.Refused(registry.Invalid("id")))
}
