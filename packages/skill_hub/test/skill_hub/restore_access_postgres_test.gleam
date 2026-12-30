//// The sharing of a restored database, on a real PostgreSQL.

import gleam/list
import skill_hub
import skill_hub/database
import skill_restore

pub fn a_share_that_is_not_kept_is_taken_back_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let #(owner, kept, lost) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  database.in_use(database, owner)
  let share = fn(with) {
    let assert Ok(_) =
      skill_hub.change_access(
        store,
        scopes: [owner],
        scope: owner,
        name: "month-report",
        with:,
        grant: skill_hub.given,
        seen: 0,
        person: "ann",
      )
  }
  let _ = share(kept)
  let _ = share(lost)
  let assert Ok(all) = skill_restore.current_shares(database)
  assert list.contains(all, #(owner, "month-report", lost))
  let keep = list.filter(all, fn(one) { one != #(owner, "month-report", lost) })
  let never = #(owner, "month-report", database.fresh())
  assert skill_restore.limit_shares(database, [never, ..keep], "installation")
    == Ok(1)
  let assert Ok(left) = skill_restore.current_shares(database)
  assert list.contains(left, #(owner, "month-report", kept))
  assert !list.contains(left, #(owner, "month-report", lost))
  assert !list.contains(left, never)
  assert skill_restore.limit_shares(database, keep, "installation") == Ok(0)
}
