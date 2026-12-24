import gleam/erlang/process
import people/disable_person/handler
import people/domain
import people/fake
import people/ports

const eve = domain.Someone("eve")

pub fn a_person_is_disabled_and_let_in_again_test() -> Nil {
  let calls = process.new_subject()
  let asked = process.new_subject()
  let store =
    ports.Store(..fake.store(calls), set_disabled: fn(id, disabled, by) {
      process.send(asked, #(id, disabled, by))
      Ok(id == "known")
    })
  assert handler.handle(store, "known", True, domain.Installation) == Ok(Nil)
  assert handler.handle(store, "known", False, eve) == Ok(Nil)
  assert process.receive(asked, 0) == Ok(#("known", True, domain.Installation))
  assert process.receive(asked, 0) == Ok(#("known", False, eve))
  assert handler.handle(store, "nobody", True, eve)
    == Error(handler.UnknownPerson)
}

pub fn the_local_user_stays_test() -> Nil {
  let calls = process.new_subject()
  assert handler.handle(fake.store(calls), "local", True, eve)
    == Error(handler.LocalUser)
  assert fake.calls(calls) == []
}
