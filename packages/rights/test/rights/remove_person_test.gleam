import rights
import rights/database

pub fn removal_validates_both_people_test() -> Nil {
  let store = database.disconnected()
  assert rights.remove_person(store, member: "", by: "eve")
    == Error(rights.Invalid("member"))
  assert rights.remove_person(store, member: "bob", by: "")
    == Error(rights.Invalid("by"))
}
