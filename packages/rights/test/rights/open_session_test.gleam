import rights
import rights/database

pub fn opening_a_session_validates_the_person_name_and_id_test() -> Nil {
  let store = database.disconnected()
  let open = fn(person, name, new_id) {
    rights.open_session(store, person:, name:, new_id:)
  }
  assert open("a/b", "plan", "s1") == Error(rights.Invalid("person"))
  assert open("ann", "", "s1") == Error(rights.Invalid("name"))
  assert open("ann", "my plan", "s1") == Error(rights.Invalid("name"))
  assert open("ann", "plan", "") == Error(rights.Invalid("new_id"))
}
