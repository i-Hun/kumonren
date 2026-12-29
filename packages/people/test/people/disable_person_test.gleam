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
    ports.Store(..fake.store(calls), set_account: fn(id, account, by) {
      process.send(asked, #(id, account, by))
      case id {
        "known" -> Ok(ports.AccountChanged)
        "unchanged" -> Ok(ports.AccountUnchanged)
        _ -> Ok(ports.NoSuchPerson)
      }
    })
  assert handler.handle(store, "known", domain.Disabled, domain.Installation)
    == Ok(Nil)
  assert handler.handle(store, "known", domain.Enabled, eve) == Ok(Nil)
  assert process.receive(asked, 0)
    == Ok(#("known", domain.Disabled, domain.Installation))
  assert process.receive(asked, 0) == Ok(#("known", domain.Enabled, eve))
  assert handler.handle(store, "unchanged", domain.Enabled, eve) == Ok(Nil)
  assert handler.handle(store, "nobody", domain.Disabled, eve)
    == Error(handler.UnknownPerson)
}

pub fn the_local_user_stays_test() -> Nil {
  let calls = process.new_subject()
  assert handler.handle(fake.store(calls), "local", domain.Disabled, eve)
    == Error(handler.LocalUser)
  assert fake.calls(calls) == []
}
