//// Numbering, repeat and refusal rules for skill sharing.

import gleam/list
import gleam/option.{None, Some}
import registry
import skill_hub
import skill_hub/database
import skill_hub/domain.{Access}

pub fn an_unneeded_change_is_repeated_test() -> Nil {
  use #(last, grant, seen) <- list.each([
    #(Some(Access(1, domain.Given, "ann")), domain.Given, 0),
    #(Some(Access(1, domain.Given, "bob")), domain.Given, 1),
    #(None, domain.NotGiven, 0),
  ])
  assert domain.change_access(last, grant:, seen:, person: "ann")
    == Ok(domain.Repeated)
}

pub fn a_late_change_is_refused_test() -> Nil {
  use #(last, grant, seen) <- list.each([
    #(Access(2, domain.NotGiven, "ann"), domain.Given, 0),
    #(Access(2, domain.NotGiven, "ann"), domain.Given, 1),
    #(Access(1, domain.Given, "bob"), domain.Given, 0),
    #(Access(3, domain.Given, "ann"), domain.Given, 1),
    #(Access(1, domain.Given, "ann"), domain.NotGiven, 0),
    #(Access(1, domain.Given, "ann"), domain.NotGiven, 2),
  ])
  assert domain.change_access(Some(last), grant:, seen:, person: "ann")
    == Error(domain.AccessChanged)
}

pub fn invalid_changes_are_refused_before_the_skill_is_looked_up_test() -> Nil {
  use database <- database.with_db
  let store = skill_hub.postgres(database)
  let owner = database.fresh()
  let other = database.fresh()
  let call = fn(with, seen, person) {
    skill_hub.change_access(
      store,
      scopes: [owner],
      scope: owner,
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
  assert call(owner, 0, "ann") == invalid("with")
  assert call(other, -1, "ann") == invalid("seen")
  assert call(other, 0, "") == invalid("person")
}
