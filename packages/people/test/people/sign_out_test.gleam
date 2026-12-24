import gleam/erlang/process
import people/fake
import people/ports
import people/secret
import people/sign_out/handler

pub fn it_ends_the_session_of_this_cookie_test() -> Nil {
  let calls = process.new_subject()
  let secret = secret.new()
  let store =
    ports.Store(..fake.store(calls), sign_out: fn(id) {
      process.send(calls, id)
      Ok(Nil)
    })
  assert handler.handle(store, secret) == Ok(Nil)
  assert fake.calls(calls) == [secret.digest(secret)]
}

pub fn a_session_that_may_live_on_is_not_a_success_test() -> Nil {
  let calls = process.new_subject()
  let store =
    ports.Store(..fake.store(calls), sign_out: fn(_) {
      Error(ports.StoreUnavailable)
    })
  assert handler.handle(store, secret.new()) == Error(ports.StoreUnavailable)
}
