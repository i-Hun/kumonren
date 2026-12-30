import rights
import rights/database

pub fn invalid_session_ids_are_refused_test() -> Nil {
  let store = database.disconnected()
  assert rights.session_owner(store, session_id: "a b")
    == Error(rights.Invalid("session_id"))
  assert rights.session_right(store, session_id: "a b", otherwise: "local")
    == Error(rights.Invalid("session_id"))
}
