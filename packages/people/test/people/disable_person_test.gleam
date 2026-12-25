import gleam/erlang/process
import people/disable_person/handler
import people/domain
import people/fake
import people/ports

pub fn a_person_is_disabled_and_let_in_again_test() -> Nil {
  let calls = process.new_subject()
  let asked = process.new_subject()
  let store =
    ports.Store(..fake.store(calls), set_account: fn(id, account) {
      process.send(asked, #(id, account))
      case id {
        "known" -> Ok(ports.AccountChanged)
        _ -> Ok(ports.NoSuchPerson)
      }
    })
  assert handler.handle(store, "known", domain.Disabled) == Ok(Nil)
  assert handler.handle(store, "known", domain.Enabled) == Ok(Nil)
  assert process.receive(asked, 0) == Ok(#("known", domain.Disabled))
  assert process.receive(asked, 0) == Ok(#("known", domain.Enabled))
  assert handler.handle(store, "nobody", domain.Disabled)
    == Error(handler.UnknownPerson)
}

pub fn the_local_user_stays_test() -> Nil {
  let calls = process.new_subject()
  assert handler.handle(fake.store(calls), "local", domain.Disabled)
    == Error(handler.LocalUser)
  assert fake.calls(calls) == []
}
