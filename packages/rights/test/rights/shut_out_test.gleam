import rights
import rights/database

pub fn shutting_someone_out_validates_both_people_test() -> Nil {
  let store = database.disconnected()
  assert rights.shut_out(store, member: "a/b", by: "eve")
    == Error(rights.Invalid("member"))
  assert rights.shut_out(store, member: "bob", by: "")
    == Error(rights.Invalid("by"))
}
