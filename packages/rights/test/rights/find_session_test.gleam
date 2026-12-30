import rights
import rights/database

pub fn finding_a_session_validates_its_address_test() -> Nil {
  let store = database.disconnected()
  assert rights.find_session(store, person: "", name: "plan")
    == Error(rights.Invalid("person"))
  assert rights.find_session(store, person: "ann", name: "a b")
    == Error(rights.Invalid("name"))
}
