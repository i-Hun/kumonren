import gleam/erlang/process
import gleam/option.{None}
import people/domain
import people/fake
import people/ports
import people/secret
import people/sign_in_local/handler

pub fn the_local_user_signs_in_test() -> Nil {
  let calls = process.new_subject()
  let secret = secret.new()
  let store =
    ports.Store(..fake.store(calls), start_session: fn(person, session) {
      assert session == ports.NewSession(secret.digest(secret), None)
      fake.store(calls).start_session(person, session)
    })
  assert handler.handle(store, secret)
    == Ok(domain.Person("local", "local", "local", "Local user"))
}

pub fn no_answer_of_the_database_is_a_refusal_test() -> Nil {
  let calls = process.new_subject()
  let store =
    ports.Store(..fake.store(calls), start_session: fn(_, _) {
      Error(ports.StoreUnavailable)
    })
  assert handler.handle(store, secret.new()) == Error(ports.StoreUnavailable)
}
