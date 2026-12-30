//// Owners see all access changes in scope and revision order.

import gleam/list
import registry
import skill_hub
import skill_hub/database

pub fn access_history_is_ordered_by_scope_and_then_number_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  database.in_use(database, owner)
  let early = owner <> "/a"
  let late = owner <> "/z"
  list.each(
    [
      #(late, skill_hub.given, 0, "ann"),
      #(early, skill_hub.given, 0, "bob"),
      #(late, skill_hub.not_given, 1, "bob"),
      #(late, skill_hub.given, 2, "ann"),
    ],
    fn(change) {
      assert skill_hub.change_access(
          store,
          scopes: [owner],
          scope: owner,
          name: "month-report",
          with: change.0,
          grant: change.1,
          seen: change.2,
          person: change.3,
        )
        == Ok(registry.Done)
    },
  )
  let assert Ok(found) =
    skill_hub.list_access(
      store,
      scopes: [owner],
      scope: owner,
      name: "month-report",
    )
  assert found
    |> list.map(fn(change) {
      #(change.with, change.number, change.grant, change.changed_by)
    })
    == [
      #(early, 1, skill_hub.given, "bob"),
      #(late, 1, skill_hub.given, "ann"),
      #(late, 2, skill_hub.not_given, "bob"),
      #(late, 3, skill_hub.given, "ann"),
    ]
}
