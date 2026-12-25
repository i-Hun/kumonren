//// The sharing of a restored database, on a real PostgreSQL.

import gleam/list
import skill_hub
import skill_hub/db

pub fn a_share_that_is_not_kept_is_taken_back_test() -> Nil {
  use db <- db.with_db
  let store = skill_hub.postgres(db)
  let #(owner, kept, lost) = #(db.fresh(), db.fresh(), db.fresh())
  db.in_use(db, owner)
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
  let assert Ok(all) = store.current_shares()
  assert list.contains(all, #(owner, "month-report", lost))
  let keep = list.filter(all, fn(one) { one != #(owner, "month-report", lost) })
  let never = #(owner, "month-report", db.fresh())
  assert store.limit_shares([never, ..keep], "installation") == Ok(1)
  let assert Ok(left) = store.current_shares()
  assert list.contains(left, #(owner, "month-report", kept))
  assert !list.contains(left, #(owner, "month-report", lost))
  assert !list.contains(left, never)
  assert store.limit_shares(keep, "installation") == Ok(0)
}
