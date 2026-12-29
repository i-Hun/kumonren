import gleam/list
import gleam/option.{None}
import registry
import registry/database

pub fn a_scope_with_a_skill_is_named_once_test() -> Nil {
  use db <- database.with_db
  let scope = database.fresh().scope
  list.each(["a", "b"], fn(name) {
    let assert Ok(_) =
      registry.save_draft(
        registry.postgres(db),
        scopes: [scope],
        record: registry.Record(scope, registry.Skill, name),
        version: 1,
        body: "text",
        seen: None,
        person: "ann",
      )
  })
  let assert Ok(found) = registry.skill_scopes(db)
  assert list.count(found, fn(one) { one == scope }) == 1
}
