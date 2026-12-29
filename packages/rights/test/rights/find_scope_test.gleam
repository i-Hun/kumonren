//// Behaviour of the scope slice with a fake store.

import gleam/list
import rights
import rights/domain
import rights/fake
import rights/ports

pub fn a_scope_is_looked_up_test() -> Nil {
  let store =
    ports.Store(..fake.unreachable(), find_scope: fn(_) { Ok(domain.Exists) })
  assert rights.scope_exists(store, scope: "team/ops") == Ok(True)
}

pub fn a_text_that_names_no_scope_never_reaches_the_store_test() -> Nil {
  assert rights.scope_exists(fake.unreachable(), scope: "team/Not A Team")
    == Ok(False)
}

pub fn store_errors_stay_typed_test() -> Nil {
  use #(error, refusal) <- list.each(fake.errors())
  let store =
    ports.Store(..fake.unreachable(), find_scope: fn(_) { Error(error) })
  assert rights.scope_exists(store, scope: "team/ops") == Error(refusal)
}
