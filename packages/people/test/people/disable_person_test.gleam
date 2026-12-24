import gleam/erlang/process
import people/disable_person/handler
import people/fake
import people/ports

pub fn a_person_is_disabled_and_let_in_again_test() -> Nil {
  let calls = process.new_subject()
  let asked = process.new_subject()
  let store =
    ports.Store(..fake.store(calls), set_disabled: fn(id, disabled) {
      process.send(asked, #(id, disabled))
      Ok(id == "known")
    })
  assert handler.handle(store, "known", True) == Ok(Nil)
  assert handler.handle(store, "known", False) == Ok(Nil)
  assert process.receive(asked, 0) == Ok(#("known", True))
  assert process.receive(asked, 0) == Ok(#("known", False))
  assert handler.handle(store, "nobody", True) == Error(handler.UnknownPerson)
}

pub fn the_local_user_stays_test() -> Nil {
  let calls = process.new_subject()
  assert handler.handle(fake.store(calls), "local", True)
    == Error(handler.LocalUser)
  assert fake.calls(calls) == []
}
