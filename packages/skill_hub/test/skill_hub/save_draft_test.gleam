//// Behaviour of the save slice with a fake store.

import gleam/list
import gleam/option.{None, Some}
import registry
import skill_hub
import skill_hub/bundle
import skill_hub/domain
import skill_hub/fake
import skill_hub/ports

fn save(store: skill_hub.Store) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.save_draft(
    store,
    scopes: ["team/finance"],
    scope: "team/finance",
    name: "month-report",
    version: 2,
    files: [skill_hub.File("unfinished", "")],
    seen: Some("abc"),
    person: "ann",
  )
}

pub fn an_unfinished_draft_reaches_the_store_test() -> Nil {
  let store = fn(outcome) {
    ports.Store(..fake.unreachable(), save_draft: fn(key, draft) {
      assert key == fake.key
      assert draft
        == ports.Draft(
          version: 2,
          text: bundle.encode([domain.File("unfinished", "")]),
          seen: Some("abc"),
          person: "ann",
        )
      Ok(outcome)
    })
  }
  assert save(store(domain.Done)) == Ok(registry.Done)
  assert save(store(domain.Repeated)) == Ok(registry.Repeated)
}

pub fn a_refusal_of_the_registry_is_passed_on_test() -> Nil {
  assert save(fake.unreachable()) == Error(skill_hub.Refused(fake.unused))
}

pub fn a_new_skill_needs_a_name_that_can_pass_the_check_test() -> Nil {
  use name <- list.each(["a/b", "..", "Invoices", "a.b", "a--b", "-a", ""])
  assert skill_hub.save_draft(
      fake.unreachable(),
      scopes: ["team/finance"],
      scope: "team/finance",
      name:,
      version: 1,
      files: [],
      seen: None,
      person: "ann",
    )
    == Error(skill_hub.Refused(registry.Invalid("name")))
}
