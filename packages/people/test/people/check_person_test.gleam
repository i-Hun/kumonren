import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp
import people/check_person/handler
import people/domain
import people/fake
import people/ports.{Known}

fn active(
  answer: Result(Option(ports.Known), ports.StoreError),
) -> Result(Bool, ports.StoreError) {
  let calls = process.new_subject()
  ports.Store(..fake.store(calls), read_person: fn(_) { answer })
  |> handler.handle(fake.person.id)
}

fn known(person: domain.Person, vouched: Option(Int)) -> ports.Known {
  let created_at = timestamp.unix_epoch
  Known(person:, standing: domain.Admitted, vouched:, created_at:)
}

pub fn only_a_clear_yes_is_a_yes_test() -> Nil {
  let known = known(fake.person, Some(0))
  assert active(Ok(Some(known))) == Ok(True)
  assert active(Ok(Some(Known(..known, vouched: Some(domain.age_limit - 1)))))
    == Ok(True)
  assert active(Ok(Some(Known(..known, vouched: Some(domain.age_limit)))))
    == Ok(False)
  assert active(Ok(Some(Known(..known, vouched: None)))) == Ok(False)
  assert active(Ok(Some(Known(..known, standing: domain.ShutOut)))) == Ok(False)
  // The provider vouches for whoever waits, and that is not enough.
  assert active(Ok(Some(Known(..known, standing: domain.Waiting)))) == Ok(False)
  assert active(Ok(None)) == Ok(False)
}

/// Otherwise a lost connection would look like a disabled person.
pub fn no_answer_is_not_a_no_test() -> Nil {
  use error <- list.each([ports.StoreUnavailable, ports.StoreDefect("broken")])
  assert active(Error(error)) == Error(error)
}

pub fn the_local_user_needs_no_provider_test() -> Nil {
  let local = domain.Person("local", "local", "local", "Local user")
  assert active(Ok(Some(known(local, None)))) == Ok(True)
}
