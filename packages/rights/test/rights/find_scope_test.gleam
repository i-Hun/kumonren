import rights
import rights/database

pub fn an_invalid_scope_does_not_exist_test() -> Nil {
  assert rights.scope_exists(database.disconnected(), scope: "team/Not A Team")
    == Ok(False)
}
