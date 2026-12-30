import rights
import rights/database

pub fn the_installation_cannot_appoint_an_invalid_person_test() -> Nil {
  assert rights.first_administrator(database.disconnected(), person: "a b")
    == Error(rights.Invalid("person"))
}
