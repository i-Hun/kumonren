//// A new skill cannot start with an unpublishable name, but its draft can be unfinished.

import gleam/list
import gleam/option.{None, Some}
import registry
import skill_hub
import skill_hub/database

pub fn an_unfinished_draft_can_be_written_and_replayed_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  database.in_use(database, scope)
  let files = [skill_hub.File("unfinished", "")]
  let save = fn(files, seen) {
    skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name: "month-report",
      version: 2,
      files:,
      seen:,
      person: "ann",
    )
  }
  assert save(files, None) == Ok(registry.Done)
  let found = database.inspect(store, scope, 2)
  assert found.files == files
  assert save(files, Some(found.sha256)) == Ok(registry.Repeated)
  assert save([skill_hub.File("unfinished", "different")], Some("stale"))
    == Error(skill_hub.Refused(registry.TextChanged))
}

pub fn a_new_skill_needs_a_name_that_can_pass_the_check_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let scope = database.fresh()
  use name <- list.each(["a/b", "..", "Invoices", "a.b", "a--b", "-a", ""])
  assert skill_hub.save_draft(
      store,
      scopes: [scope],
      scope:,
      name:,
      version: 1,
      files: [],
      seen: None,
      person: "ann",
    )
    == Error(skill_hub.Refused(registry.Invalid("name")))
}
