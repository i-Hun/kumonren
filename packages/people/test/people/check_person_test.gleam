import gleam/erlang/process
import gleam/option.{None, Some}
import people/check_person/handler
import people/domain
import people/fake
import people/ports.{Known}

fn active(answer) -> Bool {
  let calls = process.new_subject()
  ports.Store(..fake.store(calls), read_person: fn(_) { answer })
  |> handler.handle(fake.person.id)
}

pub fn only_a_clear_yes_is_a_yes_test() {
  let known = Known(fake.person, disabled: False, vouched: Some(0))
  assert active(Ok(Some(known)))
  assert active(Ok(Some(Known(..known, vouched: Some(domain.age_limit - 1)))))
  assert !active(Ok(Some(Known(..known, vouched: Some(domain.age_limit)))))
  assert !active(Ok(Some(Known(..known, vouched: None))))
  assert !active(Ok(Some(Known(..known, disabled: True))))
  assert !active(Ok(None))
  assert !active(Error(ports.StoreUnavailable))
  assert !active(Error(ports.StoreDefect("broken")))
}

pub fn the_local_user_needs_no_provider_test() {
  let local = domain.Person("local", "local", "local", "Local user")
  assert active(Ok(Some(Known(local, disabled: False, vouched: None))))
}
