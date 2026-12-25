import gleam/list
import rights
import rights/db

pub fn teams_come_from_the_database_test() -> Nil {
  use db <- db.with_db
  let store = rights.postgres(db)
  let assert "team/" <> name = db.team_of_ann(store)
  let assert Ok(rights.Management(rights.NotPermitted, own)) =
    rights.management(store, person: "ann")
  assert list.contains(own, name)
  let assert Ok(rights.Management(rights.Permitted, all)) =
    rights.management(store, person: "eve")
  assert list.contains(all, name)
  assert !list.contains(all, "company")
}
