//// Behaviour of the access slice with a fake store.

import gleam/list
import gleam/option.{type Option, None, Some}
import registry
import skill_hub
import skill_hub/domain.{Access}
import skill_hub/fake
import skill_hub/ports

fn change(
  store: skill_hub.Store,
  grant: skill_hub.Grant,
  seen: Int,
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.change_access(
    store,
    scopes: ["team/finance"],
    scope: "team/finance",
    name: "month-report",
    with: "team/sales",
    grant:,
    seen:,
    person: "ann",
  )
}

fn holding(last: Option(domain.Access)) -> skill_hub.Store {
  ports.Store(
    ..fake.unreachable(),
    owned: fn(key) {
      assert key == fake.key
      Ok(Nil)
    },
    last_access: fn(key, with) {
      assert key == fake.key
      assert with == "team/sales"
      Ok(last)
    },
  )
}

fn writing(
  store: skill_hub.Store,
  number: Int,
  grant: skill_hub.Grant,
) -> skill_hub.Store {
  ports.Store(..store, add_access: fn(key, access) {
    assert key == fake.key
    assert access
      == ports.NewAccess(with: "team/sales", number:, grant:, person: "ann")
    Ok(ports.AccessWritten)
  })
}

pub fn a_change_gets_the_next_number_test() -> Nil {
  assert change(
      holding(None) |> writing(1, skill_hub.given),
      skill_hub.given,
      0,
    )
    == Ok(registry.Done)
  let given = holding(Some(Access(1, skill_hub.given, "bob")))
  assert change(
      given |> writing(2, skill_hub.not_given),
      skill_hub.not_given,
      1,
    )
    == Ok(registry.Done)
  let taken = holding(Some(Access(2, skill_hub.not_given, "bob")))
  assert change(taken |> writing(3, skill_hub.given), skill_hub.given, 2)
    == Ok(registry.Done)
}

pub fn a_repeat_writes_nothing_test() -> Nil {
  // The store of these cases has no place to write.
  assert change(
      holding(Some(Access(1, skill_hub.given, "ann"))),
      skill_hub.given,
      0,
    )
    == Ok(registry.Repeated)
  assert change(
      holding(Some(Access(1, skill_hub.given, "bob"))),
      skill_hub.given,
      1,
    )
    == Ok(registry.Repeated)
  assert change(holding(None), skill_hub.not_given, 0) == Ok(registry.Repeated)
}

pub fn a_late_change_is_refused_test() -> Nil {
  use #(last, grant, seen) <- list.each([
    // Taken back since: the old yes must not come again.
    #(Access(2, skill_hub.not_given, "ann"), skill_hub.given, 0),
    #(Access(2, skill_hub.not_given, "ann"), skill_hub.given, 1),
    // Somebody else was faster, even with the same wish.
    #(Access(1, skill_hub.given, "bob"), skill_hub.given, 0),
    #(Access(3, skill_hub.given, "ann"), skill_hub.given, 1),
    #(Access(1, skill_hub.given, "ann"), skill_hub.not_given, 0),
    #(Access(1, skill_hub.given, "ann"), skill_hub.not_given, 2),
  ])
  assert change(holding(Some(last)), grant, seen)
    == Error(skill_hub.AccessChanged)
}

pub fn a_lost_race_is_never_a_success_test() -> Nil {
  let store =
    ports.Store(..holding(None), add_access: fn(_, _) { Ok(ports.NumberTaken) })
  assert change(store, skill_hub.given, 0) == Error(skill_hub.AccessChanged)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let call = fn(with, seen, person) {
    skill_hub.change_access(
      fake.unreachable(),
      scopes: ["team/finance"],
      scope: "team/finance",
      name: "month-report",
      with:,
      grant: skill_hub.given,
      seen:,
      person:,
    )
  }
  let invalid = fn(field) { Error(skill_hub.Refused(registry.Invalid(field))) }
  assert call("", 0, "ann") == invalid("with")
  assert call("team sales", 0, "ann") == invalid("with")
  assert call("team/finance", 0, "ann") == invalid("with")
  assert call("team/sales", -1, "ann") == invalid("seen")
  assert call("team/sales", 0, "") == invalid("person")
}

pub fn only_the_owner_changes_the_access_test() -> Nil {
  let store =
    ports.Store(..holding(None) |> writing(1, skill_hub.given), owned: fn(_) {
      Error(registry.NotFound)
    })
  assert change(store, skill_hub.given, 0)
    == Error(skill_hub.Refused(registry.NotFound))
}
