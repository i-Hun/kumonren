//// Which teams a person may manage, with a fake store.

import gleam/list
import rights.{Management, NotPermitted, Permitted}
import rights/domain
import rights/fake
import rights/ports

fn managed(person: String) -> Result(rights.Management, rights.Refusal) {
  let store =
    ports.Store(..fake.people(), list_teams: fn() {
      Ok([domain.Team("finance"), domain.Team("legal")])
    })
  rights.management(store, person:)
}

pub fn a_lead_manages_their_teams_and_an_administrator_all_test() -> Nil {
  assert managed("ann") == Ok(Management(NotPermitted, ["finance"]))
  assert managed("eve") == Ok(Management(Permitted, ["finance", "legal"]))
}

pub fn others_manage_nothing_test() -> Nil {
  assert managed("bob") == Ok(Management(NotPermitted, []))
  assert managed("dan") == Ok(Management(NotPermitted, []))
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store = ports.Store(..fake.people(), held: fn(_) { Error(error) })
  assert rights.management(store, person: "eve") == Error(refusal)
}
